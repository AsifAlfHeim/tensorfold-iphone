import SwiftUI

struct DuoLinkPresentation: ViewModifier {
    @ObservedObject var coordinator: DuoLinkCoordinator
    @ObservedObject var link: DuoLinkSession
    let kind: TFLayoutKind

    init(coordinator: DuoLinkCoordinator, window: CGRect, posture: TFHingePosture?) {
        self.coordinator = coordinator
        link = coordinator.link
        #if DEBUG
        if coordinator.isDemo, coordinator.link.role == .speaker, let forced = TFDebugLayout.kind {
            kind = forced
            return
        }
        #endif
        kind = TFLayoutResolver.resolve(window: TFWindowSize(width: window.width, height: window.height), posture: posture)
    }

    private var title: String { link.role == .thinker ? "Pair iPad" : "Be the voice" }

    func body(content: Content) -> some View {
        content
            .tfAccessibilityHidden(when: coordinator.isPresented)
            .allowsHitTesting(!coordinator.isPresented)
            .overlay {
                if coordinator.isPresented {
                    DuoLinkCard(coordinator: coordinator, link: link, speech: coordinator.speech, kind: kind, title: title)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        coordinator.isPresented.toggle()
                    } label: {
                        Image(systemName: link.isPaired ? "link.circle.fill" : "link.circle")
                            .foregroundStyle(link.isPaired ? TFTheme.hotpink : TFTheme.lavender)
                    }
                    .accessibilityLabel(title)
                    .accessibilityValue(link.isPaired ? "Connected" : "")
                    .accessibilityIdentifier("tf.duolink.open")
                }
            }
    }

}

private struct DuoLinkCard: View {
    @ObservedObject var coordinator: DuoLinkCoordinator
    @ObservedObject var link: DuoLinkSession
    @ObservedObject var speech: DuoLinkSpeech
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    let kind: TFLayoutKind
    let title: String

    var body: some View {
        GeometryReader { room in
            let horizontal = kind == .landscape || (kind == .compact && room.size.width >= 580)
            let columns = horizontal && !typeSize.isAccessibilitySize
            let stage = link.role == .speaker && (link.isPaired || link.status.isPaused)
            let live = stage && coordinator.stageMode == .live
            let wideCard = live ? sceneUsesColumns(in: room.size) : columns
            let arrangement = columns
                ? AnyLayout(HStackLayout(alignment: .center, spacing: 24))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: kind == .compact ? 12 : 24))
            ScrollView {
                VStack(alignment: .leading, spacing: kind == .compact ? 12 : 20) {
                    header
                    if stage, let scene = coordinator.scene {
                        speakerStage(scene, in: room.size, avatarColumns: columns)
                    } else {
                        arrangement {
                            pairingIntro
                                .frame(maxWidth: columns ? 360 : .infinity, alignment: .leading)
                                .frame(minHeight: kind == .tabletop ? room.size.height * 0.34 : nil,
                                       alignment: .center)
                            if kind == .tabletop { Divider().overlay(TFTheme.border) }
                            controls
                                .frame(maxWidth: columns ? 480 : .infinity, alignment: .leading)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(maxWidth: wideCard ? 1_060 : 640)
                .padding(kind == .compact ? 16 : 24)
                .frame(maxWidth: .infinity, minHeight: room.size.height, alignment: .top)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background {
                ZStack(alignment: .top) {
                    TFTheme.bg
                    RadialGradient(colors: [TFTheme.deepMagenta.opacity(0.32), .clear],
                                   center: .topLeading, startRadius: 8, endRadius: 620)
                }
                .ignoresSafeArea(edges: .bottom)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tf.duolink.card")
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
                .font(kind == .compact ? .title2.bold() : .largeTitle.bold())
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            Button {
                coordinator.isPresented = false
            } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .background(TFTheme.surfaceRaised, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close pairing")
            .accessibilityIdentifier("tf.duolink.close")
        }
        .foregroundStyle(TFTheme.textSoft)
    }

    private var pairingIntro: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(link.role == .thinker ? "Think here. Speak on iPad." : "Give the Duo a voice.")
                .font(kind == .compact ? .headline : .title2.weight(.semibold))
                .foregroundStyle(TFTheme.lavender)
            Text(link.role == .thinker
                 ? "On the nearby iPad, open TF Duo and tap Be the voice."
                 : "On the nearby Duo, open TF Duo and tap Pair iPad.")
                .font(.subheadline)
                .foregroundStyle(TFTheme.textMuted)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: presentation.symbol)
                    .foregroundStyle(presentation.color)
                    .accessibilityHidden(true)
                Text(presentation.title)
                    .font(.headline)
                    .foregroundStyle(TFTheme.textSoft)
                    .accessibilityIdentifier("tf.duolink.status")
            }
            if let detail = presentation.detail {
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(TFTheme.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            switch link.status {
            case .idle:
                action(link.role == .thinker ? "Find an iPad" : "Look for the Duo", id: "search",
                       symbol: "dot.radiowaves.left.and.right", primary: true, coordinator.search)
            case .searching, .found:
                discoveryActions
            case .connecting:
                HStack(spacing: 8) {
                    ProgressView().accessibilityHidden(true)
                    Text("Waiting for both devices")
                        .font(.subheadline)
                }
                action("Cancel", id: "cancel", symbol: "xmark", coordinator.disconnect)
            case .connected:
                if link.role == .speaker {
                    Toggle("Mute voice", isOn: $coordinator.muted)
                        .tint(TFTheme.magenta)
                        .accessibilityIdentifier("tf.duolink.mute")
                }
                action("Test link", id: "ping", symbol: "waveform.path", link.testLink)
                    .disabled(link.testingLink)
                if link.testingLink { ProgressView().accessibilityLabel("Testing the link") }
                if let latency = link.latencyMilliseconds {
                    Text("\(latency) ms round trip")
                        .font(.subheadline.monospacedDigit())
                        .accessibilityIdentifier("tf.duolink.latency")
                }
                if link.pingTimedOut {
                    Text("No response. Try the link test again.")
                        .font(.subheadline)
                }
                if coordinator.isDemo, link.role == .thinker {
                    action("Send demo reply", id: "demo", symbol: "text.bubble", coordinator.demoReply)
                }
                action("Disconnect", id: "disconnect", symbol: "xmark.circle", coordinator.disconnect)
            case .paused:
                action("Disconnect", id: "disconnect", symbol: "xmark.circle", coordinator.disconnect)
            case .error:
                action("Try again", id: "search", symbol: "arrow.clockwise", primary: true, coordinator.search)
            }
            if link.role == .thinker, link.usedLocalVoice {
                Text("This reply returned to the Duo.")
                    .font(.subheadline)
                    .foregroundStyle(TFTheme.lavender)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(TFTheme.surface, in: RoundedRectangle(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(TFTheme.border) }
    }

    @ViewBuilder private var discoveryActions: some View {
        if let invitation = link.invitation {
            action("Accept \(invitation.name)", id: "accept", symbol: "checkmark", primary: true, link.accept)
            action("Decline", id: "decline", symbol: "xmark", link.decline)
        } else {
            if link.peers.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().accessibilityHidden(true)
                    Text("Looking nearby…").font(.subheadline)
                }
            }
            ForEach(link.peers.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) { peer in
                let selected = link.selection == peer
                Button {
                    link.select(peer)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        Text(peer.name)
                        Spacer(minLength: 0)
                        Image(systemName: "ipad")
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(TFTheme.surfaceRaised, in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("tf.duolink.peer")
            }
            if let selection = link.selection {
                action("Accept \(selection.name)", id: "accept", symbol: "checkmark", primary: true, link.accept)
            }
            action("Cancel", id: "cancel", symbol: "xmark", coordinator.disconnect)
        }
    }

    private func speakerStage(_ scene: TFSceneState, in room: CGSize, avatarColumns: Bool) -> some View {
        let live = coordinator.stageMode == .live
        let columns = live ? sceneUsesColumns(in: room) : avatarColumns
        let separateCaptions = typeSize.isAccessibilitySize || link.status.isPaused
        return VStack(alignment: .leading, spacing: kind == .compact ? 8 : 16) {
            modePicker
            TFSceneStageLayout(mode: coordinator.stageMode, kind: kind, columns: columns,
                               separateCaptions: separateCaptions, artworkHeight: sceneHeight(in: room),
                               availableWidth: min(columns ? 1_060 : 640, room.width)) {
                if live {
                    TFLiveSceneStage(state: scene, speaking: speech.speaking || coordinator.receiving,
                                     paused: link.status.isPaused, compact: kind == .compact)
                } else {
                    avatar(side: avatarSide(in: room, columns: columns))
                }
                controls
                    .accessibilitySortPriority(2)
                captionPanel(live: live, overlaid: live && !separateCaptions)
                    .accessibilitySortPriority(1)
            }
            if live { TFSceneHistory(state: scene) }
        }
        .frame(maxWidth: .infinity)
    }

    private var modePicker: some View {
        let arrangement = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 4))
        return arrangement {
            ForEach(TFSceneStageMode.allCases, id: \.self) { mode in
                let selected = coordinator.stageMode == mode
                Button {
                    coordinator.stageMode = mode
                } label: {
                    Text(mode.title)
                        .font(.subheadline.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .frame(minHeight: 44)
                        .padding(.horizontal, kind == .compact ? 8 : 12)
                        .foregroundStyle(selected ? .white : TFTheme.textSoft)
                        .background(selected ? TFTheme.deepMagenta : .clear, in: Capsule())
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: selected)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("tf.scene.mode.\(mode.rawValue)")
            }
        }
        .padding(4)
        .background(TFTheme.surfaceRaised, in: RoundedRectangle(cornerRadius: 28))
        .overlay { RoundedRectangle(cornerRadius: 28).strokeBorder(TFTheme.border).allowsHitTesting(false) }
    }

    private func sceneUsesColumns(in room: CGSize) -> Bool {
        kind == .landscape && room.width >= 780 && !typeSize.isAccessibilitySize
    }

    private func sceneHeight(in room: CGSize) -> CGFloat {
        if typeSize.isAccessibilitySize { return kind == .compact ? 224 : 300 }
        switch kind {
        case .compact: return 348
        case .portrait: return min(688, max(444, room.height * 0.53))
        case .landscape: return min(672, max(440, room.height * 0.70))
        case .tabletop: return min(420, max(344, room.height * 0.42))
        }
    }

    private func avatar(side: CGFloat) -> some View {
        let still = reduceMotion || speech.reason != nil || link.status.isPaused
        return VStack(alignment: .center, spacing: 8) {
            TimelineView(.animation(minimumInterval: 1.0 / 24, paused: still)) { tick in
                TFLanternCharacter(time: tick.date.timeIntervalSinceReferenceDate, speaking: speech.speaking,
                                   still: still, cue: still ? .rest : speech.viseme)
            }
            .frame(width: side, height: side)
            .accessibilityHidden(true)
            Text(speech.speaking ? "Speaking" : coordinator.receiving ? "Receiving reply" : "TensorFold")
                .font(.headline)
                .foregroundStyle(TFTheme.lavender)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("TensorFold avatar")
        .accessibilityValue(speech.speaking ? "Speaking" : coordinator.receiving ? "Receiving reply" : "Idle")
        .accessibilityIdentifier("tf.duolink.avatar")
    }

    private func captionPanel(live: Bool, overlaid: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Captions")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            if let reason = speech.reason {
                Text(reason.caption)
                    .font(.subheadline)
                    .foregroundStyle(TFTheme.lavender)
                    .accessibilityIdentifier("tf.duolink.captionReason")
            } else if coordinator.muted {
                Text("Voice is muted.")
                    .font(.subheadline)
                    .foregroundStyle(TFTheme.lavender)
            }
            TFAnchoredScrollView(identifier: "tf.duolink.captionScroll", position: coordinator.captionPosition,
                                 maxWidth: 480, horizontalPadding: 0) { rows, _ in
                VStack(spacing: 0) {
                    rows.row(coordinator.captionTurn, length: coordinator.captions.utf16.count) {
                        Text(coordinator.captions.isEmpty ? "Replies from the Duo will appear here." : coordinator.captions)
                            .font(.body)
                            .foregroundStyle(coordinator.captions.isEmpty ? TFTheme.textMuted : TFTheme.textSoft)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .accessibilityIdentifier("tf.duolink.captions")
                    }
                    Color.clear.frame(height: 1).id(TFScrollMark.end).accessibilityHidden(true)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: live ? (kind == .compact || kind == .tabletop ? 116 : 152)
                                : (kind == .compact ? 160 : 208))
            if link.status.isPaused { localPrompt }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background {
            if overlaid {
                RoundedRectangle(cornerRadius: 20)
                    .fill(.ultraThinMaterial)
                    .overlay { RoundedRectangle(cornerRadius: 20).fill(Color(rgb: 0x0A1221).opacity(0.88)) }
                    .environment(\.colorScheme, .dark)
            } else {
                RoundedRectangle(cornerRadius: 20).fill(TFTheme.surface)
            }
        }
        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(TFTheme.border).allowsHitTesting(false) }
    }

    @ViewBuilder private var localPrompt: some View {
        if coordinator.localModelAvailable || !coordinator.localAnswer.isEmpty {
            Divider().padding(.vertical, 4)
            Text("Ask on this iPad").font(.headline)
            if coordinator.localModelAvailable {
                TextField("Question for the iPad", text: $coordinator.localDraft, axis: .vertical)
                    .lineLimit(2...5)
                    .padding(8)
                    .background(TFTheme.surfaceRaised, in: RoundedRectangle(cornerRadius: 8))
                action("Ask locally", id: "local", symbol: "text.bubble", coordinator.askLocal)
                    .disabled(coordinator.localBusy || coordinator.localDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if coordinator.localBusy { ProgressView().accessibilityLabel("iPad is answering") }
            }
            if let error = coordinator.localError { Text(error).font(.subheadline) }
            if !coordinator.localAnswer.isEmpty { Text(coordinator.localAnswer).textSelection(.enabled) }
        }
    }

    private func action(_ title: String, id: String, symbol: String, primary: Bool = false,
                        _ handler: @escaping () -> Void) -> some View {
        Button(action: handler) {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.horizontal, 12)
                .foregroundStyle(primary ? .white : TFTheme.textSoft)
                .background(primary ? TFTheme.deepMagenta : TFTheme.surfaceRaised,
                            in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("tf.duolink.\(id)")
    }

    private func avatarSide(in room: CGSize, columns: Bool) -> CGFloat {
        switch kind {
        case .compact: return columns ? 144 : min(176, room.width * 0.52)
        case .portrait: return min(420, room.width * 0.52, room.height * 0.40)
        case .landscape: return min(520, room.width * 0.43, room.height * 0.78)
        case .tabletop: return min(304, room.width * 0.56, room.height * 0.36)
        }
    }

    private var presentation: (title: String, detail: String?, symbol: String, color: Color) {
        switch link.status {
        case .idle:
            return ("Ready to pair", "Keep both apps in front and accept the pairing on each device.", "link", TFTheme.lavender)
        case .searching:
            return ("Searching", "Keep the other device nearby with TF Duo open.", "dot.radiowaves.left.and.right", TFTheme.lavender)
        case .found:
            let detail = link.invitation.map { "\($0.name) wants to pair with this iPad." } ?? "Select the iPad you want to pair."
            return ("Found", detail, "link", TFTheme.lavender)
        case .connecting(let peer):
            return ("Connecting", peer.name, "link", TFTheme.lavender)
        case .connected(let peer):
            return ("Connected", peer.name, "checkmark.circle.fill", .green)
        case .paused(let peer):
            return ("Paused", "Open TF Duo on \(peer.name) to reconnect.", "pause.circle.fill", .orange)
        case .error(let why):
            return ("Pairing error", why, "exclamationmark.circle.fill", .orange)
        }
    }
}

private extension DuoLinkSession.Status {
    var isPaused: Bool {
        if case .paused = self { return true }
        return false
    }
}

private extension DuoLinkSpeechPolicy.Reason {
    var caption: String {
        switch self {
        case .muted: return "Voice is muted. Captions are on."
        case .lowPower: return "Low Power Mode is on. Captions are on."
        case .thermal: return "The iPad is warm. Captions are on."
        case .background: return "Voice paused. Captions are on."
        case .unavailable: return "The local voice is unavailable. Captions are on."
        case .formatted: return "Code and long lists are shown in captions."
        }
    }
}
