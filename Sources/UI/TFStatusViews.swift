import SwiftUI

extension ChatSession {
    var isModelMissing: Bool {
        !availableModels.contains(selectedModel) && (phase == .idle || phase.isFailure)
    }
}

private struct TFPhaseLabel: View {
    @ObservedObject var chat: ChatSession
    @ObservedObject var downloads: ModelDownloadCenter

    var body: some View {
        Label(title, systemImage: tone.symbol)
            .font(TFType.label)
            .foregroundStyle(tone.color)
    }

    private var title: String {
        if chat.isModelMissing {
            let snapshot = downloads.snapshot(chat.selectedModel)
            if snapshot.isStalled { return "Download waiting for data" }
            switch snapshot.phase {
            case .downloading: return "Downloading model"
            case .checking: return "Checking download"
            case .paused: return "Download paused"
            case .failed: return "Download stopped"
            case .idle: return "Model required"
            case .installed: return "Download complete"
            }
        }
        switch chat.phase {
        case .ready: return "Ready"
        case .generating: return "Generating reply"
        case .loading: return chat.loadActivity == nil ? "Preparing" : "Loading model"
        case .idle: return "Preparing"
        case .failed: return "Model unavailable"
        }
    }

    private var tone: TFTone {
        if chat.isModelMissing {
            let snapshot = downloads.snapshot(chat.selectedModel)
            if snapshot.isStalled { return .warning }
            switch snapshot.phase {
            case .downloading, .checking: return .progress
            case .paused: return .warning
            case .failed: return .critical
            case .idle: return .neutral
            case .installed: return .success
            }
        }
        switch chat.phase {
        case .ready: return .success
        case .generating, .loading: return .progress
        case .idle: return .neutral
        case .failed: return .critical
        }
    }
}

struct TFModelLoadingCard: View {
    let family: ModelFamily
    let activity: ChatSession.LoadActivity?
    let fastMode: Bool
    @State private var startedAt = Date()

    var body: some View {
        TFStateCard(tone: .progress, symbol: "hourglass", title: title, message: message) {
            if case .writingExperts(.some(let fraction)) = activity {
                ProgressView(value: fraction) {
                    Text("Expert file")
                } currentValueLabel: {
                    Text(TFFormat.percent(fraction))
                }
                .font(TFType.meta)
                .tint(TFTheme.hotpink)
            } else {
                HStack(spacing: TFSpace.x2) {
                    ProgressView()
                        .tint(TFTheme.hotpink)
                        .accessibilityHidden(true)
                    TimelineView(.periodic(from: startedAt, by: 1)) { context in
                        Text("Elapsed \(TFFormat.elapsed(context.date.timeIntervalSince(startedAt)))")
                            .font(TFType.meta)
                            .foregroundStyle(TFTheme.textSoft)
                    }
                }
            }
        } actions: {
            EmptyView()
        }
    }

    private var title: String {
        switch activity {
        case .openingWeights: return "Loading \(family.shortName)"
        case .writingExperts: return "Preparing 2-bit experts"
        case nil: return "Preparing conversation"
        }
    }

    private var message: String? {
        switch activity {
        case .openingWeights where family == .qwen4 && !fastMode:
            return "On first load, the engine may spend extra time preparing the shared 8-bit weights."
        case .writingExperts:
            return "Fast mode builds the expert file once so it can reuse it on future loads."
        default:
            return nil
        }
    }
}

/// Memory in use and free, read every two seconds while on screen. The engine does not report it by itself.
struct TFMemoryLabel: View {
    var isShort = false
    private static let start = Date()

    var body: some View {
        TimelineView(.periodic(from: Self.start, by: 2)) { _ in
            let free = EngineMemory.formatGiB(EngineMemory.availableBytes())
            let used = EngineMemory.formatGiB(EngineMemory.footprint().now)
            Text(isShort ? "\(free) free" : "memory \(used) · free \(free)")
                .font(TFType.mono)
                .foregroundStyle(TFTheme.textMuted)
                .accessibilityLabel(isShort ? "\(free) of memory free" : "Memory: \(used) in use, \(free) free")
        }
    }
}

// MARK: - One line or two

/// Compact status remains readable above the conversation as text grows.
struct TFCompactHeader: View {
    @ObservedObject var chat: ChatSession
    @ObservedObject var downloads: ModelDownloadCenter
    var body: some View {
        ViewThatFits(in: .horizontal) {
            if !chat.isModelMissing {
                HStack(spacing: TFSpace.x3) {
                    TFPhaseLabel(chat: chat, downloads: downloads).fixedSize()
                    Spacer(minLength: TFSpace.x3)
                    TFMemoryLabel(isShort: true).fixedSize()
                }
            }
            TFPhaseLabel(chat: chat, downloads: downloads)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, TFSpace.x3)
        .padding(.vertical, TFSpace.x2)
        .background(TFTheme.surface.opacity(0.82))
        .overlay(alignment: .bottom) { TFTheme.border.frame(height: 1) }
        .accessibilityElement(children: .combine)
    }
}

struct TFTelemetryBar: View {
    @ObservedObject var chat: ChatSession
    @ObservedObject var downloads: ModelDownloadCenter

    var body: some View {
        VStack(alignment: .leading, spacing: TFSpace.x1) {
            ViewThatFits(in: .horizontal) {
                if !chat.isModelMissing {
                    HStack(spacing: TFSpace.x3) {
                        phase.fixedSize()
                        Spacer(minLength: TFSpace.x3)
                        TFMemoryLabel().fixedSize()
                    }
                }
                VStack(alignment: .leading, spacing: TFSpace.x1) {
                    phase
                    if !chat.isModelMissing { TFMemoryLabel(isShort: true) }
                }
            }
            if chat.phase == .ready || chat.phase == .generating, !chat.status.isEmpty {
                Text(TFStatusText.short(chat.status))
                    .font(TFType.mono)
                    .foregroundStyle(TFTheme.textMuted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, TFSpace.x4)
        .padding(.vertical, TFSpace.x2)
        .background(TFTheme.surface.opacity(0.82))
        .overlay(alignment: .top) { TFTheme.border.frame(height: 1) }
        .accessibilityElement(children: .combine)
    }

    private var phase: some View { TFPhaseLabel(chat: chat, downloads: downloads) }
}

struct TFModelStatusCard: View {
    @ObservedObject private var chat: ChatSession
    @ObservedObject private var downloads: ModelDownloadCenter
    private let fillsHeight: Bool

    init(model: AppModel, fillsHeight: Bool = false) {
        self.fillsHeight = fillsHeight
        _chat = ObservedObject(wrappedValue: model.chat)
        _downloads = ObservedObject(wrappedValue: model.downloads)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: TFSpace.x2) {
            Text(chat.selectedModel.displayName)
                .font(TFType.title)
                .foregroundStyle(.white)
                .accessibilityAddTraits(.isHeader)
            TFPhaseLabel(chat: chat, downloads: downloads)
            if !chat.isModelMissing {
                if chat.phase == .ready || chat.phase == .generating {
                    TFFact(label: "Expert cache", value: EngineMemory.formatMB(chat.cacheMB))
                }
                TFMemoryLabel()
            }
        }
        .tfCard(fillsHeight: fillsHeight)
        .accessibilityElement(children: .contain)
    }
}

/// Landscape and tabletop: what the microphone is doing. On a table the phone is out of hand, so there the card also
/// has the button, large enough to hit without looking closely.
struct TFVoiceCard: View {
    @ObservedObject var voice: VoiceChat
    @ObservedObject var chat: ChatSession
    var showsMic = false
    var fillsHeight = false

    var body: some View {
        VStack(alignment: .leading, spacing: TFSpace.x3) {
            HStack(spacing: TFSpace.x3) {
                if showsMic {
                    VoiceMicButton(voice: voice, canListen: chat.phase == .ready, diameter: 72)
                }
                VStack(alignment: .leading, spacing: TFSpace.x1) {
                    Text("Voice")
                        .font(TFType.label)
                        .foregroundStyle(TFTheme.lavender)
                        .accessibilityAddTraits(.isHeader)
                    Text(stateLabel)
                        .font(TFType.note)
                        .foregroundStyle(TFTheme.textSoft)
                }
            }
            Toggle("Speak answers", isOn: $voice.speakAnswers)
                .font(TFType.note)
                .foregroundStyle(TFTheme.textSoft)
                .tint(TFTheme.hotpink)
        }
        .tfCard(fillsHeight: fillsHeight)
        .accessibilityElement(children: .contain)
    }

    private var stateLabel: String {
        switch voice.mode {
        case .idle: return chat.phase == .ready ? "Tap the microphone to talk" : "Microphone off"
        case .listening: return "Listening…"
        case .speaking: return "Speaking…"
        }
    }
}

/// Landscape and tabletop: the two things people reach for most.
struct TFQuickActions: View {
    @ObservedObject var chat: ChatSession
    @ObservedObject var place: TFPlaceState
    var sideBySide = false

    var body: some View {
        let canStartOver = chat.phase == .ready && !chat.messages.isEmpty
        let buttons = sideBySide
            ? AnyLayout(HStackLayout(spacing: TFSpace.x3))
            : AnyLayout(VStackLayout(spacing: TFSpace.x2))
        buttons {
            Button {
                chat.newChat()
            } label: {
                Label("New chat", systemImage: "square.and.pencil")
            }
            .disabled(!canStartOver)
            Button {
                place.showModels = true
            } label: {
                Label("Models", systemImage: "arrow.down.circle")
            }
        }
        .buttonStyle(TFButtonStyle(kind: .secondary))
    }
}
