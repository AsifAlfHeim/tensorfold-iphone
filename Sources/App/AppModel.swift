import Combine
import Foundation

/// Everything that outlives a screen, created once at launch.
///
/// Folding, opening and turning the phone only changes how `TFLayoutHost` arranges these objects. None of them is
/// rebuilt, so a reply keeps streaming and the microphone keeps listening while the layout changes.
@MainActor
final class AppModel: ObservableObject {
    let chat = ChatSession()
    let voice = VoiceChat()
    let place = TFPlaceState()
    let composer = TFComposerState()
    let downloads = ModelDownloadCenter.shared

    private var started = false
    private var subscriptions: Set<AnyCancellable> = []

    init() {
        voice.attach(chat)
        voice.onUnsent = { [weak self] words in self?.composer.draft.keepUnsent(words) }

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

        // A new chat and a change of model both empty the conversation. The place in the old one goes with it.
        chat.$messages
            .filter { $0.isEmpty }
            .sink { [weak self] _ in self?.place.scroll.reset(startsAtTop: true) }
            .store(in: &subscriptions)
    }

    /// Safe to call again: `onAppear` can fire more than once.
    func start() {
        guard !started else { return }
        started = true
        if TFUITesting.isOn {
            // UI tests: no engine, no model, no permission prompt. A fixed conversation and a draft instead.
            chat.messages = TFUITesting.demoMessages()
            chat.status = TFUITesting.status
            chat.phase = .ready
            composer.text = TFUITesting.draft
            return
        }
        chat.load()
    }

    func sendDraft() {
        guard chat.phase == .ready, !TFUITesting.isOn else { return }
        // Sending while the mic is still listening is a spoken question: let the voice layer send it, so the
        // microphone is released and the answer is read aloud like any other turn.
        if voice.mode == .listening {
            voice.micTapped()
            return
        }
        chat.send(composer.text)
        composer.draft.clear()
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
