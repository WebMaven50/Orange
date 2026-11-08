import Foundation

/// One real daily Bitcoin candle.
public struct DayBar: Equatable, Sendable {
    public let open: Double
    public let high: Double
    public let low: Double
    public let close: Double
    /// Bitcoin traded that day, in BTC (nil where the data has none, e.g. before Aug 2011).
    public let volume: Double?

    public init(open: Double, high: Double, low: Double, close: Double, volume: Double? = nil) {
        self.open = open; self.high = high; self.low = low; self.close = close; self.volume = volume
    }
}

/// The real daily BTC/USD history the game is played on.
public struct PriceHistory: Sendable {
    public let startDate: Date
    public let bars: [DayBar]

    public var count: Int { bars.count }

    public init(startDate: Date, bars: [DayBar]) {
        precondition(!bars.isEmpty, "PriceHistory needs at least one bar")
        self.startDate = startDate
        self.bars = bars
    }

    /// Bar for a day index. Out-of-range indices wrap, matching the web game.
    public func bar(at index: Int) -> DayBar {
        let n = bars.count
        return bars[((index % n) + n) % n]
    }

    /// Calendar date of the last bar (UTC).
    public var lastDate: Date {
        Self.utc.date(byAdding: .day, value: count - 1, to: startDate)!
    }

    /// The same history with `more` days added on the end.
    public func appending(_ more: [DayBar]) -> PriceHistory {
        more.isEmpty ? self : PriceHistory(startDate: startDate, bars: bars + more)
    }

    static let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    /// What new games play on: the bundled data plus any newer days the device has
    /// downloaded since (see `HistorySync`). Only ever grows at the end, so day indices
    /// in saved runs stay valid.
    public static var current: PriceHistory {
        currentLock.lock(); defer { currentLock.unlock() }
        if let h = _current { return h }
        let h = bundled.appending(HistorySync.loadCachedDays(after: bundled))
        _current = h
        return h
    }

    static func setCurrent(_ h: PriceHistory) {
        currentLock.lock(); defer { currentLock.unlock() }
        _current = h
    }

    private static let currentLock = NSLock()
    nonisolated(unsafe) private static var _current: PriceHistory?

    /// The history bundled with the package (Jul 2010 to the last finished day when the data was last refreshed).
    public static let bundled: PriceHistory = {
        guard let url = Bundle.module.url(forResource: "btc_daily", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let raw = try? JSONDecoder().decode(Raw.self, from: data)
        else { fatalError("btc_daily.json missing or unreadable") }
        return PriceHistory(from: raw)
    }()

    private struct Raw: Decodable {
        let startDate: String
        let days: Int
        let ohlc: [Double]
        /// One entry per day, null where unknown (added by tools/add_volume.py).
        let volume: [Double?]?
    }

    private init(from raw: Raw) {
        var bars: [DayBar] = []
        bars.reserveCapacity(raw.days)
        for i in 0..<raw.days {
            let o = i * 4
            let v = raw.volume.flatMap { i < $0.count ? $0[i] : nil }
            bars.append(DayBar(open: raw.ohlc[o], high: raw.ohlc[o + 1],
                               low: raw.ohlc[o + 2], close: raw.ohlc[o + 3], volume: v))
        }
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = TimeZone(identifier: "UTC")
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        self.init(startDate: f.date(from: raw.startDate)!, bars: bars)
    }
}
