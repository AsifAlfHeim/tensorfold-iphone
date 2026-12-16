import XCTest
@testable import VoiceCore

final class SpeechLifecycleTests: XCTestCase {
    private final class Utterance {}
    private struct Busy: Error {}

    private let first = Utterance()
    private let second = Utterance()
    private var a: ObjectIdentifier { ObjectIdentifier(first) }
    private var b: ObjectIdentifier { ObjectIdentifier(second) }

    // MARK: Status and notice

    func testStopClearsTheNoticeOfAFailedRead() {
        var status = TFSpeechStatus()
        status.fail("No local voice")
        XCTAssertEqual(status.notice, "No local voice")
        // Stop is what a new turn, a new chat, leaving avatar mode and backgrounding all call.
        status.stop()
        XCTAssertNil(status.notice)
        XCTAssertEqual(status, TFSpeechStatus())
    }

    func testANewReadReplacesTheNotice() {
        var status = TFSpeechStatus()
        status.fail("The local voice did not start")
        status.queued(a)
        XCTAssertNil(status.notice)
        XCTAssertTrue(status.isPending)
        XCTAssertFalse(status.isSpeaking)
    }

    func testSpeakingBeginsOnlyWithTheCurrentUtterance() {
        var status = TFSpeechStatus()
        status.queued(a)
        XCTAssertFalse(status.started(b))
        XCTAssertTrue(status.isPending)
        XCTAssertTrue(status.started(a))
        XCTAssertTrue(status.isSpeaking)
        XCTAssertFalse(status.isPending)
        XCTAssertEqual(status.current, a)
    }

    func testALateStartAfterStopOrFailureChangesNothing() {
        var status = TFSpeechStatus()
        status.queued(a)
        status.stop()
        XCTAssertFalse(status.started(a))
        XCTAssertFalse(status.isSpeaking)
        status.queued(a)
        status.fail("Timed out")
        XCTAssertFalse(status.started(a))
        XCTAssertEqual(status.notice, "Timed out")
        XCTAssertNil(status.current)
    }

    // MARK: Audio session

    func testAnUnusedLeaseNeverDeactivates() {
        var lease = TFAudioSessionLease()
        var calls = 0
        XCTAssertEqual(lease.release(stillOurs: true) { calls += 1 }, .done)
        XCTAssertEqual(calls, 0)
    }

    func testReleaseDeactivatesOnce() throws {
        var lease = TFAudioSessionLease()
        lease.acquire {}
        var calls = 0
        XCTAssertEqual(lease.release(stillOurs: true) { calls += 1 }, .done)
        XCTAssertEqual(lease.release(stillOurs: true) { calls += 1 }, .done)
        XCTAssertEqual(calls, 1)
        XCTAssertFalse(lease.isHeld)
    }

    func testABusySessionStaysHeldUntilARetrySucceeds() {
        var lease = TFAudioSessionLease()
        lease.acquire {}
        XCTAssertEqual(lease.release(stillOurs: true) { throw Busy() }, .retry)
        XCTAssertTrue(lease.isHeld)
        XCTAssertEqual(lease.release(stillOurs: true) { throw Busy() }, .retry)
        XCTAssertEqual(lease.release(stillOurs: true) {}, .done)
        XCTAssertFalse(lease.isHeld)
    }

    func testASessionTakenOverByVoiceChatIsLeftAlone() {
        var lease = TFAudioSessionLease()
        lease.acquire {}
        XCTAssertEqual(lease.release(stillOurs: true) { throw Busy() }, .retry)
        var calls = 0
        XCTAssertEqual(lease.release(stillOurs: false) { calls += 1 }, .done)
        XCTAssertEqual(calls, 0)
        XCTAssertFalse(lease.isHeld)
    }

    func testAFailedActivationHoldsNothing() {
        var lease = TFAudioSessionLease()
        XCTAssertThrowsError(try lease.acquire { throw Busy() })
        XCTAssertFalse(lease.isHeld)
    }

    func testAFailedReactivationKeepsTheEarlierLease() {
        var lease = TFAudioSessionLease()
        lease.acquire {}
        XCTAssertThrowsError(try lease.acquire { throw Busy() })
        XCTAssertTrue(lease.isHeld)
    }
}
