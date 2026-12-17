import AVFoundation
import Combine
import FoundationModels
import SwiftUI
import UIKit

/// Connects the Mode A session to the existing stream and keeps the card's state above the layout host.
@MainActor
final class DuoLinkCoordinator: ObservableObject {
    let link: DuoLinkSession
    let speech = DuoLinkSpeech()
    let isDemo: Bool
    let scene: TFSceneState?
    @AppStorage("tf.duolink.scene.mode") private var savedStageMode = TFSceneStageMode.live
    @Published var stageMode = TFSceneStageMode.live {
        didSet {
            if !isDemo { savedStageMode = stageMode }
        }
    }
    let captionPosition = TFReadingPosition()
    private(set) var captionTurn = UUID()

    @Published var isPresented = false
    @Published private(set) var captions = ""
    @Published private(set) var receiving = false
    @Published var muted = false {
        didSet {
            if link.role == .speaker { speech.setMuted(muted) }
        }
    }
    @Published var localDraft = ""
    @Published private(set) var localAnswer = ""
    @Published private(set) var localBusy = false
    @Published private(set) var localError: String?

    private weak var voice: VoiceChat?
    private weak var avatarSpeech: TFAvatarSpeech?
    private var demoPeer: DuoLinkSession?
    private var demoTask: Task<Void, Never>?
    private var demoConsent: AnyCancellable?
    private var localTask: Task<Void, Never>?
    private var subscriptions: Set<AnyCancellable> = []
    private var foreground = true
    private var fallbackStarted = false
    private var formattedReply = false

    init(chat: ChatSession, voice: VoiceChat, avatarSpeech: TFAvatarSpeech) {
        self.voice = voice
        self.avatarSpeech = avatarSpeech
        isDemo = TFUITesting.isOn
        let role: DuoLinkRole = UIDevice.current.userInterfaceIdiom == .pad ? .speaker : .thinker
        scene = role == .speaker ? TFSceneState(demo: isDemo) : nil
        if isDemo {
            let (thinker, speaker) = LoopbackTransport.pair()
            link = DuoLinkSession(role: role, transport: role == .thinker ? thinker : speaker)
            let peer = DuoLinkSession(role: role.counterpart, transport: role == .thinker ? speaker : thinker)
            demoPeer = peer
            demoConsent = peer.$status.sink { [weak peer] status in
                guard status == .found else { return }
                // The in-process stand-in acts as the second person tapping Accept.
                Task { @MainActor in
                    guard let peer, peer.status == .found else { return }
                    if peer.role == .thinker, let candidate = peer.peers.first { peer.select(candidate) }
                    peer.accept()
                }
            }
            peer.onSpeakerEvent = { [weak peer] in
                if case .finish = $0 { peer?.speakerFinished() }
            }
        } else {
            link = DuoLinkSession(role: role, transport: MultipeerTransport(deviceName: UIDevice.current.name))
        }
        if role == .speaker && !isDemo { stageMode = savedStageMode }
        chat.onDuoLinkTurnStart = { [weak self] in self?.beginRemoteTurn() == true }
        chat.onDuoLinkPiece = { [weak self] in self?.link.stream($0) }
        chat.onDuoLinkTurnEnd = { [weak self] in self?.link.finishTurn($0) }
        link.onThinkerBackground = { [weak chat] in chat?.pauseDuoLinkTurn() }
        link.onSpeakerEvent = { [weak self] in self?.speakerEvent($0) }
        link.onFallback = { [weak self] text, complete in self?.speakFallback(text, complete: complete) }
        link.onConnected = { [weak self] in self?.connected() }
        speech.onDrained = { [weak link] in link?.speakerFinished() }

        voice.$speakAnswers.sink { [weak self] enabled in
            guard let self, self.link.role == .thinker else { return }
            self.speech.setMuted(!enabled)
        }.store(in: &subscriptions)

        let center = NotificationCenter.default
        for name in [UIApplication.didBecomeActiveNotification, UIApplication.didEnterBackgroundNotification] {
            center.publisher(for: name).sink { [weak self] notification in
                MainActor.assumeIsolated { self?.notification(notification) }
            }.store(in: &subscriptions)
        }
        for name in [Notification.Name.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification,
                     AVAudioSession.interruptionNotification] {
            center.publisher(for: name).receive(on: DispatchQueue.main).sink { [weak self] notification in
                self?.notification(notification)
            }.store(in: &subscriptions)
        }
    }

    func search() {
        link.search()
        guard let demoPeer else { return }
        demoTask?.cancel()
        demoTask = Task { [weak demoPeer] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            demoPeer?.search()
        }
    }

    func disconnect() {
        demoTask?.cancel()
        link.disconnect()
        demoPeer?.disconnect()
        cancelLocalReply()
        scene?.cancel()
    }

    func demoReply() {
        guard let demoPeer else { return }
        let thinker = link.role == .thinker ? link : demoPeer
        guard thinker.beginTurn() else { return }
        #if DEBUG
        if link.role == .speaker, ProcessInfo.processInfo.arguments.contains("-tfUISceneDemo") {
            demoTask = Task {
                thinker.stream("We’re in a pine forest at dusk, listening to the rain. ")
                do { try await Task.sleep(for: .seconds(4)) } catch { return }
                thinker.stream("A snowy peak rises into the sky at night. ")
                do { try await Task.sleep(for: .seconds(4)) } catch { return }
                thinker.stream("Now the ocean meets the sunrise beside a lighthouse.")
                if ProcessInfo.processInfo.arguments.contains("-tfUISceneLongCaptions") {
                    for index in 1...14 {
                        thinker.stream("\n\nPart \(index). Thank you for being here. We can take as much time as we need to make sense of everything we have talked about.")
                    }
                }
                thinker.finishTurn(.finished)
            }
            return
        }
        #endif
        thinker.stream("I’m here with you. ")
        thinker.stream("The Duo sent this reply as it was written.")
        thinker.finishTurn(.finished)
    }

    var localModelAvailable: Bool {
        guard !isDemo, #available(iOS 26.0, *) else { return false }
        return SystemLanguageModel.default.isAvailable
    }

    func askLocal() {
        let prompt = localDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard #available(iOS 26.0, *), case .paused = link.status, foreground, localModelAvailable,
              !localBusy, !prompt.isEmpty else { return }
        localError = nil
        localAnswer = ""
        localBusy = true
        localTask = Task { [weak self] in
            let session = LanguageModelSession()
            do {
                for try await snapshot in session.streamResponse(to: prompt) {
                    guard !Task.isCancelled, let self else { return }
                    self.localAnswer = snapshot.content
                }
            } catch {
                guard !Task.isCancelled else { return }
                self?.localError = "The iPad couldn’t answer locally. Try a different question."
            }
            self?.localBusy = false
            self?.localTask = nil
        }
    }

    private func cancelLocalReply() {
        localTask?.cancel()
        localTask = nil
        localBusy = false
    }

    private func beginRemoteTurn() -> Bool {
        guard link.role == .thinker else { return false }
        speech.stop()
        fallbackStarted = false
        formattedReply = false
        guard link.beginTurn() else { return false }
        voice?.yieldToDuoLink()
        return true
    }

    private func connected() {
        cancelLocalReply()
        if link.role == .speaker { speech.refreshPolicy() }
        guard isDemo, link.role == .speaker else { return }
        // Wait until both ends of the loopback hello have completed.
        Task { @MainActor [weak self] in self?.demoReply() }
    }

    private func speakerEvent(_ event: DuoLinkSession.SpeakerEvent) {
        switch event {
        case .start:
            voice?.yieldToDuoLink()
            avatarSpeech?.stop()
            captionPosition.resetToEnd()
            captionTurn = UUID()
            captions = ""
            receiving = true
            formattedReply = false
            speech.begin(muted: muted, foreground: foreground, dryRun: isDemo)
            scene?.start()
        case .piece(let text):
            captions += text
            // A fence or a long list stays legible in captions.
            if !formattedReply, text.contains(where: { $0 == "`" || $0.isNewline }) {
                formattedReply = captions.contains("```") || Self.hasLongList(captions)
            }
            speech.push(text, formatted: formattedReply)
            scene?.append(text)
        case .viseme(let cue):
            speech.receive(cue)
        case .finish:
            receiving = false
            speech.finish()
            scene?.finish()
        case .cancel:
            receiving = false
            speech.stop()
            link.speakerFinished()
            scene?.cancel()
        }
    }

    private func speakFallback(_ text: String, complete: Bool) {
        if !fallbackStarted {
            fallbackStarted = true
            speech.begin(muted: voice?.speakAnswers == false, foreground: foreground, dryRun: isDemo)
        }
        speech.push(text, formatted: text.contains("```") || Self.hasLongList(text))
        if complete { speech.finish() }
    }

    private static func hasLongList(_ text: String) -> Bool {
        text.split(separator: "\n").filter {
            $0.range(of: #"^\s*(?:[-*+] |\d+[.)] )"#, options: .regularExpression) != nil
        }.count >= 4
    }

    private func notification(_ notification: Notification) {
        switch notification.name {
        case UIApplication.didEnterBackgroundNotification:
            foreground = false
            cancelLocalReply()
            speech.stop()
            demoTask?.cancel()
            link.setForeground(false)
            scene?.cancel()
        case UIApplication.didBecomeActiveNotification:
            foreground = true
            link.setForeground(true)
        case AVAudioSession.interruptionNotification:
            if let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
               AVAudioSession.InterruptionType(rawValue: raw) == .began { speech.interrupted() }
        default:
            speech.refreshPolicy()
        }
    }
}
