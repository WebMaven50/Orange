import XCTest
@testable import OrangeRobotKit

final class HistorySyncTests: XCTestCase {
    private let cal = PriceHistory.utc

    /// 20 days from Jan 1 2030, closing at 100, 101, 102, ...
    private func base() -> PriceHistory {
        let start = cal.date(from: DateComponents(year: 2030, month: 1, day: 1))!
        let bars = (0..<20).map { i -> DayBar in
            let c = 100 + Double(i)
            return DayBar(open: c - 1, high: c + 2, low: c - 2, close: c)
        }
        return PriceHistory(startDate: start, bars: bars)
    }

    private func day(_ h: PriceHistory, _ i: Int) -> Date { cal.date(byAdding: .day, value: i, to: h.startDate)! }

    /// Fetched candles for days `from...to` that agree with `base` where they overlap.
    private func fetched(_ h: PriceHistory, _ from: Int, _ to: Int, closeShift: Double = 0) -> [Date: DayBar] {
        var out: [Date: DayBar] = [:]
        for i in from...to {
            let c = 100 + Double(i) + closeShift
            out[day(h, i)] = DayBar(open: c - 1, high: c + 2, low: c - 2, close: c)
        }
        return out
    }

    func testAppendsMissingDaysAfterAMatchingSeam() throws {
        let h = base()
        let new = try HistorySync.newDays(after: h, from: fetched(h, 10, 26), through: day(h, 26))
        XCTAssertEqual(new.count, 7)                 // days 20...26
        XCTAssertEqual(new.first?.close, 120)
        XCTAssertEqual(h.appending(new).lastDate, day(h, 26))
    }

    func testRejectsAMismatchedSeam() {
        let h = base()
        XCTAssertThrowsError(try HistorySync.newDays(after: h, from: fetched(h, 10, 26, closeShift: 5),
                                                     through: day(h, 26))) {
            XCTAssertEqual($0 as? HistorySync.Failure, .seamMismatch)
        }
    }

    func testNeedsSomeOverlapToTrustTheData() {
        let h = base()
        XCTAssertThrowsError(try HistorySync.newDays(after: h, from: fetched(h, 20, 26), through: day(h, 26)))
    }

    func testStopsAtAGap() throws {
        let h = base()
        var f = fetched(h, 10, 26)
        f[day(h, 23)] = nil
        let new = try HistorySync.newDays(after: h, from: f, through: day(h, 26))
        XCTAssertEqual(new.count, 3)                 // 20, 21, 22 then the gap
    }

    func testStopsAtAMalformedCandle() throws {
        let h = base()
        var f = fetched(h, 10, 26)
        f[day(h, 22)] = DayBar(open: 100, high: 90, low: 80, close: 95)   // high below open
        XCTAssertEqual(try HistorySync.newDays(after: h, from: f, through: day(h, 26)).count, 2)
    }

    func testNeverIncludesUnfinishedDays() throws {
        let h = base()
        let new = try HistorySync.newDays(after: h, from: fetched(h, 10, 26), through: day(h, 24))
        XCTAssertEqual(new.count, 5)
    }

    func testParsesCoinbaseCandles() throws {
        // [time, low, high, open, close, volume], newest first
        let json = #"[[1893542400, 90.5, 110.25, 100, 105.5, 12.3],[1893456000, 80, 101, 95, 100, 9]]"#
        let out = try HistorySync.parseCoinbaseCandles(Data(json.utf8))
        XCTAssertEqual(out.count, 2)
        let d = cal.startOfDay(for: Date(timeIntervalSince1970: 1_893_542_400))
        XCTAssertEqual(out[d], DayBar(open: 100, high: 110.25, low: 90.5, close: 105.5, volume: 12.3))
    }

    func testCacheSurvivesAnAppUpdateThatBundlesSomeOfTheSameDays() throws {
        let saved = HistorySync.cacheURL
        defer { HistorySync.cacheURL = saved }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("extra.json")
        HistorySync.cacheURL = url

        let h = base()
        // Device cached days 20...26; the new app version bundles through day 22.
        let ohlc = (20...26).flatMap { i -> [Double] in let c = 100 + Double(i); return [c - 1, c + 2, c - 2, c] }
        try JSONSerialization.data(withJSONObject: ["firstDate": "2030-01-21", "ohlc": ohlc]).write(to: url)
        let newerBundle = h.appending(Array(fetched(h, 20, 22).sorted { $0.key < $1.key }.map(\.value)))
        let extra = HistorySync.loadCachedDays(after: newerBundle)
        XCTAssertEqual(extra.map(\.close), [123, 124, 125, 126])

        // A cache that starts after a gap is ignored rather than stitched on wrong.
        try JSONSerialization.data(withJSONObject: ["firstDate": "2030-02-15", "ohlc": ohlc]).write(to: url)
        XCTAssertTrue(HistorySync.loadCachedDays(after: h).isEmpty)
    }
}
