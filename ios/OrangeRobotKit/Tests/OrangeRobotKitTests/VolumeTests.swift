import XCTest
@testable import OrangeRobotKit

final class VolumeTests: XCTestCase {
    /// Closes and volumes, one per day.
    private func history(_ closes: [Double], _ volumes: [Double?]) -> PriceHistory {
        PriceHistory(startDate: Date(timeIntervalSince1970: 1_600_000_000),
                     bars: zip(closes, volumes).map { DayBar(open: $0, high: $0, low: $0, close: $0, volume: $1) })
    }

    func testPriorAverageExcludesTodayAndNeedsAFullWindow() {
        let a = Indicators.priorAverage([10, 20, 30, 40, 100], period: 3)
        XCTAssertNil(a[2])                                  // only 2 earlier days
        XCTAssertEqual(a[3]!, 20, accuracy: 1e-9)           // (10+20+30)/3
        XCTAssertEqual(a[4]!, 30, accuracy: 1e-9)           // (20+30+40)/3, today's 100 not included
        let gap = Indicators.priorAverage([10, nil, 30, 40, 50, 60], period: 2)
        XCTAssertNil(gap[2]); XCTAssertNil(gap[3])          // window touches the unknown day
        XCTAssertEqual(gap[4]!, 35, accuracy: 1e-9)
    }

    func testOnBalanceVolume() {
        let o = Indicators.obv(closes: [1, 2, 3, 2, 2, 5], volumes: [nil, 10, 5, 4, 7, 1])
        XCTAssertNil(o[0])                                  // before volume data starts
        XCTAssertEqual(o.compactMap { $0 }, [0, 5, 1, 1, 2]) // up +5, down -4, flat 0, up +1
    }

    func testOptionalAverageSkipsWindowsWithGaps() {
        let s = Indicators.smaOptional([nil, 2, 4, 6], period: 2)
        XCTAssertNil(s[1])
        XCTAssertEqual(s[2]!, 3, accuracy: 1e-9)
        XCTAssertEqual(s[3]!, 5, accuracy: 1e-9)
    }

    func testVolumeSpikeAndQuietConditions() {
        // 20 days of 100 BTC, then 250, then 50.
        let h = history(Array(repeating: 100, count: 22), Array(repeating: 100, count: 20) + [250, 50])
        let bt = Backtester(history: h)
        XCTAssertTrue(bt.isTrue(.volumeAboveAverage(period: 20, multiple: 2), at: 20))
        XCTAssertFalse(bt.isTrue(.volumeAboveAverage(period: 20, multiple: 3), at: 20))
        XCTAssertFalse(bt.isTrue(.volumeAboveAverage(period: 20, multiple: 2), at: 19))   // ordinary day
        XCTAssertTrue(bt.isTrue(.volumeBelowAverage(period: 20, multiple: 0.5), at: 21))  // 50 vs avg 107.5
        XCTAssertFalse(bt.isTrue(.volumeAboveAverage(period: 20, multiple: 1), at: 5))    // not enough history yet
    }

    func testVolumeConditionsAreNeverTrueWithoutVolumeData() {
        let h = history(Array(repeating: 100, count: 30), Array(repeating: nil, count: 30))
        let bt = Backtester(history: h)
        for c: Condition in [.volumeAboveAverage(period: 5, multiple: 0.1), .volumeBelowAverage(period: 5, multiple: 10),
                             .obvAboveAverage(period: 5), .obvBelowAverage(period: 5)] {
            XCTAssertFalse((0..<30).contains { bt.isTrue(c, at: $0) }, c.summary)
        }
    }

    func testOBVConditionsFollowBuyingAndSelling() {
        // Price climbs on volume for 10 days, then falls on volume for 10 days.
        let closes = (0..<10).map { 100 + Double($0) } + (0..<10).map { 109 - Double($0 + 1) }
        let h = history(closes, Array(repeating: 10, count: 20))
        let bt = Backtester(history: h)
        XCTAssertTrue(bt.isTrue(.obvAboveAverage(period: 5), at: 9))
        XCTAssertFalse(bt.isTrue(.obvBelowAverage(period: 5), at: 9))
        XCTAssertTrue(bt.isTrue(.obvBelowAverage(period: 5), at: 19))
    }

    func testSummariesAndSaving() throws {
        XCTAssertEqual(Condition.volumeAboveAverage(period: 20, multiple: 2).summary, "Volume is 2× or more its 20-day average")
        XCTAssertEqual(Condition.volumeBelowAverage(period: 20, multiple: 0.7).summary, "Volume is 0.7× or less its 20-day average")
        XCTAssertEqual(Condition.obvAboveAverage(period: 20).summary, "On-balance volume is above its 20-day average")
        XCTAssertTrue(Condition.obvBelowAverage(period: 20).usesVolume)
        XCTAssertFalse(Condition.macdAboveSignal.usesVolume)
        let s = Strategy(entry: [.breakout(days: 30), .volumeAboveAverage(period: 20, multiple: 2)])
        let back = try JSONDecoder().decode(Strategy.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back.entry, s.entry)
    }

    func testBundledHistoryHasVolumeFromAugust2011() {
        let h = PriceHistory.bundled
        let cal = PriceHistory.utc
        func idx(_ y: Int, _ m: Int, _ d: Int) -> Int {
            cal.dateComponents([.day], from: h.startDate, to: cal.date(from: DateComponents(year: y, month: m, day: d))!).day!
        }
        XCTAssertNil(h.bars[idx(2011, 1, 1)].volume)
        XCTAssertNotNil(h.bars[idx(2011, 8, 18)].volume)
        XCTAssertTrue(h.bars[idx(2011, 8, 18)...].allSatisfy { $0.volume != nil })
        // The March 2020 crash day traded far more than usual.
        let bt = Backtester(history: h)
        XCTAssertTrue(bt.isTrue(.volumeAboveAverage(period: 20, multiple: 5), at: idx(2020, 3, 12)))
    }

    func testOldCachesWithoutVolumeStillLoad() throws {
        let c = try JSONDecoder().decode(DailyCandle.self, from: Data(#"{"day":1,"open":1,"high":2,"low":0.5,"close":1.5}"#.utf8))
        XCTAssertNil(c.volume)
    }
}
