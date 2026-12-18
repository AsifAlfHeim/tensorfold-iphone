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
        XCTAssertEqual(try library.recordRedraw(of: "000-abc", in: chapter.id, updating: &index), 1)
        XCTAssertEqual(try library.recordRedraw(of: "000-abc", in: chapter.id, updating: &index), 2)
        try library.add(chapter)
        XCTAssertEqual(ChapterLibrary(root: root).index().settings[chapter.id]?.rerolls, ["000-abc": 2])
    }

    func testRedrawCanBeRetriedAfterTheIndexWriteFails() throws {
        let library = ChapterLibrary(root: temporaryFolder())
        try library.add(story)
        var index = library.index()
        let beatID = try XCTUnwrap(SceneSegmenter.segment(story).first?.id)
        XCTAssertEqual(try library.recordRedraw(of: beatID, in: story.id, updating: &index), 1)
        let saved = index

        let indexURL = library.root.appendingPathComponent("index.json")
        let files = FileManager.default
        try files.removeItem(at: indexURL)
        try files.createDirectory(at: indexURL, withIntermediateDirectories: false)
        XCTAssertThrowsError(try library.recordRedraw(of: beatID, in: story.id, updating: &index))
        XCTAssertEqual(index, saved)

        try files.removeItem(at: indexURL)
        XCTAssertEqual(try library.recordRedraw(of: beatID, in: story.id, updating: &index), 2)
        XCTAssertEqual(library.index(), index)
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
        let library = ChapterLibrary(root: temporaryFolder())
        try library.add(chapter)
        var index = library.index()
        index.settings[chapter.id] = ChapterSettings(style: .ink, castNotes: "Mara: red coat", paragraph: 2)
        let settings = try XCTUnwrap(index.settings[chapter.id])
        let cache = SceneCache(root: temporaryFolder())
        let pipeline = TestPatternPipeline()
        let first = SceneRenderCoordinator(pipeline: pipeline, cache: cache)
        let job = SceneJob(chapter: chapter, style: settings.style, notes: settings.notes, steps: 1)
        await first.open(job, position: 1)
        await first.run()
        let before = await first.snapshot()
        XCTAssertEqual(before.statuses, [.ready, .ready, .ready])
        XCTAssertEqual(Set(before.keys.map(\.seed)).count, 3)

        let count = try library.recordRedraw(of: job.beats[1].id, in: chapter.id, updating: &index)
        await first.setReroll(count, for: 1)
        let asked = await first.snapshot()
        XCTAssertEqual(asked.statuses, [.ready, .queued, .ready])
        XCTAssertEqual(asked.keys[0], before.keys[0])
        XCTAssertEqual(asked.keys[2], before.keys[2])
        XCTAssertNotEqual(asked.keys[1].seed, before.keys[1].seed)
        await first.run()
        XCTAssertEqual(pipeline.renderedPrompts.count, 4)

        let reopened = ChapterLibrary(root: library.root)
        let reopenedIndex = reopened.index()
        let chapterID = try XCTUnwrap(reopenedIndex.current)
        let reopenedChapter = try XCTUnwrap(reopened.chapter(chapterID))
        let restored = try XCTUnwrap(reopenedIndex.settings[chapterID])
        XCTAssertEqual(restored.paragraph, settings.paragraph)
        XCTAssertEqual(restored.rerolls, [job.beats[1].id: 1])
        let reopenedJob = SceneJob(chapter: reopenedChapter, style: restored.style, notes: restored.notes, steps: 1,
                                   rerolls: restored.rerolls ?? [:])
        let position = try XCTUnwrap(reopenedJob.beats.firstIndex { $0.paragraphs.contains(restored.paragraph) })
        let reopenedCache = SceneCache(root: cache.root)
        let reopenedPipeline = TestPatternPipeline()
        let relaunched = SceneRenderCoordinator(pipeline: reopenedPipeline, cache: reopenedCache)
        await relaunched.open(reopenedJob, position: position)
        await relaunched.run()
        let after = await relaunched.snapshot()
        XCTAssertEqual(after.keys, asked.keys)
        XCTAssertEqual(after.statuses, [.ready, .ready, .ready])
        XCTAssertTrue(reopenedPipeline.renderedPrompts.isEmpty)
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
