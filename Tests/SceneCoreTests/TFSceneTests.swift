import XCTest
@testable import SceneCore

final class TFSceneTests: XCTestCase {
    func testFallbackExtractsEverySetting() {
        let samples: [(String, TFSceneSpec.Environment)] = [
            ("We can talk about that.", .neutral),
            ("The pine trees are towering.", .forest),
            ("We can see waves off the shore.", .ocean),
            ("Neon lights wash the skyline.", .cityNight),
            ("Stars spill through the galaxy.", .cosmos),
            ("The cabin has a fireplace.", .hearth),
            ("A giant glacier climbs up the mountain.", .snowPeak),
            ("Little dunes roll across the horizon.", .desert),
            ("The tools are on the workbench.", .workshop),
            ("There are wildflowers in the meadow.", .meadow),
            ("There is a shrine inside the temple.", .sanctuary)
        ]
        for (line, expected) in samples {
            XCTAssertEqual(TFSceneLexicon.cues(in: line).applying(to: .neutral).environment, expected, line)
        }
        let mixed = TFSceneLexicon.cues(in: "Snow falls through the pine forest.").applying(to: .neutral)
        XCTAssertEqual(mixed.environment, .forest)
        XCTAssertEqual(mixed.weather, .snow)
    }

    func testFallbackExtractsEveryWeatherAndTime() {
        let weather: [(String, TFSceneSpec.Weather)] = [
            ("clear", .clear), ("rain", .rain), ("snow", .snow), ("mist", .fog),
            ("aurora", .aurora), ("embers", .embers), ("petals", .petals)
        ]
        let times: [(String, TFSceneSpec.TimeOfDay)] = [
            ("sunrise", .dawn), ("noon", .day), ("sunset", .dusk), ("moonlit", .night)
        ]
        for (word, expected) in weather { XCTAssertEqual(TFSceneLexicon.cues(in: word).weather, expected) }
        for (word, expected) in times { XCTAssertEqual(TFSceneLexicon.cues(in: word).timeOfDay, expected) }
        XCTAssertEqual(TFSceneLexicon.cues(in: "Look at the northern lights and the aurora").weather, .aurora)
        XCTAssertNil(TFSceneLexicon.cues(in: "The brain can learn a trade").weather)
    }

    func testFallbackKeepsUnmentionedCuesAndClearsOldWeatherAndPropWhenSettingChanges() {
        let initial = TFSceneLexicon.cues(in: "At sunrise the calm ocean laps against the lighthouse.").applying(to: .neutral)
        XCTAssertEqual(initial.energy, 0.15)
        XCTAssertEqual(initial.focalElement, .lighthouse)
        XCTAssertEqual(TFSceneLexicon.cues(in: "I’m here with you. What do you think?").applying(to: initial), initial)
        let storm = TFSceneLexicon.cues(in: "A storm rises.").applying(to: initial)
        XCTAssertEqual(storm.environment, .ocean)
        XCTAssertEqual(storm.focalElement, .lighthouse)
        XCTAssertEqual(storm.weather, .rain)
        XCTAssertGreaterThan(storm.energy, initial.energy)
        let workshop = TFSceneLexicon.cues(in: "The cozy workshop opens at noon.").applying(to: storm)
        XCTAssertEqual(workshop.environment, .workshop)
        XCTAssertEqual(workshop.weather, .clear)
        XCTAssertEqual(workshop.moodPalette, .ember)
        XCTAssertEqual(workshop.timeOfDay, .day)
        XCTAssertNil(workshop.focalElement)
    }

    func testLabelsUseTwoOrThreeWords() {
        XCTAssertEqual(TFSceneSpec(environment: .forest, timeOfDay: .dusk, weather: .rain).label, "Dusk · Rain · Forest")
        XCTAssertEqual(TFSceneSpec(environment: .snowPeak, timeOfDay: .night).label, "Night · Peaks")
        XCTAssertEqual(TFSceneSpec.neutral.label, "Dusk · Horizon")
        for environment in TFSceneSpec.Environment.allCases {
            for weather in TFSceneSpec.Weather.allCases {
                XCTAssertEqual(TFSceneSpec(environment: environment, weather: weather).label.split(separator: " ").count,
                               weather == .clear ? 3 : 5)
            }
        }
    }

    func testDecodeUnknownAndWrongTypesUsesSafeDefaults() throws {
        let bad = Data("""
            {"environment":"reef","timeOfDay":18,"weather":{},"moodPalette":null,"focalElement":"alien",
             "energy":"lots","cameraDrift":true,"label":"IGNORE"}
            """.utf8)
        XCTAssertEqual(try JSONDecoder().decode(TFSceneSpec.self, from: bad), .neutral)
        XCTAssertEqual(try JSONDecoder().decode(TFSceneSpec.self, from: Data("[]".utf8)), .neutral)
        let mixed = Data(#"{"environment":"desert","timeOfDay":"never","energy":5,"cameraDrift":-2}"#.utf8)
        let spec = try JSONDecoder().decode(TFSceneSpec.self, from: mixed)
        XCTAssertEqual(spec, TFSceneSpec(environment: .desert, energy: 1, cameraDrift: 0))
        XCTAssertEqual(TFSceneSpec(energy: .nan, cameraDrift: .infinity), .neutral)
    }

    func testSceneSpecRoundTripsAndResolvesDifferentPalettes() throws {
        let spec = TFSceneSpec(environment: .ocean, timeOfDay: .dawn, weather: .fog, moodPalette: .tidal,
                               energy: 0.27, cameraDrift: 0.41, focalElement: .ship)
        XCTAssertEqual(try JSONDecoder().decode(TFSceneSpec.self, from: JSONEncoder().encode(spec)), spec)
        XCTAssertNotEqual(spec.colors, TFSceneSpec(environment: .ocean, timeOfDay: .night, weather: .fog,
                                                   moodPalette: .tidal).colors)
    }

    func testClausesAccumulatePiecesAndFlushUnpunctuatedTail() {
        var stream = TFSceneClauses()
        XCTAssertEqual(stream.push("Dr. Vale is at 3."), [])
        XCTAssertEqual(stream.push("5 km. We’re near the old growth forest, sitting beside the little bridge"), ["Dr. Vale is at 3.5 km."])
        XCTAssertEqual(stream.push(" over the stream; there is rain ahead.\n"), [
            "We’re near the old growth forest, sitting beside the little bridge over the stream;", "there is rain ahead."
        ])
        XCTAssertEqual(stream.push("Then the ocean"), [])
        XCTAssertEqual(stream.flush(), "Then the ocean")
        XCTAssertNil(stream.flush())
    }

    func testUnpunctuatedInputIsBounded() {
        var stream = TFSceneClauses()
        XCTAssertEqual(stream.push(String(repeating: "x", count: 600)).map(\.count), [240, 240])
        XCTAssertEqual(stream.flush()?.count, 120)
    }

    func testCoalescerUsesLatestSceneAndMonotonicCommitInterval() {
        let forest = TFSceneSpec(environment: .forest)
        let snow = TFSceneSpec(environment: .snowPeak)
        let ocean = TFSceneSpec(environment: .ocean)
        var clock = 0.0
        var scenes = TFSceneCoalescer()
        scenes.offer(forest)
        XCTAssertEqual(scenes.take(at: clock), forest)
        clock += 0.4
        scenes.offer(snow)
        XCTAssertNil(scenes.take(at: clock))
        clock += 0.2
        scenes.offer(ocean)
        XCTAssertEqual(scenes.delay(at: clock) ?? .nan, 0.6, accuracy: 0.0001)
        clock = 1.2
        XCTAssertEqual(scenes.take(at: clock), ocean)
        XCTAssertNil(scenes.take(at: clock))
    }

    func testCoalescerIgnoresSmallChangesAndDiscardsCancelledCandidates() {
        var scenes = TFSceneCoalescer()
        scenes.offer(TFSceneSpec(energy: 0.33, cameraDrift: 0.25))
        XCTAssertNil(scenes.delay(at: 0))
        scenes.offer(TFSceneSpec(environment: .desert))
        scenes.reset(to: .neutral)
        XCTAssertNil(scenes.take(at: 150))
        XCTAssertEqual(scenes.current, .neutral)
    }

    func testSceneInterpolationEndpointsAndMidpoint() {
        let from = TFSceneSpec.neutral
        let to = TFSceneSpec(environment: .ocean, timeOfDay: .dawn, moodPalette: .tidal, energy: 0.8, cameraDrift: 0)
        let start = TFSceneBlend(from: from, to: to, progress: -0.1)
        let end = TFSceneBlend(from: from, to: to, progress: 1.1)
        let middle = TFSceneBlend(from: from, to: to, progress: 0.5)
        XCTAssertEqual(start.fraction, 0)
        XCTAssertEqual(start.colors, from.colors)
        XCTAssertEqual(start.energy, from.energy)
        XCTAssertEqual(start.cameraDrift, from.cameraDrift)
        XCTAssertEqual(end.fraction, 1)
        XCTAssertEqual(end.colors, to.colors)
        XCTAssertEqual(end.energy, to.energy)
        XCTAssertEqual(end.cameraDrift, to.cameraDrift)
        XCTAssertEqual(middle.fraction, 0.5)
        XCTAssertEqual(middle.energy, 0.56, accuracy: 0.0001)
        XCTAssertEqual(middle.colors.accent.red, (from.colors.accent.red + to.colors.accent.red) / 2, accuracy: 0.0001)
    }

    func testDirectorTimesOutEvenWhenModelIgnoresCancellation() async {
        let started = expectation(description: "model entered")
        let published = expectation(description: "fallback published")
        let model = SuspendedSceneModel(started: started)
        let director = SceneDirector(infer: { _ in await model.infer() }, modelTimeout: .milliseconds(40))
        let (events, input) = AsyncStream.makeStream(of: SceneDirector.Event.self)
        let worker = Task {
            await director.run(events) { generation, spec in
                XCTAssertEqual(generation, 1)
                XCTAssertEqual(spec.label, "Dawn · Ocean")
                published.fulfill()
            }
        }
        input.yield(.reset(1, .neutral))
        input.yield(.piece("See the ocean at dawn."))
        input.yield(.finish)
        await fulfillment(of: [started, published], timeout: 2, enforceOrder: true)
        input.finish()
        await worker.value
        await model.finish()
    }

    func testDirectorCoalescesAStaleModelRequestWithoutOpeningASecondSlot() async {
        let started = expectation(description: "model entered")
        started.assertForOverFulfill = true
        let published = expectation(description: "newer sentence published")
        let model = SuspendedSceneModel(started: started)
        let director = SceneDirector(infer: { _ in await model.infer() }, modelTimeout: .seconds(1))
        let (events, input) = AsyncStream.makeStream(of: SceneDirector.Event.self)
        let worker = Task {
            await director.run(events) { generation, spec in
                XCTAssertEqual(generation, 1)
                XCTAssertEqual(spec.label, "Dawn · Forest")
                published.fulfill()
            }
        }
        input.yield(.reset(1, .neutral))
        input.yield(.piece("See the ocean at dawn. "))
        await fulfillment(of: [started], timeout: 2)
        input.yield(.piece("We are in a forest now. "))
        await fulfillment(of: [published], timeout: 2)
        input.finish()
        await worker.value
        await model.finish()
    }

    func testDirectorPublishesModelCuesAndIgnoresUnmentionedFields() async {
        let published = expectation(description: "model scene published")
        let director = SceneDirector(infer: { _ in TFSceneCues(environment: .sanctuary) })
        let (events, input) = AsyncStream.makeStream(of: SceneDirector.Event.self)
        let worker = Task {
            await director.run(events) { _, spec in
                XCTAssertEqual(spec.environment, .sanctuary)
                XCTAssertEqual(spec.timeOfDay, .night)
                published.fulfill()
            }
        }
        input.yield(.reset(1, TFSceneSpec(timeOfDay: .night)))
        input.yield(.piece("We’re in a place to reflect. "))
        await fulfillment(of: [published], timeout: 2)
        input.finish()
        await worker.value
    }
}

private actor SuspendedSceneModel {
    let started: XCTestExpectation
    private var continuation: CheckedContinuation<TFSceneCues, Never>?

    init(started: XCTestExpectation) { self.started = started }

    func infer() async -> TFSceneCues {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            started.fulfill()
        }
    }

    func finish() {
        continuation?.resume(returning: TFSceneCues(environment: .cosmos))
        continuation = nil
    }
}
