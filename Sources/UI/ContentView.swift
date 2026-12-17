import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct Bubble: View {
    let message: ChatMessage
    let modelName: String
    let isStreaming: Bool
    var saveResult: (() -> Void)?
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        switch message.role {
        case .note:
            Text(message.text)
                .font(TFType.caption)
                .foregroundStyle(TFTheme.textMuted)
                .padding(.horizontal, TFSpace.x3).padding(.vertical, TFSpace.x2)
                .background(TFTheme.surfaceRaised.opacity(0.85),
                            in: RoundedRectangle(cornerRadius: TFRadius.control))
                .frame(maxWidth: .infinity)
                .padding(.vertical, TFSpace.x1)
        case .user:
            HStack(spacing: 0) {
                Spacer(minLength: textSize >= .xxLarge ? TFSpace.x4 : TFSpace.x8)
                Text(message.text)
                    .font(TFType.message)
                    .lineSpacing(TFSpace.x1)
                    .foregroundStyle(.white)
                    .textSelection(.enabled)
                    .accessibilityLabel("You. \(message.text)")
                    .padding(.horizontal, TFSpace.x4).padding(.vertical, TFSpace.x3)
                    .background(TFTheme.userBubbleGradient, in: RoundedRectangle(cornerRadius: TFRadius.card))
                    .overlay(RoundedRectangle(cornerRadius: TFRadius.card).stroke(Color.white.opacity(0.14), lineWidth: 1))
            }
        case .assistant:
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: TFSpace.x2) {
                    HStack(spacing: TFSpace.x2) {
                        Text(modelName)
                            .font(TFType.label)
                            .foregroundStyle(TFTheme.lavender.opacity(0.9))
                            .accessibilityHidden(true)
                        if isStreaming {
                            ProgressView()
                                .accessibilityHidden(true)
                                .controlSize(.mini)
                                .tint(TFTheme.hotpink)
                        }
                    }
                    if message.text.isEmpty {
                        Text("Thinking…")
                            .font(TFType.message)
                            .foregroundStyle(TFTheme.textMuted)
                            .italic()
                            .accessibilityLabel("\(modelName) is preparing a reply")
                    } else {
                        Text(message.text)
                            .font(TFType.message)
                            .lineSpacing(TFSpace.x1)
                            .foregroundStyle(TFTheme.textSoft)
                            .textSelection(.enabled)
                            .accessibilityLabel("\(modelName). \(message.text)")
                    }
                }
                .padding(.horizontal, TFSpace.x4).padding(.vertical, TFSpace.x3)
                .background(TFTheme.surface, in: RoundedRectangle(cornerRadius: TFRadius.card))
                .overlay(RoundedRectangle(cornerRadius: TFRadius.card).stroke(TFTheme.border, lineWidth: 1))
                .contextMenu {
                    if !message.text.isEmpty {
                        Button { UIPasteboard.general.string = message.text } label: {
                            Label("Copy reply", systemImage: "doc.on.doc")
                        }
                        if let saveResult {
                            Button(action: saveResult) {
                                Label("Save to Memory", systemImage: "tray.and.arrow.down")
                            }
                        }
                    }
                }
                Spacer(minLength: textSize >= .xxLarge ? TFSpace.x4 : TFSpace.x6)
            }
        }
    }
}

/// The app screen: toolbar and sheets, the same in every layout. `TFLayoutHost` arranges what is inside.
///
/// The sheets hang here, outside the part that changes with the layout, so folding the phone leaves them open.
struct ContentView: View {
    let model: AppModel
    var previewPosture: TFHingePosture?
    @ObservedObject private var chat: ChatSession
    @ObservedObject private var voice: VoiceChat
    @ObservedObject private var place: TFPlaceState
    @ObservedObject private var downloads: ModelDownloadCenter
    @ObservedObject private var memory: MemoryLibrary
    init(model: AppModel, previewPosture: TFHingePosture? = nil) {
        self.model = model
        self.previewPosture = previewPosture
        _chat = ObservedObject(wrappedValue: model.chat)
        _voice = ObservedObject(wrappedValue: model.voice)
        _place = ObservedObject(wrappedValue: model.place)
        _downloads = ObservedObject(wrappedValue: model.downloads)
        _memory = ObservedObject(wrappedValue: model.memory)
    }

    var body: some View {
        GeometryReader { geo in
            let frame = geo.frame(in: .global)
            let insets = geo.safeAreaInsets
            let window = CGRect(x: frame.minX - insets.leading, y: frame.minY - insets.top,
                                width: frame.width + insets.leading + insets.trailing,
                                height: frame.height + insets.top + insets.bottom)
            navigation(window: window)
        }
    }

    private func navigation(window: CGRect) -> some View {
        NavigationStack {
            TFLayoutHost(model: model, windowBounds: window, postureOverride: previewPosture)
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbarBackground(TFTheme.bg.opacity(0.92), for: .navigationBar)
                .toolbarColorScheme(.dark, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        Menu {
                            ForEach(ModelFamily.offered) { family in
                                Button {
                                    chat.switchModel(to: family)
                                    if !place.showAssistant, model.offersDownload(family) { place.downloadFamily = family }
                                } label: {
                                    let installed = chat.availableModels.contains(family)
                                    let label = installed ? family.displayName : "\(family.displayName) (\(downloads.pickerNote(family)))"
                                    if family == chat.selectedModel {
                                        Label(label, systemImage: "checkmark")
                                    } else {
                                        Text(label)
                                    }
                                }
                                .disabled(place.showAssistant && !chat.availableModels.contains(family))
                            }
                        } label: {
                            HStack(spacing: TFSpace.x1) {
                                ViewThatFits(in: .horizontal) {
                                    Text(chat.selectedModel.displayName)
                                    Text(chat.selectedModel.shortName)
                                    Image(systemName: "cpu")
                                }
                                .font(TFType.body.weight(.semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                Image(systemName: "chevron.down")
                                    .font(TFType.label)
                                    .foregroundStyle(TFTheme.lavender)
                            }
                        }
                        .disabled(chat.phase == .generating || chat.phase == .loading)
                        .accessibilityLabel("Model \(chat.selectedModel.displayName). Choose model")
                        .accessibilityValue(chat.availableModels.contains(chat.selectedModel)
                                            ? "Installed" : downloads.pickerNote(chat.selectedModel))
                    }
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            chat.newChat()
                        } label: {
                            Image(systemName: "square.and.pencil")
                                .font(TFType.body.weight(.medium))
                        }
                        .tint(TFTheme.lavender)
                        .disabled(chat.phase != .ready || chat.messages.isEmpty)
                        .accessibilityLabel("New chat")
                        .keyboardShortcut("n", modifiers: .command)
                    }
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            place.showSceneReader = true
                        } label: {
                            Image(systemName: "book")
                                .font(TFType.body.weight(.medium))
                        }
                        .tint(TFTheme.lavender)
                        .accessibilityLabel("Illustrated reader")
                        .accessibilityIdentifier("tf.scene.open")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            if place.showAssistant { model.closeAssistant() } else { model.openAssistant() }
                        } label: {
                            Image(systemName: place.showAssistant ? "bubble.left" : "sparkles")
                                .font(TFType.body.weight(.medium))
                        }
                        .tint(TFTheme.lavender)
                        .accessibilityLabel(place.showAssistant ? "Back to regular chat" : "Open Assistant")
                        .accessibilityIdentifier("tf.assistant.open")
                        .keyboardShortcut("j", modifiers: .command)
                    }
                    if place.showAssistant {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button {
                                model.setAvatarEnabled(!place.avatarEnabled)
                            } label: {
                                Image(systemName: place.avatarEnabled ? "text.bubble" : "face.smiling")
                            }
                            .tint(TFTheme.lavender)
                            .accessibilityLabel(place.avatarEnabled ? "Use text Assistant" : "Enter avatar mode")
                            .accessibilityValue(place.avatarEnabled ? "Avatar on" : "Avatar off")
                            .accessibilityIdentifier("tf.avatar.toggle")
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Toggle("Sampling (T 0.7)", isOn: $chat.sampling)
                            Toggle("Speak answers aloud", isOn: $voice.speakAnswers)
                            Menu("Voice") {
                                Button {
                                    voice.voiceIdentifier = nil
                                } label: {
                                    Label("Automatic", systemImage: voice.voiceIdentifier == nil ? "checkmark" : "")
                                }
                                ForEach(voice.voiceChoices, id: \.identifier) { v in
                                    Button {
                                        voice.voiceIdentifier = v.identifier
                                    } label: {
                                        Label("\(v.name) (\(v.language), \(SpokenLanguage.qualityName(v)))",
                                              systemImage: voice.voiceIdentifier == v.identifier ? "checkmark" : "")
                                    }
                                }
                            }
                            if chat.selectedModel == .qwen4 {
                                Button {
                                    chat.setFastMode(!chat.fastMode)
                                } label: {
                                    Label("Fast mode (4-bit weights, 2-bit experts, less exact)", systemImage: chat.fastMode ? "checkmark" : "hare")
                                }
                                .disabled(chat.phase == .generating || chat.phase == .loading)
                            }
                            Menu("Expert cache (\(EngineMemory.formatMB(chat.cacheMB)))") {
                                ForEach(chat.selectedModel.cacheChoicesMB, id: \.self) { mb in
                                    Button {
                                        chat.updateCacheMB(mb)
                                    } label: {
                                        if mb == chat.cacheMB {
                                            Label(EngineMemory.formatMB(mb), systemImage: "checkmark")
                                        } else {
                                            Text(EngineMemory.formatMB(mb))
                                        }
                                    }
                                }
                            }
                            .disabled(chat.phase == .generating || chat.phase == .loading)
                            Divider()
                            Button {
                                model.openAssistant(.memory)
                            } label: {
                                Label("Memory", systemImage: "tray.full")
                            }
                            Button {
                                place.showCheck = true
                                chat.greedyCheck()
                            } label: {
                                Label("Run greedy check", systemImage: "checkmark.shield")
                            }
                            .disabled(chat.phase == .generating || chat.phase == .loading)
                            if !chat.checkLines.isEmpty {
                                Button {
                                    place.showCheck = true
                                } label: {
                                    Label("Last check result", systemImage: "doc.text.magnifyingglass")
                                }
                            }
                            Divider()
                            Button {
                                place.showModels = true
                            } label: {
                                Label("Models", systemImage: "arrow.down.circle")
                            }
                            Button {
                                place.showAbout = true
                            } label: {
                                Label("About TF Duo", systemImage: "info.circle")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .font(TFType.body.weight(.medium))
                                .foregroundStyle(TFTheme.lavender)
                        }
                        .accessibilityLabel("More: sampling, voice, fast mode, cache, checks, models")
                    }
                }
                .sheet(isPresented: $place.showCheck) {
                    GreedyCheckSheet(chat: chat)
                }
                .sheet(item: $place.downloadFamily) { family in
                    ModelDownloadSheet(family: family, chat: chat, downloads: downloads)
                }
                .sheet(isPresented: $place.showModels) {
                    ModelsSheet(chat: chat, downloads: downloads)
                }
                .sheet(isPresented: $place.showAbout) {
                    AboutView(downloads: downloads)
                }
                .sheet(item: $memory.editor) { editor in
                    TFMemoryEditor(memory: memory, editor: editor, place: place)
                }
                .alert("Memory", isPresented: memoryAlert) {
                    Button("OK") { memory.alert = nil }
                } message: {
                    Text(memory.alert ?? "")
                }
                .fullScreenCover(isPresented: $place.showSceneReader) {
                    SceneReaderView(studio: model.scenes, place: place)
                }
                // Like the sheets, the picker hangs outside the layout: folding the phone leaves it open.
                .fileImporter(isPresented: $place.showFileImporter, allowedContentTypes: [.pdf, .plainText],
                              allowsMultipleSelection: false) { result in
                    model.attachDocument(result)
                }
                .modifier(DuoLinkPresentation(coordinator: model.duoLink, window: window, posture: place.posture))
                .onChange(of: downloads.changes) { _, _ in model.modelsChanged() }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            if previewPosture == nil { model.start() }
        }
    }

    private var memoryAlert: Binding<Bool> {
        Binding(get: { memory.alert != nil && memory.editor == nil },
                set: { if !$0 { memory.alert = nil } })
    }
}

/// The greedy-check report.
struct GreedyCheckSheet: View {
    @ObservedObject var chat: ChatSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                TFTheme.bg.ignoresSafeArea()
                ScrollView {
                    let bodyText = chat.checkLines.joined(separator: "\n")
                    VStack(alignment: .leading, spacing: TFSpace.x3) {
                        HStack(spacing: TFSpace.x2) {
                            TFAppGlyph(size: TFSpace.x5)
                            Text(chat.checking ? "Verifying greedy reference..." : (chat.checkMatched ? "Reference Match" : "Check Output"))
                                .font(TFType.body.weight(.semibold))
                                .foregroundStyle(chat.checking ? TFTheme.lavender : (chat.checkMatched ? Color.green : TFTheme.hotpink))
                        }
                        Text(bodyText)
                            .font(TFType.note.monospaced())
                            .foregroundStyle(TFTheme.textSoft)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .tfCard()
                    .padding(TFSpace.x4)
                }
            }
            .navigationTitle("Greedy check")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !chat.checkLines.isEmpty {
                        Button("Copy") { UIPasteboard.general.string = chat.checkLines.joined(separator: "\n") }
                            .tint(TFTheme.lavender)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .tint(TFTheme.hotpink)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
