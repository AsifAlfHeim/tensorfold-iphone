import XCTest
@testable import VoiceCore

/// The pure avatar-speech state machine behind idle / preparing voice / speaking / error and its audio lease.
final class AvatarSpeechStateTests: XCTestCase {
    private final class Utterance {}
    private struct Busy: Error {}

    private let first = Utterance()
    private let second = Utterance()
    private var a: ObjectIdentifier { ObjectIdentifier(first) }
    private var b: ObjectIdentifier { ObjectIdentifier(second) }

    func testIdleToPendingToSpeakingToIdle() {
        var status = TFSpeechStatus()
        XCTAssertFalse(status.isSpeaking)
        XCTAssertFalse(status.isPending)
        XCTAssertNil(status.current)
        XCTAssertNil(status.notice)

        status.queued(a)
        XCTAssertTrue(status.isPending)
        XCTAssertFalse(status.isSpeaking)
        XCTAssertEqual(status.current, a)
        XCTAssertNil(status.notice)

        XCTAssertTrue(status.started(a))
        XCTAssertFalse(status.isPending)
        XCTAssertTrue(status.isSpeaking)
        XCTAssertEqual(status.current, a)

        status.stop()
        XCTAssertEqual(status, TFSpeechStatus())
    }

    func testReplacingAnUtteranceRejectsLateStartOfTheOldOne() {
        var status = TFSpeechStatus()
        status.queued(a)
        status.queued(b)
        XCTAssertEqual(status.current, b)
        XCTAssertFalse(status.started(a))
        XCTAssertTrue(status.isPending)
        XCTAssertTrue(status.started(b))
        XCTAssertEqual(status.current, b)
        XCTAssertTrue(status.isSpeaking)
    }

    func testFailureEntersTheErrorStateAndDropsCurrentUntilAnewReadOrStop() {
        var status = TFSpeechStatus()
        status.queued(a)
        status.fail("Audio is unavailable.")
        XCTAssertEqual(status.notice, "Audio is unavailable.")
        XCTAssertNil(status.current)
        XCTAssertFalse(status.isSpeaking)
        XCTAssertFalse(status.isPending)
        XCTAssertFalse(status.started(a), "a late didStart after failure is ignored")
        XCTAssertEqual(status.notice, "Audio is unavailable.")

        status.queued(b)
        XCTAssertNil(status.notice)
        XCTAssertTrue(status.isPending)
        status.fail("Timed out")
        status.stop()
        XCTAssertEqual(status, TFSpeechStatus())
    }

    func testAStopDuringSpeakingIgnoresLateCallbacksAndClearsNotice() {
        var status = TFSpeechStatus()
        status.queued(a)
        XCTAssertTrue(status.started(a))
        status.stop()
        XCTAssertFalse(status.started(a))
        status.fail("No local voice")
        status.stop()
        XCTAssertNil(status.notice)
        XCTAssertEqual(status, TFSpeechStatus())
    }

    func testEveryTransitionLeavesExactlyOneState() {
        var status = TFSpeechStatus()
        let actions: [() -> Void] = [
            { status.queued(self.a) },
            { _ = status.started(self.a) },
            { status.stop() },
            { status.fail("failed") },
            { status.queued(self.b) },
            { _ = status.started(self.b) },
        ]
        for action in actions {
            action()
            let active = [status.isSpeaking, status.isPending, status.notice != nil].filter { $0 }.count
            XCTAssertLessThanOrEqual(active, 1, "only one of speaking/pending/error at a time")
            if status.isSpeaking || status.isPending {
                XCTAssertNotNil(status.current)
            } else {
                XCTAssertNil(status.current)
            }
        }
    }

    func testAudioLeaseHandlesRepeatedAcquireAndTakeover() throws {
        var lease = TFAudioSessionLease()
        var activations = 0
        lease.acquire { activations += 1 }
        lease.acquire { activations += 1 }
        XCTAssertEqual(activations, 2)
        XCTAssertTrue(lease.isHeld)

        var deactivations = 0
        XCTAssertEqual(lease.release(stillOurs: true) { throw Busy() }, .retry)
        XCTAssertTrue(lease.isHeld)
        XCTAssertEqual(lease.release(stillOurs: true) { deactivations += 1 }, .done)
        XCTAssertEqual(deactivations, 1)
        XCTAssertFalse(lease.isHeld)

        // A second activation that fails to deactivate and is then taken over still drops the held flag.
        lease.acquire {}
        XCTAssertEqual(lease.release(stillOurs: true) { throw Busy() }, .retry)
        XCTAssertEqual(lease.release(stillOurs: false) { deactivations += 1 }, .done)
        XCTAssertEqual(deactivations, 1)
        XCTAssertFalse(lease.isHeld)
        XCTAssertEqual(lease.release(stillOurs: true) { deactivations += 1 }, .done)
        XCTAssertEqual(deactivations, 1)
    }
}
