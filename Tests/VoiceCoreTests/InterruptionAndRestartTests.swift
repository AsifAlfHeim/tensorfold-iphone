import XCTest
@testable import VoiceCore

final class InterruptionAndRestartTests: XCTestCase {
    private final class Utterance {}
    private struct Busy: Error {}

    private let first = Utterance()
    private let second = Utterance()
    private let third = Utterance()
    private var a: ObjectIdentifier { ObjectIdentifier(first) }
    private var b: ObjectIdentifier { ObjectIdentifier(second) }
    private var c: ObjectIdentifier { ObjectIdentifier(third) }

    // MARK: Audio interruption

    func testInterruptionStopsSpeakingAndClearsPendingState() {
        var status = TFSpeechStatus()
        status.queued(a)
        XCTAssertTrue(status.started(a))
        // Interruption began and backgrounding both call stop().
        status.stop()
        XCTAssertFalse(status.isSpeaking)
        XCTAssertFalse(status.isPending)
        XCTAssertNil(status.current)
        XCTAssertNil(status.notice)
        XCTAssertEqual(status, TFSpeechStatus())
        // A start callback arriving after the interruption must not revive it.
        XCTAssertFalse(status.started(a))
        XCTAssertFalse(status.isSpeaking)
    }

    func testInterruptionWhilePendingCancelsTheStartButAllowsTheNextRead() {
        var status = TFSpeechStatus()
        status.queued(a)
        status.stop()
        XCTAssertFalse(status.started(a))
        XCTAssertNil(status.current)

        // The next read after an interruption is not blocked by the stale utterance.
        status.queued(b)
        XCTAssertTrue(status.isPending)
        XCTAssertTrue(status.started(b))
        XCTAssertTrue(status.isSpeaking)
        XCTAssertEqual(status.current, b)
    }

    func testInterruptionBeforeStartLeavesAFailureNoticeUntouchedByALateCallback() {
        var status = TFSpeechStatus()
        status.queued(a)
        status.fail("The local voice did not start. You can keep reading here.")
        XCTAssertFalse(status.started(a))
        XCTAssertNil(status.current)
        XCTAssertEqual(status.notice, "The local voice did not start. You can keep reading here.")
    }

    func testInterruptionKeepsTheLeaseHeldUntilDeactivationSucceeds() {
        var lease = TFAudioSessionLease()
        lease.acquire {}
        var deactivations = 0
        // stopSpeaking winds down asynchronously; the first deactivation can be refused.
        XCTAssertEqual(lease.release(stillOurs: true) {
            deactivations += 1
            throw Busy()
        }, .retry)
        XCTAssertTrue(lease.isHeld)
        XCTAssertEqual(lease.release(stillOurs: true) { deactivations += 1 }, .done)
        XCTAssertEqual(deactivations, 2)
        XCTAssertFalse(lease.isHeld)
    }

    // MARK: Route change

    func testRouteChangeToAnotherAppReleasesTheLeaseWithoutDeactivating() {
        var lease = TFAudioSessionLease()
        lease.acquire {}
        // A retry may already be pending from an earlier stop when the route changes.
        XCTAssertEqual(lease.release(stillOurs: true) { throw Busy() }, .retry)

        var deactivations = 0
        // The session now belongs to another app (for example voice chat or a phone call route).
        XCTAssertEqual(lease.release(stillOurs: false) { deactivations += 1 }, .done)
        XCTAssertEqual(deactivations, 0)
        XCTAssertFalse(lease.isHeld)

        // Later stop calls must stay a no-op.
        XCTAssertEqual(lease.release(stillOurs: true) { deactivations += 1 }, .done)
        XCTAssertEqual(deactivations, 0)
    }

    func testRouteChangeDirectlyReleasesWithoutTryingToDeactivate() {
        var lease = TFAudioSessionLease()
        lease.acquire {}
        var deactivations = 0
        XCTAssertEqual(lease.release(stillOurs: false) { deactivations += 1 }, .done)
        XCTAssertEqual(deactivations, 0)
        XCTAssertFalse(lease.isHeld)
    }

    func testRouteReturningToUsCanAcquireAgainAndDeactivateOnce() {
        var lease = TFAudioSessionLease()
        lease.acquire {}
        XCTAssertEqual(lease.release(stillOurs: false) {}, .done)

        lease.acquire {}
        XCTAssertTrue(lease.isHeld)
        var deactivations = 0
        XCTAssertEqual(lease.release(stillOurs: true) { deactivations += 1 }, .done)
        XCTAssertEqual(deactivations, 1)
        XCTAssertFalse(lease.isHeld)
    }

    // MARK: Cancellation mid-sentence

    func testResetMidSentenceDropsTheBufferedTailAndEmitsNothingStale() {
        var chunker = SentenceChunker()
        XCTAssertEqual(chunker.push("The first sentence is done. The second sentence is stil"),
                       ["The first sentence is done."])
        chunker.reset()
        XCTAssertNil(chunker.flush())
    }

    func testCancellationBeforeTheFirstCutDropsThePartialFirstPiece() {
        var chunker = SentenceChunker()
        XCTAssertEqual(chunker.push("One two three four"), [])
        chunker.reset()
        XCTAssertNil(chunker.flush())

        // The replacement reply starts cleanly as a first piece.
        XCTAssertEqual(chunker.push("Well then my friend, the sky is blue. Yes."),
                       ["Well then my friend,", "the sky is blue."])
        XCTAssertEqual(chunker.flush(), "Yes.")
    }

    func testCancellationAfterTheEarlyWordCutDropsTheUnspokenRemainder() {
        var chunker = SentenceChunker()
        XCTAssertEqual(chunker.push("One two three four five six seven eight "),
                       ["One two three four five six"])
        chunker.reset()
        XCTAssertNil(chunker.flush())
        // None of "seven eight" survives into the restarted read.
        XCTAssertEqual(chunker.push("A brand new first sentence here. Done."),
                       ["A brand new first sentence here."])
        XCTAssertEqual(chunker.flush(), "Done.")
    }

    func testLateCancelledUtteranceCannotStartOrReplaceTheCurrentOne() {
        var status = TFSpeechStatus()
        status.queued(a)
        XCTAssertTrue(status.started(a))

        // A new read stops and replaces a.
        status.queued(b)
        XCTAssertFalse(status.started(a))
        XCTAssertEqual(status.current, b)
        XCTAssertFalse(status.isSpeaking)

        XCTAssertTrue(status.started(b))
        XCTAssertEqual(status.current, b)
        XCTAssertFalse(status.started(a))
        XCTAssertFalse(status.started(c))
        XCTAssertTrue(status.isSpeaking)
        XCTAssertEqual(status.current, b)
    }

    // MARK: Chunk ordering when speech restarts

    func testRestartedSpeechDropsOldTextAndKeepsNewChunksInOrder() {
        var chunker = SentenceChunker()
        XCTAssertEqual(chunker.push("Old reply one two three four five "),
                       ["Old reply one two three four"])
        chunker.reset()

        var out: [String] = []
        out += chunker.push("The restarted answer ")
        out += chunker.push("begins with many ")
        out += chunker.push("words here. Second sentence follows. Third one.")
        if let rest = chunker.flush() { out.append(rest) }

        XCTAssertEqual(out, [
            "The restarted answer begins with many",
            "words here.",
            "Second sentence follows.",
            "Third one.",
        ])
        XCTAssertFalse(out.joined(separator: " ").contains("Old"))
        XCTAssertFalse(out.joined(separator: " ").contains("two three four five"))
    }

    func testResetReArmsTheEarlyClauseCutForASpeechRestart() {
        var chunker = SentenceChunker()
        XCTAssertEqual(chunker.push("Something long enough to finish. "),
                       ["Something long enough to finish."])
        // Later pieces are whole sentences, so no early cut here.
        XCTAssertEqual(chunker.push("Next sentence waits for its end without cutting early at all"), [])

        chunker.reset()
        XCTAssertEqual(chunker.push("Well then my friend, the sky is blue. Yes."),
                       ["Well then my friend,", "the sky is blue."])
        XCTAssertEqual(chunker.flush(), "Yes.")
    }

    func testChunkOrderIsStableAcrossTokenSplitsAfterRestart() {
        func spokenIn(tokenSizes: [Int], _ text: String) -> [String] {
            var chunker = SentenceChunker()
            var out: [String] = []
            var i = text.startIndex
            var k = 0
            while i < text.endIndex {
                let j = text.index(i, offsetBy: tokenSizes[k % tokenSizes.count], limitedBy: text.endIndex) ?? text.endIndex
                out += chunker.push(String(text[i..<j]))
                i = j
                k += 1
            }
            if let rest = chunker.flush() { out.append(rest) }
            return out
        }

        let text = "Alpha beta gamma delta epsilon zeta. The second sentence follows right after. Third one."
        let expected = [
            "Alpha beta gamma delta epsilon zeta.",
            "The second sentence follows right after.",
            "Third one.",
        ]
        XCTAssertEqual(spokenIn(tokenSizes: [1], text), expected)
        XCTAssertEqual(spokenIn(tokenSizes: [7, 2], text), expected)
        XCTAssertEqual(spokenIn(tokenSizes: [3, 1, 4, 2], text), expected)
    }
}
