import SwiftUI

/// The message field with attach, microphone and send, in every layout the same view.
///
/// The attached document's chip sits on top of the field and belongs to it, so it moves with the composer and shows
/// in all four layouts.
struct TFComposerBar: View {
    let model: AppModel
    let isCompact: Bool
    let showsMic: Bool
    @ObservedObject private var chat: ChatSession
    @ObservedObject private var voice: VoiceChat
    @ObservedObject private var composer: TFComposerState
    @FocusState private var focused: Bool
    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric(relativeTo: .body) private var textScale: CGFloat = 1

    init(model: AppModel, isCompact: Bool, showsMic: Bool) {
        self.model = model
        self.isCompact = isCompact
        self.showsMic = showsMic
        _chat = ObservedObject(wrappedValue: model.chat)
        _voice = ObservedObject(wrappedValue: model.voice)
        _composer = ObservedObject(wrappedValue: model.composer)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: TFRadius.card, style: .continuous)
        VStack(spacing: TFSpace.x2) {
            TFAttachedDocumentChip(chat: chat, reading: composer.readingDocument, isCompact: isCompact)
            HStack(alignment: .bottom, spacing: TFSpace.x1) {
                Button { model.place.showFileImporter = true } label: {
                    Image(systemName: "paperclip")
                        .font(TFType.body.weight(.semibold))
                        .foregroundStyle(chat.attachedDocument != nil ? TFTheme.hotpink : TFTheme.lavender)
                        .frame(width: TFSpace.touch, height: TFSpace.touch)
                        .contentShape(Rectangle())
                }
                .disabled(chat.phase == .generating || composer.readingDocument)
                .accessibilityLabel("Attach PDF")

                TextField(placeholder, text: $composer.text, axis: .vertical)
                    .lineLimit(1...(textSize.isAccessibilitySize ? 3 : 5))
                    .font(TFType.message)
                    .foregroundStyle(.white)
                    .tint(TFTheme.hotpink)
                    .focused($focused)
                    .disabled(chat.phase != .ready)
                    .onSubmit { model.sendDraft() }
                    .padding(.vertical, TFSpace.x2)
                    .frame(minHeight: TFSpace.touch)
                    .accessibilityLabel("Message")
                    .accessibilityIdentifier("tf.composer")

                if showsMic {
                    VoiceMicButton(voice: voice, canListen: chat.phase == .ready)
                }

                if chat.phase == .generating {
                    Button {
                        if chat.stop() { voice.stopSpeaking() }
                    } label: {
                        glyph("stop.fill", size: 13)
                            .foregroundStyle(.white)
                            .background(TFTheme.deepMagenta, in: Circle())
                            .shadow(color: TFTheme.magenta.opacity(0.4), radius: 6)
                            .frame(minWidth: TFSpace.touch, minHeight: TFSpace.touch)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Stop generating")
                } else {
                    let canSend = chat.phase == .ready
                        && (!composer.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || chat.attachedDocument != nil)
                    Button { model.sendDraft() } label: {
                        glyph("arrow.up", size: 15)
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
                }
            }
            .background(TFTheme.surface, in: shape)
            .overlay(shape.stroke(focused ? TFTheme.hotpink.opacity(0.55) : TFTheme.border, lineWidth: 1))
        }
        .padding(.horizontal, isCompact ? TFSpace.x3 : TFSpace.x4)
        .padding(.vertical, TFSpace.x2)
        .background(TFTheme.bg.opacity(0.95))
        .onChange(of: focused) { _, isFocused in composer.isFocused = isFocused }
    }

    private var placeholder: String {
        chat.attachedDocument != nil ? "Ask about the PDF" : "Message"
    }

    /// The round buttons grow with the text, up to where they would crowd the field.
    private func glyph(_ name: String, size: CGFloat) -> some View {
        let scale = min(max(textScale, 1), 1.25)
        return Image(systemName: name)
            .font(.system(size: size * scale, weight: .bold))
            .frame(width: TFSpace.x8 * scale, height: TFSpace.x8 * scale)
    }
}

/// The attached PDF or text file: name, how much of it fits, and a button to remove it. "Reading document..." while
/// it loads. Nothing at all without one.
struct TFAttachedDocumentChip: View {
    @ObservedObject var chat: ChatSession
    let reading: Bool
    let isCompact: Bool

    var body: some View {
        if let doc = chat.attachedDocument, let fit = chat.attachedDocumentFit {
            HStack(spacing: 12) {
                Image(systemName: "doc.text.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(TFTheme.hotpink)
                    .frame(width: 32, height: 40)
                    .background(TFTheme.surfaceRaised, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(doc.name)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(Self.detail(doc, fit))
                        .font(.caption2)
                        .foregroundStyle(fit.truncated ? TFTheme.hotpink : TFTheme.textMuted)
                        .lineLimit(2)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 4)
                Button {
                    chat.attachedDocument = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(TFTheme.textMuted, TFTheme.surfaceRaised)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove document")
            }
            .padding(.leading, 12).padding(.vertical, 4)
            .background(TFTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(TFTheme.hotpink.opacity(0.4), lineWidth: 1))
        } else if reading {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small).tint(TFTheme.hotpink)
                Text("Reading document...")
                    .font(.caption)
                    .foregroundStyle(TFTheme.textMuted)
                Spacer()
            }
            .padding(.horizontal, isCompact ? 8 : 12)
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
