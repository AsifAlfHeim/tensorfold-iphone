import SwiftUI

/// Original placeholder: a folded lantern with a floating crown, drawn entirely from native shapes.
struct TFAvatarStage: View {
    let model: AppModel
    let kind: TFLayoutKind
    let workspace: Bool
    let active: Bool
    @ObservedObject private var speech: TFAvatarSpeech
    @ObservedObject private var chat: ChatSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    init(model: AppModel, kind: TFLayoutKind, workspace: Bool, active: Bool) {
        self.model = model
        self.kind = kind
        self.workspace = workspace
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
        if chat.phase == .generating { return "Preparing a reply" }
        if chat.isModelMissing { return "Ready when a local model is installed" }
        return "Ready to chat"
    }

    var body: some View {
        GeometryReader { room in
            let visible = active && room.size.height >= TFSpace.touch && room.size.width >= TFSpace.touch
            let presentation = TFAvatarPresentation.choose(kind: kind, workspace: workspace,
                                                           height: Double(room.size.height))
            let strip = presentation == .strip
            let character = characterSize(presentation, in: room.size)
            // One set of children in every presentation: a new window moves them and rebuilds none.
            let arrangement = strip
                ? AnyLayout(HStackLayout(alignment: .center, spacing: TFSpace.x2))
                : AnyLayout(VStackLayout(spacing: TFSpace.x1))
            arrangement {
                Group {
                    if visible, !reduceMotion, scenePhase == .active {
                        TimelineView(.animation(minimumInterval: 1.0 / 24)) { timeline in
                            TFLanternCharacter(time: timeline.date.timeIntervalSinceReferenceDate,
                                               speaking: speech.isSpeaking, still: false)
                        }
                    } else {
                        TFLanternCharacter(time: 0, speaking: speech.isSpeaking, still: true)
                    }
                }
                .frame(width: character.width, height: character.height)
                .accessibilityHidden(true)
                ScrollView {
                    VStack(alignment: strip ? .leading : .center, spacing: TFSpace.x1) {
                        Text("TensorFold")
                            .font(strip ? TFType.body.weight(.semibold) : TFType.title)
                            .foregroundStyle(TFTheme.lavender)
                        Text(speech.notice ?? state)
                            .font(TFType.note)
                            .foregroundStyle(TFTheme.textSoft)
                    }
                    .multilineTextAlignment(strip ? .leading : .center)
                    .frame(maxWidth: .infinity, alignment: strip ? .leading : .center)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: strip ? 56 : 52)
                .accessibilityHidden(true)
                speechButton(iconOnly: strip)
            }
            .padding(TFSpace.x2)
            .frame(maxWidth: .infinity, maxHeight: .infinity,
                   alignment: presentation == .standing ? .bottom : .center)
            .background { backdrop(presentation) }
            .frame(width: room.size.width, height: room.size.height)
            .clipped()
            .accessibilityElement(children: .contain)
            .accessibilityLabel("TensorFold avatar")
            .accessibilityValue(speech.notice ?? state)
            .accessibilityIdentifier("tf.avatar")
            .tfAccessibilityHidden(when: !visible)
            .allowsHitTesting(visible)
        }
    }

    private func characterSize(_ presentation: TFAvatarPresentation, in room: CGSize) -> CGSize {
        if presentation == .strip {
            let side = max(0, min(72, room.width * 0.22, room.height - 2 * TFSpace.x2))
            return CGSize(width: side, height: side)
        }
        // 124 points stay free for the state, the button, the spacing and the padding.
        let cap: CGFloat = presentation == .standing ? 220 : 180
        let side = max(0, min(cap, room.width - 16, room.height - 124))
        return CGSize(width: side, height: side)
    }

    private func speechButton(iconOnly: Bool) -> some View {
        let busy = speech.isSpeaking || speech.isPending
        let title = busy ? "Stop speech" : "Read reply"
        let symbol = busy ? "stop.fill" : "speaker.wave.2"
        return Button {
            if busy { speech.stop() } else if let reply { speech.read(reply) }
        } label: {
            ViewThatFits(in: .horizontal) {
                if !iconOnly {
                    Label(title, systemImage: symbol).fixedSize()
                }
                Image(systemName: symbol)
                    .frame(width: TFSpace.touch)
            }
            .frame(minHeight: TFSpace.touch)
            .font(TFType.body)
            .contentShape(Rectangle())
        }
        .disabled(reply == nil && !busy)
        .accessibilityLabel(title)
        .accessibilityIdentifier("tf.avatar.speech")
    }

    @ViewBuilder
    private func backdrop(_ presentation: TFAvatarPresentation) -> some View {
        switch presentation {
        case .strip:
            TFTheme.surface.opacity(0.5)
        case .stage:
            RadialGradient(colors: [TFTheme.magenta.opacity(0.14), .clear],
                           center: UnitPoint(x: 0.5, y: 0.35), startRadius: 4, endRadius: 190)
        case .card:
            RoundedRectangle(cornerRadius: TFRadius.card)
                .fill(TFTheme.surface.opacity(0.6))
                .overlay { RoundedRectangle(cornerRadius: TFRadius.card).strokeBorder(TFTheme.border) }
                .padding(TFSpace.x1)
        case .standing:
            LinearGradient(colors: [.clear, TFTheme.deepMagenta.opacity(0.18)],
                           startPoint: .top, endPoint: .bottom)
        }
    }
}

struct TFLanternCharacter: View {
    let time: Double
    let speaking: Bool
    let still: Bool
    var cue: DuoLinkViseme? = nil

    var body: some View {
        GeometryReader { room in
            let unit = min(room.size.width, room.size.height)
            let breath = still ? 1 : 1 + 0.025 * sin(time * 1.7)
            let blink = !still && time.truncatingRemainder(dividingBy: 5.3) < 0.16
            let mouth = cue?.shape ?? (0.12, speaking ? (still ? 0.10 : 0.06 + 0.08 * abs(sin(time * 13))) : 0.025)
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
                        .frame(width: unit * mouth.0, height: unit * mouth.1)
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

private extension DuoLinkViseme {
    var shape: (CGFloat, CGFloat) {
        switch self {
        case .rest: return (0.12, 0.025)
        case .ai: return (0.14, 0.12)
        case .e: return (0.18, 0.055)
        case .o: return (0.095, 0.12)
        case .u: return (0.065, 0.075)
        case .fv: return (0.13, 0.035)
        case .mbp: return (0.095, 0.018)
        case .lth: return (0.13, 0.075)
        }
    }
}
