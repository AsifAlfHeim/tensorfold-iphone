import SwiftUI

/// Live ET session timeline: Pre-Market → Open Drive → Prime → Midday → 3:20 PM Closeout → After-Hours.
/// Segments flex to the width and labels drop to initials on narrow (Duo closed) widths, so nothing clips.
struct SessionPhaseBarView: View {
    var compact: Bool = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let st = SessionPhaseEngine.state(at: ctx.date)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Circle().fill(color(st.phase)).frame(width: 8, height: 8)
                    Text(st.phase.label(at: ctx.date)).font(.caption.weight(.bold)).foregroundStyle(Alena.text).lineLimit(1)
                        .accessibilityIdentifier("alena.sessionPhase.current")
                    Spacer(minLength: 4)
                    Text("\(st.next.label(at: ctx.date)) in \(st.countdownLabel)").font(.caption2.monospacedDigit()).foregroundStyle(Alena.textDim)
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .accessibilityIdentifier("alena.sessionPhase.countdown")
                }
                GeometryReader { g in
                    let n = CGFloat(SessionPhase.timeline.count), gap: CGFloat = 3
                    let w = max(0, (g.size.width - gap * (n - 1)) / n)
                    HStack(spacing: gap) {
                        ForEach(SessionPhase.timeline) { p in
                            let active = p == st.phase
                            let done = isPast(p, st.phase)
                            ZStack(alignment: .leading) {
                                Capsule().fill(Alena.cardRaised)
                                Capsule().fill(color(p).opacity(done ? 0.55 : 1))
                                    .frame(width: active ? max(3, w * CGFloat(min(1, max(0, st.progress)))) : (done ? w : 0))
                            }
                            .frame(width: w, height: 6)
                            .overlay(Capsule().strokeBorder(active ? color(p) : Color.clear, lineWidth: 1))
                        }
                    }
                }
                .frame(height: 6)
                HStack(spacing: 0) {
                    ForEach(SessionPhase.timeline) { p in
                        Text(shortLabel(p, at: ctx.date)).font(.system(size: 9, weight: p == st.phase ? .heavy : .medium))
                            .foregroundStyle(p == st.phase ? color(p) : Alena.textDim)
                            .lineLimit(1).minimumScaleFactor(0.6).frame(maxWidth: .infinity)
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Session phase \(st.phase.label(at: ctx.date)), \(st.next.label(at: ctx.date)) in \(st.countdownLabel)")
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Alena.radius, style: .continuous).fill(Alena.card))
        .overlay(RoundedRectangle(cornerRadius: Alena.radius, style: .continuous).strokeBorder(Alena.hairline, lineWidth: 1))
        .accessibilityIdentifier("alena.sessionPhase.bar")
    }

    private func shortLabel(_ p: SessionPhase, at date: Date) -> String {
        if !compact { return p == .closeout ? "\(ExchangeSession(date).shortTime) Close" : p.label }
        switch p { case .preMarket: return "PRE"; case .openDrive: return "OPEN"; case .prime: return "PRIME"
        case .midday: return "MID"; case .closeout: return ExchangeSession(date).shortTime; case .afterHours: return "AH"; case .closed: return "—" }
    }
    private func isPast(_ p: SessionPhase, _ cur: SessionPhase) -> Bool {
        guard let a = SessionPhase.timeline.firstIndex(of: p), let b = SessionPhase.timeline.firstIndex(of: cur) else { return false }
        return a < b
    }
    private func color(_ p: SessionPhase) -> Color {
        switch p {
        case .preMarket, .afterHours: return Alena.violet
        case .openDrive: return Alena.cyan
        case .prime: return Alena.green
        case .midday: return Alena.textMuted
        case .closeout: return Alena.amber
        case .closed: return Alena.textDim
        }
    }
}
