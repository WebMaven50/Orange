import SwiftUI

/// "Starting cash" input: type any dollar amount, or tap a quick pick.
/// Shared by the builder, rule finder and live tests; the amount is remembered.
struct StartCashField: View {
    @Environment(LabModel.self) private var lab
    @State private var text = ""
    @FocusState private var focused: Bool

    private static let picks: [(String, Double)] = [("$1K", 1_000), ("$10K", 10_000), ("$100K", 100_000), ("$1M", 1_000_000)]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text("Starting cash").font(.system(size: 13)).foregroundStyle(Theme.dim)
                Spacer()
                HStack(spacing: 2) {
                    Text("$").foregroundStyle(Theme.dim)
                    TextField("100,000", text: $text)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .focused($focused)
                        .frame(minWidth: 90, maxWidth: 150)
                        .onSubmit(commit)
                }
                .font(.system(size: 16, weight: .bold, design: .monospaced))
                .foregroundStyle(Theme.text)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 10))
                if focused {
                    Button("Done") { focused = false }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.orange)
                }
            }
            HStack(spacing: 8) {
                ForEach(Self.picks, id: \.0) { name, v in
                    Button { focused = false; lab.startCash = v; text = Self.format(v) } label: {
                        Text(name).font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(lab.startCash == v ? Theme.orange : Theme.panel2, in: Capsule())
                            .foregroundStyle(lab.startCash == v ? Color.black : Theme.text)
                    }
                }
            }
        }
        .onAppear { text = Self.format(lab.startCash) }
        .onChange(of: focused) { _, isFocused in if !isFocused { commit() } }
        .onChange(of: lab.startCash) { _, v in if !focused { text = Self.format(v) } }
    }

    /// Turn what was typed into a dollar amount (any amount from $100 to $1 billion).
    private func commit() {
        let digits = text.filter(\.isNumber)
        if let v = Double(digits), v > 0 {
            lab.startCash = v            // the model keeps it within range
        }
        text = Self.format(lab.startCash)
    }

    static func format(_ v: Double) -> String {
        let f = NumberFormatter(); f.numberStyle = .decimal; f.maximumFractionDigits = 0
        return f.string(from: NSNumber(value: v)) ?? "\(Int(v))"
    }
}
