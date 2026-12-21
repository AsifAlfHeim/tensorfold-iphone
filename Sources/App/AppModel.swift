import Combine
import Foundation

/// Everything that outlives a screen, created once at launch.
///
/// Folding, opening and turning the phone only changes how `TFLayoutHost` arranges these objects. None of them is
/// rebuilt, so a reply keeps streaming and the microphone keeps listening while the layout changes.
@MainActor
final class AppModel: ObservableObject {
    let chat = ChatSession()
    let alena = AlenaAppStore()
    let voice = VoiceChat()
    let avatarSpeech = TFAvatarSpeech()
    let place = TFPlaceState()
    let composer = TFComposerState()
    let downloads = ModelDownloadCenter.shared
    let memory: MemoryLibrary
    let duoLink: DuoLinkCoordinator
    let scenes = SceneStudio.shared

    private var started = false
    private var subscriptions: Set<AnyCancellable> = []

    init(memoryStore: MemoryStore? = nil) {
        memory = MemoryLibrary(store: memoryStore ?? (TFUITesting.isOn
            ? InMemoryStore(items: TFUITesting.demoMemories())
            : FileMemoryStore(url: URL.applicationSupportDirectory
                .appendingPathComponent("TensorFoldMemory", isDirectory: true)
                .appendingPathComponent("memory.json"))))
        duoLink = DuoLinkCoordinator(chat: chat, voice: voice, avatarSpeech: avatarSpeech)
        voice.attach(chat)
        voice.onPrompt = { [weak self] words in self?.alena.submit(words) }
        voice.onUnsent = { [weak self] words in self?.alena.draft.append(words) }

        // Straight from the voice layer and not through a view: no word gets lost while the views are rearranged.
        voice.$mode
            .map { $0 == .listening }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] listening in
                if listening { self?.composer.draft.listeningBegan() } else { self?.composer.draft.listeningEnded() }
            }
            .store(in: &subscriptions)
        voice.$transcript
            .dropFirst()
            .sink { [weak self] words in self?.composer.draft.hear(words) }
            .store(in: &subscriptions)

        chat.$phase
            .sink { [weak self] phase in
                if phase != .ready { self?.avatarSpeech.stop() }
            }
            .store(in: &subscriptions)

        // A new chat and a change of model both empty the conversation. The place in the old one goes with it.
        chat.$messages
            .filter { $0.isEmpty }
            .sink { [weak self] _ in
                self?.place.readingPosition.keeper.reset(startsAtTop: true)
                self?.avatarSpeech.stop()
            }
            .store(in: &subscriptions)
        shareMemoryWithScenes()
    }

    /// The chat model and the image model are each several gigabytes: the illustrated reader borrows the chat
    /// model's memory and hands it back when it closes.
    private func shareMemoryWithScenes() {
        scenes.borrowMemory = { [weak self] in
            guard let chat = self?.chat else { return }
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                chat.releaseForScenes { done.resume() }
            }
        }
        scenes.returnMemory = { [weak self] in self?.chat.restoreAfterScenes() }
        // Delivered on the next turn of the run loop, after the published value has changed.
        scenes.$isReaderOpen
            .combineLatest(chat.$phase)
            .receive(on: RunLoop.main)
            .sink { [weak self] open, _ in
                guard let self else { return }
                let needs = open && scenes.needsModelMemory
                let busy = chat.phase == .loading || chat.phase == .generating || chat.phase == .ready
                let blocked = needs && busy
                if scenes.isBlocked != blocked {
                    scenes.isBlocked = blocked
                    if !blocked { scenes.kick() }
                }
                if needs, chat.phase == .ready { chat.releaseForScenes { [weak self] in self?.scenes.kick() } }
            }
            .store(in: &subscriptions)
        scenes.$isReaderOpen
            .removeDuplicates()
            .dropFirst()
            .filter { !$0 }
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.chat.restoreAfterScenes() }
            .store(in: &subscriptions)
    }

    /// Safe to call again: `onAppear` can fire more than once.
    func start() {
        guard !started else { return }
        started = true
        if TFUITesting.isOn {
            chat.availableModels = []
            chat.status = TFUITesting.status
            chat.phase = TFUITesting.screen.showsDownload ? .idle : .ready
            if TFUITesting.screen == .conversation {
                chat.messages = TFUITesting.demoMessages()
                composer.text = TFUITesting.draft
            }
            if TFUITesting.showsBanners { voice.noteZeroVolume() }
            if TFUITesting.opensSceneReader { place.showSceneReader = true }
            return
        }
        chat.load()
    }

    func sendDraft() {
        guard chat.phase == .ready, !TFUITesting.isOn else { return }
        if place.showAssistant {
            guard !composer.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            memory.loadIfNeeded()
            guard memory.hasLoaded else { return }
            do {
                try MemoryAssistant.send(message: composer.text, memory: memory.items, engine: chat,
                                         personality: place.avatarEnabled ? .tensorFold : .standard)
                composer.draft.clear()
            } catch {
                chat.messages.append(ChatMessage(role: .note, text: error.localizedDescription))
            }
            return
        }
        // Sending while the mic is still listening is a spoken question: let the voice layer send it, so the
        // microphone is released and the answer is read aloud like any other turn.
        if voice.mode == .listening {
            voice.micTapped()
            return
        }
        chat.send(composer.text)
        composer.draft.clear()
    }

    func openAssistant(_ pane: TFPlaceState.AssistantPane? = nil) {
        memory.loadIfNeeded()
        if let pane { place.assistantPane = pane }
        voice.setAssistantActive(true)
        place.showAssistant = true
    }

    func setAvatarEnabled(_ enabled: Bool) {
        place.avatarEnabled = enabled
        if enabled { place.assistantPane = .chat } else { avatarSpeech.stop() }
    }

    func closeAssistant() {
        avatarSpeech.stop()
        place.showAssistant = false
        voice.setAssistantActive(false)
    }

    func saveResult(_ text: String) {
        memory.loadIfNeeded()
        guard memory.hasLoaded else { return }
        memory.add(text: text, kind: .result)
    }

    /// The file picked with "Attach PDF": read it off the main thread and attach it to the next question.
    func attachDocument(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let url = urls.first else {
            if case .failure(let error) = result {
                chat.messages.append(ChatMessage(role: .note, text: "⚠️ \(error.localizedDescription)"))
            }
            return
        }
        composer.readingDocument = true
        Task {
            let loaded = await Task.detached(priority: .userInitiated) { Result { try AttachedDocument.load(from: url) } }.value
            composer.readingDocument = false
            switch loaded {
            case .success(let doc): chat.attachedDocument = doc
            case .failure(let error): chat.messages.append(ChatMessage(role: .note, text: "⚠️ \(error.localizedDescription)"))
            }
        }
    }

    /// Whether picking this model should open the download screen.
    func offersDownload(_ family: ModelFamily) -> Bool {
        !chat.availableModels.contains(family) && downloads.manifest(family) != nil
    }

    /// A model folder appeared or went away: look again, and load or unload to match.
    func modelsChanged() {
        guard !TFUITesting.isOn else { return }
        chat.availableModels = ModelDiscovery.availableFamilies()
        let present = chat.availableModels.contains(chat.selectedModel)
        if present, chat.phase == .idle || chat.phase.isFailure {
            chat.load()
        } else if chat.phase == .ready, !present {
            chat.reload()
        }
    }
}
