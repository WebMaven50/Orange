import Foundation

/// Daily market data that isn't price: Bitcoin's market cap and MVRV ratio (Coin Metrics),
/// and the total supply of dollar stablecoins (DefiLlama).
///
/// Bundled in `btc_daily.json` by `tools/add_onchain.py` and kept current on the device by
/// `OnChainSync`. Stored by calendar day, separately from the prices, so a late or failed
/// download never holds up the price history. Each series has its own length.
public struct OnChainHistory: Sendable {
    public let startDate: Date
    /// USD millions, one per day from `startDate` (nil where unknown).
    public let marketCap: [Double?]
    public let mvrv: [Double?]
    /// Total dollar stablecoins in circulation, USD millions (from 2017).
    public let stablecoins: [Double?]

    public init(startDate: Date, marketCap: [Double?], mvrv: [Double?], stablecoins: [Double?] = []) {
        self.startDate = startDate
        let n = min(marketCap.count, mvrv.count)
        self.marketCap = Array(marketCap.prefix(n))
        self.mvrv = Array(mvrv.prefix(n))
        self.stablecoins = stablecoins
    }

    /// Days covered by the market cap / MVRV series.
    public var count: Int { marketCap.count }

    /// Index of the last day with market cap and MVRV.
    public var lastKnownIndex: Int? {
        marketCap.indices.last { marketCap[$0] != nil && mvrv[$0] != nil }
    }

    /// Index of the last day with a stablecoin total.
    public var lastStablecoinIndex: Int? {
        stablecoins.indices.last { stablecoins[$0] != nil }
    }

    /// Days needed before the score means anything (its spread needs history).
    public static let minimumDays = 365

    /// MVRV Z-Score for every day: (market cap - realized cap) / standard deviation of market
    /// cap over all known days up to and including that day. Using only the past (rather than
    /// the whole history, as charts online do) keeps backtests honest. Nil until a year of data.
    public func mvrvZ() -> [Double?] {
        var out = [Double?](repeating: nil, count: count)
        var n = 0.0, mean = 0.0, m2 = 0.0           // Welford's running variance
        for i in 0..<count {
            guard let mc = marketCap[i], let r = mvrv[i], mc > 0, r > 0 else { continue }
            n += 1
            let d = mc - mean
            mean += d / n
            m2 += d * (mc - mean)
            let sd = (m2 / n).squareRoot()
            if n >= Double(Self.minimumDays), sd > 0 {
                out[i] = (mc - mc / r) / sd
            }
        }
        return out
    }

    /// The MVRV Z-Score lined up with a price history's days (nil for days without data).
    public func mvrvZ(alignedTo h: PriceHistory) -> [Double?] {
        align(mvrvZ(), to: h)
    }

    /// Stablecoin supply lined up with a price history's days, with `lead` extra days in
    /// front (so element `lead` is the history's first day).
    public func stablecoins(alignedTo h: PriceHistory, lead: Int = 0) -> [Double?] {
        align(stablecoins, to: h, lead: lead)
    }

    private func align(_ series: [Double?], to h: PriceHistory, lead: Int = 0) -> [Double?] {
        let offset = Int(((h.startDate.timeIntervalSince1970 - startDate.timeIntervalSince1970) / 86_400).rounded()) - lead
        return (0..<(h.count + lead)).map { i in
            let k = i + offset
            return k >= 0 && k < series.count ? series[k] : nil
        }
    }

    /// `series` with `values` written from index `from` on, growing it if needed.
    static func filling(_ series: [Double?], with values: [Double], from: Int) -> [Double?] {
        var s = series
        let end = from + values.count
        if end > s.count { s += [Double?](repeating: nil, count: end - s.count) }
        for (k, v) in values.enumerated() where from + k >= 0 { s[from + k] = v }
        return s
    }

    // MARK: Shared copies

    /// Bundled data plus newer days downloaded on this device.
    public static var current: OnChainHistory {
        lock.lock(); defer { lock.unlock() }
        if let c = _current { return c }
        let c = OnChainSync.loadCache(onto: bundled)
        _current = c
        return c
    }

    static func setCurrent(_ h: OnChainHistory) {
        lock.lock(); defer { lock.unlock() }
        _current = h
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var _current: OnChainHistory?

    public static let bundled: OnChainHistory = {
        struct Raw: Decodable {
            let startDate: String
            let marketCap: [Double?]?
            let mvrv: [Double?]?
            let stablecoins: [Double?]?
        }
        guard let url = Bundle.module.url(forResource: "btc_daily", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let raw = try? JSONDecoder().decode(Raw.self, from: data),
              let start = OnChainSync.isoFormatter.date(from: raw.startDate)
        else { fatalError("btc_daily.json missing or unreadable") }
        return OnChainHistory(startDate: start, marketCap: raw.marketCap ?? [], mvrv: raw.mvrv ?? [],
                              stablecoins: raw.stablecoins ?? [])
    }()
}

/// Downloads newer days of market cap, MVRV and stablecoin supply and keeps them on the device.
public enum OnChainSync {
    public enum Failure: Error { case badResponse, seamMismatch }

    /// Overlapping days re-downloaded to check the new data lines up with the old.
    static let seamDays = 5
    /// Largest disagreement allowed on overlapping days.
    static let seamTolerance = 0.02

    /// Downloads and stores any missing days of both sources. Returns how many days were
    /// added in all. Never throws: a failed source is simply tried again next time.
    @discardableResult
    public static func refresh(session: URLSession = .shared, now: Date = Date()) async -> Int {
        let cal = PriceHistory.utc
        let through = cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: now))!
        async let mvrvDays = refreshMVRV(session: session, through: through)
        async let stableDays = refreshStablecoins(session: session, through: through)
        let (a, b) = await (mvrvDays, stableDays)
        return a + b
    }

    private static func refreshMVRV(session: URLSession, through: Date) async -> Int {
        let base = OnChainHistory.current
        let cal = PriceHistory.utc
        guard let last = base.lastKnownIndex,
              let lastDate = cal.date(byAdding: .day, value: last, to: base.startDate),
              lastDate < through else { return 0 }
        let from = cal.date(byAdding: .day, value: -seamDays, to: lastDate)!
        let url = URL(string: "https://community-api.coinmetrics.io/v4/timeseries/asset-metrics"
                      + "?assets=btc&metrics=CapMVRVCur,CapMrktCurUSD&frequency=1d&page_size=10000"
                      + "&start_time=\(iso(from))&end_time=\(iso(through))")!
        guard let data = await get(url, session: session),
              let fetched = try? parse(data),
              let updated = try? merge(base, with: fetched) else { return 0 }
        let added = (updated.lastKnownIndex ?? 0) - last
        guard added > 0 else { return 0 }
        store { cur in
            guard (cur.lastKnownIndex ?? 0) < (updated.lastKnownIndex ?? 0) else { return nil }
            return OnChainHistory(startDate: cur.startDate, marketCap: updated.marketCap, mvrv: updated.mvrv,
                                  stablecoins: cur.stablecoins)
        }
        return added
    }

    private static func refreshStablecoins(session: URLSession, through: Date) async -> Int {
        let base = OnChainHistory.current
        let cal = PriceHistory.utc
        guard let last = base.lastStablecoinIndex,
              let lastDate = cal.date(byAdding: .day, value: last, to: base.startDate),
              lastDate < through else { return 0 }
        // DefiLlama only serves the whole history (about 1 MB); it's fetched at most once a day.
        let url = URL(string: "https://stablecoins.llama.fi/stablecoincharts/all")!
        guard let data = await get(url, session: session),
              let fetched = try? parseStablecoins(data),
              let updated = try? mergeStablecoins(base, with: fetched, through: through) else { return 0 }
        let added = (updated.lastStablecoinIndex ?? 0) - last
        guard added > 0 else { return 0 }
        store { cur in
            guard (cur.lastStablecoinIndex ?? 0) < (updated.lastStablecoinIndex ?? 0) else { return nil }
            return OnChainHistory(startDate: cur.startDate, marketCap: cur.marketCap, mvrv: cur.mvrv,
                                  stablecoins: updated.stablecoins)
        }
        return added
    }

    private static let storeLock = NSLock()

    /// Applies a change to the shared copy (if it returns one) and saves it.
    private static func store(_ change: (OnChainHistory) -> OnChainHistory?) {
        storeLock.lock(); defer { storeLock.unlock() }
        guard let next = change(OnChainHistory.current) else { return }
        OnChainHistory.setCurrent(next)
        saveCache(next)
    }

    private static func get(_ url: URL, session: URLSession) async -> Data? {
        var req = URLRequest(url: url)
        req.setValue("orange-robot-app", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 20
        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    // MARK: Pure parts (tested)

    /// Coin Metrics rows: `{"data":[{"time":"2026-11-07T00:00:00.000000000Z","CapMVRVCur":"1.40","CapMrktCurUSD":"1.5e12"}, ...]}`.
    /// Returns market cap in USD millions and the MVRV ratio for each day.
    static func parse(_ data: Data) throws -> [Date: (Double, Double)] {
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = obj["data"] as? [[String: Any]] else { throw Failure.badResponse }
        var out: [Date: (Double, Double)] = [:]
        for r in rows {
            guard let t = r["time"] as? String, let day = isoFormatter.date(from: String(t.prefix(10))),
                  let mc = number(r["CapMrktCurUSD"]), let mv = number(r["CapMVRVCur"]),
                  mc > 0, mv > 0, mc.isFinite, mv.isFinite else { continue }
            out[day] = (mc / 1e6, mv)
        }
        return out
    }

    /// DefiLlama rows: `[{"date":"1794096000","totalCirculatingUSD":{"peggedUSD":292361305546.57, ...}}, ...]`.
    /// Returns dollar-stablecoin supply in USD millions for each day.
    static func parseStablecoins(_ data: Data) throws -> [Date: Double] {
        guard let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { throw Failure.badResponse }
        var out: [Date: Double] = [:]
        for r in rows {
            guard let t = number(r["date"]),
                  let usd = (r["totalCirculatingUSD"] as? [String: Any]).flatMap({ number($0["peggedUSD"]) }),
                  usd > 0, usd.isFinite else { continue }
            out[PriceHistory.utc.startOfDay(for: Date(timeIntervalSince1970: t))] = usd / 1e6
        }
        return out
    }

    /// `base` continued with the gap-free days in `fetched` after its last known day.
    /// Throws `seamMismatch` if overlapping days disagree with what `base` has.
    static func merge(_ base: OnChainHistory, with fetched: [Date: (Double, Double)]) throws -> OnChainHistory {
        guard let last = base.lastKnownIndex else { return base }
        try checkSeam(base.marketCap, last: last, start: base.startDate) { fetched[$0]?.0 }
        let add = run(after: last, start: base.startDate, through: nil) { fetched[$0] }
        guard !add.isEmpty else { return base }
        return OnChainHistory(startDate: base.startDate,
                              marketCap: OnChainHistory.filling(base.marketCap, with: add.map(\.0), from: last + 1),
                              mvrv: OnChainHistory.filling(base.mvrv, with: add.map(\.1), from: last + 1),
                              stablecoins: base.stablecoins)
    }

    /// Same for the stablecoin series; days after `through` (today's unfinished day) are ignored.
    static func mergeStablecoins(_ base: OnChainHistory, with fetched: [Date: Double], through: Date) throws -> OnChainHistory {
        guard let last = base.lastStablecoinIndex else { return base }
        try checkSeam(base.stablecoins, last: last, start: base.startDate) { fetched[$0] }
        let add = run(after: last, start: base.startDate, through: through) { fetched[$0] }
        guard !add.isEmpty else { return base }
        return OnChainHistory(startDate: base.startDate, marketCap: base.marketCap, mvrv: base.mvrv,
                              stablecoins: OnChainHistory.filling(base.stablecoins, with: add, from: last + 1))
    }

    private static func checkSeam(_ series: [Double?], last: Int, start: Date, value: (Date) -> Double?) throws {
        for back in 0..<seamDays {
            let i = last - back
            guard i >= 0, let have = series[i],
                  let d = PriceHistory.utc.date(byAdding: .day, value: i, to: start),
                  let f = value(d) else { continue }
            guard abs(f - have) / have <= seamTolerance else { throw Failure.seamMismatch }
        }
    }

    /// Consecutive values for the days after index `last`, stopping at the first missing day.
    private static func run<T>(after last: Int, start: Date, through: Date?, value: (Date) -> T?) -> [T] {
        var out: [T] = []
        var i = last + 1
        while let d = PriceHistory.utc.date(byAdding: .day, value: i, to: start),
              through.map({ d <= $0 }) ?? true, let v = value(d) {
            out.append(v); i += 1
        }
        return out
    }

    private static func number(_ v: Any?) -> Double? {
        if let s = v as? String { return Double(s) }
        return (v as? NSNumber)?.doubleValue
    }

    // MARK: On-device cache

    private struct Cache: Codable {
        let firstDate: String
        let marketCap: [Double?]
        let mvrv: [Double?]
        /// Missing in caches saved before stablecoins were added.
        var stablecoins: [Double?]? = nil
    }

    static var cacheURL: URL? = {
        guard let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        else { return nil }
        return dir.appendingPathComponent("OrangeRobot/btc_onchain_extra.json")
    }()

    /// `bundled` with any days stored on the device laid over it.
    static func loadCache(onto bundled: OnChainHistory) -> OnChainHistory {
        guard let url = cacheURL, let data = try? Data(contentsOf: url),
              let c = try? JSONDecoder().decode(Cache.self, from: data),
              let first = isoFormatter.date(from: c.firstDate), c.marketCap.count == c.mvrv.count
        else { return bundled }
        let offset = PriceHistory.utc.dateComponents([.day], from: bundled.startDate, to: first).day ?? -1
        guard offset >= 0 else { return bundled }
        /// Fill only days the bundle doesn't know (after an app update the bundle may be newer),
        /// and only where the cache continues the bundle without a gap.
        func overlay(_ base: [Double?], _ extra: [Double?]) -> [Double?] {
            guard offset <= base.count else { return base }
            var s = base
            let end = offset + extra.count
            if end > s.count { s += [Double?](repeating: nil, count: end - s.count) }
            for k in extra.indices where s[offset + k] == nil { s[offset + k] = extra[k] }
            return s
        }
        return OnChainHistory(startDate: bundled.startDate,
                              marketCap: overlay(bundled.marketCap, c.marketCap),
                              mvrv: overlay(bundled.mvrv, c.mvrv),
                              stablecoins: overlay(bundled.stablecoins, c.stablecoins ?? []))
    }

    private static func saveCache(_ h: OnChainHistory) {
        let start = OnChainHistory.bundled.count
        guard let url = cacheURL else { return }
        func tail(_ s: [Double?]) -> [Double?] { s.count > start ? Array(s[start...]) : [] }
        let first = PriceHistory.utc.date(byAdding: .day, value: start, to: h.startDate)!
        let mc = tail(h.marketCap), mv = tail(h.mvrv)
        let n = min(mc.count, mv.count)
        let cache = Cache(firstDate: iso(first), marketCap: Array(mc.prefix(n)), mvrv: Array(mv.prefix(n)),
                          stablecoins: tail(h.stablecoins))
        guard let data = try? JSONEncoder().encode(cache) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    static let isoFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = TimeZone(identifier: "UTC")
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func iso(_ d: Date) -> String { isoFormatter.string(from: d) }
}
