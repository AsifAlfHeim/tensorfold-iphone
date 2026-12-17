import Combine
import Foundation
import UIKit

/// Where the user is, kept out of the views.
///
/// Messages, streaming and voice live in `ChatSession` and `VoiceChat`. This holds what else makes up a place: the
/// open sheet, the spot in the conversation and the layout on screen.
@MainActor
final class TFPlaceState: ObservableObject {
    enum AssistantPane { case chat, memory }

    @Published var showAssistant = false
    /// A presentation choice, retained through window changes and visits to Memory or regular chat.
    @Published var avatarEnabled = false
    @Published var assistantPane: AssistantPane = .chat

    // A sheet belongs to the place and not to a layout: folding the phone must not close the download screen.
    @Published var showCheck = false
    @Published var showModels = false
    @Published var showAbout = false
    @Published var downloadFamily: ModelFamily?
    /// The document picker for "Attach PDF". Kept here for the same reason as the sheets.
    @Published var showFileImporter = false
    @Published var showSceneReader = false

    /// How far the phone is open, once it has come to rest.
    @Published private(set) var posture: TFHingePosture?

    // Not published: both change on every scroll step or layout pass, and nothing on screen shows them.
    let readingPosition = TFReadingPosition()
    private(set) var layout = TFLayoutTracker()

    private var hinge = TFPostureSettler()
    private var settling: Task<Void, Never>?

    func layoutSettled(_ choice: TFLayoutTracker.Choice) {
        layout.settle(choice)
    }

    func hingeMoved(to reading: TFHingePosture?) {
        // Display handoff can briefly interrupt hinge readings. Keep the last reading and its pending settle.
        guard let reading else { return }
        let wait = hinge.read(reading, at: Self.now)
        if posture != hinge.posture { posture = hinge.posture }
        settling?.cancel()
        guard let wait else { return }
        settling = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled, let self else { return }
            self.hinge.settle(at: Self.now)
            if self.posture != self.hinge.posture { self.posture = self.hinge.posture }
        }
    }

    private static var now: Double { ProcessInfo.processInfo.systemUptime }
}

/// The composer's text. Apart from `TFPlaceState` so that a keystroke redraws the composer and not the conversation.
@MainActor
final class TFComposerState: ObservableObject {
    @Published var draft = TFComposerDraft() {
        didSet {
            if !isFocused, draft.text != oldValue.text { caretBelongsAtEnd = true }
        }
    }
    /// An attached PDF or text file is being read. Shown in the composer, so in every layout.
    @Published var readingDocument = false
    /// Whether the composer has the keyboard. Not published: the choice of layout and the caret ask for it.
    var isFocused = false
    /// The app put text into the field while nobody was editing it, as with words the microphone heard but did not
    /// send. The text view keeps the selection it had when it was empty, so typing would go in front of that text.
    private var caretBelongsAtEnd = false

    var text: String {
        get { draft.text }
        set { draft.edit(newValue) }
    }

    /// Once, when editing begins after such a change. Every other caret is the user's and stays where it is.
    func editingBegan(in field: UIResponder & UITextInput) {
        guard isFocused, caretBelongsAtEnd, field.isFirstResponder,
              let all = field.textRange(from: field.beginningOfDocument, to: field.endOfDocument),
              let selection = field.selectedTextRange else { return }
        // This runs a moment after focus. A long press has selected its word by then.
        switch TFComposerSelection.editingBegan(draft: text, fieldText: field.text(in: all),
                                                selectedLength: field.offset(from: selection.start, to: selection.end)) {
        case .wait:
            return
        case .keepSelection:
            caretBelongsAtEnd = false
        case .moveCaretToEnd:
            caretBelongsAtEnd = false
            field.selectedTextRange = field.textRange(from: field.endOfDocument, to: field.endOfDocument)
        }
    }

    /// UI-testing hook: selects the final word of the focused composer, so selection checks do not depend on
    /// hardware-keyboard Shift-Left events in the Simulator.
    func selectLastWord() {
        guard let field = Self.focusedTextInput() else { return }
        let all = field.textRange(from: field.beginningOfDocument, to: field.endOfDocument)
        guard let all, let fieldText = field.text(in: all) else { return }
        guard let word = TFComposerSelection.lastWord(in: fieldText),
              let from = field.position(from: field.beginningOfDocument, offset: word.lowerBound),
              let to = field.position(from: field.beginningOfDocument, offset: word.upperBound),
              let range = field.textRange(from: from, to: to) else { return }
        caretBelongsAtEnd = false
        field.selectedTextRange = range
    }

    /// UI-testing readout of the focused field's selection, see `TFComposerSelection.readout`. "none" without one.
    static func selectionReadout() -> String {
        guard let field = focusedTextInput(),
              let all = field.textRange(from: field.beginningOfDocument, to: field.endOfDocument),
              let text = field.text(in: all),
              let selection = field.selectedTextRange else { return "none" }
        let start = field.offset(from: field.beginningOfDocument, to: selection.start)
        let end = field.offset(from: field.beginningOfDocument, to: selection.end)
        return TFComposerSelection.readout(text: text, selection: min(start, end)..<max(start, end))
    }

    private static func focusedTextInput() -> (UIResponder & UITextInput)? {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                if let field = focusedTextInput(in: window) { return field }
            }
        }
        return nil
    }

    private static func focusedTextInput(in view: UIView) -> (UIResponder & UITextInput)? {
        if let field = view as? (UIResponder & UITextInput), field.isFirstResponder { return field }
        for subview in view.subviews {
            if let field = focusedTextInput(in: subview) { return field }
        }
        return nil
    }
}
