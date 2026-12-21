import ActivityKit
import SwiftUI
import WidgetKit

/// Warm dark-orange-cat precision palette shared across Alena widgets and Live Activities.
enum AlenaWidgetPalette {
    /// Charcoal base `#14100E`.
    static let background = Color(red: 20.0 / 255.0, green: 16.0 / 255.0, blue: 14.0 / 255.0)
    /// Elevated charcoal card surface `#1F1815`.
    static let surface = Color(red: 31.0 / 255.0, green: 24.0 / 255.0, blue: 21.0 / 255.0)
    /// Subtle hairline border `#352923`.
    static let border = Color(red: 53.0 / 255.0, green: 41.0 / 255.0, blue: 35.0 / 255.0)
    /// Cat-orange accent `#E8752A`.
    static let accent = Color(red: 232.0 / 255.0, green: 117.0 / 255.0, blue: 42.0 / 255.0)
    /// Soft cat-orange wash for pills and tracks.
    static let accentSoft = accent.opacity(0.16)
    /// Warm cream primary ink `#F7EFE9`.
    static let textPrimary = Color(red: 247.0 / 255.0, green: 239.0 / 255.0, blue: 233.0 / 255.0)
    /// Warm stone secondary ink `#A99B92`.
    static let textSecondary = Color(red: 169.0 / 255.0, green: 155.0 / 255.0, blue: 146.0 / 255.0)
    /// Muted label ink `#7A6E67`.
    static let textMuted = Color(red: 122.0 / 255.0, green: 110.0 / 255.0, blue: 103.0 / 255.0)
    /// Paused amber `#F0B44C`.
    static let paused = Color(red: 240.0 / 255.0, green: 180.0 / 255.0, blue: 76.0 / 255.0)
    /// Online status green `#4CC38A`.
    static let online = Color(red: 76.0 / 255.0, green: 195.0 / 255.0, blue: 138.0 / 255.0)
    /// Track fill for progress bars and rings.
    static let track = Color.white.opacity(0.10)
}

struct AlenaJobLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AlenaJobActivityAttributes.self) { context in
            AlenaLockScreenLiveActivityView(state: context.state)
                .activityBackgroundTint(AlenaWidgetPalette.background)
                .activitySystemActionForegroundColor(AlenaWidgetPalette.accent)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Image(systemName: iconName(for: context.state))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(tintColor(for: context.state))
                        Text(context.state.nodeName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AlenaWidgetPalette.textPrimary)
                            .lineLimit(1)
                    }
                    .padding(.leading, 4)
                }

                DynamicIslandExpandedRegion(.trailing) {
                    HStack(spacing: 6) {
                        if context.state.tokensPerSec > 0 {
                            Text(formattedTokPerSec(context.state.tokensPerSec))
                                .font(.caption2.weight(.medium))
                                .monospacedDigit()
                                .foregroundStyle(AlenaWidgetPalette.textSecondary)
                                .lineLimit(1)
                        }
                        Text(formattedPercent(context.state.clampedProgress))
                            .font(.caption.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(tintColor(for: context.state))
                            .lineLimit(1)
                    }
                    .padding(.trailing, 4)
                }

                DynamicIslandExpandedRegion(.center) {
                    Text(context.state.sessionTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AlenaWidgetPalette.textPrimary)
                        .lineLimit(1)
                }

                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        AlenaPrecisionProgressBar(
                            progress: context.state.clampedProgress,
                            tint: tintColor(for: context.state),
                            height: 5
                        )
                        HStack(spacing: 8) {
                            Text(context.state.statusText)
                                .font(.caption2)
                                .foregroundStyle(AlenaWidgetPalette.textSecondary)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            if context.state.isPaused {
                                AlenaPausedBadge()
                            } else {
                                Text(context.state.modelName)
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(AlenaWidgetPalette.textMuted)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .padding(.horizontal, 4)
                    .padding(.top, 2)
                }
            } compactLeading: {
                Image(systemName: "cat.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tintColor(for: context.state))
            } compactTrailing: {
                if context.state.isPaused {
                    Image(systemName: "pause.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(AlenaWidgetPalette.paused)
                } else {
                    Text(formattedPercent(context.state.clampedProgress))
                        .font(.caption2.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(AlenaWidgetPalette.accent)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            } minimal: {
                AlenaProgressRing(
                    progress: context.state.clampedProgress,
                    tint: tintColor(for: context.state),
                    isPaused: context.state.isPaused
                )
            }
            .keylineTint(tintColor(for: context.state))
        }
    }
}

private struct AlenaLockScreenLiveActivityView: View {
    let state: AlenaJobActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Top row: Job kind + Node/Model pill + Paused badge
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: iconName(for: state))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(tintColor(for: state))
                    Text(state.jobKind)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AlenaWidgetPalette.textPrimary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if state.isPaused {
                    AlenaPausedBadge()
                }

                AlenaNodeModelPill(nodeName: state.nodeName, modelName: state.modelName)
            }

            // Middle row: Session title
            Text(state.sessionTitle)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AlenaWidgetPalette.textPrimary)
                .lineLimit(1)

            // Progress bar
            AlenaPrecisionProgressBar(
                progress: state.clampedProgress,
                tint: tintColor(for: state),
                height: 6
            )

            // Bottom row: Status + tok/s + %
            HStack(spacing: 8) {
                Text(state.statusText)
                    .font(.caption2)
                    .foregroundStyle(AlenaWidgetPalette.textSecondary)
                    .lineLimit(1)

                Spacer(minLength: 6)

                if state.tokensPerSec > 0 {
                    Text(formattedTokPerSec(state.tokensPerSec))
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(AlenaWidgetPalette.textPrimary)
                }

                Text(formattedPercent(state.clampedProgress))
                    .font(.caption2.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(tintColor(for: state))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(AlenaWidgetPalette.background)
    }
}

private struct AlenaNodeModelPill: View {
    let nodeName: String
    let modelName: String

    var body: some View {
        HStack(spacing: 4) {
            Text(nodeName)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(AlenaWidgetPalette.accent)
            Text("·")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(AlenaWidgetPalette.textMuted)
            Text(modelName)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(AlenaWidgetPalette.textPrimary)
        }
        .lineLimit(1)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(AlenaWidgetPalette.surface, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(AlenaWidgetPalette.border, lineWidth: 1)
        )
    }
}

private struct AlenaPausedBadge: View {
    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "pause.fill")
                .font(.system(size: 8, weight: .bold))
            Text("PAUSED")
                .font(.system(size: 9, weight: .bold))
                .tracking(0.4)
        }
        .foregroundStyle(AlenaWidgetPalette.paused)
        .padding(.horizontal, 6)
        .padding(.vertical, 2.5)
        .background(AlenaWidgetPalette.paused.opacity(0.16), in: Capsule())
    }
}

private struct AlenaPrecisionProgressBar: View {
    let progress: Double
    let tint: Color
    let height: CGFloat

    var body: some View {
        GeometryReader { proxy in
            let clamped = min(max(progress, 0.0), 1.0)
            let fillWidth = max(proxy.size.width * clamped, clamped > 0 ? height : 0)

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(AlenaWidgetPalette.track)
                Capsule()
                    .fill(tint)
                    .frame(width: fillWidth)
            }
        }
        .frame(height: height)
        .accessibilityValue(formattedPercent(progress))
    }
}

private struct AlenaProgressRing: View {
    let progress: Double
    let tint: Color
    let isPaused: Bool

    var body: some View {
        let clamped = min(max(progress, 0.0), 1.0)
        ZStack {
            Circle()
                .stroke(AlenaWidgetPalette.track, lineWidth: 2.5)
            Circle()
                .trim(from: 0, to: clamped)
                .stroke(
                    tint,
                    style: StrokeStyle(lineWidth: 2.5, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
            if isPaused {
                Image(systemName: "pause.fill")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(AlenaWidgetPalette.paused)
            } else {
                Image(systemName: "cat.fill")
                    .font(.system(size: 7, weight: .semibold))
                    .foregroundStyle(AlenaWidgetPalette.accent)
            }
        }
        .padding(2)
    }
}

private func tintColor(for state: AlenaJobActivityAttributes.ContentState) -> Color {
    state.isPaused ? AlenaWidgetPalette.paused : AlenaWidgetPalette.accent
}

private func iconName(for state: AlenaJobActivityAttributes.ContentState) -> String {
    switch state.jobKind {
    case "RDMA Reasoning":
        return "cpu.fill"
    case "ROGSTER Video":
        return "film.fill"
    case "Media Forge":
        return "sparkles"
    case "Code Agent":
        return "chevron.left.forwardslash.chevron.right"
    case "Multi-Model Race":
        return "flag.checkered"
    default:
        return "cat.fill"
    }
}

private func formattedPercent(_ progress: Double) -> String {
    let percent = Int((min(max(progress, 0.0), 1.0) * 100.0).rounded())
    return "\(percent)%"
}

private func formattedTokPerSec(_ tokPerSec: Double) -> String {
    if tokPerSec >= 100 {
        return String(format: "%.0f tok/s", tokPerSec)
    }
    return String(format: "%.1f tok/s", tokPerSec)
}

#Preview("Lock Screen", as: .content, using: AlenaJobActivityAttributes(
    jobId: "job_preview_01",
    sessionId: "sess_preview_01"
)) {
    AlenaJobLiveActivity()
} contentStates: {
    AlenaJobActivityAttributes.ContentState(
        sessionTitle: "App Sprint: Alena MultiLLM",
        jobKind: "RDMA Reasoning",
        nodeName: "RDMA",
        modelName: "Qwen3 72B",
        progress: 0.68,
        tokensPerSec: 48.4,
        statusText: "Synthesizing council critique...",
        isPaused: false
    )
    AlenaJobActivityAttributes.ContentState(
        sessionTitle: "Hero Loop Render",
        jobKind: "ROGSTER Video",
        nodeName: "ROGSTER",
        modelName: "Wan 2.1",
        progress: 0.42,
        tokensPerSec: 0,
        statusText: "Paused — gaming flag active",
        isPaused: true
    )
}
