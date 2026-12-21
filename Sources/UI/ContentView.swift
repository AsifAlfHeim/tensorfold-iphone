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

struct ContentView: View {
    @ObservedObject var model: AppModel
    var previewPosture: TFHingePosture?

    var body: some View {
        AlenaRootView(model: model, store: model.alena, previewPosture: previewPosture)
            .onAppear { if previewPosture == nil { model.start() } }
    }
}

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
