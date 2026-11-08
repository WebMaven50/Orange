import XCTest
@testable import OrangeRobotKit

final class CycleIndicatorTests: XCTestCase {
    private let cal = PriceHistory.utc
    private func day(_ s: String) -> Date { OnChainSync.isoFormatter.date(from: s)! }

    // MARK: Pi Cycle Top

    func testPiCycleFiresOnTheFourKnownDates() {
        let bt = Backtester(history: .bundled, reference: .bundled)
        let h = PriceHistory.bundled
        let crosses = Indicators.piCycleCrosses(h.bars.map(\.close))
        let dates = crosses.indices.filter { crosses[$0] }.map { OnChainSync.iso(bt.date(forDay: $0)) }
        XCTAssertEqual(dates, ["2013-04-06", "2013-12-03", "2017-12-16", "2021-04-12"])
    }

    func testPiCycleWithinDays() {
        let bt = Backtester(history: .bundled, reference: .bundled)
        let fired = bt.dayIndex(for: day("2021-04-12"))
        XCTAssertTrue(bt.isTrue(.piCycleTop(withinDays: 1), at: fired))
        XCTAssertFalse(bt.isTrue(.piCycleTop(withinDays: 1), at: fired + 1))
        XCTAssertTrue(bt.isTrue(.piCycleTop(withinDays: 30), at: fired + 29))
        XCTAssertFalse(bt.isTrue(.piCycleTop(withinDays: 30), at: fired + 30))
        XCTAssertFalse(bt.isTrue(.piCycleTop(withinDays: 30), at: fired - 1))
    }

    func testShortHistoryBorrowsEarlierDaysForPiCycle() {
        // A 60-day window around the April 2021 signal: too short for a 350-day average on its own.
        let full = PriceHistory.bundled
        let bt0 = Backtester(history: full)
        let from = bt0.dayIndex(for: day("2021-03-20"))
        let window = PriceHistory(startDate: bt0.date(forDay: from), bars: Array(full.bars[from..<(from + 60)]))
        let bt = Backtester(history: window, reference: full)
        let fired = bt.dayIndex(for: day("2021-04-12"))
        XCTAssertTrue(bt.isTrue(.piCycleTop(withinDays: 1), at: fired))
        let alone = Backtester(history: window, reference: window)
        XCTAssertFalse((0..<60).contains { alone.isTrue(.piCycleTop(withinDays: 1), at: $0) })
    }

    // MARK: MVRV Z-Score

    func testZScoreUsesOnlyThePast() {
        // Constant market cap: zero spread, so no score; then a jump.
        var mc = [Double?](repeating: 100, count: 400), mv = [Double?](repeating: 2, count: 400)
        mc += [200]; mv += [2]
        let h = OnChainHistory(startDate: day("2020-01-01"), marketCap: mc, mvrv: mv)
        let z = h.mvrvZ()
        XCTAssertNil(z[0]); XCTAssertNil(z[399])
        // Day 400: mean of 401 values, population sd; (200 - 100) / sd.
        let vals = mc.compactMap { $0 }
        let mean = vals.reduce(0, +) / Double(vals.count)
        let sd = (vals.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(vals.count)).squareRoot()
        XCTAssertEqual(z[400]!, (200 - 100) / sd, accuracy: 1e-9)
        // Adding a future day never changes earlier scores.
        let longer = OnChainHistory(startDate: h.startDate, marketCap: mc + [50], mvrv: mv + [0.5]).mvrvZ()
        XCTAssertEqual(longer[400]!, z[400]!, accuracy: 1e-12)
    }

    func testZScoreNeedsAYearOfData() {
        let h = OnChainHistory(startDate: day("2020-01-01"),
                               marketCap: (0..<364).map { Double($0 + 1) }, mvrv: Array(repeating: 1.5, count: 364))
        XCTAssertTrue(h.mvrvZ().allSatisfy { $0 == nil })
    }

    func testBundledZScoreMatchesKnownCycles() {
        let bt = Backtester(history: .bundled, onChain: .bundled)
        let top2017 = bt.dayIndex(for: day("2017-12-07"))
        XCTAssertTrue(bt.isTrue(.mvrvZAbove(level: 9), at: top2017))
        let bottom2018 = bt.dayIndex(for: day("2018-12-15"))
        XCTAssertTrue(bt.isTrue(.mvrvZBelow(level: 0), at: bottom2018))
        let mid2019 = bt.dayIndex(for: day("2019-06-26"))
        XCTAssertFalse(bt.isTrue(.mvrvZBelow(level: 0), at: mid2019))
        // Before a year of data there is no score.
        XCTAssertFalse(bt.isTrue(.mvrvZBelow(level: 100), at: 10))
        XCTAssertFalse(bt.isTrue(.mvrvZAbove(level: -100), at: 10))
    }

    func testZScoreAlignsToALaterStartingHistory() {
        let full = PriceHistory.bundled
        let on = OnChainHistory.bundled
        let from = 3000
        let window = PriceHistory(startDate: cal.date(byAdding: .day, value: from, to: full.startDate)!,
                                  bars: Array(full.bars[from..<(from + 10)]))
        XCTAssertEqual(on.mvrvZ(alignedTo: window)[0]!, on.mvrvZ()[from]!, accuracy: 1e-12)
    }

    func testCyclicRuleTradesAndRoundTrips() throws {
        var s = Strategy()
        s.entry = [.mvrvZBelow(level: 0)]
        s.exit = [.mvrvZAbove(level: 5), .piCycleTop(withinDays: 30)]
        let bt = Backtester(history: .bundled, onChain: .bundled, reference: .bundled)
        let r = bt.run(s, days: 0..<bt.dayCount, settings: BacktestSettings())
        XCTAssertGreaterThan(r.trades.count, 1)
        let data = try JSONEncoder().encode(s)
        XCTAssertEqual(try JSONDecoder().decode(Strategy.self, from: data), s)
        XCTAssertEqual(Condition.piCycleTop(withinDays: 30).summary, "Pi Cycle Top fired in the last 30 days")
        XCTAssertEqual(Condition.mvrvZAbove(level: 7).summary, "MVRV Z-Score is above 7")
        XCTAssertTrue(Condition.mvrvZBelow(level: 0).usesOnChain)
        XCTAssertFalse(Condition.piCycleTop(withinDays: 1).usesOnChain)
    }

    // MARK: Sync

    func testParseAndMergeCoinMetrics() throws {
        let base = OnChainHistory(startDate: day("2026-01-01"), marketCap: [1_000_000, 1_010_000], mvrv: [1.5, 1.6])
        let json = """
        {"data":[
         {"asset":"btc","time":"2026-01-02T00:00:00.000000000Z","CapMVRVCur":"1.6","CapMrktCurUSD":"1010000000000"},
         {"asset":"btc","time":"2026-01-03T00:00:00.000000000Z","CapMVRVCur":"1.7","CapMrktCurUSD":"1020000000000"},
         {"asset":"btc","time":"2026-01-05T00:00:00.000000000Z","CapMVRVCur":"1.8","CapMrktCurUSD":"1030000000000"}]}
        """.data(using: .utf8)!
        let fetched = try OnChainSync.parse(json)
        XCTAssertEqual(fetched[day("2026-01-03")]!.0, 1_020_000, accuracy: 1e-6)
        let merged = try OnChainSync.merge(base, with: fetched)
        XCTAssertEqual(merged.count, 3)                 // stops at the gap on Jan 4
        XCTAssertEqual(merged.mvrv[2], 1.7)

        let off = """
        {"data":[{"time":"2026-01-02T00:00:00Z","CapMVRVCur":"1.6","CapMrktCurUSD":"2000000000000"},
                 {"time":"2026-01-03T00:00:00Z","CapMVRVCur":"1.7","CapMrktCurUSD":"1020000000000"}]}
        """.data(using: .utf8)!
        XCTAssertThrowsError(try OnChainSync.merge(base, with: OnChainSync.parse(off)))
    }

    func testBundledOnChainCoversThePriceHistory() {
        let on = OnChainHistory.bundled
        XCTAssertEqual(on.startDate, PriceHistory.bundled.startDate)
        XCTAssertEqual(on.count, PriceHistory.bundled.count)
        XCTAssertEqual(on.lastKnownIndex, on.count - 1)
    }
}

final class StablecoinTests: XCTestCase {
    private func day(_ s: String) -> Date { OnChainSync.isoFormatter.date(from: s)! }

    func testGrowthAndShrinkConditions() {
        let start = day("2024-01-01")
        let bars = (0..<10).map { _ in DayBar(open: 1, high: 1, low: 1, close: 1) }
        let h = PriceHistory(startDate: start, bars: bars)
        // Supply: 100 for 5 days, then 106, 106, 99, 99, 99.
        let s: [Double?] = [100, 100, 100, 100, 100, 106, 106, 99, 99, 99]
        let on = OnChainHistory(startDate: start, marketCap: [], mvrv: [], stablecoins: s)
        let bt = Backtester(history: h, onChain: on, reference: h)
        XCTAssertTrue(bt.isTrue(.stablecoinsUp(days: 1, percent: 5), at: 5))      // 100 -> 106
        XCTAssertFalse(bt.isTrue(.stablecoinsUp(days: 1, percent: 5), at: 6))     // flat
        XCTAssertTrue(bt.isTrue(.stablecoinsUp(days: 5, percent: 6), at: 6))      // 100 -> 106
        XCTAssertTrue(bt.isTrue(.stablecoinsDown(days: 1, percent: 6), at: 7))    // 106 -> 99
        XCTAssertFalse(bt.isTrue(.stablecoinsDown(days: 1, percent: 6), at: 8))
        XCTAssertFalse(bt.isTrue(.stablecoinsUp(days: 3, percent: 1), at: 2))     // looks before the data
    }

    func testShortHistoryLooksBackBeforeItsStart() {
        // On-chain data starts 30 days before the price history.
        let onStart = day("2024-01-01")
        let s: [Double?] = (0..<40).map { $0 < 30 ? 100 : 110 }
        let on = OnChainHistory(startDate: onStart, marketCap: [], mvrv: [], stablecoins: s)
        let h = PriceHistory(startDate: day("2024-01-31"), bars: (0..<10).map { _ in DayBar(open: 1, high: 1, low: 1, close: 1) })
        let bt = Backtester(history: h, onChain: on, reference: h)
        XCTAssertTrue(bt.isTrue(.stablecoinsUp(days: 20, percent: 9), at: 0))
        XCTAssertFalse(bt.isTrue(.stablecoinsUp(days: 20, percent: 11), at: 0))
    }

    func testBundledSupplyIsContinuousAndKnown() {
        let on = OnChainHistory.bundled
        let bt = Backtester(history: .bundled, onChain: on)
        // No step at the Coin Metrics -> DefiLlama seam on 2020-07-01.
        let seam = bt.dayIndex(for: day("2020-07-01"))
        let before = on.stablecoins[seam - 1]!, after = on.stablecoins[seam]!
        XCTAssertEqual(after / before, 1, accuracy: 0.03)
        // Supply roughly doubled in early 2021 and fell after the May 2022 Terra collapse.
        XCTAssertTrue(bt.isTrue(.stablecoinsUp(days: 90, percent: 50), at: bt.dayIndex(for: day("2021-04-01"))))
        XCTAssertTrue(bt.isTrue(.stablecoinsDown(days: 60, percent: 5), at: bt.dayIndex(for: day("2022-07-01"))))
        // Nothing before 2017.
        XCTAssertNil(on.stablecoins[bt.dayIndex(for: day("2016-12-31"))])
        XCTAssertNotNil(on.stablecoins[bt.dayIndex(for: day("2017-01-01"))])
        XCTAssertEqual(on.lastStablecoinIndex, on.count - 1)
    }

    func testParseAndMergeDefiLlama() throws {
        let base = OnChainHistory(startDate: day("2026-01-01"), marketCap: [], mvrv: [], stablecoins: [300_000, 301_000])
        func ts(_ s: String) -> Int { Int(day(s).timeIntervalSince1970) }
        let json = """
        [{"date":"\(ts("2026-01-02"))","totalCirculatingUSD":{"peggedUSD":301000000000,"peggedEUR":5}},
         {"date":"\(ts("2026-01-03"))","totalCirculatingUSD":{"peggedUSD":302000000000}},
         {"date":"\(ts("2026-01-04"))","totalCirculatingUSD":{"peggedUSD":303000000000}}]
        """.data(using: .utf8)!
        let fetched = try OnChainSync.parseStablecoins(json)
        XCTAssertEqual(fetched[day("2026-01-03")]!, 302_000, accuracy: 1e-6)
        // Today (Jan 4) isn't finished, so only Jan 3 is added.
        let merged = try OnChainSync.mergeStablecoins(base, with: fetched, through: day("2026-01-03"))
        XCTAssertEqual(merged.stablecoins, [300_000, 301_000, 302_000])
        let bad = try OnChainSync.parseStablecoins("""
        [{"date":"\(ts("2026-01-02"))","totalCirculatingUSD":{"peggedUSD":400000000000}}]
        """.data(using: .utf8)!)
        XCTAssertThrowsError(try OnChainSync.mergeStablecoins(base, with: bad, through: day("2026-01-03")))
    }

    func testSummaries() throws {
        XCTAssertEqual(Condition.stablecoinsUp(days: 30, percent: 3).summary, "Stablecoin supply grew 3% or more over 30 days")
        XCTAssertEqual(Condition.stablecoinsDown(days: 7, percent: 1.5).summary, "Stablecoin supply shrank 1.5% or more over 7 days")
        XCTAssertTrue(Condition.stablecoinsUp(days: 30, percent: 3).usesOnChain)
        let c = Condition.stablecoinsUp(days: 30, percent: 3)
        XCTAssertEqual(try JSONDecoder().decode(Condition.self, from: JSONEncoder().encode(c)), c)
    }
}
