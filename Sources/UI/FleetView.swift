import SwiftUI

struct FleetView: View {
    @EnvironmentObject private var store: MissionControlStore
    @EnvironmentObject private var layout: LayoutCoordinator

    var body: some View {
        let fleet = store.fleet
        TabScroll(tab: .fleet) {
            // Round 10: explicit buttons instead of a segmented Picker. On iPhone 18 Pro Max the
            // system segmented control stayed on AI Fleet after a tap on Machines.
            HStack(spacing: 4) {
                ForEach(FleetSegment.allCases) { segment in
                    let selected = store.fleetSegment == segment
                    Button {
                        store.fleetSegment = segment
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
            }
            .padding(3)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Alena.cardRaised))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("alena.fleet.segment")
            .id("segment")
            if store.fleetSegment == .aiFleet {
                AiFleetView(store: store).id("aifleet")
            } else {
                leaderCard(fleet).id("leader")
                // Round 10: a lone 3rd machine card spans the full width.
                AdaptivePairGrid(items: fleet.entries, columns: min(layout.posture.columns, 2)) { MachineCard(entry: $0) }
                    .id("machines")
                keepaliveCard(fleet).id("keepalive")
            }
        }
        .monospacedDigit()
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
            // Round 10: human-readable failover copy (raw chainDescription stays in the model for tests/logs).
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
                // Temp: a gauge when the sensor reports, otherwise an honest "—". Never a fake 0°C.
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
            // Optional standby (PROLED): resting offline shows a neutral "Standby" instead of a red "Down".
            if OptionalStandbyMachine.isOptional(entry.id) { return Badge(text: "Standby", color: Alena.textMuted) }
            return Badge(text: "Down", color: Alena.red)
        }
    }

    @ViewBuilder private func badges(_ hb: MachineHeartbeat) -> some View {
        if hb.gamingMode || hb.powerText != nil || hb.thermalState?.isElevated == true {
            HStack(spacing: 6) {
                // The role badge already says "Paused (gaming)"; only show the flag badge when the role doesn't.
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
