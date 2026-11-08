import XCTest
@testable import OrangeRobotKit

private struct Golden: Decodable {
    struct P: Decodable { let startDay: Int; let minute: Double; let price: Double }
    struct C: Decodable {
        struct K: Decodable { let o, h, l, c: Double }
        let startDay: Int; let absMinute: Double; let tf: Int; let count: Int; let candles: [K]
    }
    let prices: [P]
    let candles: [C]
}

final class PriceEngineTests: XCTestCase {
    private func golden() throws -> Golden {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "golden", withExtension: "json"))
        return try JSONDecoder().decode(Golden.self, from: Data(contentsOf: url))
    }

    func testHistoryLoads() {
        let h = PriceHistory.bundled
        // The original web-game data (Jul 2010 – Sep 17 2024) must be untouched...
        XCTAssertGreaterThanOrEqual(h.count, 5176)
        XCTAssertEqual(h.bars[0].open, 0.0)
        XCTAssertEqual(h.bars[5175].close, 60309.1)
        // ...and the extension must continue it without a gap or a jump.
        if h.count > 5176 {
            let seam = h.bars[5176].open / h.bars[5175].close
            XCTAssertEqual(seam, 1, accuracy: 0.05, "seam between the two data sources")
        }
    }

    private func isConsistent(_ b: DayBar) -> Bool {
        b.low <= b.high + 1e-9 && b.high + 1e-9 >= max(b.open, b.close) && b.low <= min(b.open, b.close) + 1e-9
    }

    /// Candles added after the original data must be strictly well-formed.
    func testExtensionCandlesAreConsistent() {
        let bars = PriceHistory.bundled.bars
        for i in 5176..<bars.count { XCTAssertTrue(isConsistent(bars[i]), "day \(i)") }
    }

    /// The original (web game) data has a few known oddities in 2010–2013. They are left
    /// alone so the web-parity tests keep meaning something; this pins how many there are.
    func testLegacyDataAnomaliesAreUnchanged() {
        let bars = PriceHistory.bundled.bars
        let bad = bars[0..<5176].filter { !isConsistent($0) }.count
        XCTAssertEqual(bad, 31)
    }

    /// The Swift port must reproduce the web game's prices exactly.
    func testPricesMatchWebGame() throws {
        for g in try golden().prices {
            let e = PriceEngine(startDay: g.startDay)
            XCTAssertEqual(e.price(atMinute: g.minute), g.price, accuracy: 1e-6,
                           "startDay \(g.startDay) minute \(g.minute)")
        }
    }

    /// The web game only showed candles from the run's start onward. The Swift
    /// port also shows real history before the start, so the web game's candles
    /// must appear unchanged as the *tail* of what we return.
    func testCandlesMatchWebGame() throws {
        for g in try golden().candles {
            let e = PriceEngine(startDay: g.startDay)
            let got = e.candles(timeframeMinutes: g.tf, count: g.count, atMinute: g.absMinute)
            XCTAssertGreaterThanOrEqual(got.count, g.candles.count, "tf \(g.tf)")
            for (a, b) in zip(got.suffix(g.candles.count), g.candles) {
                XCTAssertEqual(a.open, b.o, accuracy: 1e-6)
                XCTAssertEqual(a.high, b.h, accuracy: 1e-6)
                XCTAssertEqual(a.low, b.l, accuracy: 1e-6)
                XCTAssertEqual(a.close, b.c, accuracy: 1e-6)
            }
        }
    }

    func testChartIsFullFromTheFirstSecond() {
        let e = PriceEngine(startDay: 3000)
        for tf in [3, 15, 60, 240, 1440, 10080] {
            let c = e.candles(timeframeMinutes: tf, count: 48, atMinute: 500)
            XCTAssertEqual(c.count, 48, "tf \(tf) should have a full chart at the start of a run")
            XCTAssertTrue(c.allSatisfy { $0.low <= $0.high && $0.low > 0 })
        }
    }

    func testHistoryNeverReachesBeforeTheDataset() {
        let e = PriceEngine(startDay: 2) // two days of data exist before the start
        let c = e.candles(timeframeMinutes: 1440, count: 48, atMinute: 500)
        XCTAssertEqual(c.count, 3, "days -2, -1 and today only")
        let h = e.candles(timeframeMinutes: 15, count: 500, atMinute: 500)
        XCTAssertEqual(h.count, 2 * 96 + 500 / 15 + 1)
    }

    func testDailyCandleIsRealAtDayEnd() {
        let e = PriceEngine(startDay: 3000)
        let bar = e.history.bar(at: 3000)
        // Just before midnight the forming candle must close at the real close.
        let c = e.candles(timeframeMinutes: 1440, count: 1, atMinute: 1439.999).last!
        XCTAssertEqual(c.open, bar.open)
        XCTAssertEqual(c.close, bar.close, accuracy: 0.01)
    }

    func testDateOffset() {
        let e = PriceEngine(startDay: 0)
        let d = e.date(forDayOffset: 0)
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let c = cal.dateComponents([.year, .month, .day], from: d)
        XCTAssertEqual([c.year, c.month, c.day], [2010, 7, 18])
    }

    // MARK: Micro moves

    func testMicroMovesOffByDefaultKeepsWebParity() {
        XCTAssertFalse(PriceEngine(startDay: 3000).microMoves)
        XCTAssertFalse(GameSession.random().engine.microMoves)
    }

    func testMicroMovesNeverTouchAnchors() {
        let plain = PriceEngine(startDay: 3000)
        let live = PriceEngine(startDay: 3000, microMoves: true)
        for d in 0..<8 {
            let day0 = Double(d * 1440)
            // the day opens on the previous real close and ends on the real close, exactly
            XCTAssertEqual(live.price(atMinute: day0), plain.price(atMinute: day0), accuracy: 1e-6, "open \(d)")
            let bar = live.history.bar(at: 3000 + d)
            XCTAssertEqual(live.price(atMinute: day0 + 1440), bar.close, accuracy: 1e-6, "close \(d)")
            // and touches the real high and low (they sit on 90-minute anchors)
            let anchors = (0...16).map { live.price(atMinute: day0 + Double($0) * 90) }
            XCTAssertEqual(anchors.max()!, max(bar.high, anchors[0]), accuracy: 1e-6, "high \(d)")
            XCTAssertEqual(anchors.min()!, min(bar.low, anchors[0]), accuracy: 1e-6, "low \(d)")
        }
    }

    /// Live play used to clip the path onto the exact daily high/low, so a run of 15-minute
    /// candles shared one identical high (a flat-topped ridge). The extreme should be a peak.
    func testLiveCandlesDoNotFlatTopOnTheDailyExtremes() {
        for tf in [5, 15, 60] {
            var worst = 0
            for d in stride(from: 1500, to: 5800, by: 37) {
                let e = PriceEngine(startDay: d, microMoves: true)
                let bar = e.history.bar(at: d)
                let cs = e.candles(timeframeMinutes: tf, count: 1440 / tf, atMinute: 1439.999)
                var hiRun = 0, loRun = 0
                for c in cs {
                    hiRun = abs(c.high - bar.high) < 1e-9 ? hiRun + 1 : 0
                    loRun = abs(c.low - bar.low) < 1e-9 ? loRun + 1 : 0
                    worst = max(worst, hiRun, loRun)
                }
            }
            XCTAssertLessThanOrEqual(worst, 2, "\(tf)-minute candles: \(worst) in a row on the exact daily extreme")
        }
    }

    func testMicroMovesStayInsideTheRealDailyRange() {
        let live = PriceEngine(startDay: 3500, microMoves: true)
        for d in 0..<20 {
            let bar = live.history.bar(at: 3500 + d)
            for step in 0..<1440 {
                let p = live.price(atMinute: Double(d * 1440 + step) + 0.37)
                XCTAssertGreaterThanOrEqual(p, min(bar.low, bar.open) - 1e-6)
                XCTAssertLessThanOrEqual(p, max(bar.high, bar.open) + 1e-6)
            }
        }
    }

    func testMicroMovesActuallyMove() {
        let plain = PriceEngine(startDay: 3000)
        let live = PriceEngine(startDay: 3000, microMoves: true)
        var diffs = 0.0
        var changes = 0
        var last = live.price(atMinute: 600)
        for k in 1...600 {                       // 10 game-hours, sampled every minute
            let m = 600 + Double(k)
            diffs += abs(live.price(atMinute: m) - plain.price(atMinute: m))
            let p = live.price(atMinute: m)
            if abs(p - last) > 1e-9 { changes += 1 }
            last = p
        }
        XCTAssertGreaterThan(diffs, 0)
        XCTAssertGreaterThan(changes, 500)
    }

    func testMicroMovesAreDeterministic() {
        let a = PriceEngine(startDay: 4000, microMoves: true)
        let b = PriceEngine(startDay: 4000, microMoves: true)
        for m in stride(from: 100.0, to: 5000.0, by: 137.3) {
            XCTAssertEqual(a.price(atMinute: m), b.price(atMinute: m))
        }
    }

    func testDailyCandlesStayRealWithMicroMoves() {
        let plain = PriceEngine(startDay: 3000)
        let live = PriceEngine(startDay: 3000, microMoves: true)
        // fully elapsed days are built from real bars, not the path
        let a = plain.candles(timeframeMinutes: 1440, count: 5, atMinute: 1440 * 6 + 10)
        let b = live.candles(timeframeMinutes: 1440, count: 5, atMinute: 1440 * 6 + 10)
        XCTAssertEqual(a.dropLast(), b.dropLast())
    }
}
