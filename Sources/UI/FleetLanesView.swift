#if canImport(SwiftUI)
import SwiftUI

/// Coding lanes workspace: search bar, status filter chips, group-by picker, live elapsed lane clock,
/// lane detail inspector, interactive SwiftUI Canvas Node Graph (parent/dependency edges), Pause/Resume/Restart
/// control buttons, and a segmented toggle for the separate Lane Feed stream.
struct FleetLanesView: View {
    @ObservedObject var fm: FleetManagerViewModel
    @EnvironmentObject private var layout: LayoutCoordinator

    private enum LanesMode: String, CaseIterable, Identifiable {
        case lanes = "Lanes"
        case graph = "Node Graph"
        case feed = "Lane Feed"
        var id: String { rawValue }
    }

    private enum LaneGroupMode: String, CaseIterable, Identifiable {
        case none = "Ungrouped"
        case machine = "Machine"
        case status = "Status"
        case repo = "Repo"
        var id: String { rawValue }
    }

    @State private var mode: LanesMode = .lanes
    @State private var searchText: String = ""
    @State private var statusFilter: CodingLaneStatus? = nil
    @State private var groupBy: LaneGroupMode = .none
    @State private var controlInFlightID: String? = nil

    private var filteredLanes: [CodingLane] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return fm.snapshot.lanes.filter { lane in
            if let filter = statusFilter, lane.status != filter { return false }
            if query.isEmpty { return true }
            return lane.name.lowercased().contains(query)
                || lane.repo.lowercased().contains(query)
                || lane.branch.lowercased().contains(query)
                || lane.machine.lowercased().contains(query)
                || lane.task.lowercased().contains(query)
                || lane.engine.lowercased().contains(query)
        }
    }

    private var selectedLane: CodingLane? {
        if let id = fm.selectedLaneID, let match = fm.snapshot.lanes.first(where: { $0.id == id }) {
            return match
        }
        return filteredLanes.first ?? fm.snapshot.lanes.first
    }

    private var groupedLanes: [(key: String, lanes: [CodingLane])] {
        let lanes = filteredLanes
        switch groupBy {
        case .none:
            return [("All Lanes", lanes)]
        case .machine:
            let dict = Dictionary(grouping: lanes, by: \.machine)
            return dict.keys.sorted().map { ($0, dict[$0] ?? []) }
        case .status:
            let dict = Dictionary(grouping: lanes, by: { $0.status.rawValue.capitalized })
            return dict.keys.sorted().map { ($0, dict[$0] ?? []) }
        case .repo:
            let dict = Dictionary(grouping: lanes, by: \.repo)
            return dict.keys.sorted().map { ($0, dict[$0] ?? []) }
        }
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            Group {
                switch layout.posture {
                case .landscape:
                    landscapeLayout(now: ctx.date)
                case .tabletop:
                    tabletopLayout(now: ctx.date)
                case .portrait, .compact:
                    stackedLayout(now: ctx.date)
                }
            }
        }
        .monospacedDigit()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.fm.lanes")
    }

    // MARK: - Posture Layouts

    private func stackedLayout(now: Date) -> some View {
        VStack(spacing: 12) {
            modeToggle
            if mode == .feed {
                laneFeedSection
            } else {
                filterControlsCard
                if mode == .graph {
                    nodeGraphCard(height: 260)
                } else {
                    lanesListSection(now: now)
                }
                if let lane = selectedLane {
                    laneInspectorCard(lane, now: now)
                }
            }
        }
    }

    private func landscapeLayout(now: Date) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                modeToggle
                if mode != .feed {
                    groupPicker
                }
            }
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 12) {
                    if mode == .feed {
                        laneFeedSection
                    } else {
                        filterControlsCard
                        if mode == .graph {
                            nodeGraphCard(height: 320)
                        } else {
                            lanesListSection(now: now)
                        }
                    }
                }
                .frame(maxWidth: .infinity)

                // Right column: sticky detail inspector
                VStack(spacing: 12) {
                    if let lane = selectedLane {
                        laneInspectorCard(lane, now: now)
                    } else {
                        EmptyState(icon: "point.3.connected.trianglepath.dotted", title: "Select a lane", detail: "Tap a coding lane or node to inspect and control it.")
                    }
                }
                .frame(width: 340)
            }
        }
    }

    private func tabletopLayout(now: Date) -> some View {
        VStack(spacing: 10) {
            // Top half: Graph, List, or Feed
            VStack(spacing: 8) {
                if mode == .feed {
                    laneFeedSection
                } else if mode == .graph {
                    nodeGraphCard(height: 175)
                } else {
                    lanesListSection(now: now)
                }
            }
            .accessibilityIdentifier("alena.fm.lanes.tabletop.top")

            Rectangle().fill(Alena.hairline).frame(height: 1)

            // Bottom half: Mode toggle, filters, and selected lane controls
            VStack(spacing: 10) {
                modeToggle
                if mode != .feed {
                    filterControlsCard
                }
                if let lane = selectedLane {
                    tabletopLaneControls(lane, now: now)
                }
            }
            .accessibilityIdentifier("alena.fm.lanes.tabletop.bottom")
        }
    }

    // MARK: - Mode Toggle & Filters

    private var modeToggle: some View {
        HStack(spacing: 4) {
            ForEach(LanesMode.allCases) { item in
                let selected = mode == item
                Button {
                    mode = item
                } label: {
                    Text(item.rawValue)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(selected ? Color.black : Alena.text)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? Alena.cyan : Color.clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("alena.fm.lanes.mode.\(item.rawValue.lowercased().replacingOccurrences(of: " ", with: "_"))")
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Alena.cardRaised))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.fm.lanes.modeToggle")
    }

    private var filterControlsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Alena.textDim)
                    TextField("Search lanes, repos, branches, machines…", text: $searchText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .foregroundStyle(Alena.text)
                        .accessibilityIdentifier("alena.fm.lanes.search")
                    if !searchText.isEmpty {
                        Button { searchText = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(Alena.textDim)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .alenaField()

                if layout.posture != .landscape {
                    groupPicker
                }
            }

            InsetHScroll(spacing: 6) {
                statusChip(title: "All (\(fm.snapshot.lanes.count))", status: nil)
                ForEach(CodingLaneStatus.allCases, id: \.rawValue) { st in
                    let count = fm.snapshot.lanes.filter { $0.status == st }.count
                    statusChip(title: "\(st.rawValue.capitalized) (\(count))", status: st)
                }
            }
        }
        .alenaCard()
        .scrollPlace("lane-filters")
    }

    private func statusChip(title: String, status: CodingLaneStatus?) -> some View {
        let selected = statusFilter == status
        let color = status.map(laneColor) ?? Alena.cyan
        return Button {
            statusFilter = status
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(selected ? Color.black : Alena.text)
                .padding(.horizontal, 10)
                .frame(minHeight: 32)
                .background(Capsule().fill(selected ? color : Alena.cardRaised))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("alena.fm.lanes.filter.\(status?.rawValue ?? "all")")
    }

    private var groupPicker: some View {
        Menu {
            ForEach(LaneGroupMode.allCases) { g in
                Button {
                    groupBy = g
                } label: {
                    if groupBy == g {
                        Label(g.rawValue, systemImage: "checkmark")
                    } else {
                        Text(g.rawValue)
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "square.grid.2x2")
                Text(groupBy.rawValue)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(Alena.text)
            .padding(.horizontal, 10)
            .frame(minHeight: 44)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Alena.cardRaised))
        }
        .accessibilityIdentifier("alena.fm.lanes.groupBy")
    }

    // MARK: - Lanes List

    private func lanesListSection(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if filteredLanes.isEmpty {
                EmptyState(icon: "terminal", title: "No matching lanes", detail: "Adjust your search or status filter.")
            } else {
                ForEach(groupedLanes, id: \.key) { group in
                    if groupBy != .none {
                        SectionTitle(text: group.key, trailing: "\(group.lanes.count)")
                    }
                    ForEach(group.lanes) { lane in
                        laneRowCard(lane, now: now)
                            .scrollPlace("lane-\(lane.id)")
                    }
                }
            }
        }
    }

    private func laneRowCard(_ lane: CodingLane, now: Date) -> some View {
        let isSelected = selectedLane?.id == lane.id
        let color = laneColor(lane.status)
        let elapsed = liveElapsedSeconds(lane: lane, now: now)
        return Button {
            fm.selectedLaneID = lane.id
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Circle().fill(color).frame(width: 8, height: 8)
                    Text(lane.name)
                        .font(.headline)
                        .foregroundStyle(Alena.text)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    Badge(text: lane.status.rawValue, color: color, filled: lane.status == .running || lane.status == .error)
                }

                Text(lane.task)
                    .font(.footnote)
                    .foregroundStyle(Alena.textMuted)
                    .lineLimit(2)

                AlenaFlowLayout(spacing: 6) {
                    Badge(text: lane.machine, color: Alena.cyan)
                    Badge(text: "\(lane.engine) · \(lane.model)", color: Alena.violet)
                    Badge(text: "\(lane.repo)@\(lane.branch)", color: Alena.textMuted)
                }

                VStack(spacing: 4) {
                    HStack {
                        Label(formatElapsed(elapsed), systemImage: "clock")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(lane.status == .running ? Alena.cyan : Alena.textDim)
                        Spacer()
                        Text("\(Int(lane.progressPct.rounded()))%")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(Alena.text)
                    }
                    Meter(value: lane.progressPct / 100.0, color: color)
                }
            }
            .alenaCard(tint: isSelected ? Alena.cyan : (lane.status == .error ? Alena.red : nil))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("alena.fm.lanes.row.\(lane.id)")
    }

    // MARK: - Interactive SwiftUI Canvas Node Graph

    private func nodeGraphCard(height: CGFloat) -> some View {
        let lanes = filteredLanes.isEmpty ? fm.snapshot.lanes : filteredLanes
        return VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: "Lane Dependency Graph", trailing: "\(lanes.count) nodes")
            if lanes.isEmpty {
                EmptyState(icon: "point.3.connected.trianglepath.dotted", title: "No lanes to graph")
            } else {
                GeometryReader { geo in
                    let positions = computeLaneGraphPositions(lanes: lanes, size: geo.size)
                    Canvas { context, size in
                        // Draw parent & dependency edges
                        for lane in lanes {
                            guard let toPt = positions[lane.id] else { continue }
                            var edgeSources: [String] = lane.dependsOn
                            if let p = lane.parentID, !edgeSources.contains(p) {
                                edgeSources.append(p)
                            }
                            for srcID in edgeSources {
                                guard let fromPt = positions[srcID] else { continue }
                                var path = Path()
                                path.move(to: fromPt)
                                let midX = (fromPt.x + toPt.x) / 2
                                path.addCurve(
                                    to: toPt,
                                    control1: CGPoint(x: midX, y: fromPt.y),
                                    control2: CGPoint(x: midX, y: toPt.y)
                                )
                                let isParent = srcID == lane.parentID
                                let strokeColor = isParent ? Alena.cyan.opacity(0.85) : Alena.violet.opacity(0.65)
                                let style = isParent ? StrokeStyle(lineWidth: 2) : StrokeStyle(lineWidth: 1.5, dash: [5, 4])
                                context.stroke(path, with: .color(strokeColor), style: style)
                            }
                        }

                        // Draw nodes
                        for lane in lanes {
                            guard let pt = positions[lane.id] else { continue }
                            let isSelected = selectedLane?.id == lane.id
                            let color = laneColor(lane.status)
                            let nodeW: CGFloat = 104
                            let nodeH: CGFloat = 40
                            let rect = CGRect(x: pt.x - nodeW / 2, y: pt.y - nodeH / 2, width: nodeW, height: nodeH)
                            let rounded = Path(roundedRect: rect, cornerRadius: 10)
                            context.fill(rounded, with: .color(Alena.card))
                            context.stroke(rounded, with: .color(isSelected ? Alena.cyan : color), lineWidth: isSelected ? 2.5 : 1.5)

                            // Status dot
                            let dot = Path(ellipseIn: CGRect(x: rect.minX + 8, y: rect.midY - 4, width: 8, height: 8))
                            context.fill(dot, with: .color(color))

                            // Node label
                            let title = Text(lane.name).font(.system(size: 11, weight: .semibold)).foregroundStyle(Alena.text)
                            context.draw(title, at: CGPoint(x: rect.midX + 6, y: rect.midY - 6))
                            let sub = Text("\(Int(lane.progressPct))% · \(lane.machine)").font(.system(size: 9).monospacedDigit()).foregroundStyle(Alena.textDim)
                            context.draw(sub, at: CGPoint(x: rect.midX + 6, y: rect.midY + 8))
                        }
                    }
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Alena.cardRaised))
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onEnded { value in
                                let tap = value.location
                                var bestID: String? = nil
                                var bestDist: CGFloat = 70
                                for (id, pt) in positions {
                                    let d = hypot(pt.x - tap.x, pt.y - tap.y)
                                    if d < bestDist {
                                        bestDist = d
                                        bestID = id
                                    }
                                }
                                if let hit = bestID {
                                    fm.selectedLaneID = hit
                                }
                            }
                    )
                }
                .frame(height: height)
            }
        }
        .alenaCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.fm.lanes.nodeGraph")
    }

    private func computeLaneGraphPositions(lanes: [CodingLane], size: CGSize) -> [String: CGPoint] {
        var depthByID: [String: Int] = [:]
        let laneMap = Dictionary(lanes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        func depth(for id: String, visited: Set<String> = []) -> Int {
            if let cached = depthByID[id] { return cached }
            guard let lane = laneMap[id], !visited.contains(id) else { return 0 }
            var nextVisited = visited
            nextVisited.insert(id)
            var deps = lane.dependsOn
            if let p = lane.parentID { deps.append(p) }
            let d = deps.compactMap { laneMap[$0] != nil ? depth(for: $0, visited: nextVisited) + 1 : nil }.max() ?? 0
            depthByID[id] = d
            return d
        }

        for lane in lanes { _ = depth(for: lane.id) }
        let maxDepth = max(1, (depthByID.values.max() ?? 0) + 1)
        let columns = Dictionary(grouping: lanes, by: { depthByID[$0.id] ?? 0 })

        let padX: CGFloat = 62
        let padY: CGFloat = 34
        let usableW = max(1, size.width - padX * 2)
        let usableH = max(1, size.height - padY * 2)

        var result: [String: CGPoint] = [:]
        for col in 0..<maxDepth {
            let colLanes = columns[col] ?? []
            let x: CGFloat = maxDepth == 1 ? size.width / 2 : padX + usableW * CGFloat(col) / CGFloat(maxDepth - 1)
            for (idx, lane) in colLanes.enumerated() {
                let y: CGFloat = colLanes.count == 1 ? size.height / 2 : padY + usableH * CGFloat(idx) / CGFloat(colLanes.count - 1)
                result[lane.id] = CGPoint(x: x, y: y)
            }
        }
        return result
    }

    // MARK: - Lane Detail Inspector & Controls

    private func laneInspectorCard(_ lane: CodingLane, now: Date) -> some View {
        let elapsed = liveElapsedSeconds(lane: lane, now: now)
        let color = laneColor(lane.status)
        let controlsAllowed = lane.canControl && fm.snapshot.settings.controlsEnabled

        return VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Lane Inspector", trailing: lane.id)
            HStack(spacing: 8) {
                Text(lane.name)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Alena.text)
                Spacer()
                Badge(text: lane.status.rawValue, color: color, filled: true)
            }
            Text(lane.task)
                .font(.footnote)
                .foregroundStyle(Alena.textMuted)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 6) {
                MetricRow(label: "Elapsed", value: formatElapsed(elapsed), color: Alena.cyan)
                MetricRow(label: "Machine", value: lane.machine)
                MetricRow(label: "Engine / Model", value: "\(lane.engine) · \(lane.model)", color: Alena.violet)
                MetricRow(label: "Repo / Branch", value: "\(lane.repo) (\(lane.branch))")
                MetricRow(label: "Tokens", value: formatTokens(lane.tokensUsed))
                MetricRow(label: "Cost", value: String(format: "$%.2f", lane.costUSD), color: Alena.amber)
            }

            if lane.parentID != nil || !lane.dependsOn.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Dependencies")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Alena.textDim)
                    AlenaFlowLayout(spacing: 6) {
                        if let parent = lane.parentID {
                            Badge(text: "Parent: \(parent)", color: Alena.cyan)
                        }
                        ForEach(lane.dependsOn, id: \.self) { dep in
                            Badge(text: "Dep: \(dep)", color: Alena.violet)
                        }
                    }
                }
            }

            // Control buttons: Pause / Resume / Restart
            HStack(spacing: 8) {
                controlButton(lane: lane, action: .pause, title: "Pause", icon: "pause.fill", color: Alena.amber, enabled: controlsAllowed && lane.status == .running)
                controlButton(lane: lane, action: .resume, title: "Resume", icon: "play.fill", color: Alena.green, enabled: controlsAllowed && (lane.status == .paused || lane.status == .idle || lane.status == .blocked))
                controlButton(lane: lane, action: .restart, title: "Restart", icon: "arrow.clockwise", color: Alena.cyan, enabled: controlsAllowed)
            }

            if !controlsAllowed {
                Text(fm.snapshot.settings.controlsEnabled ? "Lane is read-only." : "Remote lane controls are disabled in Fleet Settings.")
                    .font(.caption2)
                    .foregroundStyle(Alena.textDim)
            }
        }
        .alenaCard(tint: color)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.fm.lanes.inspector")
    }

    private func tabletopLaneControls(_ lane: CodingLane, now: Date) -> some View {
        let controlsAllowed = lane.canControl && fm.snapshot.settings.controlsEnabled
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(lane.name).font(.subheadline.weight(.bold)).foregroundStyle(Alena.text).lineLimit(1)
                Text("\(lane.machine) · \(formatElapsed(liveElapsedSeconds(lane: lane, now: now)))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(Alena.textMuted)
            }
            Spacer(minLength: 6)
            controlButton(lane: lane, action: .pause, title: "Pause", icon: "pause.fill", color: Alena.amber, enabled: controlsAllowed && lane.status == .running)
            controlButton(lane: lane, action: .resume, title: "Resume", icon: "play.fill", color: Alena.green, enabled: controlsAllowed && lane.status != .running)
            controlButton(lane: lane, action: .restart, title: "Restart", icon: "arrow.clockwise", color: Alena.cyan, enabled: controlsAllowed)
        }
        .alenaCard()
    }

    private func controlButton(lane: CodingLane, action: LaneControlAction, title: String, icon: String, color: Color, enabled: Bool) -> some View {
        let busy = controlInFlightID == "\(lane.id)-\(action.rawValue)"
        return Button {
            controlInFlightID = "\(lane.id)-\(action.rawValue)"
            Task {
                await fm.sendLaneControl(laneID: lane.id, action: action)
                controlInFlightID = nil
            }
        } label: {
            HStack(spacing: 4) {
                if busy {
                    ProgressView().tint(color)
                } else {
                    Image(systemName: icon)
                }
                Text(title).font(.caption.weight(.bold))
            }
            .foregroundStyle(enabled ? color : Alena.textDim)
            .frame(maxWidth: .infinity, minHeight: 38)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(enabled ? color.opacity(0.16) : Color.white.opacity(0.05)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled || busy)
        .accessibilityIdentifier("alena.fm.lanes.control.\(action.rawValue)")
    }

    // MARK: - Separate Lane Feed Stream

    private var laneFeedSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Live Lane Feed", trailing: "\(fm.snapshot.laneFeed.count) events")
            if fm.snapshot.laneFeed.isEmpty {
                EmptyState(icon: "text.line.first.and.arrowtriangle.forward", title: "No feed events", detail: "Events from \(fm.snapshot.settings.laneFeedURL) will stream here.")
            } else {
                ForEach(fm.snapshot.laneFeed) { event in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Badge(text: event.eventType, color: feedEventColor(event.eventType))
                            Text(event.laneName)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Alena.text)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text(event.timestamp.shortClock)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(Alena.textDim)
                        }
                        Text(event.message)
                            .font(.footnote)
                            .foregroundStyle(Alena.textMuted)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(event.machine)
                            .font(.caption2)
                            .foregroundStyle(Alena.textDim)
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Alena.cardRaised))
                    .accessibilityIdentifier("alena.fm.lanes.feed.\(event.id)")
                }
            }
        }
        .alenaCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.fm.lanes.feed")
    }

    // MARK: - Formatting Helpers

    private func laneColor(_ status: CodingLaneStatus) -> Color {
        switch status {
        case .running: return Alena.green
        case .idle: return Alena.cyan
        case .paused: return Alena.amber
        case .blocked: return Alena.violet
        case .error: return Alena.red
        case .completed: return Alena.textMuted
        }
    }

    private func feedEventColor(_ eventType: String) -> Color {
        let lower = eventType.lowercased()
        if lower.contains("err") || lower.contains("fail") { return Alena.red }
        if lower.contains("warn") || lower.contains("pause") { return Alena.amber }
        if lower.contains("done") || lower.contains("complete") || lower.contains("pass") { return Alena.green }
        return Alena.cyan
    }

    private func liveElapsedSeconds(lane: CodingLane, now: Date) -> Int {
        if lane.status == .running {
            let sinceStart = Int(max(0, now.timeIntervalSince(lane.startedAt)))
            return max(lane.elapsedSec, sinceStart)
        }
        return max(0, lane.elapsedSec)
    }

    private func formatElapsed(_ sec: Int) -> String {
        let h = sec / 3600
        let m = (sec % 3600) / 60
        let s = sec % 60
        if h > 0 { return String(format: "%dh %02dm %02ds", h, m, s) }
        return String(format: "%02dm %02ds", m, s)
    }

    private func formatTokens(_ count: Int) -> String {
        if count >= 1_000_000 { return String(format: "%.2fM", Double(count) / 1_000_000.0) }
        if count >= 1_000 { return String(format: "%.1fK", Double(count) / 1_000.0) }
        return "\(count)"
    }
}
#endif
