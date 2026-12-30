import SwiftUI

struct FleetView: View {
    @EnvironmentObject private var store: MissionControlStore
    @EnvironmentObject private var layout: LayoutCoordinator
    @EnvironmentObject private var fm: FleetManagerViewModel

    private static let extraSections: [FleetSection] = [
        .overview, .lanes, .topology, .services, .models, .alerts, .review, .settings,
    ]

    var body: some View {
        let fleet = store.fleet
        TabScroll(tab: .fleet) {
            if let message = fm.statusMessage {
                Text(message).font(.caption).foregroundStyle(Alena.amber).scrollPlace("fleetStatus")
            } else if fm.isLoading && fm.snapshot.lanes.isEmpty {
                ProgressView("Loading Fleet…").scrollPlace("fleetLoading")
            }
            // Primary AI Fleet | Machines segment preserved for existing workflows & System Health jump.
            HStack(spacing: 4) {
                ForEach(FleetSegment.allCases) { segment in
                    let targetSection: FleetSection = segment == .aiFleet ? .aiFleet : .machines
                    let selected = fm.selectedSection == targetSection
                    Button {
                        store.fleetSegment = segment
                        fm.selectedSection = targetSection
                    } label: {
                        Text(segment.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .foregroundStyle(selected ? Color.black : Alena.text)
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? Alena.cyan : Color.clear))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(segment.title)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }

                Button {
                    fm.showDeskMode = true
                } label: {
                    Label("Desk", systemImage: "rectangle.inset.filled.and.person.filled")
                        .font(.caption.weight(.bold))
                        .lineLimit(1)
                        .foregroundStyle(Alena.cyan)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 36)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Alena.card))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("alena.fm.deskMode.button")
            }
            .padding(3)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Alena.cardRaised))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("alena.fleet.segment")
            .scrollPlace("segment")

            // Fleet Manager parity sections strip (Overview, Lanes, Topology, Services, Models, Alerts, Review, Settings).
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Self.extraSections) { section in
                        let active = fm.selectedSection == section
                        Button {
                            fm.selectedSection = section
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: section.systemImage)
                                    .font(.caption2.weight(.semibold))
                                Text(section.title)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                                if section == .alerts {
                                    let count = fm.snapshot.alerts.filter { $0.state == .active }.count
                                    if count > 0 {
                                        Text("\(count)")
                                            .font(.caption2.weight(.bold).monospacedDigit())
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(Capsule().fill(active ? Color.black.opacity(0.25) : Alena.red.opacity(0.85)))
                                            .foregroundStyle(active ? Color.black : Color.white)
                                    }
                                }
                            }
                            .foregroundStyle(active ? Color.black : Alena.textMuted)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 32)
                            .background(Capsule().fill(active ? Alena.cyan : Alena.cardRaised))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(active ? .isSelected : [])
                        .accessibilityIdentifier("alena.fm.section.\(section.rawValue)")
                    }
                }
                .padding(.vertical, 2)
            }
            .accessibilityIdentifier("alena.fm.sectionStrip")
            .scrollPlace("fm-strip")

            // Active Fleet section body (state lives on FleetManagerViewModel above posture switches).
            switch fm.selectedSection {
            case .aiFleet:
                AiFleetView(store: store).scrollPlace("aifleet")
            case .machines:
                leaderCard(fleet).scrollPlace("leader")
                AdaptivePairGrid(items: fleet.entries, columns: min(layout.posture.columns, 2)) { MachineCard(entry: $0) }
                    .scrollPlace("machines")
                keepaliveCard(fleet).scrollPlace("keepalive")
            case .overview:
                FleetOverviewView(fm: fm).scrollPlace("fm-overview")
            case .lanes:
                FleetLanesView(fm: fm).scrollPlace("fm-lanes")
            case .topology:
                FleetTopologyView(fm: fm).scrollPlace("fm-topology")
            case .services:
                FleetServicesView(fm: fm).scrollPlace("fm-services")
            case .models:
                FleetModelsView(fm: fm).scrollPlace("fm-models")
            case .alerts:
                FleetAlertsView(fm: fm).scrollPlace("fm-alerts")
            case .review:
                FleetReviewView(fm: fm).scrollPlace("fm-review")
            case .settings:
                FleetSettingsView(fm: fm).scrollPlace("fm-settings")
            }
        }
        .monospacedDigit()
        .onChange(of: store.fleetSegment) { _, newSeg in
            let mapped: FleetSection = newSeg == .aiFleet ? .aiFleet : .machines
            if fm.selectedSection == .aiFleet || fm.selectedSection == .machines || newSeg == .aiFleet {
                fm.selectedSection = mapped
            }
        }
        .task(id: store.generation) {
            let generation = store.generation
            while !Task.isCancelled && generation == store.generation {
                await fm.refresh(baseURL: store.settings.endpoint, token: store.apiKey, isDemo: store.isDemo)
                guard !store.isDemo else { return }
                let interval = min(3600, max(5, fm.snapshot.settings.laneFeedPollSec))
                do { try await Task.sleep(for: .seconds(interval)) } catch { return }
            }
        }
    }

    private func leaderCard(_ fleet: FleetStatus) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Failover leader", trailing: store.isDemo ? "DEMO" : "LIVE")
            HStack(spacing: 10) {
                Image(systemName: fleet.leader == nil ? "exclamationmark.octagon.fill" : "crown.fill")
                    .foregroundStyle(fleet.leader == nil ? Alena.red : Alena.green).font(.title2)
                Text(fleet.leader?.displayName ?? "No leader")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .foregroundStyle(fleet.leader == nil ? Alena.red : Alena.text)
            }
            Text(fleet.chainSummary).font(.footnote).foregroundStyle(Alena.textMuted)
                .accessibilityIdentifier("alena.fleet.chainSummary")
                .fixedSize(horizontal: false, vertical: true)
        }
        .alenaCard(tint: fleet.leader == nil ? Alena.red : Alena.green)
    }

    private func keepaliveCard(_ fleet: FleetStatus) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: "Market-hours keepalive")
            ForEach(fleet.entries) { e in
                HStack {
                    Text(e.id.displayName).foregroundStyle(Alena.text).lineLimit(1)
                    Spacer(minLength: 8)
                    if let k = e.heartbeat?.keepalive { Badge(text: label(k), color: color(k)) }
                    else { Badge(text: AlenaFormatting.missing, color: Alena.textDim) }
                }
            }
        }
        .alenaCard()
    }

    private func label(_ k: KeepaliveState) -> String {
        switch k { case .active: return "Active"; case .idle: return "Idle"; case .offHours: return AlenaFormatting.humanizeLabel("off_hours"); case .failed: return "Failed" }
    }
    private func color(_ k: KeepaliveState) -> Color {
        switch k { case .active: return Alena.green; case .idle: return Alena.cyan; case .offHours: return Alena.textMuted; case .failed: return Alena.red }
    }
}

struct MachineCard: View {
    let entry: FleetEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(entry.id.displayName).font(.headline).foregroundStyle(Alena.text).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 8)
                roleBadge
            }
            if let hb = entry.heartbeat {
                badges(hb)
                gauge("CPU", hb.cpuPercent / 100, "\(Int(hb.cpuPercent))%", hb.cpuPercent > 85 ? Alena.red : Alena.cyan)
                if let gpu = hb.gpuPercent {
                    gauge("GPU", gpu / 100, "\(Int(gpu))%", gpu > 90 ? Alena.red : Alena.violet)
                }
                gauge("RAM", hb.ramPercent / 100, ramText(hb), hb.ramPercent > 90 ? Alena.red : Alena.cyan)
                if let t = hb.tempC {
                    gauge("Temp", min(1, max(0, t / 100)), hb.tempText, t > 80 ? Alena.red : (t > 68 ? Alena.amber : Alena.green))
                } else {
                    MetricRow(label: "Temp", value: hb.tempText, color: Alena.textDim)
                        .accessibilityIdentifier("alena.fleet.temp.\(entry.id.rawValue)")
                }
                if let up = hb.uptimeText {
                    MetricRow(label: "Uptime", value: up, color: Alena.textMuted)
                }
                Text(entry.age.map { "Heartbeat \(Int($0))s ago" } ?? AlenaFormatting.missing).font(.caption.monospacedDigit()).foregroundStyle(Alena.textDim)
            } else {
                Text("No heartbeat received").font(.footnote).foregroundStyle(Alena.textMuted)
            }
        }
        .alenaCard(tint: entry.role == .leader ? Alena.green : nil)
        .opacity(entry.role == .down && !OptionalStandbyMachine.isOptional(entry.id) ? 0.75 : 1)
        .accessibilityElement(children: .combine)
    }

    private var roleBadge: some View {
        switch entry.role {
        case .leader: return Badge(text: "Leader", color: Alena.green, filled: true)
        case .standby: return Badge(text: "Standby", color: Alena.cyan)
        case .gaming: return Badge(text: "Paused (gaming)", color: Alena.violet)
        case .down:
            if OptionalStandbyMachine.isOptional(entry.id) { return Badge(text: "Standby", color: Alena.textMuted) }
            return Badge(text: "Down", color: Alena.red)
        }
    }

    @ViewBuilder private func badges(_ hb: MachineHeartbeat) -> some View {
        if hb.gamingMode || hb.powerText != nil || hb.thermalState?.isElevated == true {
            HStack(spacing: 6) {
                if hb.gamingMode && entry.role != .gaming {
                    Badge(text: "GAMING.flag", color: Alena.violet, filled: true)
                        .accessibilityLabel("GAMING.flag set")
                }
                if let th = hb.thermalState, th.isElevated {
                    Badge(text: "Thermal \(th.label)", color: th == .fair ? Alena.amber : Alena.red, filled: th == .critical)
                        .accessibilityLabel("Thermal state \(th.label)")
                }
                if let p = hb.powerText {
                    let onBattery = p.hasPrefix("Battery")
                    let low = (hb.batteryPercent ?? 100) < 20
                    Badge(text: p, color: onBattery ? (low ? Alena.red : Alena.amber) : Alena.green)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func ramText(_ hb: MachineHeartbeat) -> String {
        guard let used = hb.ramUsedGB, let total = hb.ramTotalGB, total > 0 else { return "\(Int(hb.ramPercent))%" }
        return String(format: "%d%% · %.1f/%.0f GB", Int(hb.ramPercent), used, total)
    }

    private func gauge(_ name: String, _ v: Double, _ text: String, _ c: Color) -> some View {
        VStack(spacing: 4) {
            HStack { Text(name).font(.caption).foregroundStyle(Alena.textMuted); Spacer()
                Text(text).font(.system(.caption, design: .monospaced).weight(.semibold).monospacedDigit()).foregroundStyle(Alena.text) }
            Meter(value: v, color: c)
        }
    }
}
