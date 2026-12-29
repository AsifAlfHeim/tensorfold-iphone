#if canImport(SwiftUI)
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Full-screen Starship Desk mode designed for landscape/unfolded Duo and G9-style wide displays:
/// Starship glass aesthetic, live timeline bar, pace bar, machine telemetry cards, active lanes ticker,
/// automatic night dimming overlay, and subtle periodic burn-in pixel shift offset via `FleetDeskEngine`.
struct FleetDeskModeView: View {
    @ObservedObject var fm: FleetManagerViewModel
    @EnvironmentObject private var layout: LayoutCoordinator

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let now = ctx.date
            let settings = fm.snapshot.settings
            let tick = Int(now.timeIntervalSince1970) / 15
            let shift = settings.deskBurnInShift ? FleetDeskEngine.burnInOffset(tick: tick) : (dx: 0.0, dy: 0.0)
            let hour = Calendar.current.component(.hour, from: now)
            let dimOpacity = FleetDeskEngine.dimmingOpacity(
                hour: hour,
                startHour: settings.deskDimStartHour,
                endHour: settings.deskDimEndHour,
                enabled: settings.deskNightDimming
            )

            ZStack {
                starshipBackdrop

                GeometryReader { geo in
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 14) {
                            topCockpitBar(now: now, dimOpacity: dimOpacity, shift: shift)
                            liveTimelineBar(now: now)
                            paceCockpitBar

                            if layout.posture == .tabletop {
                                tabletopCockpitBody(now: now)
                            } else if layout.posture == .landscape || geo.size.width >= 740 {
                                wideCockpitBody(now: now)
                            } else {
                                stackedCockpitBody(now: now)
                            }
                        }
                        .padding(.horizontal, LayoutMetrics.horizontalInset(width: geo.size.width))
                        .padding(.vertical, 14)
                        .frame(width: geo.size.width, alignment: .top)
                        .offset(x: CGFloat(shift.dx), y: CGFloat(shift.dy))
                        .animation(.easeInOut(duration: 1.8), value: tick)
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                }

                // Automatic night dimming overlay (never blocks Close or controls)
                if dimOpacity > 0.001 {
                    Color.black
                        .opacity(min(0.85, max(0, dimOpacity)))
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                        .accessibilityIdentifier("alena.fm.desk.dimOverlay")
                }
            }
        }
        .preferredColorScheme(.dark)
        .monospacedDigit()
        .onAppear { setIdleTimer(true) }
        .onDisappear { setIdleTimer(false) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.fm.desk")
    }

    private func setIdleTimer(_ disabled: Bool) {
        #if canImport(UIKit)
        UIApplication.shared.isIdleTimerDisabled = disabled
        #endif
    }

    // MARK: - Starship Glass Backdrop & Styling

    private var starshipBackdrop: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            RadialGradient(
                colors: [Alena.cyan.opacity(0.14), Color.clear],
                center: .topLeading,
                startRadius: 20,
                endRadius: 480
            )
            .ignoresSafeArea()
            RadialGradient(
                colors: [Alena.violet.opacity(0.12), Color.clear],
                center: .bottomTrailing,
                startRadius: 20,
                endRadius: 520
            )
            .ignoresSafeArea()
        }
    }

    private func glassCard<Content: View>(tint: Color = Alena.cyan, @ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.white.opacity(0.05))
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Alena.card.opacity(0.72))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [tint.opacity(0.45), Color.white.opacity(0.08)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            )
    }

    // MARK: - Top Bar & Live Timeline

    private func topCockpitBar(now: Date, dimOpacity: Double, shift: (dx: Double, dy: Double)) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .foregroundStyle(Alena.cyan)
                    Text("STARSHIP DESK")
                        .font(.system(size: 18, weight: .heavy, design: .rounded))
                        .tracking(1.6)
                        .foregroundStyle(Alena.text)
                }
                Text("\(fm.snapshot.relayStatus.uppercased()) · Burn-in (\(Int(shift.dx)),\(Int(shift.dy))) · Dim \(Int(dimOpacity * 100))%")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(Alena.textDim)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(now.formatted(date: .omitted, time: .standard))
                .font(.system(size: 24, weight: .bold, design: .monospaced).monospacedDigit())
                .foregroundStyle(Alena.cyan)
                .lineLimit(1)
                .accessibilityIdentifier("alena.fm.desk.clock")

            Button {
                fm.showDeskMode = false
            } label: {
                Image(systemName: "xmark")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(Alena.text)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Color.white.opacity(0.12)))
                    .overlay(Circle().strokeBorder(Alena.cyan.opacity(0.4), lineWidth: 1))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close Starship Desk Mode")
            .accessibilityIdentifier("alena.fm.desk.close")
        }
    }

    private func liveTimelineBar(now: Date) -> some View {
        let comps = Calendar.current.dateComponents([.hour, .minute, .second], from: now)
        let secondsOfDay = Double((comps.hour ?? 0) * 3600 + (comps.minute ?? 0) * 60 + (comps.second ?? 0))
        let fraction = min(1.0, max(0.0, secondsOfDay / 86_400.0))

        return glassCard(tint: Alena.cyan) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("LIVE 24H MISSION TIMELINE")
                        .font(.caption2.weight(.bold))
                        .tracking(1.1)
                        .foregroundStyle(Alena.textMuted)
                    Spacer()
                    Text("\(Int((fraction * 100).rounded()))% of day elapsed")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Alena.cyan)
                }

                GeometryReader { geo in
                    let w = max(1, geo.size.width)
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.08))
                        Capsule()
                            .fill(LinearGradient(colors: [Alena.cyan, Alena.violet], startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(6, w * CGFloat(fraction)))
                        Circle()
                            .fill(Alena.text)
                            .frame(width: 12, height: 12)
                            .shadow(color: Alena.cyan, radius: 6)
                            .offset(x: max(0, min(w - 12, w * CGFloat(fraction) - 6)))
                    }
                }
                .frame(height: 12)

                HStack {
                    Text("00:00").font(.caption2.monospacedDigit()).foregroundStyle(Alena.textDim)
                    Spacer()
                    Text("06:00").font(.caption2.monospacedDigit()).foregroundStyle(Alena.textDim)
                    Spacer()
                    Text("12:00").font(.caption2.monospacedDigit()).foregroundStyle(Alena.textDim)
                    Spacer()
                    Text("18:00").font(.caption2.monospacedDigit()).foregroundStyle(Alena.textDim)
                    Spacer()
                    Text("24:00").font(.caption2.monospacedDigit()).foregroundStyle(Alena.textDim)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("alena.fm.desk.timeline")
    }

    // MARK: - Pace Bar

    private var paceCockpitBar: some View {
        let pacers = fm.snapshot.pacers
        let avgUsed = pacers.isEmpty ? 0 : pacers.map(\.usedPct).reduce(0, +) / Double(pacers.count)
        let avgExpected = pacers.isEmpty ? 0 : pacers.map(\.expectedPct).reduce(0, +) / Double(pacers.count)
        let hotCount = pacers.filter { $0.status == .hot || $0.status == .critical }.count

        return glassCard(tint: hotCount > 0 ? Alena.amber : Alena.green) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("FLEET USAGE PACE")
                        .font(.caption2.weight(.bold))
                        .tracking(1.1)
                        .foregroundStyle(Alena.textMuted)
                    Spacer()
                    Text(String(format: "Avg %.0f%% used vs %.0f%% expected", avgUsed, avgExpected))
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(hotCount > 0 ? Alena.amber : Alena.green)
                }

                Meter(value: avgUsed / 100.0, color: hotCount > 0 ? Alena.amber : Alena.green)

                InsetHScroll(spacing: 8) {
                    ForEach(pacers) { pacer in
                        let c: Color = {
                            switch pacer.status {
                            case .under: return Alena.green
                            case .onTrack: return Alena.cyan
                            case .hot: return Alena.amber
                            case .critical: return Alena.red
                            }
                        }()
                        HStack(spacing: 6) {
                            Circle().fill(c).frame(width: 6, height: 6)
                            Text(pacer.displayName).font(.caption2.weight(.semibold)).foregroundStyle(Alena.text)
                            Text(String(format: "%.0f%%", pacer.usedPct)).font(.caption2.monospacedDigit()).foregroundStyle(c)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Color.white.opacity(0.06)))
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.fm.desk.paceBar")
    }

    // MARK: - Cockpit Posture Bodies

    private func wideCockpitBody(now: Date) -> some View {
        HStack(alignment: .top, spacing: 14) {
            machineTelemetrySection(columns: 2)
                .frame(maxWidth: .infinity)
            activeLanesTickerCard(now: now)
                .frame(width: 360)
        }
    }

    private func stackedCockpitBody(now: Date) -> some View {
        VStack(spacing: 14) {
            machineTelemetrySection(columns: layout.posture == .compact ? 1 : 2)
            activeLanesTickerCard(now: now)
        }
    }

    private func tabletopCockpitBody(now: Date) -> some View {
        VStack(spacing: 10) {
            machineTelemetrySection(columns: 3)
            activeLanesTickerCard(now: now)
        }
    }

    // MARK: - Machine Telemetry Cards

    private func machineTelemetrySection(columns: Int) -> some View {
        let nodes = fm.snapshot.topology.nodes
        return VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: "Machine Telemetry", trailing: "\(nodes.filter { $0.status == "online" }.count)/\(nodes.count) online")
            AdaptivePairGrid(items: nodes, columns: columns) { node in
                let tint: Color = node.role == "leader" ? Alena.green : (node.role == "gaming" ? Alena.violet : (node.status == "offline" ? Alena.textDim : Alena.cyan))
                glassCard(tint: tint) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(node.label)
                                .font(.headline)
                                .foregroundStyle(Alena.text)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Badge(text: node.role.replacingOccurrences(of: "_", with: " "), color: tint, filled: node.role == "leader")
                        }
                        Text(node.host)
                            .font(.caption2.monospaced())
                            .foregroundStyle(Alena.textDim)
                            .lineLimit(1)
                        if let cpu = node.cpuPct {
                            deskGauge("CPU", cpu / 100.0, "\(Int(cpu))%", cpu > 85 ? Alena.red : Alena.cyan)
                        }
                        if let gpu = node.gpuPct {
                            deskGauge("GPU", gpu / 100.0, "\(Int(gpu))%", gpu > 90 ? Alena.amber : Alena.violet)
                        }
                        if let ram = node.ramPct {
                            deskGauge("RAM", ram / 100.0, "\(Int(ram))%", ram > 90 ? Alena.red : Alena.green)
                        }
                    }
                }
                .accessibilityIdentifier("alena.fm.desk.machine.\(node.id)")
            }
        }
    }

    private func deskGauge(_ title: String, _ val: Double, _ text: String, _ color: Color) -> some View {
        VStack(spacing: 3) {
            HStack {
                Text(title).font(.caption2).foregroundStyle(Alena.textMuted)
                Spacer()
                Text(text).font(.caption2.monospacedDigit().weight(.bold)).foregroundStyle(Alena.text)
            }
            Meter(value: val, color: color)
        }
    }

    // MARK: - Active Lanes Ticker

    private func activeLanesTickerCard(now: Date) -> some View {
        let active = fm.snapshot.lanes.filter { $0.status == .running || $0.status == .paused || $0.status == .blocked }
        let shown = active.isEmpty ? Array(fm.snapshot.lanes.prefix(4)) : active

        return glassCard(tint: Alena.violet) {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle(text: "Active Lanes Ticker", trailing: "\(active.count) live")
                if shown.isEmpty {
                    Text("No coding lanes currently scheduled.")
                        .font(.footnote)
                        .foregroundStyle(Alena.textDim)
                } else {
                    ForEach(shown) { lane in
                        let elapsed = lane.status == .running ? max(lane.elapsedSec, Int(max(0, now.timeIntervalSince(lane.startedAt)))) : lane.elapsedSec
                        let statusColor: Color = lane.status == .running ? Alena.green : (lane.status == .paused ? Alena.amber : Alena.violet)
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 6) {
                                Circle().fill(statusColor).frame(width: 7, height: 7)
                                Text(lane.name)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(Alena.text)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Text(formatShortElapsed(elapsed))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(Alena.cyan)
                            }
                            Text("\(lane.machine) · \(lane.task)")
                                .font(.caption2)
                                .foregroundStyle(Alena.textMuted)
                                .lineLimit(1)
                            Meter(value: lane.progressPct / 100.0, color: statusColor)
                        }
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.04)))
                        .accessibilityIdentifier("alena.fm.desk.lane.\(lane.id)")
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.fm.desk.lanesTicker")
    }

    private func formatShortElapsed(_ sec: Int) -> String {
        let h = sec / 3600
        let m = (sec % 3600) / 60
        let s = sec % 60
        if h > 0 { return String(format: "%dh %02dm", h, m) }
        return String(format: "%02d:%02d", m, s)
    }
}
#endif
