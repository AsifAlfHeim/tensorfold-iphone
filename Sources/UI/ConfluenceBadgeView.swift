#if canImport(SwiftUI)
import SwiftUI

extension ConfluenceGrade {
    var color: Color {
        switch self { case .aPlus, .a: return Alena.green; case .bPlus: return Alena.cyan; case .b: return Alena.amber; case .c: return Alena.textMuted }
    }
}

extension ConfluenceStatus {
    var color: Color { switch self { case .bullish: return Alena.green; case .bearish: return Alena.red; case .neutral: return Alena.textMuted } }
}

/// "A+ 92" pill; tap to inspect every factor.
struct ConfluenceBadgeView: View {
    let symbol: String
    let result: ConfluenceResult
    @State private var showing = false

    var body: some View {
        Button { showing = true } label: {
            HStack(spacing: 4) {
                Image(systemName: "scope").font(.caption2.weight(.bold))
                Text("\(result.grade.rawValue) · \(MarketCopy.confidence(result.score))").font(.system(.caption, design: .rounded).weight(.heavy).monospacedDigit()).lineLimit(1).fixedSize()
            }
            .padding(.horizontal, 9).frame(minHeight: 28)
            .foregroundStyle(Color.black)
            .background(Capsule().fill(result.grade.color))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Setup confluence \(result.grade.rawValue), score \(result.score)")
        .accessibilityIdentifier("alena.confluence.badge.\(symbol)")
        .popover(isPresented: $showing) {
            ConfluenceDetailView(symbol: symbol, result: result).presentationCompactAdaptation(.sheet)
                .presentationDetents([.medium, .large])
        }
    }
}

struct ConfluenceDetailView: View {
    @Environment(\.dismiss) private var dismiss
    let symbol: String
    let result: ConfluenceResult
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(symbol) setup").font(.headline).foregroundStyle(Alena.text)
                    InfoPopoverButton(topicID: "confluence")
                    Spacer()
                    Text("\(result.grade.rawValue) · \(MarketCopy.confidence(result.score))").font(.system(.title2, design: .rounded).weight(.heavy).monospacedDigit()).foregroundStyle(result.grade.color)
                    Button("Done") { dismiss() }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Alena.cyan)
                        .accessibilityIdentifier("alena.confluence.done")
                }
                Text(result.summary).font(.footnote).foregroundStyle(Alena.textMuted).fixedSize(horizontal: false, vertical: true)
                ForEach(result.factors) { f in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Circle().fill(f.status.color).frame(width: 8, height: 8)
                            Text(f.label).font(.subheadline.weight(.semibold)).foregroundStyle(Alena.text)
                            Spacer(minLength: 6)
                            Text("\(Int(f.points.rounded()))/\(Int(f.maxPoints))").font(.system(.caption, design: .monospaced).monospacedDigit())
                                .foregroundStyle(Alena.textMuted)
                        }
                        Meter(value: f.maxPoints > 0 ? f.points / f.maxPoints : 0, color: f.status == .neutral ? Alena.cyan : f.status.color)
                        Text(f.detail).font(.caption).foregroundStyle(Alena.textDim).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(10).background(RoundedRectangle(cornerRadius: 12).fill(Alena.card))
                    .accessibilityIdentifier("alena.confluence.factor.\(f.id)")
                }
            }
            .padding(16)
        }
        .frame(minWidth: 300)
        .background(Alena.bg)
        .accessibilityIdentifier("alena.confluence.detail")
    }
}

#endif
