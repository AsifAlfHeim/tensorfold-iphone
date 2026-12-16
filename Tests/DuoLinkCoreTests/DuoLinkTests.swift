import XCTest
@testable import DuoLinkCore

final class DuoLinkTests: XCTestCase {
    func testEveryEnvelopeKindRoundTripsWithStableDiscriminators() throws {
        let session = UUID()
        let turn = UUID()
        for kind: DuoLinkEnvelope.Kind in [.hello, .bye, .turn, .tokenChunk, .visemeCue, .state, .verdict] {
            var sent = DuoLinkEnvelope(sessionId: session, seq: kind == .hello ? 0 : 1, kind: kind)
            switch kind {
            case .hello: sent.role = .thinker
            case .bye: sent.bye = .paused
            case .turn, .verdict: sent.turnId = turn
            case .tokenChunk: sent.turnId = turn; sent.text = "Hi, 世界 👋"
            case .visemeCue: sent.turnId = turn; sent.viseme = .o
            case .state: sent.state = .ping; sent.nonce = UUID()
            }
            let bytes = try sent.encode()
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
            XCTAssertEqual(json["protocolVersion"] as? Int, 1)
            XCTAssertEqual(json["sessionId"] as? String, session.uuidString)
            XCTAssertEqual(json["seq"] as? UInt64, sent.seq)
            XCTAssertEqual(json["kind"] as? String, kind.rawValue)
            XCTAssertEqual(try DuoLinkEnvelope.decode(bytes), sent)
        }
        XCTAssertEqual(DuoLinkEnvelope.Kind.tokenChunk.rawValue, "token-chunk")
        XCTAssertEqual(DuoLinkEnvelope.Kind.visemeCue.rawValue, "viseme-cue")
    }

    func testRejectsUnknownVersionBeforeDecodingItsKind() throws {
        let bytes = Data(#"{"protocolVersion":40,"kind":"a-future-kind"}"#.utf8)
        XCTAssertThrowsError(try DuoLinkEnvelope.decode(bytes)) {
            XCTAssertEqual($0 as? DuoLinkEnvelope.WireError, .unsupportedVersion(40))
        }
    }

    func testPacketAndChunkLimitsPreserveUnicodeScalars() throws {
        let text = "👩‍💻" + String(repeating: "\u{301}", count: 2_000) + String(repeating: "你", count: 700)
        let pieces = DuoLinkEnvelope.chunks(text)
        XCTAssertEqual(Array(pieces.joined().utf8), Array(text.utf8))
        XCTAssertGreaterThan(pieces.count, 1)
        XCTAssertTrue(pieces.allSatisfy { $0.utf8.count <= DuoLinkEnvelope.maxChunkBytes })
        for piece in pieces {
            var message = DuoLinkEnvelope(sessionId: UUID(), seq: 1, kind: .tokenChunk)
            message.turnId = UUID()
            message.text = piece
            XCTAssertEqual(try DuoLinkEnvelope.decode(message.encode()).text, piece)
        }
        var oversizedChunk = DuoLinkEnvelope(sessionId: UUID(), seq: 1, kind: .tokenChunk)
        oversizedChunk.turnId = UUID()
        oversizedChunk.text = String(repeating: "é", count: 1_025)
        XCTAssertThrowsError(try oversizedChunk.encode())
        XCTAssertThrowsError(try DuoLinkEnvelope.decode(Data(count: DuoLinkEnvelope.maxPacketBytes + 1))) {
            XCTAssertEqual($0 as? DuoLinkEnvelope.WireError, .packetTooLarge)
        }
    }

    func testOrdersSequenceDropsDuplicatesAndRejectsOldSession() throws {
        let session = UUID()
        var inbox = DuoLinkInbox()
        let zero = DuoLinkEnvelope(sessionId: session, seq: 0, kind: .hello)
        let one = DuoLinkEnvelope(sessionId: session, seq: 1, kind: .turn)
        let two = DuoLinkEnvelope(sessionId: session, seq: 2, kind: .tokenChunk)
        XCTAssertEqual(try inbox.accept(two, session: session), [])
        XCTAssertEqual(try inbox.accept(two, session: session), [])
        XCTAssertEqual(try inbox.accept(zero, session: session), [zero])
        XCTAssertEqual(try inbox.accept(one, session: session), [one, two])
        XCTAssertEqual(try inbox.accept(one, session: session), [])
        XCTAssertEqual(inbox.next, 3)
        XCTAssertThrowsError(try inbox.accept(one, session: UUID())) {
            XCTAssertEqual($0 as? DuoLinkEnvelope.WireError, .unexpectedSession)
        }
        let gap = DuoLinkEnvelope(sessionId: session, seq: 99, kind: .state)
        XCTAssertThrowsError(try inbox.accept(gap, session: session)) {
            XCTAssertEqual($0 as? DuoLinkEnvelope.WireError, .sequenceGap)
        }
    }

    @MainActor
    func testNeitherRolePairsUntilBothAcceptAndOnlyThinkerMaySend() throws {
        let rig = Rig()
        rig.search()
        XCTAssertEqual(rig.thinker.status, .found)
        XCTAssertEqual(rig.speaker.status, .searching)
        XCTAssertFalse(rig.thinker.beginTurn())

        let ipad = try XCTUnwrap(rig.thinker.peers.first)
        rig.thinker.select(ipad)
        XCTAssertNil(rig.speaker.invitation)
        rig.thinker.accept()
        XCTAssertEqual(rig.thinker.status, .connecting(ipad))
        XCTAssertEqual(rig.speaker.invitation?.name, "Demo Duo")
        XCTAssertFalse(rig.thinker.beginTurn())
        XCTAssertFalse(rig.speaker.beginTurn())
        rig.speaker.accept()
        XCTAssertEqual(rig.thinker.status, .connected(ipad))
        XCTAssertTrue(rig.speaker.isPaired)
        XCTAssertFalse(rig.speaker.beginTurn())

        var captions = ""
        var finished = false
        rig.speaker.onSpeakerEvent = {
            switch $0 {
            case .piece(let text): captions += text
            case .finish: finished = true
            default: break
            }
        }
        XCTAssertTrue(rig.thinker.beginTurn())
        rig.thinker.stream("Hello ")
        rig.thinker.stream("iPad.")
        XCTAssertEqual(captions, "Hello iPad.")
        rig.thinker.finishTurn(.finished)
        XCTAssertTrue(finished)
        rig.speaker.speakerFinished()
        rig.thinker.testLink()
        XCTAssertNotNil(rig.thinker.latencyMilliseconds)
        XCTAssertFalse(rig.thinker.testingLink)
    }

    @MainActor
    func testSpeakerCanDeclineAndRequiresNewInvitation() throws {
        let rig = Rig()
        try rig.invite()
        rig.speaker.decline()
        XCTAssertFalse(rig.thinker.isPaired)
        XCTAssertEqual(rig.speaker.status, .searching)
        XCTAssertNil(rig.speaker.invitation)
        try rig.invite()
        rig.speaker.accept()
        XCTAssertTrue(rig.thinker.isPaired)
    }

    @MainActor
    func testSpeakerBackgroundPausesAndFallsBackToDuoThroughTurnEnd() async throws {
        let rig = Rig()
        try rig.pair()
        var local = ""
        var localDone = false
        var speakerStopped = false
        rig.thinker.onFallback = { text, done in local += text; localDone = done }
        rig.speaker.onSpeakerEvent = { if case .cancel = $0 { speakerStopped = true } }
        XCTAssertTrue(rig.thinker.beginTurn())
        rig.thinker.stream("First ")
        rig.speaker.setForeground(false)
        XCTAssertTrue(speakerStopped)
        XCTAssertEqual(rig.thinker.status.peer?.name, "Demo iPad")
        guard case .paused = rig.thinker.status else { return XCTFail("Expected paused state") }
        rig.thinker.stream("second.")
        rig.thinker.finishTurn(.finished)
        XCTAssertEqual(local, "First second.")
        XCTAssertTrue(localDone)
        rig.speaker.setForeground(true)
        try await awaitPair(rig)
        XCTAssertTrue(rig.thinker.beginTurn())
    }

    @MainActor
    func testThinkerBackgroundStopsAtBoundaryAndDoesNotSpeakLocally() async throws {
        let rig = Rig()
        try rig.pair()
        var stopped = false
        rig.thinker.onThinkerBackground = { stopped = true }
        rig.thinker.onFallback = { _, _ in XCTFail("Unexpected local audio") }
        XCTAssertTrue(rig.thinker.beginTurn())
        rig.thinker.stream("Partial reply")
        rig.thinker.setForeground(false)
        XCTAssertTrue(stopped)
        XCTAssertFalse(rig.speaker.isPaired)
        guard case .paused = rig.speaker.status else { return XCTFail("Expected paused state") }
        rig.thinker.stream("Extra callback after stop")
        rig.thinker.finishTurn(.cancelled)
        rig.thinker.setForeground(true)
        try await awaitPair(rig)
    }

    @MainActor
    func testExplicitDisconnectRevokesPairingAndFinishedPlaybackDoesNotReplay() throws {
        let rig = Rig()
        try rig.pair()
        rig.thinker.onFallback = { _, _ in XCTFail("Already heard this reply") }
        XCTAssertTrue(rig.thinker.beginTurn())
        rig.thinker.stream("Already spoken.")
        rig.thinker.finishTurn(.finished)
        rig.speaker.speakerFinished()
        rig.speaker.disconnect()
        XCTAssertEqual(rig.speaker.status, .idle)
        XCTAssertEqual(rig.thinker.status, .idle)
        try rig.invite()
        XCTAssertFalse(rig.thinker.isPaired)
        XCTAssertNotNil(rig.speaker.invitation)
    }

    @MainActor
    func testUnknownVersionEndsPairedLink() throws {
        let rig = Rig()
        try rig.pair()
        let bytes = Data(#"{"protocolVersion":40,"kind":"hello"}"#.utf8)
        try rig.thinkerTransport.send(bytes, to: rig.speakerTransport.identity)
        guard case .error(let why) = rig.speaker.status else { return XCTFail("Expected an error") }
        XCTAssertTrue(why.contains("link version"))
        XCTAssertFalse(rig.speaker.isPaired)
    }

    func testCaptionPolicyForMutePowerHeatVoiceAndBackground() {
        func reason(_ muted: Bool = false, _ low: Bool = false, _ hot: Bool = false,
                    _ front: Bool = true, _ available: Bool = true, _ formatted: Bool = false) -> DuoLinkSpeechPolicy.Reason? {
            DuoLinkSpeechPolicy.reason(muted: muted, lowPower: low, hot: hot, foreground: front,
                                       voiceAvailable: available, formatted: formatted)
        }

        XCTAssertNil(reason())
        XCTAssertEqual(reason(true), .muted)
        XCTAssertEqual(reason(false, true), .lowPower)
        XCTAssertEqual(reason(false, false, true), .thermal)
        XCTAssertEqual(reason(false, false, false, false), .background)
        XCTAssertEqual(reason(false, false, false, true, false), .unavailable)
        XCTAssertEqual(reason(false, false, false, true, true, true), .formatted)
    }

    @MainActor
    private func awaitPair(_ rig: Rig) async throws {
        for _ in 0..<30 {
            if rig.thinker.isPaired, rig.speaker.isPaired { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(rig.thinker.isPaired)
        XCTAssertTrue(rig.speaker.isPaired)
    }
}

@MainActor
private struct Rig {
    let thinkerTransport: LoopbackTransport
    let speakerTransport: LoopbackTransport
    let thinker: DuoLinkSession
    let speaker: DuoLinkSession

    init() {
        (thinkerTransport, speakerTransport) = LoopbackTransport.pair()
        thinker = DuoLinkSession(role: .thinker, transport: thinkerTransport)
        speaker = DuoLinkSession(role: .speaker, transport: speakerTransport)
    }

    func search() {
        thinker.search()
        speaker.search()
    }

    func invite() throws {
        search()
        thinker.select(try XCTUnwrap(thinker.peers.first))
        thinker.accept()
    }

    func pair() throws {
        try invite()
        speaker.accept()
    }
}
