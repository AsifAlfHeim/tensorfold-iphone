import SwiftUI

enum TFPhaseStyle {
    static func color(_ phase: ChatSession.Phase) -> Color {
        switch phase {
        case .ready: return Color(red: 0.30, green: 0.85, blue: 0.52)
        case .generating: return TFTheme.magenta
        case .loading, .idle: return TFTheme.hotpink
        case .failed: return Color.red
        }
    }

    static func label(_ phase: ChatSession.Phase) -> String {
        switch phase {
        case .ready: return "Ready"
        case .generating: return "Generating"
        case .loading: return "Loading"
        case .idle: return "Starting"
        case .failed: return "Needs attention"
        }
    }
}

extension ModelDownloadCenter {
    /// "downloading, 45 %" while a download is under way or paused, otherwise nil.
    func activeNote(_ family: ModelFamily) -> String? {
        let snapshot = snapshot(family)
        return snapshot.isBusy || snapshot.phase == .paused ? pickerNote(family) : nil
    }
}

private struct TFPhaseDot: View {
    let phase: ChatSession.Phase
    var size: CGFloat = 6

    var body: some View {
        Circle()
            .fill(TFPhaseStyle.color(phase))
            .frame(width: size, height: size)
            .shadow(color: TFPhaseStyle.color(phase).opacity(0.7), radius: 3)
            .accessibilityHidden(true)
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
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(TFTheme.textMuted)
                .accessibilityLabel(isShort ? "\(free) of memory free" : "Memory: \(used) in use, \(free) free")
        }
    }
}

// MARK: - One line or two

/// Compact: phase, speed and free memory in one row. A running download takes the place of the memory.
struct TFCompactHeader: View {
    @ObservedObject var chat: ChatSession
    @ObservedObject var downloads: ModelDownloadCenter
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        HStack(spacing: 6) {
            TFPhaseDot(phase: chat.phase)
            Text(chat.status.isEmpty ? TFPhaseStyle.label(chat.phase) : TFStatusText.short(chat.status))
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(TFTheme.textMuted)
                .lineLimit(textSize.isAccessibilitySize ? 2 : 1)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let note = downloads.activeNote(chat.selectedModel) {
                Text(note)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(TFTheme.lavender)
            } else {
                TFMemoryLabel(isShort: true)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 5)
        .background(TFTheme.surface.opacity(0.82))
        .overlay(alignment: .bottom) { TFTheme.border.frame(height: 0.5) }
        .accessibilityElement(children: .combine)
    }
}

/// Portrait: the full status line, with memory and a running download under it.
struct TFTelemetryBar: View {
    @ObservedObject var chat: ChatSession
    @ObservedObject var downloads: ModelDownloadCenter

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            TFPhaseDot(phase: chat.phase)
            VStack(alignment: .leading, spacing: 2) {
                Text(chat.status.isEmpty ? TFPhaseStyle.label(chat.phase) : chat.status)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(TFTheme.textMuted)
                TFMemoryLabel()
                if let note = downloads.activeNote(chat.selectedModel) {
                    Text("\(chat.selectedModel.shortName): \(note)")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(TFTheme.lavender)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(TFTheme.surface.opacity(0.82))
        .overlay(alignment: .top) { TFTheme.border.frame(height: 0.5) }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Cards

private extension View {
    func card() -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(TFTheme.surface, in: shape)
            .overlay(shape.stroke(TFTheme.border, lineWidth: 1))
    }
}

/// Landscape and tabletop: model, phase, speed, memory and download.
struct TFModelStatusCard: View {
    let model: AppModel
    @ObservedObject private var chat: ChatSession
    @ObservedObject private var downloads: ModelDownloadCenter

    init(model: AppModel) {
        self.model = model
        _chat = ObservedObject(wrappedValue: model.chat)
        _downloads = ObservedObject(wrappedValue: model.downloads)
    }

    var body: some View {
        let family = chat.selectedModel
        let snapshot = downloads.snapshot(family)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                TensorFoldLogoIcon(size: 16)
                Text(family.displayName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                TFPhaseDot(phase: chat.phase, size: 7)
            }

            Text(phaseLine)
                .font(.footnote)
                .foregroundStyle(chat.phase.isFailure ? Color.red.opacity(0.9) : TFTheme.textSoft)
            if !chat.status.isEmpty {
                Text(chat.status)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(TFTheme.textMuted)
            }
            TFMemoryLabel()

            if let note = downloads.activeNote(family) {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: snapshot.fraction)
                        .tint(TFTheme.hotpink)
                        .accessibilityHidden(true)   // the line below says it in words
                    Text(snapshot.phase == .downloading ? "\(note) · \(PlainFormat.timeLeft(snapshot.secondsLeft))" : note)
                        .font(.caption2)
                        .foregroundStyle(TFTheme.textMuted)
                }
            } else if model.offersDownload(family) {
                Button {
                    model.place.downloadFamily = family
                } label: {
                    Label("Download \(family.shortName)", systemImage: "arrow.down.circle")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(TFTheme.lavender)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
            }
        }
        .card()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Model status")
    }

    private var phaseLine: String {
        switch chat.phase {
        case .ready: return "Ready · cache \(EngineMemory.formatMB(chat.cacheMB))"
        case .generating: return "Generating reply…"
        case .loading: return "Loading weights…"
        case .idle: return "Preparing…"
        case .failed(let why): return why
        }
    }
}

/// Landscape and tabletop: what the microphone is doing. On a table the phone is out of hand, so there the card also
/// has the button, large enough to hit without looking closely.
struct TFVoiceCard: View {
    @ObservedObject var voice: VoiceChat
    @ObservedObject var chat: ChatSession
    var showsMic = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                if showsMic {
                    VoiceMicButton(voice: voice, canListen: chat.phase == .ready, diameter: 72)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Voice")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(TFTheme.lavender)
                        .accessibilityAddTraits(.isHeader)
                    Text(stateLabel)
                        .font(.footnote)
                        .foregroundStyle(TFTheme.textSoft)
                }
            }
            Toggle("Speak answers", isOn: $voice.speakAnswers)
                .font(.footnote)
                .foregroundStyle(TFTheme.textSoft)
                .tint(TFTheme.hotpink)
        }
        .card()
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

/// Landscape: the two things people reach for most.
struct TFQuickActions: View {
    @ObservedObject var chat: ChatSession
    @ObservedObject var place: TFPlaceState

    var body: some View {
        let canStartOver = chat.phase == .ready && !chat.messages.isEmpty
        VStack(spacing: 8) {
            action("New chat", icon: "square.and.pencil") { chat.newChat() }
                .foregroundStyle(canStartOver ? TFTheme.lavender : TFTheme.textDim)
                .disabled(!canStartOver)
            action("Models", icon: "arrow.down.circle") { place.showModels = true }
                .foregroundStyle(TFTheme.lavender)
        }
    }

    private func action(_ title: String, icon: String, perform: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Button(action: perform) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.horizontal, 12)
                .background(TFTheme.surface, in: shape)
                .overlay(shape.stroke(TFTheme.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}
