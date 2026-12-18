import Combine
import Foundation
import SwiftUI
import UIKit
import os

/// The illustrated reader's state. It lives as long as the process, so the place, the pictures and the render
/// queue survive every layout change, closing the reader, and a background launch with no window.
@MainActor
final class SceneStudio: ObservableObject {
    static let shared = SceneStudio()

    struct ScrollRequest: Equatable {
        var paragraph: Int
        var serial: Int
    }

    @Published private(set) var chapter: Chapter?
    @Published private(set) var beats: [SceneBeat] = []
    @Published private(set) var settings = ChapterSettings()
    @Published private(set) var snapshot = SceneRenderSnapshot()
    @Published private(set) var paragraph = 0
    @Published private(set) var availability: ScenePipelineAvailability
    @Published private(set) var scrollRequest: ScrollRequest?
    @Published private(set) var library = ChapterLibrary.Index()
    @Published var isReaderOpen = false

    let reading = TFReadingPosition()
    let narrator = SceneNarrator()
    private(set) var paragraphIDs: [UUID] = []

    /// Set while the chat model is in memory or busy, so two large models are not loaded at once.
    var isBlocked = false
    /// Unload and reload the chat model around background drawing.
    var borrowMemory: (() async -> Void)?
    var returnMemory: (() -> Void)?

    static let foregroundLookAhead = 4

    private let pipeline: ScenePipeline
    private let store: ChapterLibrary
    private let cache: SceneCache
    private let coordinator: SceneRenderCoordinator
    private let reader: DeviceReader
    private let steps = 20
    private var commands: Task<Void, Never>?
    private var modelIsLoaded = false
    private var holdScrollUntil = Date.distantPast
    private var grace: UIBackgroundTaskIdentifier = .invalid
    private let images = NSCache<NSURL, UIImage>()
    private var subscriptions: Set<AnyCancellable> = []

    private init() {
        var pipeline: ScenePipeline = CoreMLScenePipeline()
        var folder = URL.applicationSupportDirectory.appendingPathComponent("SceneReader", isDirectory: true)
        #if DEBUG
        if TFUITesting.isOn {
            // UI tests start clean every launch and need no model. The double's output is labelled on screen.
            folder = FileManager.default.temporaryDirectory.appendingPathComponent("SceneReaderUITest", isDirectory: true)
            try? FileManager.default.removeItem(at: folder)
            if !ProcessInfo.processInfo.arguments.contains("-tfUISceneRealPipeline") {
                pipeline = TestPatternPipeline(stepNanoseconds: 30_000_000)
            }
        }
        #endif
        self.pipeline = pipeline
        store = ChapterLibrary(root: folder.appendingPathComponent("chapters", isDirectory: true))
        cache = SceneCache(root: folder.appendingPathComponent("pictures", isDirectory: true))
        availability = pipeline.availability()

        let (stream, continuation) = AsyncStream.makeStream(of: SceneRenderSnapshot.self)
        let reader = DeviceReader()
        self.reader = reader
        coordinator = SceneRenderCoordinator(pipeline: pipeline, cache: cache, lookAhead: Self.foregroundLookAhead) {
            await reader.read()
        }
        reader.studio = self
        images.countLimit = 12
        // One consumer, so snapshots arrive in the order they were made.
        Task { @MainActor [weak self] in
            for await snapshot in stream {
                self?.snapshot = snapshot
                if snapshot.isWorking { self?.modelIsLoaded = true }
                if !snapshot.isWorking { self?.endGrace() }
            }
        }
        send { coordinator in await coordinator.observe { continuation.yield($0) } }

        narrator.onParagraph = { [weak self] index in self?.select(paragraph: index, scroll: true) }

        UIDevice.current.isBatteryMonitoringEnabled = true
        let changes: [Notification.Name] = [ProcessInfo.thermalStateDidChangeNotification,
                                            UIDevice.batteryStateDidChangeNotification,
                                            .NSProcessInfoPowerStateDidChange]
        for name in changes {
            NotificationCenter.default.publisher(for: name)
                .receive(on: RunLoop.main)
                .sink { [weak self] _ in self?.kick() }
                .store(in: &subscriptions)
        }
        restore()
    }

    var isTestPattern: Bool { pipeline.isTestDouble }
    /// Whether drawing will load a real model and therefore needs the memory the chat model holds.
    var needsModelMemory: Bool { !pipeline.isTestDouble && pipeline.availability() == .ready }
    var sceneIndex: Int { SceneSegmenter.beatIndex(forParagraph: paragraph, in: beats) }

    /// Coordinator calls run one after another, in the order they were asked for.
    private func send(_ command: @escaping @Sendable (SceneRenderCoordinator) async -> Void) {
        let previous = commands
        let coordinator = coordinator
        commands = Task {
            await previous?.value
            await command(coordinator)
        }
    }

    // MARK: Chapters

    private func restore() {
        library = store.index()
        #if DEBUG
        if TFUITesting.isOn {
            add(SceneDemoChapter.chapter)
            return
        }
        #endif
        if let id = library.current { open(id) }
    }

    func add(_ chapter: Chapter) {
        do {
            try store.add(chapter)
        } catch {
            // Not saved (disk full): it can still be read now.
            show(chapter, settings: ChapterSettings())
            return
        }
        library = store.index()
        open(chapter.id)
    }

    func open(_ id: String) {
        guard let chapter = store.chapter(id) else { return }
        library.current = id
        try? store.save(library)
        show(chapter, settings: library.settings[id] ?? ChapterSettings())
    }

    private func show(_ chapter: Chapter, settings: ChapterSettings) {
        narrator.stop()
        self.chapter = chapter
        self.settings = settings
        paragraphIDs = chapter.paragraphs.map { _ in UUID() }
        paragraph = min(max(0, settings.paragraph), max(0, chapter.paragraphs.count - 1))
        reading.resetToEnd()
        reading.keeper.reset(startsAtTop: true)
        startJob()
        requestScroll()
    }

    private func startJob() {
        guard let chapter else { return }
        let job = SceneJob(chapter: chapter, style: settings.style, notes: settings.notes, steps: steps,
                           rerolls: settings.rerolls ?? [:])
        beats = job.beats
        let position = sceneIndex
        send { await $0.open(job, position: position) }
        kick()
    }

    private func saveSettings() {
        guard let chapter else { return }
        library.settings[chapter.id] = settings
        try? store.save(library)
    }

    func setStyle(_ style: SceneStyle) {
        guard style != settings.style else { return }
        settings.style = style
        saveSettings()
        startJob()
    }

    func setCast(_ notes: String) {
        guard notes != settings.castNotes else { return }
        settings.castNotes = notes
        saveSettings()
        startJob()
    }

    // MARK: Place

    func select(paragraph index: Int, scroll: Bool) {
        guard let chapter, chapter.paragraphs.indices.contains(index) else { return }
        let changed = index != paragraph
        paragraph = index
        if scroll { requestScroll() }
        guard changed else { return }
        settings.paragraph = index
        saveSettings()
        let scene = sceneIndex
        send { await $0.move(to: scene) }
        kick()
    }

    private func requestScroll() {
        // The scroll we are about to make reports places of its own; they must not overrule the one asked for.
        holdScrollUntil = Date().addingTimeInterval(0.8)
        scrollRequest = ScrollRequest(paragraph: paragraph, serial: (scrollRequest?.serial ?? 0) + 1)
    }

    /// The reader scrolled by hand.
    func scrolled(to place: TFScrollPlace) {
        guard Date() >= holdScrollUntil else { return }
        switch place {
        case .start: select(paragraph: 0, scroll: false)
        case .end: select(paragraph: paragraphIDs.count - 1, scroll: false)
        case .message(let anchor):
            if let index = paragraphIDs.firstIndex(of: anchor.messageID) { select(paragraph: index, scroll: false) }
        }
    }

    func jump(toScene index: Int) {
        guard beats.indices.contains(index) else { return }
        select(paragraph: beats[index].paragraphs.lowerBound, scroll: true)
        // Several scenes can share one long paragraph; the queue follows the scene asked for.
        send { await $0.move(to: index) }
        kick()
    }

    func toggleListening() {
        if narrator.isSpeaking {
            narrator.stop()
        } else if let chapter {
            narrator.start(chapter.paragraphs, from: paragraph)
        }
    }

    // MARK: Pictures

    func picture(for index: Int) -> UIImage? {
        guard let chapter, snapshot.chapterID == chapter.id, snapshot.keys.indices.contains(index) else { return nil }
        let key = snapshot.keys[index]
        let url = cache.url(for: key) as NSURL
        if let known = images.object(forKey: url) { return known }
        guard let data = cache.data(for: key), let image = UIImage(data: data) else { return nil }
        images.setObject(image, forKey: url)
        return image
    }

    /// Only a scene that has had its turn can be drawn again, and only while drawing is possible: the old
    /// picture is replaced on screen at once.
    var canReroll: Bool {
        guard availability == .ready, snapshot.pause == nil, let chapter, snapshot.chapterID == chapter.id,
              snapshot.statuses.indices.contains(sceneIndex) else { return false }
        switch snapshot.statuses[sceneIndex] {
        case .ready, .filtered, .failed: return true
        case .later, .queued, .rendering: return false
        }
    }

    /// Draws the scene being read again from a new seed. The place in the chapter does not move.
    func reroll() {
        guard canReroll, beats.indices.contains(sceneIndex) else { return }
        let index = sceneIndex
        var rerolls = settings.rerolls ?? [:]
        let count = (rerolls[beats[index].id] ?? 0) + 1
        rerolls[beats[index].id] = count
        settings.rerolls = rerolls
        saveSettings()
        send {
            await $0.setReroll(count, for: index)
            // The queue may be following a later scene of the same long paragraph.
            await $0.move(to: index)
        }
        kick()
    }

    // MARK: Rendering

    func kick() {
        let before = availability
        availability = pipeline.availability()
        // The model's identity names the cache folder, so a model that has just appeared reopens the job.
        if before != .ready, availability == .ready, chapter != nil { return startJob() }
        guard isReaderOpen, availability == .ready else { return }
        startRun()
    }

    private func startRun() {
        // Not awaited by the command chain: moves and cancels must reach a running queue.
        send { coordinator in _ = Task { await coordinator.run() } }
    }

    func retry() {
        send { await $0.retry() }
        kick()
    }

    func stopRendering() {
        send { await $0.cancel() }
    }

    func readerOpened() {
        isReaderOpen = true
        requestScroll()
        kick()
    }

    func readerClosed() {
        narrator.stop()
        isReaderOpen = false
        stopRendering()
        if availability == .ready, snapshot.readyCount < beats.count { SceneBackgroundTask.schedule() }
        let pipeline = pipeline
        modelIsLoaded = false
        Task { await pipeline.unload() }
    }

    func enteredBackground() {
        guard isReaderOpen, availability == .ready, !beats.isEmpty else { return }
        if snapshot.readyCount < beats.count { SceneBackgroundTask.schedule() }
        // About half a minute to finish the picture in hand.
        guard snapshot.isWorking, grace == .invalid else { return }
        grace = UIApplication.shared.beginBackgroundTask(withName: "tf.scene.finish") { [weak self] in
            MainActor.assumeIsolated {
                self?.stopRendering()
                self?.endGrace()
            }
        }
    }

    private func endGrace() {
        guard grace != .invalid else { return }
        UIApplication.shared.endBackgroundTask(grace)
        grace = .invalid
    }

    /// The processing task: draw the rest of the current chapter.
    func renderInBackground() async {
        availability = pipeline.availability()
        guard availability == .ready, chapter != nil else { return }
        await borrowMemory?()
        let coordinator = coordinator
        await commands?.value
        await coordinator.setLookAhead(beats.count)
        await coordinator.run()
        // `run` returns at once when a queue is already going: wait for that one.
        while await coordinator.snapshot().isWorking, !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
        }
        await coordinator.setLookAhead(Self.foregroundLookAhead)
        if !isReaderOpen {
            modelIsLoaded = false
            await pipeline.unload()
            returnMemory?()
        }
        if snapshot.readyCount < beats.count { SceneBackgroundTask.schedule() }
    }

    fileprivate func deviceState() -> SceneDeviceState {
        #if DEBUG
        if TFUITesting.isOn { return SceneDeviceState() }
        #endif
        let process = ProcessInfo.processInfo
        let thermal: SceneThermal
        switch process.thermalState {
        case .nominal: thermal = .nominal
        case .fair: thermal = .fair
        case .serious: thermal = .serious
        case .critical: thermal = .critical
        @unknown default: thermal = .serious
        }
        let device = UIDevice.current
        let available = Int(os_proc_available_memory())
        var state = SceneDeviceState(
            thermal: thermal, batteryLevel: Double(device.batteryLevel),
            isCharging: device.batteryState == .charging || device.batteryState == .full,
            isLowPower: process.isLowPowerModeEnabled,
            isBackground: UIApplication.shared.applicationState != .active,
            // Zero means the system does not say (Simulator).
            availableBytes: available > 0 ? available : nil,
            isModelLoaded: modelIsLoaded)
        if isBlocked {
            state.availableBytes = 0
            state.isModelLoaded = false
        }
        return state
    }
}

/// Hands the coordinator a main-actor reading of the device without the coordinator owning the studio.
private final class DeviceReader: @unchecked Sendable {
    @MainActor weak var studio: SceneStudio?

    @MainActor func read() -> SceneDeviceState {
        studio?.deviceState() ?? SceneDeviceState()
    }
}
