#if canImport(SwiftUI)
import SwiftUI
#if canImport(Charts)
import Charts
#endif

/// Fleet Manager Overview dashboard: KPI tiles, 7-day Burn Chart (Swift Charts), Usage Pacer bars with
/// weekly reset countdown & usage deep links, mini node graph preview, active alert summary, and Desk Mode trigger.
struct FleetOverviewView: View {
    @ObservedObject var fm: FleetManagerViewModel
    @EnvironmentObject private var layout: LayoutCoordinator
    @Environment(\.openURL) private var openURL

    var body: some View {
        Group {
            switch layout.posture {
            case .tabletop:
                tabletopLayout
            case .landscape:
                landscapeLayout
            case .portrait:
                portraitLayout
            case .compact:
                compactLayout
            }
        }
        .monospacedDigit()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.fm.overview")
    }

    // MARK: - Posture Layouts

    private var compactLayout: some View {
        VStack(spacing: 12) {
            headerBar
            kpiGrid(columns: 1)
            burnChartCard(height: 180)
            pacerSection
            miniTopologyCard(height: 150)
            alertSummaryCard
            deskModeButton
        }
    }

    private var portraitLayout: some View {
        VStack(spacing: 12) {
            headerBar
            kpiGrid(columns: 2)
            burnChartCard(height: 210)
            pacerSection
            AdaptivePairGrid(items: [0, 1], columns: 2) { idx in
                if idx == 0 {
                    miniTopologyCard(height: 165)
                } else {
                    alertSummaryCard
                }
            }
            deskModeButton
        }
    }

    private var landscapeLayout: some View {
        VStack(spacing: 12) {
            headerBar
            kpiGrid(columns: 3)
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 12) {
                    burnChartCard(height: 220)
                    pacerSection
                }
                .frame(maxWidth: .infinity)

                VStack(spacing: 12) {
                    miniTopologyCard(height: 190)
                    alertSummaryCard
                    deskModeButton
                }
                .frame(maxWidth: 340)
            }
        }
    }

    private var tabletopLayout: some View {
        VStack(spacing: 10) {
            // Top half: Burn chart + KPIs
            HStack(alignment: .top, spacing: 12) {
                burnChartCard(height: 155)
                    .frame(maxWidth: .infinity)
                VStack(spacing: 8) {
                    kpiGrid(columns: 2)
                }
                .frame(maxWidth: 320)
            }
            .accessibilityIdentifier("alena.fm.overview.tabletop.top")

            Rectangle().fill(Alena.hairline).frame(height: 1)

            // Bottom half: Quick navigation & actions
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    SectionTitle(text: "Quick Navigation", trailing: fm.snapshot.relayStatus.uppercased())
                    deskModeButtonCompact
                }
                InsetHScroll(spacing: 8) {
                    ForEach(FleetSection.allCases) { section in
                        let selected = fm.selectedSection == section
                        Button {
                            fm.selectedSection = section
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: section.systemImage)
                                Text(section.title)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(selected ? Color.black : Alena.text)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 36)
                            .background(Capsule().fill(selected ? Alena.cyan : Alena.cardRaised))
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("alena.fm.overview.quicknav.\(section.rawValue)")
                    }
                }
                HStack(spacing: 10) {
                    alertSummaryCompact
                    pacerSummaryCompact
                }
            }
            .alenaCard()
            .accessibilityIdentifier("alena.fm.overview.tabletop.bottom")
        }
    }

    // MARK: - Header & KPIs

    private var headerBar: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Fleet Overview")
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .foregroundStyle(Alena.text)
                    .lineLimit(1)
                Text("Updated \(fm.snapshot.generatedAt.shortClock)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Alena.textDim)
            }
            Spacer(minLength: 8)
            Badge(
                text: fm.snapshot.relayConfigured ? fm.snapshot.relayStatus : "Local Demo",
                color: fm.snapshot.relayConfigured ? Alena.green : Alena.amber,
                filled: false
            )
            .accessibilityIdentifier("alena.fm.overview.relayBadge")
            deskModeButtonCompact
        }
    }

    private struct KPITileData: Identifiable {
        let id: String
        let title: String
        let value: String
        let detail: String
        let color: Color
        let section: FleetSection
    }

    private var kpiItems: [KPITileData] {
        let totalBurn = fm.snapshot.burnHistory.reduce(0.0) { $0 + $1.costUSD }
        let totalUnits = fm.snapshot.burnHistory.reduce(0.0) { $0 + $1.units }
        let runningLanes = fm.snapshot.lanes.filter { $0.status == .running }.count
        let totalLanes = fm.snapshot.lanes.count
        let onlineNodes = fm.snapshot.topology.nodes.filter { $0.status == "online" }.count
        let totalNodes = fm.snapshot.topology.nodes.count
        let activeAlerts = fm.snapshot.alerts.filter { $0.state == .active }
        let criticalAlerts = activeAlerts.filter { $0.severity == .critical }.count

        return [
            KPITileData(
                id: "burn",
                title: "7-Day Burn",
                value: String(format: "$%.2f", totalBurn),
                detail: String(format: "%.0f units across %dd", totalUnits, fm.snapshot.burnHistory.count),
                color: Alena.cyan,
                section: .aiFleet
            ),
            KPITileData(
                id: "lanes",
                title: "Coding Lanes",
                value: "\(runningLanes)/\(totalLanes)",
                detail: runningLanes > 0 ? "\(runningLanes) active right now" : "All lanes idle",
                color: runningLanes > 0 ? Alena.green : Alena.textMuted,
                section: .lanes
            ),
            KPITileData(
                id: "nodes",
                title: "Fleet Nodes",
                value: "\(onlineNodes)/\(totalNodes)",
                detail: "\(fm.snapshot.services.filter { $0.status == "healthy" }.count) services healthy",
                color: onlineNodes > 0 ? Alena.green : Alena.red,
                section: .topology
            ),
            KPITileData(
                id: "alerts",
                title: "Active Alerts",
                value: "\(activeAlerts.count)",
                detail: criticalAlerts > 0 ? "\(criticalAlerts) critical" : "No critical alerts",
                color: criticalAlerts > 0 ? Alena.red : (activeAlerts.isEmpty ? Alena.green : Alena.amber),
                section: .alerts
            )
        ]
    }

    private func kpiGrid(columns: Int) -> some View {
        AdaptivePairGrid(items: kpiItems, columns: columns) { item in
            Button {
                fm.selectedSection = item.section
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title)
                        .font(.caption.weight(.semibold))
                        .textCase(.uppercase)
                        .tracking(0.8)
                        .foregroundStyle(Alena.textMuted)
                        .lineLimit(1)
                    Text(item.value)
                        .font(.system(size: 24, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(item.color)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(item.detail)
                        .font(.caption2)
                        .foregroundStyle(Alena.textDim)
                        .lineLimit(1)
                }
                .alenaCard(tint: item.id == "alerts" && item.color == Alena.red ? Alena.red : nil)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("alena.fm.overview.kpi.\(item.id)")
        }
    }

    // MARK: - 7-Day Burn Chart (Swift Charts)

    private func burnChartCard(height: CGFloat) -> some View {
        let points = fm.snapshot.burnHistory
        let total = points.reduce(0.0) { $0 + $1.costUSD }
        return VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "7-Day Burn", trailing: String(format: "$%.2f total", total))
            if points.isEmpty {
                EmptyState(icon: "chart.bar", title: "No burn history", detail: "Usage telemetry will appear after the first sync.")
            } else {
                #if canImport(Charts)
                Chart(points) { point in
                    BarMark(
                        x: .value("Date", shortDateLabel(point.date)),
                        y: .value("Cost", point.costUSD)
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Alena.cyan, Alena.violet.opacity(0.75)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .cornerRadius(5)

                    LineMark(
                        x: .value("Date", shortDateLabel(point.date)),
                        y: .value("Cost", point.costUSD)
                    )
                    .foregroundStyle(Alena.amber)
                    .lineStyle(StrokeStyle(lineWidth: 2))
                    .interpolationMethod(.catmullRom)
                }
                .chartYAxis {
                    AxisMarks(position: .leading) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                            .foregroundStyle(Alena.hairline)
                        AxisValueLabel {
                            if let usd = value.as(Double.self) {
                                Text(String(format: "$%.0f", usd))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(Alena.textDim)
                            }
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks { value in
                        AxisValueLabel {
                            if let label = value.as(String.self) {
                                Text(label)
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(Alena.textMuted)
                            }
                        }
                    }
                }
                .frame(height: height)
                #else
                fallbackBurnBars(points: points, height: height)
                #endif
            }
        }
        .alenaCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.fm.overview.burnChart")
    }

    private func fallbackBurnBars(points: [FleetBurnPoint], height: CGFloat) -> some View {
        let maxCost = max(1.0, points.map(\.costUSD).max() ?? 1.0)
        return HStack(alignment: .bottom, spacing: 8) {
            ForEach(points) { pt in
                VStack(spacing: 4) {
                    Spacer(minLength: 0)
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Alena.cyan)
                        .frame(height: max(8, CGFloat(pt.costUSD / maxCost) * (height - 28)))
                    Text(shortDateLabel(pt.date))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Alena.textMuted)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(height: height)
    }

    private func shortDateLabel(_ raw: String) -> String {
        let parts = raw.split(separator: "-")
        if parts.count == 3 {
            return "\(parts[1])/\(parts[2])"
        }
        return String(raw.suffix(5))
    }

    // MARK: - Usage Pacer Bars

    private var pacerSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Usage Pacer", trailing: "\(fm.snapshot.pacers.count) accounts")
            if fm.snapshot.pacers.isEmpty {
                EmptyState(icon: "gauge.with.needle", title: "No pacer accounts", detail: "Connect AI accounts to monitor weekly pace.")
            } else {
                ForEach(fm.snapshot.pacers) { pacer in
                    pacerRow(pacer)
                }
            }
        }
        .alenaCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.fm.overview.pacers")
    }

    private func pacerRow(_ pacer: FleetAccountPacer) -> some View {
        let color = paceColor(pacer.status)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(pacer.displayName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Alena.text)
                        .lineLimit(1)
                    Text("\(pacer.provider) · Proj \(Int(pacer.projectedEndPct.rounded()))%")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Alena.textMuted)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                Badge(text: paceLabel(pacer.status), color: color, filled: pacer.status == .critical)
            }

            // Dual bar showing usedPct and expectedPct tick marker
            GeometryReader { geo in
                let w = max(1, geo.size.width)
                let usedFrac = min(1.0, max(0.0, pacer.usedPct / 100.0))
                let expFrac = min(1.0, max(0.0, pacer.expectedPct / 100.0))
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.08))
                    Capsule()
                        .fill(color)
                        .frame(width: max(4, w * CGFloat(usedFrac)))
                    Rectangle()
                        .fill(Alena.text)
                        .frame(width: 2, height: 12)
                        .offset(x: max(0, min(w - 2, w * CGFloat(expFrac) - 1)))
                }
            }
            .frame(height: 12)

            HStack(spacing: 8) {
                Text(String(format: "Used %.0f%% vs %.0f%% (%+.0f%%)", pacer.usedPct, pacer.expectedPct, pacer.deltaPct))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(Alena.textMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                if let hrs = pacer.hoursUntilReset {
                    Text("Resets in \(formatResetHours(hrs))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Alena.textDim)
                        .lineLimit(1)
                }
                if let rawURL = pacer.usageURL, let url = URL(string: rawURL) {
                    Button {
                        handlePacerTap(pacer: pacer, url: url)
                    } label: {
                        HStack(spacing: 3) {
                            Text("Usage")
                            Image(systemName: "arrow.up.right.square")
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Alena.cyan)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("alena.fm.overview.pacer.link.\(pacer.accountID)")
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Alena.cardRaised))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.fm.overview.pacer.\(pacer.accountID)")
    }

    private func handlePacerTap(pacer: FleetAccountPacer, url: URL) {
        switch fm.snapshot.settings.accountTapAction {
        case .usageURL, .preferApp:
            openURL(url)
        case .details:
            fm.selectedSection = .aiFleet
        }
    }

    private func paceColor(_ status: PaceStatus) -> Color {
        switch status {
        case .under: return Alena.green
        case .onTrack: return Alena.cyan
        case .hot: return Alena.amber
        case .critical: return Alena.red
        }
    }

    private func paceLabel(_ status: PaceStatus) -> String {
        switch status {
        case .under: return "Under"
        case .onTrack: return "On Track"
        case .hot: return "Hot"
        case .critical: return "Critical"
        }
    }

    private func formatResetHours(_ hours: Double) -> String {
        let clamped = max(0, Int(hours.rounded()))
        let days = clamped / 24
        let remHours = clamped % 24
        if days > 0 { return "\(days)d \(remHours)h" }
        return "\(remHours)h"
    }

    // MARK: - Mini Node Graph Preview

    private func miniTopologyCard(height: CGFloat) -> some View {
        Button {
            fm.selectedSection = .topology
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(text: "Topology Map", trailing: "\(fm.snapshot.topology.nodes.count) nodes")
                Canvas { context, size in
                    let nodes = fm.snapshot.topology.nodes
                    let nodeByID = Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                    let pad: CGFloat = 24
                    let w = max(1, size.width - pad * 2)
                    let h = max(1, size.height - pad * 2)

                    func point(for node: TopologyNode) -> CGPoint {
                        let nx = min(1, max(0, node.x))
                        let ny = min(1, max(0, node.y))
                        return CGPoint(x: pad + CGFloat(nx) * w, y: pad + CGFloat(ny) * h)
                    }

                    // Links
                    for link in fm.snapshot.topology.links {
                        guard let from = nodeByID[link.fromID], let to = nodeByID[link.toID] else { continue }
                        var path = Path()
                        path.move(to: point(for: from))
                        path.addLine(to: point(for: to))
                        let linkColor: Color = link.kind == "tb5_rdma" ? Alena.cyan : (link.status == "active" ? Alena.green.opacity(0.65) : Alena.textDim.opacity(0.45))
                        let style = link.status == "active" ? StrokeStyle(lineWidth: link.kind == "tb5_rdma" ? 2.5 : 1.5) : StrokeStyle(lineWidth: 1, dash: [4, 4])
                        context.stroke(path, with: .color(linkColor), style: style)
                    }

                    // Nodes
                    for node in nodes {
                        let pt = point(for: node)
                        let r: CGFloat = node.role == "leader" ? 11 : 8
                        let rect = CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2)
                        let nodeColor = topologyNodeColor(node)
                        context.fill(Path(ellipseIn: rect), with: .color(nodeColor.opacity(0.25)))
                        context.stroke(Path(ellipseIn: rect), with: .color(nodeColor), lineWidth: 2)
                    }
                }
                .frame(height: height)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Alena.cardRaised))

                HStack {
                    Text("Tap to inspect TB5 RDMA & relay topology")
                        .font(.caption2)
                        .foregroundStyle(Alena.textDim)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption2)
                        .foregroundStyle(Alena.cyan)
                }
            }
            .alenaCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("alena.fm.overview.miniTopology")
    }

    private func topologyNodeColor(_ node: TopologyNode) -> Color {
        switch node.role {
        case "leader": return Alena.green
        case "gaming": return Alena.violet
        case "relay": return Alena.cyan
        case "optional_standby": return Alena.textMuted
        case "down": return Alena.red
        default: return node.status == "online" ? Alena.cyan : Alena.amber
        }
    }

    // MARK: - Active Alerts Summary

    private var alertSummaryCard: some View {
        let active = fm.snapshot.alerts.filter { $0.state == .active }
        let hasCritical = active.contains { $0.severity == .critical }
        return VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: "Active Alerts", trailing: "\(active.count) open")
            if active.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.shield.fill").foregroundStyle(Alena.green)
                    Text("All systems nominal. No active alerts.")
                        .font(.footnote)
                        .foregroundStyle(Alena.textMuted)
                }
                .padding(.vertical, 6)
            } else {
                ForEach(active.prefix(3)) { alert in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(alert.severity == .critical ? Alena.red : (alert.severity == .warning ? Alena.amber : Alena.cyan))
                            .frame(width: 8, height: 8)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(alert.title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Alena.text)
                                .lineLimit(1)
                            Text(alert.source)
                                .font(.caption2)
                                .foregroundStyle(Alena.textDim)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Badge(
                            text: alert.severity.rawValue,
                            color: alert.severity == .critical ? Alena.red : (alert.severity == .warning ? Alena.amber : Alena.cyan)
                        )
                    }
                }
            }
            Button {
                fm.selectedSection = .alerts
            } label: {
                HStack {
                    Text(active.isEmpty ? "View Alert History" : "Triage Alerts")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Image(systemName: "arrow.right")
                        .font(.caption2)
                }
                .foregroundStyle(Alena.cyan)
                .padding(.top, 4)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("alena.fm.overview.openAlerts")
        }
        .alenaCard(tint: hasCritical ? Alena.red : nil)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.fm.overview.alerts")
    }

    // MARK: - Desk Mode & Tabletop Compact Helpers

    private var deskModeButton: some View {
        Button {
            fm.showDeskMode = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "display.2")
                Text("Launch Starship Desk Mode")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.caption)
            }
            .foregroundStyle(Color.black)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(LinearGradient(colors: [Alena.cyan, Alena.violet], startPoint: .leading, endPoint: .trailing))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("alena.fm.overview.deskMode")
    }

    private var deskModeButtonCompact: some View {
        Button {
            fm.showDeskMode = true
        } label: {
            Label("Desk Mode", systemImage: "display.2")
                .font(.caption.weight(.bold))
                .foregroundStyle(Color.black)
                .padding(.horizontal, 10)
                .frame(minHeight: 32)
                .background(Capsule().fill(Alena.cyan))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("alena.fm.overview.deskModeCompact")
    }

    private var alertSummaryCompact: some View {
        let activeCount = fm.snapshot.alerts.filter { $0.state == .active }.count
        return Button {
            fm.selectedSection = .alerts
        } label: {
            HStack(spacing: 6) {
                Image(systemName: activeCount > 0 ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(activeCount > 0 ? Alena.amber : Alena.green)
                Text("\(activeCount) Active Alerts")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Alena.text)
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Alena.cardRaised))
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
    }

    private var pacerSummaryCompact: some View {
        let hotCount = fm.snapshot.pacers.filter { $0.status == .hot || $0.status == .critical }.count
        return Button {
            fm.selectedSection = .aiFleet
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "gauge.with.needle")
                    .foregroundStyle(hotCount > 0 ? Alena.amber : Alena.cyan)
                Text(hotCount > 0 ? "\(hotCount) Hot Pacers" : "Pacers On Track")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Alena.text)
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Alena.cardRaised))
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
    }
}
#endif
