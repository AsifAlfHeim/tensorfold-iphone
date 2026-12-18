import XCTest
@testable import ChapterSceneCore

private func temporaryFolder() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("scene-tests-" + UUID().uuidString)
}

/// Eight one-paragraph scenes.
private let story = Chapter(title: "t", paragraphs: (0..<8).flatMap { ["The boat reached island \($0).", "***"] })

private final class Box<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}

/// Holds every render until the test releases it.
private final class GatedPipeline: ScenePipeline, @unchecked Sendable {
    let modelIdentifier = "gated"
    let isTestDouble = true
    let started = Box<[String]>([])
    let released = Box(0)
    var failure: SceneRenderError?

    func availability() -> ScenePipelineAvailability { .ready }
    func unload() async {}

    func render(_ request: SceneRenderRequest, cancellation: SceneCancellation,
                progress: @escaping @Sendable (Double) -> Void) async throws -> SceneImage {
        started.value.append(request.prompt.positive)
        let turn = started.value.count
        while released.value < turn {
            if cancellation.isCancelled { released.value += 1; throw SceneRenderError.cancelled }
            await Task.yield()
        }
        if let failure { throw failure }
        return TestPatternPipeline.image(for: request.prompt)
    }

    func waitForStart(_ count: Int) async {
        while started.value.count < count { await Task.yield() }
    }
}

private func island(_ prompt: String) -> Int {
    Int(String(prompt.split(separator: " ").last!))!
}

final class PlannerTests: XCTestCase {
    func testWindowIsHereThenAheadThenBehind() {
        XCTAssertEqual(SceneRenderPlanner.window(position: 3, count: 10, lookAhead: 2), [3, 4, 5, 2])
        XCTAssertEqual(SceneRenderPlanner.window(position: 0, count: 2, lookAhead: 4), [0, 1])
        XCTAssertEqual(SceneRenderPlanner.window(position: 99, count: 3, lookAhead: 2), [2, 1])
        XCTAssertEqual(SceneRenderPlanner.window(position: 2, count: 5, lookAhead: 0), [2])
        XCTAssertEqual(SceneRenderPlanner.window(position: 0, count: 0, lookAhead: 4), [])
    }

    func testNextSkipsFinishedScenes() {
        XCTAssertEqual(SceneRenderPlanner.next(position: 2, count: 9, lookAhead: 2, done: [2, 3]), 4)
        XCTAssertNil(SceneRenderPlanner.next(position: 2, count: 9, lookAhead: 1, done: [1, 2, 3]))
    }

    func testLookAheadOrderBoundariesAndClamping() {
        XCTAssertEqual(SceneRenderPlanner.window(position: 7, count: 8, lookAhead: 4), [7, 6])
        XCTAssertEqual(SceneRenderPlanner.window(position: -2, count: 4, lookAhead: 1), [0, 1])
        XCTAssertEqual(SceneRenderPlanner.window(position: 2, count: 5, lookAhead: 10), [2, 3, 4, 1])
        XCTAssertEqual(SceneRenderPlanner.window(position: 0, count: 5, lookAhead: 10), [0, 1, 2, 3, 4])
        XCTAssertEqual(SceneRenderPlanner.window(position: 99, count: 1, lookAhead: 4), [0])
        XCTAssertEqual(SceneRenderPlanner.next(position: 5, count: 8, lookAhead: 2, done: [5, 6, 7]), 4)
        XCTAssertNil(SceneRenderPlanner.next(position: 2, count: 5, lookAhead: 0, done: [2]))
        XCTAssertEqual(SceneRenderPlanner.next(position: 0, count: 3, lookAhead: 4, done: [0, 1]), 2)
    }

    func testReadingOnKeepsTheSceneButAJumpDropsIt() {
        func cancel(_ flight: Int, _ old: Int, _ new: Int) -> Bool {
            SceneRenderPlanner.shouldCancel(inFlight: flight, from: old, to: new, count: 20, lookAhead: 4, done: [])
        }
        XCTAssertFalse(cancel(2, 0, 1), "one scene on")
        XCTAssertTrue(cancel(2, 0, 10), "far jump")
        XCTAssertTrue(cancel(4, 0, 2), "a jump with something more urgent")
        XCTAssertFalse(cancel(2, 0, 2), "a jump onto the scene being drawn")
    }

    func testGuard() {
        func decide(_ change: (inout SceneDeviceState) -> Void) -> SceneGuardDecision {
            var state = SceneDeviceState()
            change(&state)
            return SceneRenderGuard.decide(state)
        }
        XCTAssertEqual(decide { _ in }, .run(lookAhead: 4))
        XCTAssertEqual(decide { $0.thermal = .fair }, .run(lookAhead: 1))
        XCTAssertEqual(decide { $0.thermal = .serious }, .pause(.heat))
        XCTAssertEqual(decide { $0.batteryLevel = 0.1 }, .pause(.battery))
        XCTAssertEqual(decide { $0.batteryLevel = 0.2 }, .run(lookAhead: 4))
        XCTAssertEqual(decide { $0.batteryLevel = 0.2; $0.isBackground = true }, .pause(.battery))
        XCTAssertEqual(decide { $0.batteryLevel = 0.1; $0.isCharging = true }, .run(lookAhead: 4))
        XCTAssertEqual(decide { $0.isLowPower = true }, .run(lookAhead: 1))
        XCTAssertEqual(decide { $0.isLowPower = true; $0.isBackground = true }, .pause(.lowPower))
        XCTAssertEqual(decide { $0.availableBytes = 500_000_000 }, .pause(.memory))
        XCTAssertEqual(decide { $0.availableBytes = 500_000_000; $0.isModelLoaded = true }, .run(lookAhead: 4))
    }
}

final class CacheAndLibraryTests: XCTestCase {
    func testCacheRoundTripAndKeys() throws {
        let cache = SceneCache(root: temporaryFolder())
        let key = SceneCache.Key(chapterID: "abc", variant: "m/../x", beatID: "000-1", seed: 1)
        XCTAssertFalse(cache.contains(key))
        try cache.store(SceneImage(data: Data([1, 2, 3]), width: 1, height: 1), for: key)
        XCTAssertEqual(cache.data(for: key), Data([1, 2, 3]))
        XCTAssertTrue(cache.url(for: key).path.hasPrefix(cache.root.path + "/abc/"))
        XCTAssertFalse(cache.url(for: key).path.contains(".."))
        cache.remove(chapterID: "abc")
        XCTAssertFalse(cache.contains(key))
    }

    func testVariantChangesWithModelStyleAndNotes() {
        let base = SceneCache.variant(model: "m", style: .ink, notes: [])
        XCTAssertNotEqual(base, SceneCache.variant(model: "n", style: .ink, notes: []))
        XCTAssertNotEqual(base, SceneCache.variant(model: "m", style: .watercolor, notes: []))
        XCTAssertNotEqual(base, SceneCache.variant(model: "m", style: .ink, notes: [.init(name: "a", look: "b")]))
    }

    func testAnotherSeedIsAnotherPicture() throws {
        let cache = SceneCache(root: temporaryFolder())
        let key = SceneCache.Key(chapterID: "abc", variant: "v", beatID: "000-1", seed: 7)
        var other = key
        other.seed = 8
        try cache.store(SceneImage(data: Data([1]), width: 1, height: 1), for: key)
        XCTAssertNotEqual(cache.url(for: key), cache.url(for: other))
        XCTAssertFalse(cache.contains(other))
        // Pictures drawn when a whole chapter shared one seed were named for the beat alone.
        XCTAssertNotEqual(cache.url(for: key).lastPathComponent, "000-1.img")
    }

    func testCacheFileIsNamedBeatIDDashSeed() throws {
        let cache = SceneCache(root: temporaryFolder())
        let key = SceneCache.Key(chapterID: "abc123", variant: "model-ink-00000001",
                                 beatID: "003-1a2b3c4d", seed: 42)
        let url = cache.url(for: key)
        XCTAssertEqual(url.lastPathComponent, "003-1a2b3c4d-42.img")
        XCTAssertEqual(Array(url.pathComponents.suffix(3)), ["abc123", "model-ink-00000001", "003-1a2b3c4d-42.img"])
        try cache.store(SceneImage(data: Data([9]), width: 1, height: 1), for: key)
        XCTAssertTrue(FileManager.default.fileExists(atPath: cache.root
            .appendingPathComponent("abc123/model-ink-00000001/003-1a2b3c4d-42.img").path))
    }

    func testTrimDropsOtherChaptersButNeverTheOpenOne() throws {
        let cache = SceneCache(root: temporaryFolder(), byteLimit: 25)
        let image = SceneImage(data: Data(repeating: 7, count: 10), width: 1, height: 1)
        let old = SceneCache.Key(chapterID: "old", variant: "v", beatID: "0", seed: 1)
        try cache.store(image, for: old)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1)],
                                              ofItemAtPath: cache.url(for: old).path)
        for beat in ["0", "1", "2"] {
            try cache.store(image, for: .init(chapterID: "new", variant: "v", beatID: beat, seed: 1))
        }
        XCTAssertFalse(cache.contains(old))
        XCTAssertEqual(cache.totalBytes, 30)
    }

    func testLibraryKeepsPlaceAndSettings() throws {
        let library = ChapterLibrary(root: temporaryFolder())
        XCTAssertNil(library.index().current)
        try library.add(story)
        var index = library.index()
        index.settings[story.id] = ChapterSettings(style: .ink, castNotes: "Mara: red coat", paragraph: 6)
        try library.save(index)
        try library.add(Chapter(title: "other", paragraphs: ["Words."]))
        try library.add(story)
        let saved = library.index()
        XCTAssertEqual(saved.current, story.id)
        XCTAssertEqual(saved.chapterIDs.count, 2)
        XCTAssertEqual(saved.settings[story.id]?.paragraph, 6)
        XCTAssertEqual(saved.settings[story.id]?.notes.count, 1)
        XCTAssertEqual(library.chapter(story.id), story)
    }

    func testLibraryKeepsRedrawCountsAndReadsSettingsSavedWithoutThem() throws {
        let old = #"{"style":"ink","castNotes":"","paragraph":3}"#
        let decoded = try JSONDecoder().decode(ChapterSettings.self, from: Data(old.utf8))
        XCTAssertEqual(decoded, ChapterSettings(style: .ink, paragraph: 3))
        XCTAssertNil(decoded.rerolls)

        let root = temporaryFolder()
        let chapter = Chapter(title: "t", paragraphs: ["The ship sailed."])
        let library = ChapterLibrary(root: root)
        try library.add(chapter)
        var index = library.index()
        index.settings[chapter.id]?.rerolls = ["000-abc": 2]
        try library.save(index)
        try library.add(chapter)
        XCTAssertEqual(ChapterLibrary(root: root).index().settings[chapter.id]?.rerolls, ["000-abc": 2])
    }

    func testRerollCountsArePerSceneAndSurviveAnOlderLibraryDecode() throws {
        let root = temporaryFolder()
        let chapter = Chapter(title: "t", paragraphs: ["The ship sailed.", "***", "Snow fell on the town.",
                                                       "***", "A crow sat on the rail."])
        let library = ChapterLibrary(root: root)
        try library.add(chapter)
        var index = library.index()
        let beats = SceneSegmenter.segment(chapter)
        index.settings[chapter.id] = ChapterSettings(style: .painterly, castNotes: "Mara: red coat", paragraph: 4)
        index.settings[chapter.id]?.rerolls = [beats[0].id: 2, beats[2].id: 1]
        try library.save(index)

        let reloaded = ChapterLibrary(root: root).index().settings[chapter.id]
        XCTAssertEqual(reloaded?.paragraph, 4)
        XCTAssertEqual(reloaded?.style, .painterly)
        XCTAssertEqual(reloaded?.rerolls, [beats[0].id: 2, beats[2].id: 1])
        XCTAssertNil(reloaded?.rerolls?[beats[1].id])

        // A library saved before redraw counts existed has settings without a `rerolls` key.
        let old = """
        {"current":"abc","chapterIDs":["abc"],"titles":{"abc":"t"},
         "settings":{"abc":{"style":"ink","castNotes":"","paragraph":3}}}
        """
        let oldRoot = temporaryFolder()
        try FileManager.default.createDirectory(at: oldRoot, withIntermediateDirectories: true)
        try Data(old.utf8).write(to: oldRoot.appendingPathComponent("index.json"))
        let oldIndex = ChapterLibrary(root: oldRoot).index()
        XCTAssertEqual(oldIndex.settings["abc"]?.paragraph, 3)
        XCTAssertNil(oldIndex.settings["abc"]?.rerolls)
    }

    func testRedrawLeavesThePlaceAndOtherSceneCountsAlone() throws {
        let root = temporaryFolder()
        let chapter = Chapter(title: "t", paragraphs: ["The ship sailed.", "***", "Snow fell on the town.",
                                                       "***", "A crow sat on the rail."])
        let beats = SceneSegmenter.segment(chapter)
        let library = ChapterLibrary(root: root)
        try library.add(chapter)
        var index = library.index()
        index.settings[chapter.id] = ChapterSettings(style: .ink, paragraph: 5)
        try library.save(index)

        // Redrawing the scene being read only bumps its own beat's count.
        var settings = library.index().settings[chapter.id]!
        let readingIndex = SceneSegmenter.beatIndex(forParagraph: settings.paragraph, in: beats)
        XCTAssertEqual(readingIndex, 2)
        settings.rerolls = [beats[readingIndex].id: 1]
        index.settings[chapter.id] = settings
        try library.save(index)

        let saved = ChapterLibrary(root: root).index().settings[chapter.id]!
        XCTAssertEqual(saved.paragraph, 5)
        XCTAssertEqual(SceneSegmenter.beatIndex(forParagraph: saved.paragraph, in: beats), readingIndex)
        let job = SceneJob(chapter: chapter, style: saved.style, notes: saved.notes,
                           rerolls: saved.rerolls ?? [:])
        XCTAssertEqual(job.reroll(of: readingIndex), 1)
        XCTAssertEqual(job.reroll(of: 0), 0)
        XCTAssertEqual(job.reroll(of: 9), 0)
    }

    func testModelFolderCheck() {
        XCTAssertEqual(SceneModelLayout.missing(in: []).count, 6)
        let base: Set = ["TextEncoder.mlmodelc", "VAEDecoder.mlmodelc", "SafetyChecker.mlmodelc", "vocab.json",
                         "merges.txt"]
        XCTAssertEqual(SceneModelLayout.missing(in: base), ["Unet.mlmodelc"])
        XCTAssertEqual(SceneModelLayout.missing(in: base.union(["Unet.mlmodelc"])), [])
        XCTAssertEqual(SceneModelLayout.missing(in: base.union(["UnetChunk1.mlmodelc", "UnetChunk2.mlmodelc"])), [])
        XCTAssertEqual(SceneModelLayout.missing(in: base.union(["UnetChunk1.mlmodelc"])), ["Unet.mlmodelc"])
    }
}

final class CoordinatorTests: XCTestCase {
    private func coordinator(_ pipeline: ScenePipeline, cache: SceneCache = SceneCache(root: temporaryFolder()),
                             lookAhead: Int = 2,
                             state: Box<SceneDeviceState> = Box(SceneDeviceState())) -> SceneRenderCoordinator {
        SceneRenderCoordinator(pipeline: pipeline, cache: cache, lookAhead: lookAhead) { state.value }
    }

    func testDrawsTheWindowInOrderAndResumesFromCache() async {
        let pipeline = TestPatternPipeline()
        let cache = SceneCache(root: temporaryFolder())
        let first = coordinator(pipeline, cache: cache)
        await first.open(SceneJob(chapter: story, style: .ink, steps: 3), position: 3)
        await first.run()
        XCTAssertEqual(pipeline.renderedPrompts.map(island), [3, 4, 5, 2])
        let snapshot = await first.snapshot()
        XCTAssertEqual(snapshot.statuses, [.later, .later, .ready, .ready, .ready, .ready, .later, .later])
        XCTAssertFalse(snapshot.isWorking)

        let second = coordinator(pipeline, cache: cache)
        await second.open(SceneJob(chapter: story, style: .ink, steps: 3), position: 4)
        await second.run()
        XCTAssertEqual(pipeline.renderedPrompts.map(island), [3, 4, 5, 2, 6])
    }

    func testBackgroundLookAheadFillsTheRestOfTheChapter() async {
        let pipeline = TestPatternPipeline()
        let subject = coordinator(pipeline)
        await subject.open(SceneJob(chapter: story, style: .ink, steps: 1), position: 2)
        await subject.run()
        XCTAssertEqual(pipeline.renderedPrompts.count, 4)
        await subject.setLookAhead(story.paragraphs.count)
        await subject.run()
        let snapshot = await subject.snapshot()
        // Everything from the reader onwards, plus the one just left.
        XCTAssertEqual(snapshot.readyCount, 7)
    }

    func testAJumpCancelsTheSceneBeingDrawn() async {
        let pipeline = GatedPipeline()
        let subject = coordinator(pipeline)
        await subject.open(SceneJob(chapter: story, style: .ink), position: 0)
        let run = Task { await subject.run() }
        await pipeline.waitForStart(1)
        await subject.move(to: 6)
        await pipeline.waitForStart(2)
        XCTAssertEqual(pipeline.started.value.map(island), [0, 6])
        pipeline.released.value = 100
        await run.value
        XCTAssertEqual(pipeline.started.value.map(island), [0, 6, 7, 5])
        let snapshot = await subject.snapshot()
        XCTAssertEqual(snapshot.statuses[0], .later)
        XCTAssertEqual(snapshot.statuses[6], .ready)
    }

    func testCancelEndsTheRunAndRunStartsAgain() async {
        let pipeline = GatedPipeline()
        let subject = coordinator(pipeline)
        await subject.open(SceneJob(chapter: story, style: .ink), position: 0)
        let run = Task { await subject.run() }
        await pipeline.waitForStart(1)
        await subject.cancel()
        await run.value
        var snapshot = await subject.snapshot()
        XCTAssertFalse(snapshot.isWorking)
        XCTAssertEqual(snapshot.statuses[0], .queued)
        pipeline.released.value = 100
        await subject.run()
        snapshot = await subject.snapshot()
        XCTAssertEqual(snapshot.readyCount, 3)
    }

    func testFailuresAreShownSkippedAndRetried() async {
        let pipeline = GatedPipeline()
        pipeline.released.value = 100
        pipeline.failure = .filtered
        let subject = coordinator(pipeline, lookAhead: 1)
        await subject.open(SceneJob(chapter: story, style: .ink), position: 0)
        await subject.run()
        var snapshot = await subject.snapshot()
        XCTAssertEqual(Array(snapshot.statuses.prefix(2)), [.filtered, .filtered])
        XCTAssertEqual(pipeline.started.value.count, 2)
        pipeline.failure = .failed("boom")
        pipeline.released.value = 100
        await subject.retry()
        await subject.run()
        snapshot = await subject.snapshot()
        XCTAssertEqual(snapshot.statuses[0], .failed("boom"))
        pipeline.failure = nil
        await subject.retry()
        await subject.run()
        snapshot = await subject.snapshot()
        XCTAssertEqual(snapshot.readyCount, 2)
    }

    func testHeatPausesAndRecoveryResumes() async {
        let state = Box(SceneDeviceState(thermal: .critical))
        let pipeline = TestPatternPipeline()
        let subject = coordinator(pipeline, state: state)
        await subject.open(SceneJob(chapter: story, style: .ink, steps: 1), position: 0)
        await subject.run()
        var snapshot = await subject.snapshot()
        XCTAssertEqual(snapshot.pause, .heat)
        XCTAssertEqual(snapshot.readyCount, 0)
        state.value = SceneDeviceState()
        await subject.run()
        snapshot = await subject.snapshot()
        XCTAssertNil(snapshot.pause)
        XCTAssertEqual(snapshot.readyCount, 3)
    }

    func testRedrawingOneSceneLeavesTheOthersAndSurvivesARelaunch() async throws {
        let chapter = Chapter(title: "t", paragraphs: ["The ship sailed.", "***", "Snow fell on the town.",
                                                       "***", "A crow sat on the rail."])
        let cache = SceneCache(root: temporaryFolder())
        let pipeline = TestPatternPipeline()
        let first = SceneRenderCoordinator(pipeline: pipeline, cache: cache)
        var job = SceneJob(chapter: chapter, style: .ink, steps: 1)
        await first.open(job, position: 0)
        await first.run()
        let before = await first.snapshot()
        XCTAssertEqual(before.statuses, [.ready, .ready, .ready])
        XCTAssertEqual(Set(before.keys.map(\.seed)).count, 3)

        await first.setReroll(1, for: 1)
        let asked = await first.snapshot()
        XCTAssertEqual(asked.statuses, [.ready, .queued, .ready])
        XCTAssertEqual(asked.keys[0], before.keys[0])
        XCTAssertEqual(asked.keys[2], before.keys[2])
        XCTAssertNotEqual(asked.keys[1].seed, before.keys[1].seed)
        await first.run()
        XCTAssertEqual(pipeline.renderedPrompts.count, 4)

        // A new coordinator given the saved count finds every picture already drawn.
        job.rerolls = [job.beats[1].id: 1]
        let relaunched = SceneRenderCoordinator(pipeline: pipeline, cache: cache)
        await relaunched.open(job, position: 0)
        let after = await relaunched.snapshot()
        XCTAssertEqual(after.keys, asked.keys)
        XCTAssertEqual(after.statuses, [.ready, .ready, .ready])
    }

    func testRedrawingTheSceneBeingDrawnAbandonsTheOldSeed() async {
        let pipeline = GatedPipeline()
        let cache = SceneCache(root: temporaryFolder())
        let coordinator = coordinator(pipeline, cache: cache)
        let chapter = Chapter(title: "t", paragraphs: ["The ship sailed."])
        await coordinator.open(SceneJob(chapter: chapter, style: .ink, steps: 1), position: 0)
        let old = await coordinator.snapshot()
        let run = Task { await coordinator.run() }
        await pipeline.waitForStart(1)
        await coordinator.setReroll(1, for: 0)
        await pipeline.waitForStart(2)
        await coordinator.cancel()
        await run.value
        XCTAssertFalse(cache.contains(old.keys[0]))
    }

    func testRedrawingAtTheReadingPlaceStartsFromThereAndKeepsOtherPictures() async {
        let chapter = Chapter(title: "t", paragraphs: [
            "The boat reached island 0.", "***", "The boat reached island 1.", "***",
            "The boat reached island 2.", "***", "The boat reached island 3.",
        ])
        let cache = SceneCache(root: temporaryFolder())
        let pipeline = TestPatternPipeline()
        let subject = SceneRenderCoordinator(pipeline: pipeline, cache: cache, lookAhead: 1)
        let job = SceneJob(chapter: chapter, style: .ink, steps: 1)
        await subject.open(job, position: 1)
        await subject.run()
        XCTAssertEqual(pipeline.renderedPrompts.map(island), [1, 2, 0])
        let before = await subject.snapshot()

        await subject.setReroll(1, for: 1)
        let afterReroll = await subject.snapshot()
        XCTAssertEqual(afterReroll.statuses, [.ready, .queued, .ready, .later])
        XCTAssertEqual(afterReroll.keys[0], before.keys[0])
        XCTAssertEqual(afterReroll.keys[2], before.keys[2])
        await subject.run()
        XCTAssertEqual(pipeline.renderedPrompts.map(island), [1, 2, 0, 1])
        let after = await subject.snapshot()
        XCTAssertEqual(after.statuses[0], .ready)
        XCTAssertEqual(after.statuses[1], .ready)
        XCTAssertEqual(after.keys[1], afterReroll.keys[1])
        XCTAssertNotEqual(after.keys[1], before.keys[1])
    }

    func testNoModelMeansNothingIsDrawn() async {
        let pipeline = TestPatternPipeline(availability: .modelNotInstalled(missing: ["Unet.mlmodelc"]))
        let subject = coordinator(pipeline)
        await subject.open(SceneJob(chapter: story, style: .ink), position: 0)
        await subject.run()
        let snapshot = await subject.snapshot()
        XCTAssertEqual(snapshot.readyCount, 0)
        XCTAssertTrue(pipeline.renderedPrompts.isEmpty)
    }

    func testProgressIsPublished() async {
        let seen = Box<[Double]>([])
        let subject = coordinator(TestPatternPipeline(stepNanoseconds: 2_000_000), lookAhead: 0)
        await subject.observe { snapshot in
            if case .rendering(let fraction)? = snapshot.statuses.first { seen.value.append(fraction) }
        }
        await subject.open(SceneJob(chapter: story, style: .ink, steps: 5), position: 0)
        await subject.run()
        XCTAssertGreaterThan(seen.value.count, 1)
        XCTAssertEqual(seen.value, seen.value.sorted())
    }

    func testTestPatternIsADeterministicBitmap() {
        let prompt = ScenePrompt(positive: "a", negative: "", seed: 1)
        let image = TestPatternPipeline.image(for: prompt)
        XCTAssertEqual(image, TestPatternPipeline.image(for: prompt))
        XCTAssertEqual(image.data.count, 54 + 64 * 64 * 3)
        XCTAssertEqual(Array(image.data.prefix(2)), [0x42, 0x4D])
    }
}

/// The Duo posture matrix, plus the other windows the reader has to fit.
final class ReaderLayoutTests: XCTestCase {
    private func layout(_ width: Double, _ height: Double, halfOpen: Bool = false) -> SceneReaderLayout {
        .resolve(width: width, height: height, top: 40, leading: 0, bottom: 20, trailing: 0, isHalfOpen: halfOpen)
    }

    func testDuoMatrix() {
        XCTAssertEqual(layout(466, 678).arrangement, .stacked)
        XCTAssertEqual(layout(678, 466).arrangement, .sideBySide)
        XCTAssertEqual(layout(951, 669, halfOpen: true).arrangement, .book)
        XCTAssertEqual(layout(669, 951, halfOpen: true).arrangement, .tabletop)
        XCTAssertEqual(layout(951, 669).arrangement, .sideBySide)
        XCTAssertEqual(layout(669, 951).arrangement, .stacked)
    }

    func testHalfOpenSplitsOnTheFold() {
        let book = layout(951, 669, halfOpen: true)
        XCTAssertEqual(book.scene.maxX, 475.5)
        XCTAssertEqual(book.text.x, 475.5)
        let table = layout(669, 951, halfOpen: true)
        XCTAssertEqual(table.scene.maxY, 475.5)
        XCTAssertEqual(table.text.y, 475.5)
    }

    func testOtherWindowsStayInsideTheSafeAreaAndNeverOverlap() {
        let sizes: [(Double, Double)] = [(440, 956), (956, 440), (1376, 1032), (1032, 1376), (320, 500), (700, 600)]
        for (width, height) in sizes + [(466, 678), (678, 466), (951, 669), (669, 951)] {
            let result = layout(width, height)
            XCTAssertEqual(result.arrangement, width > height ? .sideBySide : .stacked)
            for rect in [result.scene, result.text] {
                XCTAssertGreaterThanOrEqual(rect.y, 40)
                XCTAssertLessThanOrEqual(rect.maxY, height - 20)
                XCTAssertLessThanOrEqual(rect.maxX, width)
                XCTAssertGreaterThan(rect.width, 150, "\(width)x\(height)")
                XCTAssertGreaterThan(rect.height, 150, "\(width)x\(height)")
            }
            XCTAssertTrue(result.scene.maxX <= result.text.x || result.scene.maxY <= result.text.y)
        }
    }
}
