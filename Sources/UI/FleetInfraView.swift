#if canImport(SwiftUI)
import SwiftUI

// MARK: - 1. FleetTopologyView

/// Interactive SwiftUI Canvas topology map of Mac Studio leader, PROLED optional standby, ROGSTER AI/Gaming,
/// TB5 RDMA link with Gbps/latency telemetry, Tailscale mesh, and Fly HTTPS relay.
struct FleetTopologyView: View {
    @ObservedObject var fm: FleetManagerViewModel
    @EnvironmentObject private var layout: LayoutCoordinator
    @State private var selectedNodeID: String? = nil

    private var selectedNode: TopologyNode? {
        if let id = selectedNodeID, let hit = fm.snapshot.topology.nodes.first(where: { $0.id == id }) {
            return hit
        }
        return fm.snapshot.topology.nodes.first(where: { $0.role == "leader" }) ?? fm.snapshot.topology.nodes.first
    }

    var body: some View {
        Group {
            switch layout.posture {
            case .landscape:
                landscapeLayout
            case .tabletop:
                tabletopLayout
            case .portrait:
                portraitLayout
            case .compact:
                compactLayout
            }
        }
        .monospacedDigit()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.fm.topology")
    }

    private var compactLayout: some View {
        VStack(spacing: 12) {
            topologyCanvasCard(height: 250)
            if let node = selectedNode {
                nodeDetailCard(node)
            }
            linksListCard
        }
    }

    private var portraitLayout: some View {
        VStack(spacing: 12) {
            topologyCanvasCard(height: 290)
            AdaptivePairGrid(items: [0, 1], columns: 2) { idx in
                if idx == 0 {
                    if let node = selectedNode {
                        nodeDetailCard(node)
                    } else {
                        EmptyState(icon: "network", title: "No nodes")
                    }
                } else {
                    linksListCard
                }
            }
        }
    }

    private var landscapeLayout: some View {
        HStack(alignment: .top, spacing: 12) {
            topologyCanvasCard(height: 390)
                .frame(maxWidth: .infinity)
            VStack(spacing: 12) {
                if let node = selectedNode {
                    nodeDetailCard(node)
                }
                linksListCard
            }
            .frame(width: 340)
        }
    }

    private var tabletopLayout: some View {
        VStack(spacing: 10) {
            topologyCanvasCard(height: 185)
                .accessibilityIdentifier("alena.fm.topology.tabletop.top")

            Rectangle().fill(Alena.hairline).frame(height: 1)

            VStack(alignment: .leading, spacing: 8) {
                InsetHScroll(spacing: 6) {
                    ForEach(fm.snapshot.topology.nodes) { node in
                        let sel = selectedNode?.id == node.id
                        Button {
                            selectedNodeID = node.id
                        } label: {
                            HStack(spacing: 5) {
                                Circle().fill(nodeColor(node)).frame(width: 7, height: 7)
                                Text(node.label).font(.caption.weight(.semibold)).lineLimit(1)
                            }
                            .foregroundStyle(sel ? Color.black : Alena.text)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 34)
                            .background(Capsule().fill(sel ? Alena.cyan : Alena.cardRaised))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("alena.fm.topology.nodeChip.\(node.id)")
                    }
                }
                if let node = selectedNode {
                    HStack(spacing: 10) {
                        Text("\(node.label) · \(node.host)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Alena.text)
                            .lineLimit(1)
                        Spacer()
                        Badge(text: node.role.replacingOccurrences(of: "_", with: " "), color: nodeColor(node))
                        if let cpu = node.cpuPct {
                            Text("CPU \(Int(cpu))%").font(.caption2.monospacedDigit()).foregroundStyle(Alena.cyan)
                        }
                        if let ram = node.ramPct {
                            Text("RAM \(Int(ram))%").font(.caption2.monospacedDigit()).foregroundStyle(Alena.violet)
                        }
                    }
                }
            }
            .alenaCard()
            .accessibilityIdentifier("alena.fm.topology.tabletop.bottom")
        }
    }

    private func topologyCanvasCard(height: CGFloat) -> some View {
        let topology = fm.snapshot.topology
        return VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: "Fleet Topology", trailing: "\(topology.nodes.count) nodes · \(topology.links.count) links")
            GeometryReader { geo in
                let pad: CGFloat = 46
                let w = max(1, geo.size.width - pad * 2)
                let h = max(1, geo.size.height - pad * 2)

                let pt: (TopologyNode) -> CGPoint = { node in
                    CGPoint(
                        x: pad + CGFloat(min(1, max(0, node.x))) * w,
                        y: pad + CGFloat(min(1, max(0, node.y))) * h
                    )
                }

                let nodeByID = Dictionary(topology.nodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

                Canvas { context, size in
                    // Subtle grid background
                    let gridStep: CGFloat = 32
                    var grid = Path()
                    var gx: CGFloat = gridStep
                    while gx < size.width {
                        grid.move(to: CGPoint(x: gx, y: 0))
                        grid.addLine(to: CGPoint(x: gx, y: size.height))
                        gx += gridStep
                    }
                    var gy: CGFloat = gridStep
                    while gy < size.height {
                        grid.move(to: CGPoint(x: 0, y: gy))
                        grid.addLine(to: CGPoint(x: size.width, y: gy))
                        gy += gridStep
                    }
                    context.stroke(grid, with: .color(Color.white.opacity(0.03)), lineWidth: 1)

                    // Links
                    for link in topology.links {
                        guard let from = nodeByID[link.fromID], let to = nodeByID[link.toID] else { continue }
                        let p1 = pt(from)
                        let p2 = pt(to)
                        var path = Path()
                        path.move(to: p1)
                        path.addLine(to: p2)

                        let color = linkColor(link)
                        let isTB5 = link.kind == "tb5_rdma"
                        let isDashed = link.status != "active" || link.kind == "https_relay"
                        let style = StrokeStyle(lineWidth: isTB5 ? 3.5 : 2.0, dash: isDashed ? [6, 5] : [])
                        context.stroke(path, with: .color(color), style: style)

                        // Midpoint telemetry label
                        let mid = CGPoint(x: (p1.x + p2.x) / 2, y: (p1.y + p2.y) / 2)
                        let metricLabel: String = {
                            if let gbps = link.bandwidthGbps, let ms = link.latencyMs {
                                return String(format: "%.0fGbps · %.1fms", gbps, ms)
                            } else if let gbps = link.bandwidthGbps {
                                return String(format: "%.0fGbps", gbps)
                            } else if let ms = link.latencyMs {
                                return String(format: "%.1fms", ms)
                            }
                            return link.label
                        }()
                        let pillW: CGFloat = min(116, CGFloat(metricLabel.count) * 6.2 + 12)
                        let pillRect = CGRect(x: mid.x - pillW / 2, y: mid.y - 9, width: pillW, height: 18)
                        context.fill(Path(roundedRect: pillRect, cornerRadius: 6), with: .color(Alena.bg.opacity(0.9)))
                        context.stroke(Path(roundedRect: pillRect, cornerRadius: 6), with: .color(color.opacity(0.6)), lineWidth: 1)
                        context.draw(
                            Text(metricLabel).font(.system(size: 9, weight: .semibold).monospacedDigit()).foregroundStyle(color),
                            at: mid
                        )
                    }

                    // Nodes
                    for node in topology.nodes {
                        let center = pt(node)
                        let isSelected = selectedNode?.id == node.id
                        let color = nodeColor(node)
                        let radius: CGFloat = node.role == "leader" ? 24 : 20
                        let circleRect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)

                        if isSelected {
                            let haloRect = circleRect.insetBy(dx: -6, dy: -6)
                            context.stroke(Path(ellipseIn: haloRect), with: .color(Alena.cyan.opacity(0.7)), lineWidth: 2)
                        }

                        context.fill(Path(ellipseIn: circleRect), with: .color(Alena.card))
                        let borderStyle = node.role == "optional_standby" ? StrokeStyle(lineWidth: 2, dash: [4, 3]) : StrokeStyle(lineWidth: 2.5)
                        context.stroke(Path(ellipseIn: circleRect), with: .color(color), style: borderStyle)

                        // Role glyph text
                        let shortTag = nodeShortGlyph(node)
                        context.draw(
                            Text(shortTag).font(.system(size: 10, weight: .heavy, design: .rounded)).foregroundStyle(color),
                            at: center
                        )

                        // Label underneath
                        context.draw(
                            Text(node.label).font(.system(size: 11, weight: .bold)).foregroundStyle(Alena.text),
                            at: CGPoint(x: center.x, y: center.y + radius + 12)
                        )
                    }
                }
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Alena.cardRaised))
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onEnded { value in
                            let tap = value.location
                            var best: TopologyNode? = nil
                            var bestDist: CGFloat = 54
                            for node in topology.nodes {
                                let d = hypot(pt(node).x - tap.x, pt(node).y - tap.y)
                                if d < bestDist {
                                    bestDist = d
                                    best = node
                                }
                            }
                            if let hit = best {
                                selectedNodeID = hit.id
                            }
                        }
                )
            }
            .frame(height: height)
        }
        .alenaCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.fm.topology.canvas")
    }

    private func nodeDetailCard(_ node: TopologyNode) -> some View {
        let color = nodeColor(node)
        return VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: "Selected Node", trailing: node.host)
            HStack {
                Text(node.label).font(.headline).foregroundStyle(Alena.text)
                Spacer()
                Badge(text: node.status, color: color, filled: node.role == "leader")
            }
            if !node.badges.isEmpty {
                AlenaFlowLayout(spacing: 6) {
                    ForEach(node.badges, id: \.self) { b in
                        Badge(text: b, color: Alena.cyan)
                    }
                }
            }
            if let cpu = node.cpuPct {
                gaugeRow("CPU", cpu / 100.0, "\(Int(cpu))%", cpu > 85 ? Alena.red : Alena.cyan)
            }
            if let ram = node.ramPct {
                gaugeRow("RAM", ram / 100.0, "\(Int(ram))%", ram > 90 ? Alena.red : Alena.violet)
            }
            if let gpu = node.gpuPct {
                gaugeRow("GPU", gpu / 100.0, "\(Int(gpu))%", gpu > 90 ? Alena.amber : Alena.green)
            }
        }
        .alenaCard(tint: color)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.fm.topology.inspector")
    }

    private var linksListCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: "Interconnects", trailing: "\(fm.snapshot.topology.links.count) links")
            ForEach(fm.snapshot.topology.links) { link in
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(link.label)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Alena.text)
                            .lineLimit(1)
                        Text("\(link.fromID) ↔ \(link.toID) · \(link.kind.replacingOccurrences(of: "_", with: " ").uppercased())")
                            .font(.caption2)
                            .foregroundStyle(Alena.textDim)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    VStack(alignment: .trailing, spacing: 2) {
                        Badge(text: link.status, color: linkColor(link))
                        if let gbps = link.bandwidthGbps {
                            Text(String(format: "%.0f Gbps%@", gbps, link.latencyMs.map { String(format: " · %.1fms", $0) } ?? ""))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(Alena.textMuted)
                        } else if let ms = link.latencyMs {
                            Text(String(format: "%.1f ms", ms))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(Alena.textMuted)
                        }
                    }
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Alena.cardRaised))
                .accessibilityIdentifier("alena.fm.topology.link.\(link.id)")
            }
        }
        .alenaCard()
    }

    private func gaugeRow(_ name: String, _ fraction: Double, _ value: String, _ color: Color) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(name).font(.caption).foregroundStyle(Alena.textMuted)
                Spacer()
                Text(value).font(.caption.monospacedDigit().weight(.semibold)).foregroundStyle(Alena.text)
            }
            Meter(value: fraction, color: color)
        }
    }

    private func nodeColor(_ node: TopologyNode) -> Color {
        switch node.role {
        case "leader": return Alena.green
        case "gaming": return Alena.violet
        case "relay": return Alena.cyan
        case "optional_standby": return Alena.textMuted
        case "down": return Alena.red
        default: return node.status == "online" ? Alena.cyan : Alena.amber
        }
    }

    private func nodeShortGlyph(_ node: TopologyNode) -> String {
        switch node.role {
        case "leader": return "LDR"
        case "gaming": return "GPU"
        case "relay": return "FLY"
        case "optional_standby": return "OPT"
        case "standby": return "STB"
        default: return "SYS"
        }
    }

    private func linkColor(_ link: TopologyLink) -> Color {
        if link.status == "down" { return Alena.red }
        if link.status == "degraded" { return Alena.amber }
        if link.kind == "tb5_rdma" { return Alena.cyan }
        if link.status == "standby" { return Alena.textMuted }
        return Alena.green
    }
}

// MARK: - 2. FleetServicesView

/// Services & Routines status cards with circular uptime rings, status badges, and run schedules.
struct FleetServicesView: View {
    @ObservedObject var fm: FleetManagerViewModel
    @EnvironmentObject private var layout: LayoutCoordinator
    @State private var kindFilter: String = "all" // "all" | "service" | "routine"

    private var filteredServices: [FleetServiceItem] {
        if kindFilter == "all" { return fm.snapshot.services }
        return fm.snapshot.services.filter { $0.kind == kindFilter }
    }

    private var columnCount: Int {
        switch layout.posture {
        case .compact: return 1
        case .portrait, .tabletop: return 2
        case .landscape: return 3
        }
    }

    var body: some View {
        Group {
            if layout.posture == .tabletop {
                VStack(spacing: 10) {
                    servicesGrid
                        .accessibilityIdentifier("alena.fm.services.tabletop.top")
                    Rectangle().fill(Alena.hairline).frame(height: 1)
                    filterAndSummaryBar
                        .accessibilityIdentifier("alena.fm.services.tabletop.bottom")
                }
            } else {
                VStack(spacing: 12) {
                    filterAndSummaryBar
                    servicesGrid
                }
            }
        }
        .monospacedDigit()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.fm.services")
    }

    private var filterAndSummaryBar: some View {
        let healthy = fm.snapshot.services.filter { $0.status == "healthy" }.count
        let degraded = fm.snapshot.services.filter { $0.status == "degraded" || $0.status == "down" }.count
        return VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: "Services & Routines", trailing: "\(healthy) healthy · \(degraded) attention")
            HStack(spacing: 6) {
                kindChip("All", value: "all")
                kindChip("Services", value: "service")
                kindChip("Routines", value: "routine")
                Spacer(minLength: 0)
            }
        }
        .alenaCard()
    }

    private func kindChip(_ title: String, value: String) -> some View {
        let selected = kindFilter == value
        return Button {
            kindFilter = value
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(selected ? Color.black : Alena.text)
                .padding(.horizontal, 12)
                .frame(minHeight: 34)
                .background(Capsule().fill(selected ? Alena.cyan : Alena.cardRaised))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("alena.fm.services.filter.\(value)")
    }

    @ViewBuilder
    private var servicesGrid: some View {
        if filteredServices.isEmpty {
            EmptyState(icon: "gearshape.2", title: "No services found", detail: "Try switching the Services / Routines filter.")
        } else {
            AdaptivePairGrid(items: filteredServices, columns: columnCount) { item in
                serviceCard(item)
            }
        }
    }

    private func serviceCard(_ item: FleetServiceItem) -> some View {
        let color = serviceColor(item.status)
        let fraction = min(1.0, max(0.0, item.uptimePct / 100.0))
        return HStack(spacing: 12) {
            // Circular uptime ring
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.09), lineWidth: 5)
                Circle()
                    .trim(from: 0, to: CGFloat(fraction))
                    .stroke(color, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text(String(format: "%.0f%%", item.uptimePct))
                    .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(Alena.text)
            }
            .frame(width: 48, height: 48)
            .accessibilityLabel("Uptime \(Int(item.uptimePct.rounded())) percent")

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(item.name)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Alena.text)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Badge(text: item.status, color: color, filled: item.status == "down")
                }
                Text("\(item.machine) · \(item.kind.capitalized)")
                    .font(.caption2)
                    .foregroundStyle(Alena.cyan)
                Text(item.detail)
                    .font(.caption)
                    .foregroundStyle(Alena.textMuted)
                    .lineLimit(2)
                if let last = item.lastRunAt {
                    Text("Last run \(last.shortClock)\(item.nextRunAt.map { " · Next \($0.shortClock)" } ?? "")")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Alena.textDim)
                        .lineLimit(1)
                }
            }
        }
        .alenaCard(tint: item.status == "down" ? Alena.red : (item.status == "degraded" ? Alena.amber : nil))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("alena.fm.services.card.\(item.id)")
    }

    private func serviceColor(_ status: String) -> Color {
        switch status {
        case "healthy": return Alena.green
        case "degraded": return Alena.amber
        case "down": return Alena.red
        default: return Alena.textMuted
        }
    }
}

// MARK: - 3. FleetModelsView

/// AI Models catalog across local machines and cloud accounts with location/status filters and loaded/unloaded badges.
struct FleetModelsView: View {
    @ObservedObject var fm: FleetManagerViewModel
    @EnvironmentObject private var layout: LayoutCoordinator
    @State private var locationFilter: String = "all" // "all" | "local" | "cloud"
    @State private var statusFilter: String = "all"   // "all" | "loaded" | "unloaded" | "available" | "rate_limited"
    @State private var searchText: String = ""

    private var filteredModels: [FleetAIModelItem] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return fm.snapshot.models.filter { m in
            if locationFilter != "all" && m.location != locationFilter { return false }
            if statusFilter != "all" && m.status != statusFilter { return false }
            if q.isEmpty { return true }
            return m.name.lowercased().contains(q)
                || m.provider.lowercased().contains(q)
                || m.hostOrAccount.lowercased().contains(q)
        }
    }

    private var columnCount: Int {
        switch layout.posture {
        case .compact: return 1
        case .portrait, .tabletop: return 2
        case .landscape: return 3
        }
    }

    var body: some View {
        Group {
            if layout.posture == .tabletop {
                VStack(spacing: 10) {
                    modelsGrid
                        .accessibilityIdentifier("alena.fm.models.tabletop.top")
                    Rectangle().fill(Alena.hairline).frame(height: 1)
                    filterCard
                        .accessibilityIdentifier("alena.fm.models.tabletop.bottom")
                }
            } else {
                VStack(spacing: 12) {
                    filterCard
                    modelsGrid
                }
            }
        }
        .monospacedDigit()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.fm.models")
    }

    private var filterCard: some View {
        let loadedCount = fm.snapshot.models.filter { $0.status == "loaded" }.count
        return VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: "AI Models", trailing: "\(loadedCount) loaded · \(fm.snapshot.models.count) total")
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(Alena.textDim)
                TextField("Filter models, providers, hosts…", text: $searchText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .foregroundStyle(Alena.text)
                    .accessibilityIdentifier("alena.fm.models.search")
            }
            .alenaField()

            InsetHScroll(spacing: 6) {
                locChip("All", value: "all")
                locChip("Local", value: "local")
                locChip("Cloud", value: "cloud")
                Divider().frame(height: 18)
                stChip("Any Status", value: "all")
                stChip("Loaded", value: "loaded")
                stChip("Unloaded", value: "unloaded")
                stChip("Available", value: "available")
                stChip("Rate Limited", value: "rate_limited")
            }
        }
        .alenaCard()
    }

    private func locChip(_ title: String, value: String) -> some View {
        let sel = locationFilter == value
        return Button { locationFilter = value } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(sel ? Color.black : Alena.text)
                .padding(.horizontal, 10)
                .frame(minHeight: 32)
                .background(Capsule().fill(sel ? Alena.cyan : Alena.cardRaised))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("alena.fm.models.location.\(value)")
    }

    private func stChip(_ title: String, value: String) -> some View {
        let sel = statusFilter == value
        return Button { statusFilter = value } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(sel ? Color.black : Alena.text)
                .padding(.horizontal, 10)
                .frame(minHeight: 32)
                .background(Capsule().fill(sel ? Alena.violet : Alena.cardRaised))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("alena.fm.models.status.\(value)")
    }

    @ViewBuilder
    private var modelsGrid: some View {
        if filteredModels.isEmpty {
            EmptyState(icon: "cpu", title: "No models match", detail: "Clear filters or refresh fleet model inventory.")
        } else {
            AdaptivePairGrid(items: filteredModels, columns: columnCount) { model in
                modelCard(model)
            }
        }
    }

    private func modelCard(_ model: FleetAIModelItem) -> some View {
        let color = modelStatusColor(model.status)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.name)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Alena.text)
                        .lineLimit(1)
                    Text("\(model.provider) · \(model.hostOrAccount)")
                        .font(.caption2)
                        .foregroundStyle(Alena.textMuted)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Badge(text: model.status.replacingOccurrences(of: "_", with: " "), color: color, filled: model.status == "loaded" || model.status == "rate_limited")
            }

            AlenaFlowLayout(spacing: 6) {
                Badge(text: model.location, color: model.location == "local" ? Alena.cyan : Alena.violet)
                if let quant = model.quantization {
                    Badge(text: quant, color: Alena.textMuted)
                }
                if let ctx = model.contextK {
                    Badge(text: "\(ctx)K ctx", color: Alena.textDim)
                }
            }

            HStack(spacing: 12) {
                if let vram = model.vramGB {
                    MetricRow(label: "VRAM", value: String(format: "%.1f GB", vram), color: Alena.cyan)
                }
                if let tps = model.speedTPS {
                    MetricRow(label: "Speed", value: String(format: "%.1f tok/s", tps), color: Alena.green)
                }
            }
        }
        .alenaCard(tint: model.status == "loaded" ? Alena.green : (model.status == "rate_limited" ? Alena.red : nil))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("alena.fm.models.card.\(model.id)")
    }

    private func modelStatusColor(_ status: String) -> Color {
        switch status {
        case "loaded": return Alena.green
        case "available": return Alena.cyan
        case "unloaded": return Alena.textMuted
        case "rate_limited": return Alena.red
        default: return Alena.amber
        }
    }
}
#endif
