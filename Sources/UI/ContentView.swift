import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct Bubble: View {
    let message: ChatMessage
    let modelName: String
    let isStreaming: Bool

    var body: some View {
        switch message.role {
        case .note:
            Text(message.text)
                .font(.caption)
                .foregroundStyle(TFTheme.textMuted)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(TFTheme.surfaceRaised.opacity(0.85), in: Capsule())
                .overlay(Capsule().stroke(TFTheme.border, lineWidth: 1))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
        case .user:
            HStack {
                Spacer(minLength: 48)
                Text(message.text)
                    .font(.body)
                    .foregroundStyle(.white)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(TFTheme.userBubbleGradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.white.opacity(0.14), lineWidth: 0.75))
                    .shadow(color: TFTheme.deepMagenta.opacity(0.28), radius: 8, y: 3)
            }
        case .assistant:
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        TensorFoldLogoIcon(size: 15)
                        Text(modelName)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(TFTheme.lavender.opacity(0.9))
                        if isStreaming {
                            ProgressView()
                                .controlSize(.mini)
                                .tint(TFTheme.hotpink)
                        }
                    }
                    if message.text.isEmpty {
                        Text("Thinking...")
                            .font(.body)
                            .foregroundStyle(TFTheme.textMuted)
                            .italic()
                    } else {
                        Text(message.text)
                            .font(.body)
                            .lineSpacing(3)
                            .foregroundStyle(TFTheme.textSoft)
                            .textSelection(.enabled)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 11)
                .background(TFTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(TFTheme.border, lineWidth: 1))
                .contextMenu {
                    if !message.text.isEmpty {
                        Button { UIPasteboard.general.string = message.text } label: {
                            Label("Copy reply", systemImage: "doc.on.doc")
                        }
                    }
                }
                Spacer(minLength: 28)
            }
        }
    }
}

/// The app screen: toolbar and sheets, the same in every layout. `TFLayoutHost` arranges what is inside.
///
/// The sheets hang here, outside the part that changes with the layout, so folding the phone leaves them open.
struct ContentView: View {
    let model: AppModel
    @ObservedObject private var chat: ChatSession
    @ObservedObject private var voice: VoiceChat
    @ObservedObject private var place: TFPlaceState
    @ObservedObject private var downloads: ModelDownloadCenter
    @Environment(\.dynamicTypeSize) private var textSize

    init(model: AppModel) {
        self.model = model
        _chat = ObservedObject(wrappedValue: model.chat)
        _voice = ObservedObject(wrappedValue: model.voice)
        _place = ObservedObject(wrappedValue: model.place)
        _downloads = ObservedObject(wrappedValue: model.downloads)
    }

    var body: some View {
        NavigationStack {
            TFLayoutHost(model: model)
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
                                    if model.offersDownload(family) { place.downloadFamily = family }
                                } label: {
                                    let installed = chat.availableModels.contains(family)
                                    let label = installed ? family.displayName : "\(family.displayName) (\(downloads.pickerNote(family)))"
                                    if family == chat.selectedModel {
                                        Label(label, systemImage: "checkmark")
                                    } else {
                                        Text(label)
                                    }
                                }
                            }
                        } label: {
                            VStack(spacing: 1) {
                                HStack(spacing: 4) {
                                    Text(chat.selectedModel.displayName)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.white)
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(TFTheme.lavender.opacity(0.8))
                                }
                                if !textSize.isAccessibilitySize {   // the model's name needs the room then
                                    HStack(spacing: 4) {
                                        TensorFoldLogoIcon(size: 13)
                                        Text("Powered by TensorFold · iPhone")
                                            .font(.system(size: 10.5, weight: .medium))
                                            .foregroundStyle(TFTheme.textMuted)
                                        ThinkOffHeartIcon(size: 11)
                                    }
                                }
                            }
                        }
                        .disabled(chat.phase == .generating || chat.phase == .loading)
                        .accessibilityLabel("Model \(chat.selectedModel.displayName). Choose model")
                    }
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            chat.newChat()
                        } label: {
                            Image(systemName: "square.and.pencil")
                                .font(.system(size: 15, weight: .medium))
                        }
                        .tint(TFTheme.lavender)
                        .disabled(chat.phase != .ready || chat.messages.isEmpty)
                        .accessibilityLabel("New chat")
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
                                place.showAcknowledgements = true
                            } label: {
                                Label("Acknowledgements", systemImage: "doc.plaintext")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .font(.system(size: 16, weight: .medium))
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
                .sheet(isPresented: $place.showAcknowledgements) {
                    AcknowledgementsView(downloads: downloads)
                }
                // Like the sheets, the picker hangs outside the layout: folding the phone leaves it open.
                .fileImporter(isPresented: $place.showFileImporter, allowedContentTypes: [.pdf, .plainText],
                              allowsMultipleSelection: false) { result in
                    model.attachDocument(result)
                }
                .onChange(of: downloads.changes) { _, _ in model.modelsChanged() }
        }
        .preferredColorScheme(.dark)
        .onAppear { model.start() }
    }
}

/// The greedy-check report, unchanged except that it is its own view and reads chat state.
struct GreedyCheckSheet: View {
    @ObservedObject var chat: ChatSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                TFTheme.bg.ignoresSafeArea()
                ScrollView {
                    let bodyText = chat.checkLines.joined(separator: "\n")
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 8) {
                            TensorFoldLogoIcon(size: 18)
                            Text(chat.checking ? "Verifying greedy reference..." : (chat.checkMatched ? "Reference Match" : "Check Output"))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(chat.checking ? TFTheme.lavender : (chat.checkMatched ? Color.green : TFTheme.hotpink))
                        }
                        Text(bodyText)
                            .font(.system(.footnote, design: .monospaced))
                            .foregroundStyle(TFTheme.textSoft)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(16)
                    .background(TFTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(TFTheme.border, lineWidth: 1))
                    .padding()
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
