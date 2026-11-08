import Foundation

/// Daily on-chain data for Bitcoin: market cap and the MVRV ratio (market value / realized value).
///
/// Source: Coin Metrics Community API (free, no key), bundled in `btc_daily.json` by
/// `tools/add_onchain.py` and kept current on the device by `OnChainSync`. It is stored by
/// calendar day, separately from the prices, so a late or failed download never holds up
/// the price history.
public struct OnChainHistory: Sendable {
    public let startDate: Date
    /// USD millions, one per day from `startDate` (nil where unknown).
    public let marketCap: [Double?]
    public let mvrv: [Double?]

    public init(startDate: Date, marketCap: [Double?], mvrv: [Double?]) {
        self.startDate = startDate
        let n = min(marketCap.count, mvrv.count)
        self.marketCap = Array(marketCap.prefix(n))
        self.mvrv = Array(mvrv.prefix(n))
    }

    public var count: Int { marketCap.count }

    /// Index of the last day with both values.
    public var lastKnownIndex: Int? {
        marketCap.indices.last { marketCap[$0] != nil && mvrv[$0] != nil }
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
        let z = mvrvZ()
        let offset = Int(((h.startDate.timeIntervalSince1970 - startDate.timeIntervalSince1970) / 86_400).rounded())
        return (0..<h.count).map { i in
            let k = i + offset
            return k >= 0 && k < z.count ? z[k] : nil
        }
    }

    /// The same data with values for later days filled in (`from` = index of `values[0]`).
    func merging(_ values: [(Double, Double)], from: Int) -> OnChainHistory {
        var mc = marketCap, mv = mvrv
        let end = from + values.count
        if end > mc.count {
            mc += [Double?](repeating: nil, count: end - mc.count)
            mv += [Double?](repeating: nil, count: end - mv.count)
        }
        for (k, v) in values.enumerated() where from + k >= 0 {
            mc[from + k] = v.0; mv[from + k] = v.1
        }
        return OnChainHistory(startDate: startDate, marketCap: mc, mvrv: mv)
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
        }
        guard let url = Bundle.module.url(forResource: "btc_daily", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let raw = try? JSONDecoder().decode(Raw.self, from: data),
              let start = OnChainSync.isoFormatter.date(from: raw.startDate)
        else { fatalError("btc_daily.json missing or unreadable") }
        return OnChainHistory(startDate: start, marketCap: raw.marketCap ?? [], mvrv: raw.mvrv ?? [])
    }()
}

/// Downloads newer on-chain days from Coin Metrics and keeps them on the device.
public enum OnChainSync {
    public enum Failure: Error { case badResponse, seamMismatch }

    /// Overlapping days re-downloaded to check the new data lines up with the old.
    static let seamDays = 5
    /// Largest market-cap disagreement allowed on overlapping days.
    static let seamTolerance = 0.02

    /// Downloads and stores any missing days. Returns how many were added. Never throws.
    @discardableResult
    public static func refresh(session: URLSession = .shared, now: Date = Date()) async -> Int {
        let base = OnChainHistory.current
        let cal = PriceHistory.utc
        let through = cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: now))!
        guard let last = base.lastKnownIndex,
              let lastDate = cal.date(byAdding: .day, value: last, to: base.startDate),
              lastDate < through else { return 0 }
        let from = cal.date(byAdding: .day, value: -seamDays, to: lastDate)!
        let url = URL(string: "https://community-api.coinmetrics.io/v4/timeseries/asset-metrics"
                      + "?assets=btc&metrics=CapMVRVCur,CapMrktCurUSD&frequency=1d&page_size=10000"
                      + "&start_time=\(iso(from))&end_time=\(iso(through))")!
        var req = URLRequest(url: url)
        req.setValue("orange-robot-app", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 20
        do {
            let (data, resp) = try await session.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { return 0 }
            let updated = try merge(base, with: try parse(data))
            let added = (updated.lastKnownIndex ?? 0) - last
            guard added > 0 else { return 0 }
            if (OnChainHistory.current.lastKnownIndex ?? 0) < (updated.lastKnownIndex ?? 0) {
                OnChainHistory.setCurrent(updated)
                saveCache(updated)
            }
            return added
        } catch {
            return 0
        }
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

    /// `base` continued with the gap-free days in `fetched` after its last known day.
    /// Throws `seamMismatch` if overlapping days disagree with what `base` has.
    static func merge(_ base: OnChainHistory, with fetched: [Date: (Double, Double)]) throws -> OnChainHistory {
        let cal = PriceHistory.utc
        guard let last = base.lastKnownIndex else { return base }
        for back in 0..<seamDays {
            let i = last - back
            guard i >= 0, let have = base.marketCap[i],
                  let d = cal.date(byAdding: .day, value: i, to: base.startDate),
                  let f = fetched[d] else { continue }
            guard abs(f.0 - have) / have <= seamTolerance else { throw Failure.seamMismatch }
        }
        var add: [(Double, Double)] = []
        var i = last + 1
        while let d = cal.date(byAdding: .day, value: i, to: base.startDate), let v = fetched[d] {
            add.append(v); i += 1
        }
        return add.isEmpty ? base : base.merging(add, from: last + 1)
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
        guard offset >= 0, offset <= bundled.count else { return bundled }   // a gap: ignore the cache
        var mc = bundled.marketCap, mv = bundled.mvrv
        let end = offset + c.marketCap.count
        if end > mc.count {
            mc += [Double?](repeating: nil, count: end - mc.count)
            mv += [Double?](repeating: nil, count: end - mv.count)
        }
        // Fill only days the bundle doesn't know (after an app update the bundle may be newer).
        for k in c.marketCap.indices where mc[offset + k] == nil {
            mc[offset + k] = c.marketCap[k]; mv[offset + k] = c.mvrv[k]
        }
        return OnChainHistory(startDate: bundled.startDate, marketCap: mc, mvrv: mv)
    }

    private static func saveCache(_ h: OnChainHistory) {
        let start = OnChainHistory.bundled.count
        guard let url = cacheURL, h.count > start else { return }
        let first = PriceHistory.utc.date(byAdding: .day, value: start, to: h.startDate)!
        let cache = Cache(firstDate: iso(first), marketCap: Array(h.marketCap[start...]), mvrv: Array(h.mvrv[start...]))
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
