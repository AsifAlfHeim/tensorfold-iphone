import Foundation

public enum SceneBeatStatus: Equatable, Sendable {
    /// Too far from the reader to be drawn yet.
    case later
    case queued
    case rendering(Double)
    case ready
    case filtered
    case failed(String)
}

public struct SceneRenderSnapshot: Equatable, Sendable {
    public var chapterID = ""
    public var variant = ""
    public var statuses: [SceneBeatStatus] = []
    /// Where each scene's picture is cached, in step with `statuses`.
    public var keys: [SceneCache.Key] = []
    public var pause: ScenePauseReason?
    public var isWorking = false

    public init() {}

    public var readyCount: Int { statuses.filter { $0 == .ready }.count }
}

/// Everything needed to draw one chapter.
public struct SceneJob: Sendable {
    public var chapter: Chapter
    public var beats: [SceneBeat]
    public var style: SceneStyle
    public var notes: [CharacterNote]
    public var steps: Int
    /// Redraw counts by beat id. A scene without one has not been redrawn.
    public var rerolls: [String: Int]

    public init(chapter: Chapter, style: SceneStyle, notes: [CharacterNote] = [], steps: Int = 20,
                rerolls: [String: Int] = [:]) {
        self.chapter = chapter
        self.beats = SceneSegmenter.segment(chapter)
        self.style = style
        self.notes = notes
        self.steps = steps
        self.rerolls = rerolls
    }

    public func reroll(of index: Int) -> Int {
        beats.indices.contains(index) ? rerolls[beats[index].id] ?? 0 : 0
    }
}

/// Draws one scene at a time, staying ahead of the reader.
public actor SceneRenderCoordinator {
    private let pipeline: ScenePipeline
    private let cache: SceneCache
    private let deviceState: @Sendable () async -> SceneDeviceState
    private var lookAhead: Int

    private var job: SceneJob?
    private var variant = ""
    private var position = 0
    private var generation = 0
    private var inFlight: (index: Int, cancellation: SceneCancellation, progress: Double)?
    private var failures: [Int: SceneBeatStatus] = [:]
    private var pause: ScenePauseReason?
    private var running = false
    private var stopRequested = false
    private var currentLookAhead: Int
    private var observer: (@Sendable (SceneRenderSnapshot) -> Void)?

    public init(pipeline: ScenePipeline, cache: SceneCache, lookAhead: Int = 4,
                deviceState: @escaping @Sendable () async -> SceneDeviceState = { SceneDeviceState() }) {
        self.pipeline = pipeline
        self.cache = cache
        self.lookAhead = lookAhead
        self.currentLookAhead = lookAhead
        self.deviceState = deviceState
    }

    /// Background work fills the rest of the chapter; reading keeps only a few scenes ahead.
    public func setLookAhead(_ scenes: Int) {
        lookAhead = max(0, scenes)
        currentLookAhead = lookAhead
        publish()
    }

    public func observe(_ observer: @escaping @Sendable (SceneRenderSnapshot) -> Void) {
        self.observer = observer
        publish()
    }

    public func open(_ job: SceneJob, position: Int) {
        inFlight?.cancellation.cancel()
        inFlight = nil
        generation += 1
        self.job = job
        self.position = position
        variant = SceneCache.variant(model: pipeline.modelIdentifier, style: job.style, notes: job.notes)
        failures = [:]
        pause = nil
        publish()
    }

    public func move(to newPosition: Int) {
        guard let job, newPosition != position else { return }
        let old = position
        position = newPosition
        if let flight = inFlight,
           SceneRenderPlanner.shouldCancel(inFlight: flight.index, from: old, to: newPosition, count: job.beats.count,
                                           lookAhead: currentLookAhead, done: done()) {
            flight.cancellation.cancel()
        }
        publish()
    }

    /// Stops the scene being drawn, for example when background time runs out.
    public func cancel() {
        stopRequested = true
        inFlight?.cancellation.cancel()
        publish()
    }

    /// Gives one scene the seed for its `count`th redraw. Every other scene keeps its picture, and a scene being
    /// drawn is only abandoned if it is this one.
    public func setReroll(_ count: Int, for index: Int) {
        guard let job, job.beats.indices.contains(index), job.reroll(of: index) != count else { return }
        self.job?.rerolls[job.beats[index].id] = count
        failures[index] = nil
        if let flight = inFlight, flight.index == index { flight.cancellation.cancel() }
        publish()
    }

    /// Forgets failures so they are tried again.
    public func retry() {
        failures = [:]
        publish()
    }

    public func key(for index: Int) -> SceneCache.Key? {
        guard let job, job.beats.indices.contains(index) else { return nil }
        let beat = job.beats[index]
        let seed = ScenePromptBuilder.seed(for: beat, chapter: job.chapter, style: job.style,
                                           reroll: job.reroll(of: index))
        return SceneCache.Key(chapterID: job.chapter.id, variant: variant, beatID: beat.id, seed: seed)
    }

    private func done() -> Set<Int> {
        guard let job else { return [] }
        var done = Set(failures.keys)
        for index in job.beats.indices {
            if let key = key(for: index), cache.contains(key) { done.insert(index) }
        }
        return done
    }

    public func snapshot() -> SceneRenderSnapshot {
        var snapshot = SceneRenderSnapshot()
        guard let job else { return snapshot }
        snapshot.chapterID = job.chapter.id
        snapshot.variant = variant
        snapshot.pause = pause
        snapshot.isWorking = inFlight != nil
        snapshot.keys = job.beats.indices.compactMap { key(for: $0) }
        let wanted = Set(SceneRenderPlanner.window(position: position, count: job.beats.count,
                                                   lookAhead: currentLookAhead))
        snapshot.statuses = job.beats.indices.map { index in
            if let flight = inFlight, flight.index == index, !flight.cancellation.isCancelled {
                return .rendering(flight.progress)
            }
            if let key = key(for: index), cache.contains(key) { return .ready }
            if let failure = failures[index] { return failure }
            return wanted.contains(index) ? .queued : .later
        }
        return snapshot
    }

    private func publish() {
        observer?(snapshot())
    }

    private func report(_ fraction: Double, for cancellation: SceneCancellation) {
        // Reports can arrive out of order; the bar only moves forward.
        guard let flight = inFlight, flight.cancellation === cancellation, fraction > flight.progress else { return }
        inFlight?.progress = fraction
        publish()
    }

    /// Draws until the window around the reader is full, the device says stop, or `cancel` is called. A second
    /// call while one is running returns at once.
    public func run() async {
        // A run asked for while one is unwinding from `cancel` keeps that one going.
        stopRequested = false
        guard !running else { return }
        running = true
        defer {
            running = false
            publish()
        }
        while !stopRequested, !Task.isCancelled, job != nil, pipeline.availability() == .ready {
            let state = await deviceState()
            switch SceneRenderGuard.decide(state, lookAhead: lookAhead) {
            case .pause(let reason):
                pause = reason
                return
            case .run(let ahead):
                pause = nil
                currentLookAhead = ahead
            }
            guard let current = self.job,
                  let index = SceneRenderPlanner.next(position: position, count: current.beats.count,
                                                      lookAhead: currentLookAhead, done: done()),
                  let key = key(for: index) else { return }
            let cancellation = SceneCancellation()
            inFlight = (index, cancellation, 0)
            publish()
            let prompt = ScenePromptBuilder.prompt(for: current.beats[index], chapter: current.chapter,
                                                   style: current.style, notes: current.notes,
                                                   reroll: current.reroll(of: index))
            let request = SceneRenderRequest(prompt: prompt, steps: current.steps)
            let generationAtStart = generation
            do {
                let image = try await pipeline.render(request, cancellation: cancellation) { fraction in
                    Task { await self.report(fraction, for: cancellation) }
                }
                // A finished picture is kept even if the reader has moved on: its key says what it shows.
                try cache.store(image, for: key)
            } catch SceneRenderError.cancelled where cancellation.isCancelled {
                // Chosen again later if it is still wanted.
            } catch SceneRenderError.filtered {
                if generation == generationAtStart, self.key(for: index) == key { failures[index] = .filtered }
            } catch SceneRenderError.modelNotInstalled {
                inFlight = nil
                return
            } catch {
                if generation == generationAtStart, self.key(for: index) == key {
                    failures[index] = .failed(Self.describe(error))
                }
            }
            if inFlight?.cancellation === cancellation { inFlight = nil }
            publish()
        }
    }

    private static func describe(_ error: Error) -> String {
        if case SceneRenderError.failed(let message) = error { return message }
        return error.localizedDescription
    }
}
