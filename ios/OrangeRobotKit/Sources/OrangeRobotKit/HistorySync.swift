import Foundation

/// Keeps the daily price history current without an app update.
///
/// The app ships with history up to the day it was built. On launch it downloads any
/// finished UTC days since then from Coinbase's public daily candles (no key, the same
/// source `tools/extend_history.py` uses for the bundled file), checks them against the
/// days it already has, and saves them on the device. New games then play on the longer
/// history via `PriceHistory.current`.
public enum HistorySync {
    public enum Failure: Error, Equatable {
        /// The downloaded candles disagree with the days already on the device.
        case seamMismatch
        case badResponse
    }

    /// Largest close-price disagreement allowed on overlapping days (0.5%, like the script).
    static let seamTolerance = 0.005
    /// Days before the current end that are re-downloaded to check the seam.
    static let seamDays = 10

    // MARK: Refresh

    /// Downloads and stores any missing finished days. Returns how many were added.
    /// Never throws: a failed refresh just leaves the history as it was.
    @discardableResult
    public static func refresh(session: URLSession = .shared, now: Date = Date()) async -> Int {
        let base = PriceHistory.current
        let cal = PriceHistory.utc
        let through = cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: now))!   // last finished day
        guard base.lastDate < through else { return 0 }

        var fetched: [Date: DayBar] = [:]
        var from = cal.date(byAdding: .day, value: -seamDays, to: base.lastDate)!
        do {
            while from <= through {
                // Coinbase returns at most 300 candles per request.
                let to = min(cal.date(byAdding: .day, value: 250, to: from)!, through)
                let url = URL(string: "https://api.exchange.coinbase.com/products/BTC-USD/candles?granularity=86400"
                              + "&start=\(iso(from))T00:00:00Z&end=\(iso(cal.date(byAdding: .day, value: 1, to: to)!))T00:00:00Z")!
                var req = URLRequest(url: url)
                req.setValue("orange-robot-app", forHTTPHeaderField: "User-Agent")
                req.timeoutInterval = 20
                let (data, resp) = try await session.data(for: req)
                guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.badResponse }
                fetched.merge(try parseCoinbaseCandles(data)) { _, new in new }
                from = cal.date(byAdding: .day, value: 1, to: to)!
            }
            let added = try newDays(after: base, from: fetched, through: through)
            guard !added.isEmpty else { return 0 }
            let updated = base.appending(added)
            // Another refresh may have finished first; only ever move forward.
            if PriceHistory.current.count < updated.count {
                PriceHistory.setCurrent(updated)
                saveCache(updated)
            }
            return added.count
        } catch {
            return 0
        }
    }

    // MARK: Merge (pure, tested)

    /// Coinbase daily candles: `[[time, low, high, open, close, volume], ...]`, newest first.
    static func parseCoinbaseCandles(_ data: Data) throws -> [Date: DayBar] {
        guard let rows = try JSONSerialization.jsonObject(with: data) as? [[Any]] else { throw Failure.badResponse }
        var out: [Date: DayBar] = [:]
        for r in rows {
            let n = r.compactMap { ($0 as? NSNumber)?.doubleValue }
            guard n.count >= 5 else { continue }
            let day = PriceHistory.utc.startOfDay(for: Date(timeIntervalSince1970: n[0]))
            out[day] = DayBar(open: n[3], high: n[2], low: n[1], close: n[4], volume: n.count > 5 ? n[5] : nil)
        }
        return out
    }

    /// The well-formed, gap-free days that continue `base`, up to `through`.
    /// Throws `seamMismatch` if the overlapping days disagree with what `base` already has.
    static func newDays(after base: PriceHistory, from fetched: [Date: DayBar], through: Date) throws -> [DayBar] {
        let cal = PriceHistory.utc
        // 1) Seam: the overlap must match, or the new days would be stitched onto the wrong prices.
        var compared = 0
        for back in 0..<seamDays {
            let idx = base.count - 1 - back
            guard idx >= 0, let d = cal.date(byAdding: .day, value: idx, to: base.startDate),
                  let f = fetched[cal.startOfDay(for: d)] else { continue }
            let have = base.bars[idx].close
            guard have > 0, abs(f.close - have) / have <= seamTolerance else { throw Failure.seamMismatch }
            compared += 1
        }
        guard compared >= 3 else { throw Failure.seamMismatch }

        // 2) Append day by day; stop at the first gap or malformed candle.
        var out: [DayBar] = []
        var day = cal.date(byAdding: .day, value: 1, to: base.lastDate)!
        while day <= through, let b = fetched[day] {
            let ok = [b.open, b.high, b.low, b.close].allSatisfy { $0.isFinite && $0 > 0 }
                && b.low <= min(b.open, b.close) + 1e-6 && b.high >= max(b.open, b.close) - 1e-6
            guard ok else { break }
            out.append(b)
            day = cal.date(byAdding: .day, value: 1, to: day)!
        }
        return out
    }

    // MARK: On-device cache

    private struct Cache: Codable {
        let firstDate: String   // yyyy-MM-dd of the first stored day
        let ohlc: [Double]
        /// Missing in caches saved before volume was added.
        var volume: [Double?]? = nil
    }

    static var cacheURL: URL? = {
        guard let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        else { return nil }
        return dir.appendingPathComponent("OrangeRobot/btc_daily_extra.json")
    }()

    /// Days stored on the device that continue `bundled`. Anything the bundle already
    /// covers (after an app update) is skipped; a gap means the cache is ignored.
    static func loadCachedDays(after bundled: PriceHistory) -> [DayBar] {
        guard let url = cacheURL, let data = try? Data(contentsOf: url),
              let c = try? JSONDecoder().decode(Cache.self, from: data),
              let first = isoFormatter.date(from: c.firstDate), c.ohlc.count % 4 == 0
        else { return [] }
        let cal = PriceHistory.utc
        let next = cal.date(byAdding: .day, value: 1, to: bundled.lastDate)!
        let skip = cal.dateComponents([.day], from: first, to: next).day ?? -1
        guard skip >= 0 else { return [] }                  // cache starts after a gap
        let bars = stride(from: 0, to: c.ohlc.count, by: 4).map { o -> DayBar in
            let k = o / 4
            let v = c.volume.flatMap { k < $0.count ? $0[k] : nil }
            return DayBar(open: c.ohlc[o], high: c.ohlc[o + 1], low: c.ohlc[o + 2], close: c.ohlc[o + 3], volume: v)
        }
        return skip < bars.count ? Array(bars[skip...]) : []
    }

    private static func saveCache(_ h: PriceHistory) {
        let bundled = PriceHistory.bundled
        guard let url = cacheURL, h.count > bundled.count else { return }
        let extra = h.bars[bundled.count...]
        let first = PriceHistory.utc.date(byAdding: .day, value: bundled.count, to: h.startDate)!
        let cache = Cache(firstDate: iso(first), ohlc: extra.flatMap { [$0.open, $0.high, $0.low, $0.close] },
                          volume: extra.map(\.volume))
        guard let data = try? JSONEncoder().encode(cache) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    private static let isoFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = TimeZone(identifier: "UTC")
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static func iso(_ d: Date) -> String { isoFormatter.string(from: d) }
}
