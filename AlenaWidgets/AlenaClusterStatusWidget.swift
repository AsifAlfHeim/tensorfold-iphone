import SwiftUI
import WidgetKit

/// Snapshot persisted into the shared App Group `UserDefaults` by the main app.
struct AlenaClusterStatusSnapshot: Codable, Sendable, Equatable {
    static let appGroupIdentifier = "group.com.asifalfheim.tensorfold"
    static let storageKey = "alena.clusterStatusSnapshot"

    var activeSessionCount: Int
    var studioOnline: Bool
    var studioTotalGB: Int
    var studioFreeGB: Int
    var studioModel: String?
    var rdmaOnline: Bool
    var rdmaTotalGB: Int
    var rdmaFreeGB: Int
    var rdmaModel: String?
    var rogsterOnline: Bool
    var rogsterTotalGB: Int
    var rogsterFreeGB: Int
    var rogsterGamingFlag: Bool
    var rogsterModel: String?
    var updatedAt: Date

    static let sample = AlenaClusterStatusSnapshot(
        activeSessionCount: 2,
        studioOnline: true,
        studioTotalGB: 36,
        studioFreeGB: 24,
        studioModel: "Qwen3 32B",
        rdmaOnline: true,
        rdmaTotalGB: 100,
        rdmaFreeGB: 72,
        rdmaModel: "Council 72B",
        rogsterOnline: true,
        rogsterTotalGB: 12,
        rogsterFreeGB: 8,
        rogsterGamingFlag: false,
        rogsterModel: "Media Forge",
        updatedAt: Date()
    )

    static func load() -> AlenaClusterStatusSnapshot {
        if let groupDefaults = UserDefaults(suiteName: appGroupIdentifier),
           let snapshot = decode(from: groupDefaults) {
            return snapshot
        }
        if let snapshot = decode(from: .standard) {
            return snapshot
        }
        return .sample
    }

    private static func decode(from defaults: UserDefaults) -> AlenaClusterStatusSnapshot? {
        guard let data = defaults.data(forKey: storageKey) else {
            return nil
        }

        let isoDecoder = JSONDecoder()
        isoDecoder.dateDecodingStrategy = .iso8601
        if let decoded = try? isoDecoder.decode(AlenaClusterStatusSnapshot.self, from: data) {
            return decoded
        }

        return try? JSONDecoder().decode(AlenaClusterStatusSnapshot.self, from: data)
    }

    var totalMemoryGB: Int {
        studioTotalGB + rdmaTotalGB + rogsterTotalGB
    }
}

struct AlenaClusterStatusEntry: TimelineEntry {
    let date: Date
    let snapshot: AlenaClusterStatusSnapshot
}

struct AlenaClusterStatusProvider: TimelineProvider {
    func placeholder(in context: Context) -> AlenaClusterStatusEntry {
        AlenaClusterStatusEntry(date: Date(), snapshot: .sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (AlenaClusterStatusEntry) -> Void) {
        let snapshot = context.isPreview ? AlenaClusterStatusSnapshot.sample : AlenaClusterStatusSnapshot.load()
        completion(AlenaClusterStatusEntry(date: Date(), snapshot: snapshot))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<AlenaClusterStatusEntry>) -> Void) {
        let now = Date()
        let entry = AlenaClusterStatusEntry(date: now, snapshot: .load())
        let nextRefresh = Calendar.current.date(byAdding: .minute, value: 5, to: now) ?? now.addingTimeInterval(300)
        completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
    }
}

struct AlenaClusterStatusWidget: Widget {
    static let kind = "AlenaClusterStatusWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: AlenaClusterStatusProvider()) { entry in
            AlenaClusterStatusWidgetView(entry: entry)
                .containerBackground(for: .widget) {
                    AlenaWidgetPalette.background
                }
        }
        .configurationDisplayName("Alena Cluster")
        .description("Live Studio 36GB, RDMA 100GB, ROGSTER 12GB, and active session status.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct AlenaClusterStatusWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: AlenaClusterStatusEntry

    var body: some View {
        switch family {
        case .systemMedium:
            AlenaClusterMediumView(snapshot: entry.snapshot)
        default:
            AlenaClusterSmallView(snapshot: entry.snapshot)
        }
    }
}

private struct AlenaClusterSmallView: View {
    let snapshot: AlenaClusterStatusSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 5) {
                Image(systemName: "cat.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AlenaWidgetPalette.accent)
                Text("Alena")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(AlenaWidgetPalette.textPrimary)
                Spacer(minLength: 2)
                AlenaSessionCountPill(count: snapshot.activeSessionCount, compact: true)
            }

            VStack(spacing: 7) {
                AlenaCompactNodeRow(
                    name: "Studio",
                    capacityGB: snapshot.studioTotalGB,
                    online: snapshot.studioOnline,
                    isGaming: false
                )
                AlenaCompactNodeRow(
                    name: "RDMA",
                    capacityGB: snapshot.rdmaTotalGB,
                    online: snapshot.rdmaOnline,
                    isGaming: false
                )
                AlenaCompactNodeRow(
                    name: "ROGSTER",
                    capacityGB: snapshot.rogsterTotalGB,
                    online: snapshot.rogsterOnline,
                    isGaming: snapshot.rogsterGamingFlag
                )
            }

            Spacer(minLength: 0)

            HStack {
                Text("MultiLLM")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(AlenaWidgetPalette.textMuted)
                Spacer()
                Text("\(snapshot.totalMemoryGB)GB")
                    .font(.system(size: 9, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(AlenaWidgetPalette.textSecondary)
            }
        }
        .padding(2)
    }
}

private struct AlenaClusterMediumView: View {
    let snapshot: AlenaClusterStatusSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "cat.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AlenaWidgetPalette.accent)
                Text("Alena: MultiLLM")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(AlenaWidgetPalette.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 6)
                AlenaSessionCountPill(count: snapshot.activeSessionCount, compact: false)
            }

            HStack(spacing: 8) {
                AlenaNodeTile(
                    name: "Studio",
                    subtitle: "Unified",
                    icon: "desktopcomputer",
                    totalGB: snapshot.studioTotalGB,
                    freeGB: snapshot.studioFreeGB,
                    online: snapshot.studioOnline,
                    isGaming: false,
                    modelName: snapshot.studioModel
                )
                AlenaNodeTile(
                    name: "RDMA",
                    subtitle: "TB5 Peer",
                    icon: "server.rack",
                    totalGB: snapshot.rdmaTotalGB,
                    freeGB: snapshot.rdmaFreeGB,
                    online: snapshot.rdmaOnline,
                    isGaming: false,
                    modelName: snapshot.rdmaModel
                )
                AlenaNodeTile(
                    name: "ROGSTER",
                    subtitle: "RTX 4070S",
                    icon: "pc",
                    totalGB: snapshot.rogsterTotalGB,
                    freeGB: snapshot.rogsterFreeGB,
                    online: snapshot.rogsterOnline,
                    isGaming: snapshot.rogsterGamingFlag,
                    modelName: snapshot.rogsterModel
                )
            }

            HStack {
                Text("\(snapshot.totalMemoryGB)GB cluster pool")
                    .font(.system(size: 10, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(AlenaWidgetPalette.textMuted)
                Spacer()
                Text(snapshot.updatedAt, style: .relative)
                    .font(.system(size: 10, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(AlenaWidgetPalette.textMuted)
                    .lineLimit(1)
            }
        }
        .padding(2)
    }
}

private struct AlenaSessionCountPill: View {
    let count: Int
    let compact: Bool

    var body: some View {
        let isActive = count > 0
        HStack(spacing: 4) {
            Circle()
                .fill(isActive ? AlenaWidgetPalette.accent : AlenaWidgetPalette.textMuted)
                .frame(width: 5, height: 5)
            Text(compact ? "\(count)" : "\(count) active")
                .font(.system(size: 10, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(isActive ? AlenaWidgetPalette.accent : AlenaWidgetPalette.textSecondary)
        }
        .padding(.horizontal, compact ? 6 : 8)
        .padding(.vertical, 3)
        .background(
            isActive ? AlenaWidgetPalette.accentSoft : AlenaWidgetPalette.surface,
            in: Capsule()
        )
    }
}

private struct AlenaCompactNodeRow: View {
    let name: String
    let capacityGB: Int
    let online: Bool
    let isGaming: Bool

    private var statusColor: Color {
        if !online { return AlenaWidgetPalette.textMuted }
        return isGaming ? AlenaWidgetPalette.paused : AlenaWidgetPalette.online
    }

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(statusColor)
                .frame(width: 6, height: 6)
            Text(name)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(AlenaWidgetPalette.textPrimary)
                .lineLimit(1)
            Spacer(minLength: 2)
            Text("\(capacityGB)GB")
                .font(.caption2.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(AlenaWidgetPalette.textSecondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(AlenaWidgetPalette.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct AlenaNodeTile: View {
    let name: String
    let subtitle: String
    let icon: String
    let totalGB: Int
    let freeGB: Int
    let online: Bool
    let isGaming: Bool
    let modelName: String?

    private var statusColor: Color {
        if !online { return AlenaWidgetPalette.textMuted }
        return isGaming ? AlenaWidgetPalette.paused : AlenaWidgetPalette.online
    }

    private var usedFraction: Double {
        guard totalGB > 0, online else { return 0 }
        let clampedFree = min(max(freeGB, 0), totalGB)
        return Double(totalGB - clampedFree) / Double(totalGB)
    }

    private var footerLabel: String {
        if !online { return "Offline" }
        if isGaming { return "Gaming" }
        return modelName ?? "Idle"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(AlenaWidgetPalette.accent)
                Spacer(minLength: 2)
                Circle()
                    .fill(statusColor)
                    .frame(width: 6, height: 6)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(AlenaWidgetPalette.textPrimary)
                    .lineLimit(1)
                Text("\(totalGB)GB \(subtitle)")
                    .font(.system(size: 9, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(AlenaWidgetPalette.textSecondary)
                    .lineLimit(1)
            }

            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(AlenaWidgetPalette.track)
                    Capsule()
                        .fill(isGaming ? AlenaWidgetPalette.paused : AlenaWidgetPalette.accent)
                        .frame(width: max(proxy.size.width * usedFraction, usedFraction > 0 ? 4 : 0))
                }
            }
            .frame(height: 4)

            Text(footerLabel)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(isGaming ? AlenaWidgetPalette.paused : AlenaWidgetPalette.textMuted)
                .lineLimit(1)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AlenaWidgetPalette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(AlenaWidgetPalette.border, lineWidth: 1)
        )
    }
}

#Preview("Small", as: .systemSmall) {
    AlenaClusterStatusWidget()
} timeline: {
    AlenaClusterStatusEntry(date: .now, snapshot: .sample)
}

#Preview("Medium", as: .systemMedium) {
    AlenaClusterStatusWidget()
} timeline: {
    AlenaClusterStatusEntry(date: .now, snapshot: .sample)
}
