#if canImport(SwiftUI)
import SwiftUI

/// Round 8: compact system-health dot for the header. Tap opens the three-pillar sheet.
struct SystemHealthDotView: View {
    @ObservedObject var store: MissionControlStore
    var onJump: (HealthJumpTarget) -> Void
    @State private var showSheet = false

    static func color(_ l: HealthLevel) -> Color {
        switch l { case .green: return Alena.green; case .amber: return Alena.amber; case .red: return Alena.red }
    }

    /// Round 10: red only for trading-critical pillars (Robinhood data, watchers); AI / redundancy caps at amber.
    static func effective(_ s: SystemHealthSummary) -> SystemHealthSummary {
        guard !s.pillars.isEmpty else { return s }
        var out = s
        out.pillars = s.pillars.map { p in var q = p; q.status = HealthImpact.cappedLevel(pillarID: p.id, level: p.status); return q }
        out.status = out.pillars.map(\.status).max { $0.rank < $1.rank } ?? s.status
        return out
    }

    var body: some View {
        let summary = Self.effective(store.healthSummary ?? store.localHealth())
        Button { showSheet = true } label: {
            Circle().fill(Self.color(summary.status)).frame(width: 10, height: 10)
                .frame(width: 26, height: 36).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("System health \(summary.status.label)")
        .accessibilityIdentifier("alena.health.dot")
        .sheet(isPresented: $showSheet) {
            SystemHealthSheetView(summary: summary) { target in
                showSheet = false
                onJump(target)
            } onClose: { showSheet = false }
            .presentationDetents([.medium, .large])
            .preferredColorScheme(.dark)
        }
    }
}

struct SystemHealthSheetView: View {
    let summary: SystemHealthSummary
    var onJump: (HealthJumpTarget) -> Void
    var onClose: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Circle().fill(SystemHealthDotView.color(summary.status)).frame(width: 12, height: 12)
                    Text("System Health").font(.title3.weight(.semibold)).foregroundStyle(Alena.text).lineLimit(1)
                    Spacer(minLength: 6)
                    Badge(text: summary.status.label, color: SystemHealthDotView.color(summary.status))
                    Button("Close", action: onClose).font(.subheadline).accessibilityIdentifier("alena.health.close")
                }
                ForEach(summary.pillars) { p in pillarRow(p) }
                Text("Checked \(AiFleetFormatting.relativeSync(from: summary.checkedAt, now: Date()).replacingOccurrences(of: "Last synced ", with: ""))")
                    .font(.caption).foregroundStyle(Alena.textDim)
                if let jt = summary.jumpTarget {
                    Button { onJump(jt) } label: {
                        Label("Jump to Issue", systemImage: "arrow.right.circle.fill").font(.headline)
                            .foregroundStyle(Color.black)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Alena.cyan))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("alena.health.jump")
                }
            }
            .padding(16)
        }
        .background(Alena.bg.ignoresSafeArea())
        .accessibilityIdentifier("alena.health.sheet")
    }

    private func pillarRow(_ p: HealthPillar) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle().fill(SystemHealthDotView.color(p.status)).frame(width: 8, height: 8)
                Text(p.name).font(.subheadline.weight(.semibold)).foregroundStyle(Alena.text).lineLimit(1)
                Spacer(minLength: 6)
                Badge(text: p.status.label, color: SystemHealthDotView.color(p.status))
            }
            Text(p.detail).font(.footnote).foregroundStyle(Alena.textMuted).fixedSize(horizontal: false, vertical: true)
            if let jt = p.jumpTarget {
                Button("Open \(jt.missionControlTab == .portfolio ? "Portfolio" : (jt.fleetSegment?.title ?? "Fleet"))") { onJump(jt) }
                    .font(.caption.weight(.semibold))
                    .accessibilityIdentifier("alena.health.jump.\(p.id)")
            }
        }
        .alenaCard(tint: p.status == .green ? nil : SystemHealthDotView.color(p.status))
        .accessibilityIdentifier("alena.health.pillar.\(p.id)")
    }
}
#endif
