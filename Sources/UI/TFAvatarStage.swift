import SwiftUI

/// Original placeholder: a folded lantern with a floating crown, drawn entirely from native shapes.
struct TFAvatarStage: View {
    let model: AppModel
    let kind: TFLayoutKind
    let active: Bool
    @ObservedObject private var speech: TFAvatarSpeech
    @ObservedObject private var chat: ChatSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    init(model: AppModel, kind: TFLayoutKind, active: Bool) {
        self.model = model
        self.kind = kind
        self.active = active
        _speech = ObservedObject(wrappedValue: model.avatarSpeech)
        _chat = ObservedObject(wrappedValue: model.chat)
    }

    private var reply: String? {
        guard chat.phase == .ready else { return nil }
        return chat.messages.last(where: { $0.role == .assistant && !$0.text.isEmpty })?.text
    }

    private var state: String {
        if speech.isSpeaking { return "Speaking" }
        if speech.isPending { return "Preparing voice" }
        if chat.phase == .generating { return "Thinking with you" }
        if chat.isModelMissing { return "Ready when a local model is installed" }
        return "One small step at a time"
    }

    var body: some View {
        GeometryReader { room in
            let visible = active && room.size.height >= 44 && room.size.width >= 44
            let horizontal = kind == .compact || (kind == .portrait && room.size.width > 500)
                || room.size.height < 170
            let arrangement = horizontal
                ? AnyLayout(HStackLayout(alignment: .center, spacing: 12))
                : AnyLayout(VStackLayout(spacing: 8))
            arrangement {
                TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !visible || reduceMotion || scenePhase != .active)) { timeline in
                    let time = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
                    TFLanternCharacter(time: time, speaking: speech.isSpeaking, still: reduceMotion)
                }
                .frame(width: horizontal ? min(140, room.size.width * 0.25) : min(180, room.size.width * 0.65),
                       height: horizontal ? max(0, min(140, room.size.height - 16)) : max(0, min(180, room.size.height * 0.48)))
                .accessibilityHidden(true)
                ScrollView {
                    VStack(alignment: horizontal ? .leading : .center, spacing: 6) {
                        Text("TensorFold")
                            .font(.headline)
                            .foregroundStyle(TFTheme.lavender)
                        Text(speech.notice ?? state)
                            .font(.caption)
                            .foregroundStyle(TFTheme.textSoft)
                            .multilineTextAlignment(horizontal ? .leading : .center)
                        Button {
                            if speech.isSpeaking || speech.isPending { speech.stop() }
                            else if let reply { speech.read(reply) }
                        } label: {
                            Label(speech.isSpeaking || speech.isPending ? "Stop speech" : "Read reply",
                                  systemImage: speech.isSpeaking || speech.isPending ? "stop.fill" : "speaker.wave.2")
                                .font(.subheadline)
                                .frame(minHeight: 44)
                        }
                        .disabled(reply == nil && !speech.isSpeaking && !speech.isPending)
                        .accessibilityIdentifier("tf.avatar.speech")
                    }
                    .frame(maxWidth: .infinity, alignment: horizontal ? .leading : .center)
                }
            }
            .padding(8)
            .frame(width: room.size.width, height: room.size.height)
            .background(TFTheme.surface.opacity(0.5))
            .clipped()
            .accessibilityElement(children: .contain)
            .accessibilityLabel("TensorFold avatar")
            .accessibilityValue(speech.isSpeaking ? "Speaking" : "Idle")
            .accessibilityIdentifier("tf.avatar")
            .accessibilityHidden(!visible)
            .allowsHitTesting(visible)
        }
    }
}

private struct TFLanternCharacter: View {
    let time: Double
    let speaking: Bool
    let still: Bool

    var body: some View {
        GeometryReader { room in
            let unit = min(room.size.width, room.size.height)
            let breath = still ? 1 : 1 + 0.025 * sin(time * 1.7)
            let blink = !still && time.truncatingRemainder(dividingBy: 5.3) < 0.16
            let mouth = speaking ? (still ? 0.10 : 0.06 + 0.08 * abs(sin(time * 13))) : 0.025
            ZStack {
                Ellipse()
                    .fill(TFTheme.magenta.opacity(0.16))
                    .frame(width: unit * 0.65, height: unit * 0.12)
                    .offset(y: unit * 0.40)
                ZStack {
                    TFLanternFold()
                        .fill(LinearGradient(colors: [TFTheme.lavender, TFTheme.deepMagenta],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                    TFLanternFold()
                        .stroke(TFTheme.lavender.opacity(0.6), lineWidth: 1.5)
                    Path { path in
                        path.move(to: CGPoint(x: unit * 0.36, y: unit * 0.04))
                        path.addLine(to: CGPoint(x: unit * 0.50, y: unit * 0.57))
                    }
                    .stroke(.white.opacity(0.2), lineWidth: 1)
                    HStack(spacing: unit * 0.18) {
                        Capsule().frame(width: unit * 0.05, height: unit * (blink ? 0.015 : 0.09))
                        Capsule().frame(width: unit * 0.05, height: unit * (blink ? 0.015 : 0.09))
                    }
                    .foregroundStyle(TFTheme.bg)
                    .offset(y: -unit * 0.025)
                    Capsule()
                        .fill(TFTheme.bg)
                        .frame(width: unit * 0.12, height: unit * mouth)
                        .offset(y: unit * 0.12)
                }
                .frame(width: unit * 0.72, height: unit * 0.64)
                .scaleEffect(x: 1, y: breath)
                RoundedRectangle(cornerRadius: unit * 0.025)
                    .fill(TFTheme.lavender)
                    .frame(width: unit * 0.13, height: unit * 0.13)
                    .rotationEffect(.degrees(45))
                    .offset(y: -unit * 0.41 + (still ? 0 : sin(time * 1.7) * unit * 0.015))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct TFLanternFold: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.width * 0.28, y: 0))
            path.addLine(to: CGPoint(x: rect.width * 0.76, y: rect.height * 0.05))
            path.addLine(to: CGPoint(x: rect.width, y: rect.height * 0.55))
            path.addLine(to: CGPoint(x: rect.width * 0.66, y: rect.height))
            path.addLine(to: CGPoint(x: rect.width * 0.18, y: rect.height * 0.89))
            path.addLine(to: CGPoint(x: 0, y: rect.height * 0.36))
            path.closeSubpath()
        }
    }
}
