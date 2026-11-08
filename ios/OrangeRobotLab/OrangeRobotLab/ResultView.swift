import SwiftUI
import OrangeRobotKit

/// Shows how a rule set would have done over a period, next to simply holding.
struct ResultView: View {
    @Environment(LabModel.self) private var lab
    let strategy: Strategy
    let span: DateSpan

    var body: some View {
        let range = lab.range(for: span)
        let robot = lab.backtester.run(strategy, days: range, settings: lab.settings)
        let hold = lab.backtester.benchmark(for: robot, days: range, settings: lab.settings)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                headline(robot, hold)
                Card {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            legend(Theme.orange, "Your robot")
                            legend(Theme.dim, "Just holding")
                            Spacer()
                        }
                        EquityChart(robot: robot.equity, hold: hold.equity)
                            .frame(height: 190)
                        HStack {
                            Text(Fmt.date(lab.backtester.date(forDay: range.lowerBound)))
                            Spacer()
                            Text(Fmt.date(lab.backtester.date(forDay: max(range.upperBound - 1, 0))))
                        }
                        .font(.system(size: 10, design: .monospaced)).foregroundStyle(Theme.dim)
                    }
                }
                NavigationLink {
                    AnalysisView(strategy: strategy, span: span)
                } label: {
                    Label("WHY? ANALYZE THIS RESULT", systemImage: "magnifyingglass.circle.fill")
                        .font(.system(size: 15, weight: .black)).tracking(0.5)
                        .frame(maxWidth: .infinity).padding(.vertical, 15)
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.orange, lineWidth: 1.5))
                        .foregroundStyle(Theme.orange)
                }
                NavigationLink {
                    ReplayView(strategy: strategy, span: span)
                } label: {
                    Label("WATCH THE ROBOT TRADE", systemImage: "play.circle.fill")
                        .font(.system(size: 15, weight: .black)).tracking(0.5)
                        .frame(maxWidth: .infinity).padding(.vertical, 15)
                        .background(Theme.orange, in: RoundedRectangle(cornerRadius: 12))
                        .foregroundStyle(.black)
                }
                statsGrid(robot.metrics, hold.metrics)
                tradeList(robot.trades)
                WebsiteCallout()
                Text("Signals are read at each day's close and traded at the next open. Stops and targets use each day's real high and low, and a stop wins if both are touched in one day. Costs: 0.26% fee plus 0.1% slippage. Past results don't predict the future.")
                    .font(.system(size: 11)).foregroundStyle(Theme.dim)
            }
            .padding(16)
        }
        .background(Theme.bg)
        .onAppear {
            // Every test goes in the notebook automatically.
            let range = lab.range(for: span)
            let r = lab.backtester.run(strategy, days: range, settings: lab.settings)
            let h = lab.backtester.benchmark(for: r, days: range, settings: lab.settings)
            lab.recordTest(strategy: strategy, span: span, result: r.metrics, hold: h.metrics)
        }
        .navigationTitle(strategy.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func headline(_ r: BacktestResult, _ h: BacktestResult) -> some View {
        let score = Score.vsHold(robotReturn: r.metrics.totalReturn, holdReturn: h.metrics.totalReturn)
        let robotWins = r.metrics.totalReturn >= h.metrics.totalReturn
        return VStack(spacing: 12) {
            HStack(spacing: 10) {
                WinnerBox(title: "YOUR ROBOT", value: r.metrics.totalReturn, wins: robotWins)
                WinnerBox(title: "JUST HOLDING", value: h.metrics.totalReturn, wins: !robotWins)
            }
            ScoreBanner(score: score, headline: scoreLine(r, h, robotWins))
            if let basis = r.basis {
                HStack(alignment: .top, spacing: 8) {
                    Text("⚖️")
                    Text("Fair comparison: \"just holding\" was given the same \(DCAPlan.money(basis)) your robot actually invested, and both returns are measured on that amount.")
                        .font(.system(size: 11)).foregroundStyle(Theme.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if r.metrics.trades < 6 && strategy.dca == nil {
                Text("⚠️ Only \(r.metrics.trades) trade\(r.metrics.trades == 1 ? "" : "s"): too few to say much about skill.")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func scoreLine(_ r: BacktestResult, _ h: BacktestResult, _ robotWins: Bool) -> String {
        let a = Int((r.metrics.maxDrawdown * 100).rounded()), b = Int((h.metrics.maxDrawdown * 100).rounded())
        let who = robotWins ? "Your robot ended ahead of holding." : "Holding ended ahead of your robot."
        return "\(who) Worst fall: \(a)% for the robot, \(b)% for holding."
    }

    private func legend(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(c).frame(width: 8, height: 8)
            Text(t).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.text)
        }
    }

    private func statsGrid(_ m: Metrics, _ h: Metrics) -> some View {
        let items: [(String, String, String)] = [
            ("Biggest fall", "\(Int(m.maxDrawdown * 100))%", "hold \(Int(h.maxDrawdown * 100))%"),
            ("Trades", "\(m.trades)", ""),
            ("Winning trades", m.trades == 0 ? "–" : "\(Int(m.winRate * 100))%", ""),
            ("Time invested", "\(Int(m.exposure * 100))%", ""),
            ("Per year", Money.pct(m.annualizedReturn), "hold \(Money.pct(h.annualizedReturn))"),
            ("Steadiness", String(format: "%.2f", m.sharpe), "hold \(String(format: "%.2f", h.sharpe))"),
        ]
        return LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            ForEach(items, id: \.0) { it in
                VStack(spacing: 3) {
                    Text(it.0.uppercased()).font(.system(size: 9, weight: .bold)).tracking(0.5).foregroundStyle(Theme.dim)
                    Text(it.1).font(.system(size: 18, weight: .bold, design: .monospaced)).foregroundStyle(Theme.text)
                    Text(it.2).font(.system(size: 10)).foregroundStyle(Theme.dim).frame(height: 12)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 12)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }

    private func tradeList(_ trades: [Trade]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Trades (\(trades.count))")
            if trades.isEmpty {
                Text("The robot never found a signal in this period.").font(.system(size: 12)).foregroundStyle(Theme.dim)
            }
            ForEach(trades.prefix(60)) { t in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(Fmt.date(lab.backtester.date(forDay: t.entryDay))) → \(Fmt.date(lab.backtester.date(forDay: t.exitDay)))")
                            .font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundStyle(Theme.text)
                        Text("\(Fmt.usd(t.entryPrice, decimals: 0)) → \(Fmt.usd(t.exitPrice, decimals: 0)) · \(t.reason.title)")
                            .font(.system(size: 11)).foregroundStyle(Theme.dim)
                    }
                    Spacer()
                    Text(String(format: "%+.1f%%", t.returnPercent))
                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                        .foregroundStyle(t.returnPercent >= 0 ? Theme.green : Theme.red)
                }
                .padding(10).background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }
}

struct EquityChart: View {
    let robot: [Double]
    let hold: [Double]

    var body: some View {
        Canvas { ctx, size in
            guard robot.count > 1 else { return }
            let all = robot + hold
            let lo = all.min()!, hi = all.max()!
            let span = max(hi - lo, 1)
            func pt(_ i: Int, _ v: Double, _ n: Int) -> CGPoint {
                CGPoint(x: size.width * CGFloat(i) / CGFloat(max(n - 1, 1)),
                        y: size.height * CGFloat(1 - (v - lo) / span))
            }
            // starting-equity guide
            if let start = robot.first {
                var g = Path(); let y = pt(0, start, 2).y
                g.move(to: CGPoint(x: 0, y: y)); g.addLine(to: CGPoint(x: size.width, y: y))
                ctx.stroke(g, with: .color(Theme.line), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            func line(_ v: [Double]) -> Path {
                var p = Path()
                for (i, x) in v.enumerated() { i == 0 ? p.move(to: pt(i, x, v.count)) : p.addLine(to: pt(i, x, v.count)) }
                return p
            }
            ctx.stroke(line(hold), with: .color(Theme.dim), lineWidth: 1.4)
            ctx.stroke(line(robot), with: .color(Theme.orange), lineWidth: 2)
        }
    }
}


/// One side of the robot-vs-holding comparison. The winner flashes, then keeps a
/// highlighted outline, with "BETTER" in orange along the bottom.
struct WinnerBox: View {
    let title: String
    let value: Double
    let wins: Bool
    @State private var pulse = false

    var body: some View {
        VStack(spacing: 6) {
            Text(title).font(.system(size: 10, weight: .heavy)).tracking(1)
                .foregroundStyle(wins ? Theme.orange : Theme.dim)
            Text(Money.pct(value))
                .font(.system(size: 26, weight: .bold, design: .monospaced))
                .foregroundStyle(value >= 0 ? Theme.green : Theme.red)
                .minimumScaleFactor(0.6).lineLimit(1)
            Text(wins ? "BETTER" : " ")
                .font(.system(size: 12, weight: .black)).tracking(2)
                .foregroundStyle(Theme.orange)
                .frame(height: 16)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 14)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14)
            .stroke(Theme.orange, lineWidth: wins ? (pulse ? 3 : 1.5) : 0))
        .shadow(color: wins ? Theme.orange.opacity(pulse ? 0.6 : 0.15) : .clear, radius: pulse ? 14 : 4)
        .opacity(wins ? 1 : 0.8)
        .onAppear {
            guard wins else { return }
            Feedback.play(.finished)
            withAnimation(.easeInOut(duration: 0.45).repeatCount(5, autoreverses: true)) { pulse = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) { withAnimation { pulse = false } }
        }
    }
}

/// A small, honest pointer back to the book and the website.
struct WebsiteCallout: View {
    @Environment(\.openURL) private var openURL
    var body: some View {
        Button {
            ActivityLab.bookTap()
            openURL(URL(string: "https://theorangerobot.com")!)
        } label: {
            HStack(spacing: 12) {
                Text("📖").font(.system(size: 26))
                VStack(alignment: .leading, spacing: 2) {
                    Text("The robot has a story").font(.system(size: 14, weight: .heavy)).foregroundStyle(Theme.text)
                    Text("Read The Orange Robot, and play the games, at theorangerobot.com")
                        .font(.system(size: 11)).foregroundStyle(Theme.dim).multilineTextAlignment(.leading)
                }
                Spacer()
                Image(systemName: "arrow.up.right").foregroundStyle(Theme.orange)
            }
            .padding(14)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.orange.opacity(0.5)))
        }
    }
}

/// Anonymous counter for taps on the website links (same privacy rules as the game).
enum ActivityLab {
    static let settingKey = "share_usage_counts"
    private static let client = ActivityClient(isEnabled: {
        UserDefaults.standard.object(forKey: settingKey) as? Bool ?? true
    })
    static func bookTap() { client.track(.bookLinkTap) }
}
