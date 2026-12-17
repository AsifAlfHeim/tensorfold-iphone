import Combine
import SwiftUI
import UIKit

/// The message field with attach, microphone and send, in every layout the same view.
///
/// The attached document's chip sits on top of the field and belongs to it, so it moves with the composer and shows
/// in all four layouts.
struct TFComposerBar: View {
    let model: AppModel
    let isCompact: Bool
    let showsMic: Bool
    let assistant: Bool
    let isVisible: Bool
    let contentMaxWidth: CGFloat
    let horizontalPadding: CGFloat
    @ObservedObject private var chat: ChatSession
    @ObservedObject private var voice: VoiceChat
    @ObservedObject private var composer: TFComposerState
    @FocusState private var focused: Bool
    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric(relativeTo: .body) private var glyphSide: CGFloat = TFSpace.x8

    init(model: AppModel, isCompact: Bool, showsMic: Bool, assistant: Bool, isVisible: Bool,
         contentMaxWidth: CGFloat, horizontalPadding: CGFloat) {
        self.model = model
        self.isCompact = isCompact
        self.showsMic = showsMic
        self.assistant = assistant
        self.isVisible = isVisible
        self.contentMaxWidth = contentMaxWidth
        self.horizontalPadding = horizontalPadding
        _chat = ObservedObject(wrappedValue: model.chat)
        _voice = ObservedObject(wrappedValue: model.voice)
        _composer = ObservedObject(wrappedValue: model.composer)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: TFRadius.card, style: .continuous)
        VStack(spacing: TFSpace.x2) {
            if !assistant {
                TFAttachedDocumentChip(chat: chat, reading: composer.readingDocument, isCompact: isCompact)
            }
            HStack(alignment: .bottom, spacing: TFSpace.x1) {
                if assistant {
                    Color.clear.frame(width: TFSpace.x2, height: 1).accessibilityHidden(true)
                } else {
                    Button { model.place.showFileImporter = true } label: {
                        Image(systemName: "paperclip")
                            .font(TFType.body.weight(.semibold))
                            .foregroundStyle(chat.attachedDocument != nil ? TFTheme.hotpink : TFTheme.lavender)
                            .frame(width: TFSpace.touch, height: TFSpace.touch)
                            .contentShape(Rectangle())
                    }
                    .disabled(chat.phase == .generating || composer.readingDocument)
                    .accessibilityLabel("Attach PDF")
                }

                TextField(placeholder, text: $composer.text, axis: .vertical)
                    .lineLimit(1...(textSize >= .xxLarge ? 3 : 5))
                    .font(TFType.message)
                    .foregroundStyle(.white)
                    .tint(TFTheme.hotpink)
                    .focused($focused)
                    .disabled(assistant ? chat.phase == .generating : chat.phase != .ready)
                    .onSubmit { model.sendDraft() }
                    .padding(.vertical, TFSpace.x2)
                    .frame(minHeight: TFSpace.touch)
                    .accessibilityLabel(assistant ? "Message to Assistant" : "Message")
                    .accessibilityHint(chat.phase == .ready ? "Type a message, then send" : "Sending is available when the model is ready")
                    .accessibilityIdentifier("tf.composer")

                if showsMic {
                    VoiceMicButton(voice: voice, canListen: chat.phase == .ready)
                }

                if chat.phase == .generating {
                    Button {
                        if chat.stop() { voice.stopSpeaking() }
                    } label: {
                        glyph("stop.fill")
                            .foregroundStyle(.white)
                            .background(TFTheme.deepMagenta, in: Circle())
                            .shadow(color: TFTheme.magenta.opacity(0.4), radius: TFSpace.x2)
                            .frame(minWidth: TFSpace.touch, minHeight: TFSpace.touch)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Stop generating")
                } else {
                    let canSend = isVisible && chat.phase == .ready
                        && (!composer.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || (!assistant && chat.attachedDocument != nil))
                    Button { model.sendDraft() } label: {
                        glyph("arrow.up")
                            .foregroundStyle(canSend ? .white : TFTheme.textDim)
                            .background {
                                if canSend {
                                    Circle().fill(TFTheme.userBubbleGradient)
                                } else {
                                    Circle().fill(TFTheme.surfaceRaised)
                                }
                            }
                            .frame(minWidth: TFSpace.touch, minHeight: TFSpace.touch)
                            .contentShape(Rectangle())
                    }
                    .disabled(!canSend)
                    .accessibilityLabel("Send message")
                    .keyboardShortcut(.return, modifiers: .command)
                }
            }
            .background(TFTheme.surface, in: shape)
            .overlay(shape.stroke(focused ? TFTheme.hotpink.opacity(0.55) : TFTheme.border, lineWidth: 1))
        }
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, TFSpace.x2)
        .frame(maxWidth: contentMaxWidth)
        .frame(maxWidth: .infinity)
        .background(TFTheme.bg.opacity(0.95))
        .onChange(of: focused, initial: true) { _, isFocused in
            composer.isFocused = isFocused
            if isFocused, assistant { model.place.assistantPane = .chat }
        }
        .onChange(of: isVisible) { _, visible in
            if !visible { focused = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: UITextView.textDidBeginEditingNotification)
            .merge(with: NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification))) { note in
            guard isVisible, let field = note.object as? (UIResponder & UITextInput) else { return }
            // After UIKit and SwiftUI have both finished placing the caret for this focus change.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [composer] in composer.editingBegan(in: field) }
        }
    }

    private var placeholder: String {
        if assistant { return "Ask Assistant" }
        return chat.attachedDocument != nil ? "Ask about the PDF" : "Message"
    }

    /// Grows with text size up to the 44-point touch target the button already occupies.
    private func glyph(_ name: String) -> some View {
        let side = min(glyphSide, TFSpace.touch)
        return Image(systemName: name)
            .font(TFType.body.weight(.bold))
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .frame(width: side, height: side)
    }
}

/// The attached PDF or text file: name, how much of it fits, and a button to remove it. "Reading document..." while
/// it loads. Nothing at all without one.
struct TFAttachedDocumentChip: View {
    @ObservedObject var chat: ChatSession
    let reading: Bool
    let isCompact: Bool
    @ScaledMetric(relativeTo: .body) private var iconSide: CGFloat = TFSpace.x8

    var body: some View {
        if let doc = chat.attachedDocument, let fit = chat.attachedDocumentFit {
            HStack(spacing: TFSpace.x3) {
                Image(systemName: "doc.text.fill")
                    .font(TFType.title)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .foregroundStyle(TFTheme.hotpink)
                    .frame(width: min(iconSide, TFSpace.touch), height: min(iconSide, TFSpace.touch))
                    .background(TFTheme.surfaceRaised, in: RoundedRectangle(cornerRadius: TFSpace.x2, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: TFSpace.x1) {
                    Text(doc.name)
                        .font(TFType.label)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(Self.detail(doc, fit))
                        .font(TFType.caption)
                        .foregroundStyle(fit.truncated ? TFTheme.hotpink : TFTheme.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: TFSpace.x1)
                Button {
                    chat.attachedDocument = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(TFType.title)
                        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                        .foregroundStyle(TFTheme.textMuted, TFTheme.surfaceRaised)
                        .frame(minWidth: TFSpace.touch, minHeight: TFSpace.touch)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove document")
            }
            .padding(.leading, TFSpace.x3).padding(.vertical, TFSpace.x1)
            .background(TFTheme.surface, in: RoundedRectangle(cornerRadius: TFRadius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: TFRadius.card, style: .continuous).stroke(TFTheme.hotpink.opacity(0.4), lineWidth: 1))
        } else if reading {
            HStack(spacing: TFSpace.x2) {
                ProgressView().controlSize(.small).tint(TFTheme.hotpink)
                Text("Reading document...")
                    .font(TFType.caption)
                    .foregroundStyle(TFTheme.textMuted)
                Spacer()
            }
            .padding(.horizontal, isCompact ? TFSpace.x2 : TFSpace.x3)
            .accessibilityElement(children: .combine)
        }
    }

    /// "12 pages · about 2.9K tokens", or what part is read when the document is longer than the chat has room for.
    static func detail(_ doc: AttachedDocument, _ fit: AttachedDocument.Fit) -> String {
        let tokens = "about " + compactCount(fit.approxTokens) + " tokens"
        if fit.text.isEmpty { return "No room left in this chat: start a new chat" }
        let pages = doc.pageCount == 1 ? "1 page" : "\(doc.pageCount) pages"
        if !fit.truncated { return doc.isPDF ? "\(pages) · \(tokens)" : tokens }
        if !doc.isPDF { return "first part only · \(tokens)" }
        if fit.pages == 0 { return "part of page 1 of \(doc.pageCount) only · \(tokens)" }
        return "first \(fit.pages) of \(pages) only (context \(ChatSession.contextTokens) tokens) · \(tokens)"
    }

    private static func compactCount(_ n: Int) -> String {
        n < 1000 ? "\(n)" : String(format: "%.1fK", Double(n) / 1000)
    }
}
