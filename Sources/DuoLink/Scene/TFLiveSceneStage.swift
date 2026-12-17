import SwiftUI

struct TFLiveSceneStage: View {
    @ObservedObject var state: TFSceneState
    let speaking: Bool
    let paused: Bool
    let compact: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var transitionRunning = false
    @State private var motion = TFSceneMotion()
    @State private var light = TFSceneLight()

    private var still: Bool {
        #if DEBUG
        if TFUITesting.isOn, ProcessInfo.processInfo.arguments.contains("-tfUIReduceMotion") { return true }
        #endif
        return reduceMotion
    }

    private var animating: Bool { !still && !paused && scenePhase == .active }

    var body: some View {
        let display = state.display
        let reducedMotion = still
        ZStack(alignment: .topLeading) {
            TimelineView(.animation(minimumInterval: 1.0 / 60,
                                    paused: scenePhase != .active || (!animating && !transitionRunning))) { tick in
                let now = ProcessInfo.processInfo.systemUptime + tick.date.timeIntervalSinceNow
                let progress = (now - display.changedAt) / TFSceneDisplay.fadeDuration
                let time = reducedMotion ? 0 : motion.time(at: now)
                let glow = reducedMotion ? 0 : light.level(at: now) * (0.62 + 0.38 * sin(time * 3.1))
                Canvas(opaque: true, colorMode: .nonLinear, rendersAsynchronously: true) { context, size in
                    TFSceneCanvas.draw(context, size: size, display: display, progress: progress,
                                       time: time, glow: glow, still: reducedMotion)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Live Scene")
            .accessibilityValue(display.current.label)
            .accessibilityIdentifier("tf.scene.stage")

            Text(display.current.label)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
                .background(.black.opacity(0.56), in: Capsule())
                .environment(\.colorScheme, .dark)
                .accessibilityIdentifier("tf.scene.label")
                .padding(compact ? 12 : 16)
                .allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: compact ? 20 : 24))
        .overlay {
            RoundedRectangle(cornerRadius: compact ? 20 : 24)
                .strokeBorder(.white.opacity(0.17))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .onChange(of: animating, initial: true) { _, active in
            motion.setRunning(active, at: ProcessInfo.processInfo.systemUptime)
        }
        .onChange(of: speaking, initial: true) { _, active in
            light.setSpeaking(active, at: ProcessInfo.processInfo.systemUptime)
        }
        .task(id: display.changedAt) {
            let remaining = TFSceneDisplay.fadeDuration - (ProcessInfo.processInfo.systemUptime - display.changedAt)
            transitionRunning = remaining > 0
            guard remaining > 0 else { return }
            do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
            transitionRunning = false
        }
    }
}

private struct TFSceneMotion {
    private var offset = 0.0
    private var started: Double?

    func time(at now: Double) -> Double {
        offset + (started.map { now - $0 } ?? 0)
    }

    mutating func setRunning(_ active: Bool, at now: Double) {
        offset = time(at: now)
        started = active ? now : nil
    }
}

private struct TFSceneLight {
    private var from = 0.0
    private var target = 0.0
    private var changedAt = -Double.infinity

    func level(at now: Double) -> Double {
        let t = min(1, max(0, (now - changedAt) / 0.48))
        return from + (target - from) * t * t * (3 - 2 * t)
    }

    mutating func setSpeaking(_ speaking: Bool, at now: Double) {
        from = level(at: now)
        target = speaking ? 1 : 0
        changedAt = now
    }
}


struct TFSceneHistory: View {
    @ObservedObject var state: TFSceneState

    var body: some View {
        if !state.display.recentLabels.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Recent scenes")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(TFTheme.textMuted)
                    .accessibilityAddTraits(.isHeader)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { labels }
                    VStack(alignment: .leading, spacing: 8) { labels }
                }
            }
            .padding(.horizontal, 4)
        }
    }

    private var labels: some View {
        ForEach(state.display.recentLabels, id: \.self) { label in
            Text(label)
                .font(.footnote)
                .foregroundStyle(TFTheme.textSoft)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(TFTheme.surfaceRaised, in: Capsule())
        }
    }
}
