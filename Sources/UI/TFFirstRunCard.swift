import SwiftUI

/// First run: the model is not on this iPhone. The empty conversation offers it, with everything needed to decide
/// (size, room, time) and to follow the download, so the first screen is an offer and not an error.
///
/// The sheet (`ModelDownloadSheet`) keeps the rest: mobile data, licence and credits, cancel and delete.
struct TFFirstRunCard: View {
    let model: AppModel
    @ObservedObject private var chat: ChatSession
    @ObservedObject private var downloads: ModelDownloadCenter
    @State private var space: SpaceDecision?
    @State private var notice: String?
    @State private var showsCopySteps = false
    @ScaledMetric(relativeTo: .footnote) private var iconWidth: CGFloat = 20

    init(model: AppModel) {
        self.model = model
        _chat = ObservedObject(wrappedValue: model.chat)
        _downloads = ObservedObject(wrappedValue: model.downloads)
    }

    var body: some View {
        let family = chat.selectedModel
        let manifest = downloads.manifest(family)
        let snapshot = downloads.snapshot(family)
        let tone = tone(snapshot.phase)
        VStack(alignment: .leading, spacing: TFSpace.x4) {
            header(family, snapshot.phase, tone)
            if let manifest {
                switch snapshot.phase {
                case .idle, .installed:
                    offer(family, manifest)
                case .downloading, .checking, .paused:
                    progress(family, snapshot)
                case .failed(let why):
                    failure(family, snapshot, why)
                }
            }
            if let notice {
                line(.critical, notice)
            }
            Rectangle().fill(TFTheme.border).frame(height: 1).accessibilityHidden(true)
            copyIn(family, manifest)
        }
        .tfCard(tone)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tf.model.card")
        .onAppear { space = downloads.space(family) }
        .onChange(of: family) { _, new in
            space = downloads.space(new)
            notice = nil
        }
        .onChange(of: snapshot.phase) { _, _ in space = downloads.space(family) }
    }

    // MARK: Parts

    private func header(_ family: ModelFamily, _ phase: ModelDownloader.Phase, _ tone: TFTone) -> some View {
        VStack(alignment: .leading, spacing: TFSpace.x1) {
            Text(eyebrow(phase))
                .font(TFType.label)
                .textCase(.uppercase)
                .foregroundStyle(tone.color)
            Text(family.displayName)
                .font(TFType.title)
                .foregroundStyle(.white)
                .accessibilityAddTraits(.isHeader)
            Text("Runs entirely on this iPhone once it is here. \(family.specSubtitle).")
                .font(TFType.note)
                .foregroundStyle(TFTheme.textSoft)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func offer(_ family: ModelFamily, _ manifest: ModelManifest) -> some View {
        VStack(alignment: .leading, spacing: TFSpace.x2) {
            TFFact(label: "Download", value: PlainFormat.bytes(manifest.totalBytes))
            TFFact(label: "Files", value: "\(manifest.files.count)")
            TFFact(label: "From", value: "huggingface.co/\(manifest.repo)")
        }
        spaceCheck
        VStack(alignment: .leading, spacing: TFSpace.x2) {
            tip("wifi", "Over Wi-Fi. Mobile data stays off unless you allow it under Options.")
            tip("battery.100.bolt", "On the charger if you can. On a slow line it takes hours.")
            tip("arrow.clockwise", "Keeps going in the background and resumes where it stopped.")
        }
        if manifest.isPinned {
            VStack(spacing: TFSpace.x2) {
                Button {
                    begin { downloads.start(family, allowCellular: downloads.snapshot(family).allowCellular) }
                } label: {
                    Label("Download \(PlainFormat.bytes(manifest.totalBytes))", systemImage: "arrow.down.circle.fill")
                }
                .buttonStyle(TFButtonStyle())
                .disabled(space?.allowsStart == false)
                .accessibilityIdentifier("tf.download.button")
                optionsButton(family)
            }
        }
    }

    @ViewBuilder private var spaceCheck: some View {
        switch space {
        case .fits(let needed, let free):
            line(.success, "Enough space: \(PlainFormat.bytes(free)) free, \(PlainFormat.bytes(needed)) needed "
                 + "(the model plus 2 GB of working room).")
        case .tooSmall(let needed, let free):
            VStack(alignment: .leading, spacing: TFSpace.x1) {
                line(.critical, "Free up \(TFFormat.shortfall(needed - free)) more to start.", bold: true)
                Text("Needed \(PlainFormat.bytes(needed)) (the model plus 2 GB of working room), free now "
                     + "\(PlainFormat.bytes(free)). Settings › General › iPhone Storage shows what uses the room.")
                    .font(TFType.note)
                    .foregroundStyle(TFTheme.textMuted)
                    .padding(.leading, iconWidth + TFSpace.x2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .unknown(let needed):
            line(.neutral, "Needs \(PlainFormat.bytes(needed)) free. iOS did not say how much there is; "
                 + "the download stops if the iPhone fills up.")
        case nil:
            EmptyView()
        }
    }

    @ViewBuilder private func progress(_ family: ModelFamily, _ s: ModelDownloader.Snapshot) -> some View {
        meter(s, paused: s.phase == .paused)
        Text(progressLine(s))
            .font(TFType.note)
            .foregroundStyle(TFTheme.textSoft)
            .fixedSize(horizontal: false, vertical: true)
        if s.phase == .downloading, s.secondsWithoutData > 20 {
            line(.warning, "No data for \(Int(s.secondsWithoutData)) s. "
                 + (s.allowCellular ? "Check the connection." : "Waiting for Wi-Fi."))
        }
        VStack(spacing: TFSpace.x2) {
            if s.phase == .paused {
                Button {
                    begin { downloads.resume(family) }
                } label: {
                    Label("Resume", systemImage: "play.fill")
                }
                .buttonStyle(TFButtonStyle())
                .accessibilityIdentifier("tf.download.button")
            } else {
                Button {
                    downloads.pause(family)
                } label: {
                    Label("Pause", systemImage: "pause.fill")
                }
                .buttonStyle(TFButtonStyle(kind: .secondary))
                .accessibilityIdentifier("tf.download.button")
            }
            optionsButton(family)
        }
    }

    @ViewBuilder private func failure(_ family: ModelFamily, _ s: ModelDownloader.Snapshot, _ why: String) -> some View {
        meter(s, paused: true)
        line(.critical, why, bold: true)
        Text("What is downloaded so far is kept. Try again picks up from there.")
            .font(TFType.note)
            .foregroundStyle(TFTheme.textSoft)
            .fixedSize(horizontal: false, vertical: true)
        VStack(spacing: TFSpace.x2) {
            Button {
                begin { downloads.resume(family) }
            } label: {
                Label("Try again", systemImage: "arrow.clockwise")
            }
            .buttonStyle(TFButtonStyle())
            .accessibilityIdentifier("tf.download.button")
            optionsButton(family)
        }
    }

    /// Percent, bytes and the bar. One element for VoiceOver, which reads the words and skips the bar.
    private func meter(_ s: ModelDownloader.Snapshot, paused: Bool) -> some View {
        VStack(alignment: .leading, spacing: TFSpace.x2) {
            HStack(alignment: .firstTextBaseline, spacing: TFSpace.x2) {
                Text(TFFormat.percent(s.fraction))
                    .font(TFType.figure)
                    .foregroundStyle(.white)
                Spacer(minLength: TFSpace.x2)
                Text("\(PlainFormat.bytes(s.doneBytes)) of \(PlainFormat.bytes(s.totalBytes))")
                    .font(TFType.meta)
                    .foregroundStyle(TFTheme.textSoft)
            }
            ProgressView(value: s.fraction)
                .tint(paused ? TFTheme.textMuted : TFTheme.hotpink)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }

    /// The other way in: the app shares its Documents folder (UIFileSharingEnabled), so a Mac or PC can copy the
    /// model folder over a cable, often faster than the phone downloads it.
    private func copyIn(_ family: ModelFamily, _ manifest: ModelManifest?) -> some View {
        let open = showsCopySteps || manifest?.isPinned != true
        let folder = manifest.map { "the \($0.folder) folder" } ?? "the model folder"
        return VStack(alignment: .leading, spacing: TFSpace.x3) {
            Button {
                withAnimation(.snappy) { showsCopySteps.toggle() }
            } label: {
                HStack(spacing: TFSpace.x2) {
                    Image(systemName: "laptopcomputer.and.iphone")
                        .frame(width: iconWidth)
                        .accessibilityHidden(true)
                    Text("Or copy it in from a computer")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.down")
                        .font(TFType.label)
                        .rotationEffect(.degrees(open ? 180 : 0))
                        .accessibilityHidden(true)
                }
                .font(TFType.body.weight(.semibold))
                .foregroundStyle(TFTheme.lavender)
                .frame(minHeight: TFSpace.touch)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(manifest?.isPinned != true)   // then the steps are the only way and always shown
            .accessibilityValue(open ? "Expanded" : "Collapsed")
            if open {
                VStack(alignment: .leading, spacing: TFSpace.x2) {
                    step(1, "Connect this iPhone to a Mac with a cable and select it in Finder. On Windows, use the Apple Devices app.")
                    step(2, "Open Files and choose \(Self.appName).")
                    step(3, "Drag \(folder) in, with config.json inside it, and wait for the copy to finish.")
                }
                Button {
                    model.modelsChanged()
                    notice = chat.availableModels.contains(family)
                        ? nil : "No model found yet. Check that \(folder) is in \(Self.appName)'s files."
                } label: {
                    Label("Check again", systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(TFButtonStyle(kind: .secondary))
            }
        }
    }

    // MARK: Small pieces

    private func optionsButton(_ family: ModelFamily) -> some View {
        Button("Options, licence and credits") { model.place.downloadFamily = family }
            .buttonStyle(TFButtonStyle(kind: .secondary))
    }

    private func line(_ tone: TFTone, _ text: String, bold: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: TFSpace.x2) {
            Image(systemName: tone.symbol)
                .foregroundStyle(tone.color)
                .frame(width: iconWidth)
                .accessibilityHidden(true)
            Text(text)
                .foregroundStyle(bold ? .white : TFTheme.textSoft)
                .fontWeight(bold ? .semibold : nil)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(TFType.note)
        .accessibilityElement(children: .combine)
    }

    private func tip(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: TFSpace.x2) {
            Image(systemName: symbol)
                .foregroundStyle(TFTheme.lavender)
                .frame(width: iconWidth)
                .accessibilityHidden(true)
            Text(text)
                .foregroundStyle(TFTheme.textSoft)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(TFType.note)
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: TFSpace.x2) {
            Text("\(n)")
                .font(TFType.label.monospacedDigit())
                .foregroundStyle(TFTheme.lavender)
                .frame(width: iconWidth)
                .accessibilityHidden(true)
            Text(text)
                .font(TFType.note)
                .foregroundStyle(TFTheme.textSoft)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Step \(n): \(text)")
    }

    private func begin(_ action: () -> ModelDownloader.StartResult) {
        switch action() {
        case .started, .alreadyRunning, .alreadyInstalled:
            notice = nil
        case .notPinned:
            notice = "This model can not be downloaded inside the app yet. Copy it in from a computer instead."
            showsCopySteps = true
        case .notEnoughSpace(let needed, let free):
            space = .tooSmall(needed: needed, free: free)
            notice = nil   // the space line says it, with the exact amount
        case .failed(let why):
            notice = why
        }
    }

    private func tone(_ phase: ModelDownloader.Phase) -> TFTone {
        switch phase {
        case .downloading, .checking: return .progress
        case .failed: return .critical
        case .paused: return .warning
        case .idle, .installed: return space?.allowsStart == false ? .warning : .neutral
        }
    }

    private func eyebrow(_ phase: ModelDownloader.Phase) -> String {
        switch phase {
        case .downloading: return "Downloading"
        case .checking: return "Checking the files"
        case .paused: return "Paused"
        case .failed: return "Download stopped"
        case .idle, .installed: return "Not on this iPhone yet"
        }
    }

    private func progressLine(_ s: ModelDownloader.Snapshot) -> String {
        switch s.phase {
        case .downloading:
            return [PlainFormat.timeLeft(s.secondsLeft), TFFormat.speed(s.bytesPerSecond)].compactMap { $0 }
                .joined(separator: " · ")
        case .checking: return "Every file is checked before first use. This can take a few minutes."
        case .paused: return "Nothing downloads while paused. What is here so far is kept."
        case .failed, .idle, .installed: return ""
        }
    }

    /// The name on the Home Screen, which is also the name Finder lists under Files.
    static var appName: String {
        let info = Bundle.main.infoDictionary
        return (info?["CFBundleDisplayName"] as? String) ?? (info?["CFBundleName"] as? String) ?? "this app"
    }
}
