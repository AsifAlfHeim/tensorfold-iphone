import SwiftUI

private struct TFDenseCardsKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Set on the upright half in tabletop, where a tall card has to fit between the navigation bar and the fold.
    var tfUsesDenseCards: Bool {
        get { self[TFDenseCardsKey.self] }
        set { self[TFDenseCardsKey.self] = newValue }
    }
}

/// Offers the local model from an empty conversation and shows its progress after downloading starts.
///
/// The sheet (`ModelDownloadSheet`) keeps the rest: mobile data, licence and credits, cancel and delete.
struct TFFirstRunCard: View {
    let model: AppModel
    @ObservedObject private var chat: ChatSession
    @ObservedObject private var downloads: ModelDownloadCenter
    @State private var space: SpaceDecision?
    @State private var notice: String?
    @State private var showsCopySteps = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.tfUsesDenseCards) private var isDense
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
        let tone = tone(snapshot)
        Group {
            if isDense {
                dense(family, manifest, snapshot, tone)
            } else {
                column(family, manifest, snapshot, tone)
            }
        }
        .tfCard(tone)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tf.model.card")
        .onAppear { space = downloads.space(family) }
        .onChange(of: family) { _, new in
            space = downloads.space(new)
            notice = nil
            showsCopySteps = false
        }
        .onChange(of: snapshot.phase) { _, _ in
            space = downloads.space(family)
            notice = nil
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { space = downloads.space(family) }
        }
    }

    // MARK: Arrangements

    private func column(_ family: ModelFamily, _ manifest: ModelManifest?, _ snapshot: ModelDownloader.Snapshot,
                        _ tone: TFTone) -> some View {
        VStack(alignment: .leading, spacing: TFSpace.x4) {
            header(family, snapshot, tone, canDownload: manifest?.isPinned == true)
            if let manifest {
                switch snapshot.phase {
                case .idle:
                    offer(family, manifest)
                case .installed:
                    checkButton(family)
                case .downloading, .checking, .paused:
                    progress(family, snapshot)
                case .failed(let why):
                    failure(family, snapshot, why)
                }
            }
            if let notice {
                line(.critical, notice)
            }
            if Self.sharesFiles {
                Divider().overlay(TFTheme.border).accessibilityHidden(true)
                copyIn(family, manifest)
            } else if manifest?.isPinned != true {
                missingHint(family)
            }
        }
    }

    /// Tabletop: what is happening on the left, what you can do about it on the right, so the whole card fits above
    /// the fold. The tips are left out; Download Options covers them.
    private func dense(_ family: ModelFamily, _ manifest: ModelManifest?, _ snapshot: ModelDownloader.Snapshot,
                       _ tone: TFTone) -> some View {
        HStack(alignment: .top, spacing: TFSpace.x4) {
            VStack(alignment: .leading, spacing: TFSpace.x3) {
                header(family, snapshot, tone, canDownload: manifest?.isPinned == true)
                if let manifest {
                    switch snapshot.phase {
                    case .idle:
                        TFFact(label: "Download size", value: PlainFormat.bytes(manifest.totalBytes))
                        spaceCheck
                    case .installed:
                        EmptyView()
                    case .downloading, .checking, .paused:
                        TFDownloadActivity(snapshot: snapshot, canResume: space?.allowsStart != false)
                        if snapshot.phase == .paused, space?.allowsStart == false { spaceCheck }
                    case .failed(let why):
                        failureStatus(snapshot, why)
                    }
                }
                if let notice {
                    line(.critical, notice)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            VStack(alignment: .leading, spacing: TFSpace.x2) {
                if let manifest {
                    switch snapshot.phase {
                    case .idle:
                        if manifest.isPinned {
                            startButton(family)
                            optionsButton(family)
                        }
                    case .installed:
                        checkButton(family)
                    case .downloading, .checking, .paused:
                        progressActions(family, snapshot)
                    case .failed:
                        failureActions(family)
                    }
                }
                if Self.sharesFiles {
                    copyIn(family, manifest)
                } else if manifest?.isPinned != true {
                    missingHint(family)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private static var sharesFiles: Bool {
        Bundle.main.object(forInfoDictionaryKey: "UIFileSharingEnabled") as? Bool == true
    }

    private func checkButton(_ family: ModelFamily) -> some View {
        Button("Check for model") {
            model.modelsChanged()
            notice = chat.availableModels.contains(family) ? nil : family.missingModelHint
        }
        .buttonStyle(TFButtonStyle(kind: .secondary))
    }

    private func missingHint(_ family: ModelFamily) -> some View {
        Text(family.missingModelHint)
            .font(TFType.note)
            .foregroundStyle(TFTheme.textSoft)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Parts

    private func header(_ family: ModelFamily, _ snapshot: ModelDownloader.Snapshot, _ tone: TFTone,
                        canDownload: Bool) -> some View {
        VStack(alignment: .leading, spacing: TFSpace.x1) {
            Text(statusTitle(snapshot))
                .font(TFType.label)
                .foregroundStyle(tone.color)
            Text(family.displayName)
                .font(TFType.display)
                .foregroundStyle(.white)
                .accessibilityAddTraits(.isHeader)
            if canDownload, snapshot.phase == .idle {
                Text("Download once to chat offline on this device.")
                    .font(TFType.note)
                    .foregroundStyle(TFTheme.textSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private func offer(_ family: ModelFamily, _ manifest: ModelManifest) -> some View {
        TFFact(label: "Download size", value: PlainFormat.bytes(manifest.totalBytes))
        spaceCheck
        if manifest.isPinned {
            startButton(family)
            VStack(alignment: .leading, spacing: TFSpace.x2) {
                tip("wifi", "Use Wi-Fi. You can allow mobile data in Download Options.")
                tip("battery.100.bolt", "Plug in if you can. The download can take hours.")
                tip("arrow.clockwise", "The download can continue in the background. You can pause and resume transfers.")
            }
            optionsButton(family)
        }
    }

    @ViewBuilder private func startButton(_ family: ModelFamily) -> some View {
        Button {
            begin { downloads.start(family, allowCellular: downloads.snapshot(family).allowCellular) }
        } label: {
            Label("Download model", systemImage: "arrow.down.circle.fill")
        }
        .buttonStyle(TFButtonStyle())
        .disabled(space?.allowsStart == false)
        .accessibilityIdentifier("tf.download.button")
        storageRecheck(family)
    }

    @ViewBuilder private func storageRecheck(_ family: ModelFamily) -> some View {
        if space?.allowsStart == false {
            Button("Check storage again") { space = downloads.space(family) }
                .buttonStyle(TFButtonStyle(kind: .secondary))
        }
    }

    @ViewBuilder private var spaceCheck: some View {
        switch space {
        case .fits(let needed, let free):
            line(.success, "\(PlainFormat.bytes(free)) free. The download needs \(PlainFormat.bytes(needed)), including working space.")
        case .tooSmall(let needed, let free):
            VStack(alignment: .leading, spacing: TFSpace.x1) {
                line(.critical, "Free up at least \(TFFormat.shortfall(needed - free)).", bold: true)
                Text("The download is \((needed - free).formatted()) bytes short. "
                     + "Manage storage under General in Settings.")
                    .font(TFType.note)
                    .foregroundStyle(TFTheme.textMuted)
                    .padding(.leading, iconWidth + TFSpace.x2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .unknown(let needed):
            line(.neutral, "The download needs \(PlainFormat.bytes(needed)) free. Available storage is unknown.")
        case nil:
            EmptyView()
        }
    }

    @ViewBuilder private func progress(_ family: ModelFamily, _ s: ModelDownloader.Snapshot) -> some View {
        TFDownloadActivity(snapshot: s, canResume: space?.allowsStart != false)
        VStack(spacing: TFSpace.x2) {
            if s.phase == .paused, space?.allowsStart == false { spaceCheck }
            progressActions(family, s)
        }
    }

    private func progressActions(_ family: ModelFamily, _ s: ModelDownloader.Snapshot) -> some View {
        VStack(spacing: TFSpace.x2) {
            if s.phase == .paused {
                Button {
                    begin { downloads.resume(family) }
                } label: {
                    Label("Resume", systemImage: "play.fill")
                }
                .buttonStyle(TFButtonStyle())
                .disabled(space?.allowsStart == false)
                .accessibilityIdentifier("tf.download.button")
                storageRecheck(family)
            } else if s.phase == .downloading {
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
        failureStatus(s, why)
        failureActions(family)
    }

    @ViewBuilder private func failureStatus(_ s: ModelDownloader.Snapshot, _ why: String) -> some View {
        TFDownloadMeter(snapshot: s)
        line(.critical, why, bold: true)
        if space?.allowsStart == false { spaceCheck }
        Text("Retry resumes from the saved download.")
            .font(TFType.note)
            .foregroundStyle(TFTheme.textSoft)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func failureActions(_ family: ModelFamily) -> some View {
        VStack(spacing: TFSpace.x2) {
            Button {
                begin { downloads.resume(family) }
            } label: {
                Label("Try again", systemImage: "arrow.clockwise")
            }
            .buttonStyle(TFButtonStyle())
            .disabled(space?.allowsStart == false)
            .accessibilityIdentifier("tf.download.button")
            storageRecheck(family)
            optionsButton(family)
        }
    }

    /// The other way in: the app shares its Documents folder (UIFileSharingEnabled), so a Mac or PC can copy the
    /// model folder over a cable, often faster than the phone downloads it.
    private func copyIn(_ family: ModelFamily, _ manifest: ModelManifest?) -> some View {
        let open = showsCopySteps || manifest?.isPinned != true
        let folder = manifest.map { "the \($0.folder) folder" } ?? "the model folder"
        return VStack(alignment: .leading, spacing: TFSpace.x3) {
            Button {
                withAnimation(reduceMotion ? nil : .snappy) { showsCopySteps.toggle() }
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
                    step(1, "Connect this device to a Mac with a cable and select it in Finder. On Windows, use the Apple Devices app.")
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
        Button("Download Options") { model.place.downloadFamily = family }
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
        case .started, .alreadyRunning:
            notice = nil
        case .alreadyInstalled:
            model.modelsChanged()
            notice = chat.availableModels.contains(chat.selectedModel) ? nil : chat.selectedModel.missingModelHint
        case .notPinned:
            notice = "Copy this model from a computer to install it."
            showsCopySteps = true
        case .notEnoughSpace(let needed, let free):
            space = .tooSmall(needed: needed, free: free)
            notice = nil   // the space line says it, with the exact amount
        case .failed(let why):
            notice = why
        }
    }

    private func tone(_ snapshot: ModelDownloader.Snapshot) -> TFTone {
        if snapshot.isStalled { return .warning }
        switch snapshot.phase {
        case .downloading, .checking: return .progress
        case .failed: return .critical
        case .paused: return .warning
        case .idle: return space?.allowsStart == false ? .warning : .neutral
        case .installed: return .success
        }
    }

    private func statusTitle(_ snapshot: ModelDownloader.Snapshot) -> String {
        if snapshot.isStalled { return "Waiting for data" }
        switch snapshot.phase {
        case .downloading: return "Downloading"
        case .checking: return "Checking the files"
        case .paused: return "Paused"
        case .failed: return "Download stopped"
        case .idle: return "Local model required"
        case .installed: return "Download complete"
        }
    }

    /// The name on the Home Screen, which is also the name Finder lists under Files.
    static var appName: String {
        let info = Bundle.main.infoDictionary
        return (info?["CFBundleDisplayName"] as? String) ?? (info?["CFBundleName"] as? String) ?? "this app"
    }
}

/// Transfer status shared by the conversation card and Download Options.
struct TFDownloadActivity: View {
    let snapshot: ModelDownloader.Snapshot
    /// False while the storage check keeps Resume disabled.
    var canResume = true

    var body: some View {
        TFDownloadMeter(snapshot: snapshot)
        if let detail {
            HStack(alignment: .firstTextBaseline, spacing: TFSpace.x2) {
                if snapshot.isStalled {
                    Image(systemName: "wifi.exclamationmark").accessibilityHidden(true)
                }
                Text(detail)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(TFType.note)
            .foregroundStyle(snapshot.isStalled ? TFTone.warning.color : TFTheme.textSoft)
        }
    }

    private var detail: String? {
        switch snapshot.phase {
        case .downloading where snapshot.isStalled:
            let elapsed = TFFormat.elapsed(snapshot.secondsWithoutData)
            let advice = snapshot.allowCellular ? "Check your connection." : "Check your Wi-Fi connection."
            return "No data for \(elapsed). \(advice)"
        case .downloading:
            return snapshot.rateDescription ?? (snapshot.doneBytes == 0 ? "Connecting…" : "Estimating time remaining…")
        case .checking:
            return "Every file is checked before first use. This can take a few minutes."
        case .paused:
            return canResume ? "Your progress is saved. Resume when you’re ready."
                : "Your progress is saved. Resume when there’s enough space."
        case .failed(let reason):
            return "\(reason) Your progress is saved."
        case .idle, .installed:
            return nil
        }
    }
}

/// Transfer and verification use separate progress so a finished transfer still shows the checks in progress.
struct TFDownloadMeter: View {
    let snapshot: ModelDownloader.Snapshot

    var body: some View {
        VStack(alignment: .leading, spacing: TFSpace.x2) {
            if snapshot.phase == .checking {
                Text("\(snapshot.filesDone) of \(snapshot.fileCount) files checked")
                    .font(TFType.meta)
                    .foregroundStyle(TFTheme.textSoft)
                ProgressView(value: Double(snapshot.filesDone), total: Double(max(1, snapshot.fileCount)))
                    .tint(TFTheme.hotpink)
                    .accessibilityHidden(true)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: TFSpace.x2) {
                        percent.fixedSize()
                        Spacer(minLength: TFSpace.x2)
                        bytes.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: TFSpace.x1) {
                        percent
                        bytes
                    }
                }
                ProgressView(value: snapshot.fraction)
                    .tint(snapshot.isBusy ? TFTheme.hotpink : TFTheme.textMuted)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(snapshot.phase == .checking ? "File verification" : "Download progress")
        .accessibilityValue(summary)
        .accessibilityIdentifier("tf.download.progress")
    }

    private var percent: some View {
        Text(TFFormat.percent(snapshot.fraction))
            .font(TFType.figure)
            .foregroundStyle(.white)
    }

    private var bytes: some View {
        Text("\(PlainFormat.bytes(snapshot.doneBytes)) of \(PlainFormat.bytes(snapshot.totalBytes))")
            .font(TFType.meta)
            .foregroundStyle(TFTheme.textSoft)
    }

    private var summary: String {
        if snapshot.phase == .checking {
            return "\(snapshot.filesDone) of \(snapshot.fileCount) files checked"
        }
        return "\(Int((snapshot.fraction * 100).rounded(.down))) percent. "
            + "\(PlainFormat.bytes(snapshot.doneBytes)) of \(PlainFormat.bytes(snapshot.totalBytes)) downloaded."
    }
}

extension ModelDownloader.Snapshot {
    var isStalled: Bool { phase == .downloading && secondsWithoutData > 20 }

    var rateDescription: String? {
        guard !isStalled else { return nil }
        let estimates = [secondsLeft.flatMap { $0.isFinite ? PlainFormat.timeLeft($0) : nil },
                         TFFormat.speed(bytesPerSecond)]
            .compactMap { $0 }
        return estimates.isEmpty ? nil : estimates.joined(separator: " · ")
    }
}
