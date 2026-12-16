import XCTest
@testable import VoiceCore

final class SpeechLifecycleTransitionTests: XCTestCase {
    private final class Utterance {}
    private struct Busy: Error {}

    private let first = Utterance()
    private let second = Utterance()
    private let third = Utterance()
    private var a: ObjectIdentifier { ObjectIdentifier(first) }
    private var b: ObjectIdentifier { ObjectIdentifier(second) }
    private var c: ObjectIdentifier { ObjectIdentifier(third) }

    // MARK: TFSpeechStatus start / stop / interrupt / error ordering

    func testFreshStatusIsIdle() {
        let status = TFSpeechStatus()
        XCTAssertFalse(status.isSpeaking)
        XCTAssertFalse(status.isPending)
        XCTAssertNil(status.notice)
        XCTAssertNil(status.current)
        XCTAssertEqual(status, TFSpeechStatus())
    }

    func testStartedWithoutQueueDoesNothing() {
        var status = TFSpeechStatus()
        XCTAssertFalse(status.started(a))
        XCTAssertEqual(status, TFSpeechStatus())
        XCTAssertNil(status.current)
    }

    func testQueuedThenStartedGoesFromPendingToSpeaking() {
        var status = TFSpeechStatus()
        status.queued(a)
        XCTAssertTrue(status.isPending)
        XCTAssertFalse(status.isSpeaking)
        XCTAssertEqual(status.current, a)
        XCTAssertTrue(status.started(a))
        XCTAssertFalse(status.isPending)
        XCTAssertTrue(status.isSpeaking)
        XCTAssertEqual(status.current, a)
    }

    func testStartedIsIdempotentWhileAlreadySpeaking() {
        var status = TFSpeechStatus()
        status.queued(a)
        XCTAssertTrue(status.started(a))
        XCTAssertTrue(status.started(a))
        XCTAssertTrue(status.isSpeaking)
        XCTAssertEqual(status.current, a)
    }

    func testStopWhilePendingClearsEverything() {
        var status = TFSpeechStatus()
        status.queued(a)
        status.stop()
        XCTAssertFalse(status.isPending)
        XCTAssertFalse(status.isSpeaking)
        XCTAssertNil(status.current)
        XCTAssertNil(status.notice)
        XCTAssertEqual(status, TFSpeechStatus())
        XCTAssertFalse(status.started(a))
    }

    func testStopWhileSpeakingClearsEverythingAndRejectsLateStart() {
        var status = TFSpeechStatus()
        status.queued(a)
        _ = status.started(a)
        status.stop()
        XCTAssertEqual(status, TFSpeechStatus())
        XCTAssertFalse(status.started(a))
    }

    func testStopTwiceIsHarmless() {
        var status = TFSpeechStatus()
        status.fail("boom")
        status.stop()
        status.stop()
        XCTAssertEqual(status, TFSpeechStatus())
    }

    func testQueueingAnotherUtteranceWhileSpeakingInterruptsTheFirst() {
        var status = TFSpeechStatus()
        status.queued(a)
        XCTAssertTrue(status.started(a))
        status.queued(b)
        XCTAssertTrue(status.isPending)
        XCTAssertFalse(status.isSpeaking)
        XCTAssertEqual(status.current, b)
        XCTAssertFalse(status.started(a))
        XCTAssertTrue(status.isPending)
        XCTAssertTrue(status.started(b))
        XCTAssertTrue(status.isSpeaking)
        XCTAssertEqual(status.current, b)
    }

    func testQueueingSameUtteranceAgainResetsToPending() {
        var status = TFSpeechStatus()
        status.queued(a)
        XCTAssertTrue(status.started(a))
        status.queued(a)
        XCTAssertTrue(status.isPending)
        XCTAssertFalse(status.isSpeaking)
        XCTAssertTrue(status.started(a))
    }

    func testFailureWhilePendingSetsNoticeAndDropsCurrent() {
        var status = TFSpeechStatus()
        status.queued(a)
        status.fail("Timed out")
        XCTAssertEqual(status.notice, "Timed out")
        XCTAssertFalse(status.isPending)
        XCTAssertFalse(status.isSpeaking)
        XCTAssertNil(status.current)
        XCTAssertFalse(status.started(a))
    }

    func testFailureWhileSpeakingSetsNoticeAndDropsCurrent() {
        var status = TFSpeechStatus()
        status.queued(a)
        XCTAssertTrue(status.started(a))
        status.fail("Audio route lost")
        XCTAssertEqual(status.notice, "Audio route lost")
        XCTAssertFalse(status.isSpeaking)
        XCTAssertFalse(status.isPending)
        XCTAssertNil(status.current)
        XCTAssertFalse(status.started(a))
    }

    func testFailureReplacesAnEarlierFailureNotice() {
        var status = TFSpeechStatus()
        status.fail("first")
        status.fail("second")
        XCTAssertEqual(status.notice, "second")
        XCTAssertNil(status.current)
    }

    func testQueueingAfterFailureClearsTheNoticeAndAllowsStart() {
        var status = TFSpeechStatus()
        status.fail("No local voice")
        status.queued(b)
        XCTAssertNil(status.notice)
        XCTAssertTrue(status.isPending)
        XCTAssertEqual(status.current, b)
        XCTAssertFalse(status.started(a))
        XCTAssertTrue(status.started(b))
        XCTAssertNil(status.notice)
    }

    func testStaleStartAfterReplacementDoesNotTransitionsTheNewUtterance() {
        var status = TFSpeechStatus()
        status.queued(a)
        status.queued(b)
        XCTAssertFalse(status.started(a))
        XCTAssertFalse(status.started(c))
        XCTAssertTrue(status.isPending)
        XCTAssertEqual(status.current, b)
        XCTAssertTrue(status.started(b))
    }

    func testEqualStatusesWithDifferentUtterancesAreNotEqual() {
        var left = TFSpeechStatus()
        var right = TFSpeechStatus()
        left.queued(a)
        right.queued(b)
        XCTAssertNotEqual(left, right)
        right.queued(a)
        XCTAssertEqual(left, right)
        var speaking = left
        _ = speaking.started(a)
        XCTAssertNotEqual(left, speaking)
    }

    func testFailureAfterInterruptionClearsTheNewPendingUtterance() {
        // Suspected limitation: fail(_:) carries no utterance id (unlike started(_:)), so an error from the
        // interrupted utterance lands on the replacement and drops it.
        var status = TFSpeechStatus()
        status.queued(a)
        XCTAssertTrue(status.started(a))
        status.queued(b)
        status.fail("Utterance A failed")
        XCTAssertEqual(status.notice, "Utterance A failed")
        XCTAssertFalse(status.isPending)
        XCTAssertNil(status.current)
        XCTAssertFalse(status.started(b))
    }

    func testFullInterruptionSequenceStopThenQueueNewUtterance() {
        var status = TFSpeechStatus()
        status.queued(a)
        _ = status.started(a)
        status.stop()
        status.queued(b)
        XCTAssertFalse(status.started(a))
        XCTAssertTrue(status.started(b))
        status.stop()
        status.queued(c)
        XCTAssertFalse(status.started(b))
        XCTAssertTrue(status.started(c))
        XCTAssertEqual(status.current, c)
    }

    // MARK: TFAudioSessionLease acquire / release ordering

    func testReleaseWithoutAcquireWithStillOursFalseCallsNothing() {
        var lease = TFAudioSessionLease()
        var calls = 0
        XCTAssertEqual(lease.release(stillOurs: false) { calls += 1 }, .done)
        XCTAssertEqual(calls, 0)
        XCTAssertFalse(lease.isHeld)
    }

    func testAcquireTwiceThenReleaseDeactivatesOnce() {
        var lease = TFAudioSessionLease()
        var activations = 0
        lease.acquire { activations += 1 }
        lease.acquire { activations += 1 }
        XCTAssertEqual(activations, 2)
        XCTAssertTrue(lease.isHeld)
        var deactivations = 0
        XCTAssertEqual(lease.release(stillOurs: true) { deactivations += 1 }, .done)
        XCTAssertEqual(lease.release(stillOurs: true) { deactivations += 1 }, .done)
        XCTAssertEqual(deactivations, 1)
        XCTAssertFalse(lease.isHeld)
    }

    func testRetryThenTakenOverByVoiceChatLeavesSessionToIt() {
        var lease = TFAudioSessionLease()
        lease.acquire {}
        var deactivations = 0
        XCTAssertEqual(lease.release(stillOurs: true) { deactivations += 1; throw Busy() }, .retry)
        XCTAssertEqual(deactivations, 1)
        XCTAssertTrue(lease.isHeld)
        XCTAssertEqual(lease.release(stillOurs: false) { deactivations += 1 }, .done)
        XCTAssertEqual(deactivations, 1)
        XCTAssertFalse(lease.isHeld)
        XCTAssertEqual(lease.release(stillOurs: true) { deactivations += 1 }, .done)
        XCTAssertEqual(deactivations, 1)
    }

    func testTakenOverWithoutEarlierBusyErrorDoesNotDeactivate() {
        var lease = TFAudioSessionLease()
        lease.acquire {}
        var deactivations = 0
        XCTAssertEqual(lease.release(stillOurs: false) { deactivations += 1 }, .done)
        XCTAssertEqual(deactivations, 0)
        XCTAssertFalse(lease.isHeld)
    }

    func testReacquireAfterSuccessfulReleaseWorksAgain() {
        var lease = TFAudioSessionLease()
        lease.acquire {}
        XCTAssertEqual(lease.release(stillOurs: true) {}, .done)
        XCTAssertFalse(lease.isHeld)
        lease.acquire {}
        XCTAssertTrue(lease.isHeld)
        var calls = 0
        XCTAssertEqual(lease.release(stillOurs: true) { calls += 1 }, .done)
        XCTAssertEqual(calls, 1)
    }

    func testFailedReactivationAfterSuccessfulReleaseHoldsNothing() {
        var lease = TFAudioSessionLease()
        lease.acquire {}
        XCTAssertEqual(lease.release(stillOurs: true) {}, .done)
        XCTAssertThrowsError(try lease.acquire { throw Busy() })
        XCTAssertFalse(lease.isHeld)
        var calls = 0
        XCTAssertEqual(lease.release(stillOurs: true) { calls += 1 }, .done)
        XCTAssertEqual(calls, 0)
    }
}
