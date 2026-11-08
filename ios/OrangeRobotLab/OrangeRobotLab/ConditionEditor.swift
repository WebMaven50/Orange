import SwiftUI
import OrangeRobotKit

enum ConditionKind: String, CaseIterable, Identifiable {
    case rsiBelow, rsiAbove, priceAboveMA, priceBelowMA, maAbove, maBelow
    case dropFromHigh, breakout, belowLowerBand, aboveUpperBand, macdAbove, macdBelow
    case priceAbove, priceBelow, upPercent, downPercent, percentAboveMA, percentBelowMA, riseFromLow
    case volumeAbove, volumeBelow, obvAbove, obvBelow
    case piCycleTop, mvrvZAbove, mvrvZBelow, stablecoinsUp, stablecoinsDown
    var id: String { rawValue }

    var title: String {
        switch self {
        case .rsiBelow: return "RSI is below…"
        case .rsiAbove: return "RSI is above…"
        case .priceAboveMA: return "Price is above its average"
        case .priceBelowMA: return "Price is below its average"
        case .maAbove: return "Fast average above slow average"
        case .maBelow: return "Fast average below slow average"
        case .dropFromHigh: return "Price has dropped from a recent high"
        case .breakout: return "Price breaks above a recent high"
        case .belowLowerBand: return "Price below the lower Bollinger band"
        case .aboveUpperBand: return "Price above the upper Bollinger band"
        case .macdAbove: return "MACD is above its signal line"
        case .macdBelow: return "MACD is below its signal line"
        case .priceAbove: return "Price is at or above a dollar level"
        case .priceBelow: return "Price is at or below a dollar level"
        case .upPercent: return "Price is up by a percentage"
        case .downPercent: return "Price is down by a percentage"
        case .percentAboveMA: return "Price is a percentage above its average"
        case .percentBelowMA: return "Price is a percentage below its average"
        case .riseFromLow: return "Price is a percentage above a recent low"
        case .volumeAbove: return "Volume is heavier than usual"
        case .volumeBelow: return "Volume is lighter than usual"
        case .obvAbove: return "On-balance volume is rising (buyers)"
        case .obvBelow: return "On-balance volume is falling (sellers)"
        case .piCycleTop: return "Pi Cycle Top has fired (cycle top signal)"
        case .mvrvZAbove: return "MVRV Z-Score is above… (overheated)"
        case .mvrvZBelow: return "MVRV Z-Score is below… (undervalued)"
        case .stablecoinsUp: return "Stablecoin supply is growing (dry powder)"
        case .stablecoinsDown: return "Stablecoin supply is shrinking"
        }
    }

    /// (label, range, step) for up to two numbers.
    var params: [(String, ClosedRange<Double>, Double)] {
        switch self {
        case .rsiBelow, .rsiAbove: return [("RSI days", 2...50, 1), ("Level", 5...95, 1)]
        case .priceAboveMA, .priceBelowMA: return [("Average days", 2...300, 1)]
        case .maAbove, .maBelow: return [("Fast days", 2...100, 1), ("Slow days", 5...300, 1)]
        case .dropFromHigh: return [("Look back (days)", 3...200, 1), ("Drop (%)", 1...60, 1)]
        case .breakout: return [("Look back (days)", 5...200, 1)]
        case .belowLowerBand, .aboveUpperBand: return [("Band days", 5...100, 1), ("Width (σ)", 0.5...4, 0.5)]
        case .macdAbove, .macdBelow: return []
        case .priceAbove, .priceBelow: return [("Price ($)", 100...200_000, 500)]
        case .upPercent, .downPercent: return [("Over how many days", 1...90, 1), ("Move (%)", 1...200, 1)]
        case .percentAboveMA, .percentBelowMA: return [("Average days", 2...300, 1), ("Distance (%)", 1...100, 1)]
        case .riseFromLow: return [("Look back (days)", 3...200, 1), ("Rise (%)", 1...300, 1)]
        case .volumeAbove: return [("Average days", 5...100, 1), ("Times average (×)", 1.1...10, 0.1)]
        case .volumeBelow: return [("Average days", 5...100, 1), ("Times average (×)", 0.1...1, 0.05)]
        case .obvAbove, .obvBelow: return [("Average days", 5...200, 1)]
        case .piCycleTop: return [("Within the last (days)", 1...365, 1)]
        case .mvrvZAbove, .mvrvZBelow: return [("Z-Score", -2...12, 0.25)]
        case .stablecoinsUp, .stablecoinsDown: return [("Over how many days", 1...365, 1), ("Change (%)", 0.5...100, 0.5)]
        }
    }

    var defaults: [Double] {
        switch self {
        case .rsiBelow: return [14, 30]
        case .rsiAbove: return [14, 60]
        case .priceAboveMA, .priceBelowMA: return [50]
        case .maAbove, .maBelow: return [20, 50]
        case .dropFromHigh: return [30, 15]
        case .breakout: return [30]
        case .belowLowerBand, .aboveUpperBand: return [20, 2]
        case .macdAbove, .macdBelow: return []
        case .priceAbove: return [60_000]
        case .priceBelow: return [30_000]
        case .upPercent: return [7, 10]
        case .downPercent: return [7, 10]
        case .percentAboveMA: return [50, 10]
        case .percentBelowMA: return [50, 10]
        case .riseFromLow: return [30, 20]
        case .volumeAbove: return [20, 2]
        case .volumeBelow: return [20, 0.7]
        case .obvAbove, .obvBelow: return [20]
        case .piCycleTop: return [30]
        case .mvrvZAbove: return [7]
        case .mvrvZBelow: return [0]
        case .stablecoinsUp: return [30, 3]
        case .stablecoinsDown: return [30, 2]
        }
    }

    func make(_ v: [Double]) -> Condition {
        let a = Int(v.first ?? 0), b = v.count > 1 ? v[1] : 0
        switch self {
        case .rsiBelow: return .rsiBelow(period: a, level: b)
        case .rsiAbove: return .rsiAbove(period: a, level: b)
        case .priceAboveMA: return .priceAboveMA(period: a)
        case .priceBelowMA: return .priceBelowMA(period: a)
        case .maAbove: return .maAbove(fast: a, slow: max(Int(b), a + 1))
        case .maBelow: return .maBelow(fast: a, slow: max(Int(b), a + 1))
        case .dropFromHigh: return .dropFromHigh(days: a, percent: b)
        case .breakout: return .breakout(days: a)
        case .belowLowerBand: return .belowLowerBand(period: a, deviations: b)
        case .aboveUpperBand: return .aboveUpperBand(period: a, deviations: b)
        case .macdAbove: return .macdAboveSignal
        case .macdBelow: return .macdBelowSignal
        case .priceAbove: return .priceAbove(price: v.first ?? 0)
        case .priceBelow: return .priceBelow(price: v.first ?? 0)
        case .upPercent: return .upPercent(days: a, percent: b)
        case .downPercent: return .downPercent(days: a, percent: b)
        case .percentAboveMA: return .percentAboveMA(period: a, percent: b)
        case .percentBelowMA: return .percentBelowMA(period: a, percent: b)
        case .riseFromLow: return .riseFromLow(days: a, percent: b)
        case .volumeAbove: return .volumeAboveAverage(period: a, multiple: (b * 100).rounded() / 100)
        case .volumeBelow: return .volumeBelowAverage(period: a, multiple: (b * 100).rounded() / 100)
        case .obvAbove: return .obvAboveAverage(period: a)
        case .obvBelow: return .obvBelowAverage(period: a)
        case .piCycleTop: return .piCycleTop(withinDays: a)
        case .mvrvZAbove: return .mvrvZAbove(level: ((v.first ?? 0) * 100).rounded() / 100)
        case .mvrvZBelow: return .mvrvZBelow(level: ((v.first ?? 0) * 100).rounded() / 100)
        case .stablecoinsUp: return .stablecoinsUp(days: a, percent: b)
        case .stablecoinsDown: return .stablecoinsDown(days: a, percent: b)
        }
    }

    /// Extra explanation shown under the summary, if any.
    var note: String? {
        switch self {
        case .volumeAbove, .volumeBelow, .obvAbove, .obvBelow:
            return "Volume is Bitcoin traded per day. Data starts in August 2011, so this condition is never true before then."
        case .piCycleTop:
            return "Fires when the 111-day average crosses above twice the 350-day average. It has fired four times: April 2013, December 2013, December 2017 and April 2021, each close to a cycle top. Best used as a sell rule."
        case .mvrvZAbove, .mvrvZBelow:
            return "Compares Bitcoin's market value with the price every coin last moved at (on-chain data from Coin Metrics, updated daily). Past tops scored about 7 to 10; bear-market bottoms dropped below 0. The score here uses only data up to each day, so it can differ a little from charts online. Starts July 2011."
        case .stablecoinsUp, .stablecoinsDown:
            return "Total dollar stablecoins (USDT, USDC and others): cash parked in crypto, ready to buy. Growing supply has often come before rallies; shrinking supply means money leaving. Daily from DefiLlama (Coin Metrics before mid-2020). Starts January 2017."
        default:
            return nil
        }
    }

    static func decompose(_ c: Condition) -> (ConditionKind, [Double]) {
        switch c {
        case let .rsiBelow(p, l): return (.rsiBelow, [Double(p), l])
        case let .rsiAbove(p, l): return (.rsiAbove, [Double(p), l])
        case let .priceAboveMA(p): return (.priceAboveMA, [Double(p)])
        case let .priceBelowMA(p): return (.priceBelowMA, [Double(p)])
        case let .maAbove(f, s): return (.maAbove, [Double(f), Double(s)])
        case let .maBelow(f, s): return (.maBelow, [Double(f), Double(s)])
        case let .dropFromHigh(d, p): return (.dropFromHigh, [Double(d), p])
        case let .breakout(d): return (.breakout, [Double(d)])
        case let .belowLowerBand(p, k): return (.belowLowerBand, [Double(p), k])
        case let .aboveUpperBand(p, k): return (.aboveUpperBand, [Double(p), k])
        case .macdAboveSignal: return (.macdAbove, [])
        case .macdBelowSignal: return (.macdBelow, [])
        case let .priceAbove(p): return (.priceAbove, [p])
        case let .priceBelow(p): return (.priceBelow, [p])
        case let .upPercent(d, p): return (.upPercent, [Double(d), p])
        case let .downPercent(d, p): return (.downPercent, [Double(d), p])
        case let .percentAboveMA(n, p): return (.percentAboveMA, [Double(n), p])
        case let .percentBelowMA(n, p): return (.percentBelowMA, [Double(n), p])
        case let .riseFromLow(d, p): return (.riseFromLow, [Double(d), p])
        case let .volumeAboveAverage(n, m): return (.volumeAbove, [Double(n), m])
        case let .volumeBelowAverage(n, m): return (.volumeBelow, [Double(n), m])
        case let .obvAboveAverage(n): return (.obvAbove, [Double(n)])
        case let .obvBelowAverage(n): return (.obvBelow, [Double(n)])
        case let .piCycleTop(d): return (.piCycleTop, [Double(d)])
        case let .mvrvZAbove(l): return (.mvrvZAbove, [l])
        case let .mvrvZBelow(l): return (.mvrvZBelow, [l])
        case let .stablecoinsUp(d, p): return (.stablecoinsUp, [Double(d), p])
        case let .stablecoinsDown(d, p): return (.stablecoinsDown, [Double(d), p])
        }
    }
}

/// Add or edit one condition.
struct ConditionEditor: View {
    @Environment(\.dismiss) private var dismiss
    let initial: Condition?
    let onSave: (Condition) -> Void

    @State private var kind: ConditionKind = .rsiBelow
    @State private var values: [Double] = ConditionKind.rsiBelow.defaults

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    SectionLabel("Type")
                    ForEach(ConditionKind.allCases) { k in
                        Button {
                            kind = k
                            values = k.defaults
                        } label: {
                            HStack {
                                Image(systemName: kind == k ? "largecircle.fill.circle" : "circle")
                                    .foregroundStyle(kind == k ? Theme.orange : Theme.dim)
                                Text(k.title).foregroundStyle(Theme.text)
                                Spacer()
                            }
                            .padding(.vertical, 6)
                        }
                    }
                    if !kind.params.isEmpty {
                        SectionLabel("Settings")
                        ForEach(Array(kind.params.enumerated()), id: \.offset) { i, p in
                            HStack {
                                Text(p.0).foregroundStyle(Theme.text)
                                Spacer()
                                Text(String(format: "%g", (values[i] * 100).rounded() / 100))
                                    .font(.system(size: 16, weight: .bold, design: .monospaced))
                                    .foregroundStyle(Theme.orange)
                                Stepper("", value: Binding(get: { values[i] }, set: { values[i] = $0 }),
                                        in: p.1, step: p.2).labelsHidden()
                            }
                        }
                    }
                    Card {
                        VStack(alignment: .leading, spacing: 4) {
                            SectionLabel("The robot checks")
                            Text(kind.make(values).summary).font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Theme.text)
                            if let note = kind.note {
                                Text(note)
                                    .font(.system(size: 12)).foregroundStyle(Theme.dim)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .padding(.top, 4)
                            }
                        }
                    }
                }
                .padding(18)
            }
            .background(Theme.bg)
            .navigationTitle(initial == nil ? "Add condition" : "Edit condition")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { onSave(kind.make(values)); dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            if let c = initial {
                let (k, v) = ConditionKind.decompose(c)
                kind = k; values = v
            }
        }
    }
}
