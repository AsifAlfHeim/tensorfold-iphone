# TensorFold iPhone d16 branch review

Reviewed all 11 `origin/ds/d16-*` branches for iPad Batches 1, 2, 4 and 5 on 2026-12-16. Each tip is a single commit whose parent and merge base with `origin/tf2/half-fold-swap` are both `359ea0b4d0d52459debd1da0055285c4c2ac8052`. I compared `git diff <merge-base>..origin/<branch>` for every branch. Findings use line numbers at the reviewed tip unless they point to shared base code.

| Branch under `origin/ds/d16-tf-` | Tip | Verdict | Linux result for added tests |
| --- | --- | --- | --- |
| `layoutcore-boundary-tests` | `60981a6` | merge-ready | 27 passed |
| `layoutcore-place-tests` | `b19b1a9` | needs fix | 4 passed, 1 skipped |
| `memory-search-tests` | `affb9e9` | needs fix | 15 passed |
| `memory-tests` | `aa2be9c` | merge-ready | 12 passed |
| `modeldownload-tests` | `30cd20c` | needs fix | 25 passed with Linux adapters |
| `release-checklist` | `2dabf71` | needs fix | Markdown |
| `tf-notes-r2` | `1205689` | needs fix | Markdown |
| `uitest-proposals` | `fb9f9b6` | needs fix | Swift snippet parsed |
| `voice-interruption-tests` | `e3a139b` | needs fix | 14 passed |
| `voice-tests` | `1e10029` | needs fix | 58 passed |
| `whatsnew` | `6d1d9b3` | drop | Markdown |

Every diff adds Swift package tests or Markdown. The app sources, project configuration, signing, and checked-in UI test target are outside the diffs. All 11 diffs passed `git diff --check`. I found no credentials in the additions.

## Shared Duo posture finding

The locked posture matrix below is the review reference. The base helpers transpose the **names** for the two half-open rows in `UITests/TFUITestSupport.swift:20` and `UITests/README.md:53`. Their commanded orientations and frame sizes still pair correctly. The base app resolves a wide half-open window to `landscape` and a tall one to `tabletop` in `Sources/Layout/TFLayoutResolver.swift:103`. Keep the required posture name and the app's `tf.layout` value distinct in test fixtures and reports. The locked hinge values match `TFHingePosture.accessibilityCode` in `Sources/Layout/TFLayoutResolver.swift:67` and the readout in `Sources/App/TFUITesting.swift:54`.

| Locked posture | Hinge radians | XCUIDevice orientation | Window (pt) | `tf.hinge` |
| --- | --- | --- | --- | --- |
| Closed portrait | 0 | `.portrait` | 466 × 678 | `1@0` |
| Closed landscape | 0 | `.landscapeLeft` | 678 × 466 | `1@0` |
| Tabletop | π/2 | `.portrait` | 951 × 669 | `2@1` |
| Book | π/2 | `.landscapeLeft` | 669 × 951 | `2@1` |
| Open landscape | π | `.portrait` | 951 × 669 | `3@3` |
| Open portrait | π | `.landscapeLeft` | 669 × 951 | `3@3` |

## Branch findings

### `ds/d16-tf-layoutcore-boundary-tests` — merge-ready

- **Low, comment** — `Tests/LayoutCoreTests/LayoutBoundaryTests.swift:440` calls the reserved width of a hidden avatar a suspected bug. `TFLayoutPlan.avatar` explicitly keeps tabletop transcript width constant as the keyboard changes available height (`Sources/Layout/TFLayoutPlan.swift:165`). The assertions are consistent with that invariant. Replace the comment and its unspecified report reference with the reason for reserving the width.
- The wide and tall half-open fixtures in `testDuoPriorityWindowsAndHalfPointsStayInTheirLayoutClass` (`Tests/LayoutCoreTests/LayoutBoundaryTests.swift:136`) assert resolver output from synthetic dimensions. Both expected layout kinds match the base resolver.

### `ds/d16-tf-layoutcore-place-tests` — needs fix

- **Medium** — `Tests/LayoutCoreTests/ConversationPlaceLayoutTests.swift:192` claims draft, selected conversation, and open-sheet coverage. The draft assertion at line 219 compares an independent local value that `PlaceReader.turn(to:)` cannot change. The fixture never creates a selection or sheet. Keep the anchor and offset assertions, remove the detached draft assertion, and narrow the coverage claim to scroll restoration. The app's `TFPlaceState` and `TFComposerState` live outside the package target (`Sources/App/TFPlaceState.swift:10`, `Sources/App/TFPlaceState.swift:60`).
- **Low** — `Tests/LayoutCoreTests/ConversationPlaceLayoutTests.swift:243` declares a round-trip test whose only operation is an unconditional `XCTSkip`. Remove the placeholder from the suite.
- **Low** — `Tests/LayoutCoreTests/ConversationPlaceLayoutTests.swift:150` names the wide synthetic case `halfOpenBook` and the tall case `tabletop`. Use width-based names in the pure geometry fixtures so the locked simulator posture names and resolver outputs are unambiguous.

### `ds/d16-tf-memory-search-tests` — needs fix

- **Medium** — `Tests/MemoryCoreTests/MemoryRetrievalTests.swift:135` claims to cover the 1,200-byte context cap. Four ordinary excerpts clipped to 190 bytes each fit under the cap even after the header and JSON overhead. The test still passed in a temporary copy with the aggregate guard at `Sources/Memory/MemoryAssistant.swift:96` removed. Use ranked fixtures whose JSON escaping pushes cumulative bytes over the cap, then assert the exact IDs injected and excluded.
- **Low** — `Tests/MemoryCoreTests/MemoryRetrievalTests.swift:29` cannot detect repeated query terms affecting ranking. The first assertion has one candidate, and the two candidates in the second assertion both match every repeated term. Give opposing candidates distinct matches, with one matching the repeated term and the other matching two distinct terms.

### `ds/d16-tf-memory-tests` — merge-ready

- No blocking findings in `Tests/MemoryCoreTests/MemoryStoreHardeningTests.swift`. The tests exercise disk reloads, corruption recovery, delete and export consistency, and the character limit with independent state and fixtures.

### `ds/d16-tf-modeldownload-tests` — needs fix

- **Medium** — `Tests/ModelDownloadCoreTests/StateAndErrorTests.swift:24` calls itself offline but leaves `ModelDownloader.Options.baseURL` on its default external host (`Sources/Models/Core/ModelDownloader.swift:15`). Several cases deliberately call `start` or `resume` and expect refusal, such as the unpinned and low-space cases at lines 227 and 244. A regression in those guards can make the suite issue an external request. Inject a session factory that records unexpected creation and a loopback base URL, so the tests can fail offline even if a start incorrectly succeeds.
- **Low** — `Tests/ModelDownloadCoreTests/StateAndErrorTests.swift:257` describes an equality case as “starts,” but invokes only `spaceDecision()`. Label the assertion “exactly enough room fits.” An actual start requires separately controlled transport.

### `ds/d16-tf-release-checklist` — needs fix

- **Medium** — `docs/RELEASE-CHECKLIST.md:65` and `docs/RELEASE-CHECKLIST.md:150` carry the base app's wide-book/tall-tabletop wording into the tester script. That can send simulator testers to the wrong orientations for the locked named postures. Include the full locked matrix for the simulator, with frame, `tf.hinge`, and the pause after each hinge change. Describe the app's current layout separately.
- **Low** — `docs/RELEASE-CHECKLIST.md:35` uses a generic destination and omits an Xcode version check. The lane requires Xcode 27.3 and iOS Simulator 27.3. The checklist can require confirming those versions before the Mac run.

### `ds/d16-tf-tf-notes-r2` — needs fix

- **Medium** — `docs/TESTFLIGHT-NOTES-R2.md:23` and `docs/TESTFLIGHT-NOTES-R2.md:72` use wide “book” and tall “tabletop” without distinguishing app layout from the locked posture names. Describe the layout by hinge direction in the public copy, and use the locked names and orientations for simulator verification.
- **Low** — `docs/TESTFLIGHT-NOTES-R2.md:4` presents `202612152314` as the build for the pinned source. The tracked version at that commit is `202612151700` (`project.yml:32`). Identify the former as the reported Batch 5 build and the latter as the source setting. Exact release build identity remains unverified.
- **Low** — `docs/TESTFLIGHT-NOTES-R2.md:60` describes the short tabletop width reservation as a defect. `TFLayoutPlan.avatar` intentionally preserves line breaks as height changes (`Sources/Layout/TFLayoutPlan.swift:165`). Describe the visible effect and the keyboard-width invariant together.

### `ds/d16-tf-uitest-proposals` — needs fix

- **High** — `docs/proposals/D16-UITEST-PROPOSALS.md:71` adopts the shared `DuoPosture.matrix` unchanged, and line 81 explicitly gives the half-open names the opposite frames from the locked matrix. Use the locked names for the orientation/frame pairs and keep the current expected `tf.layout` readouts as independent values. The proposed helpers already drive radians, wait after hinge changes, and assert the expected frame and readout in `assertPosture` (line 200).
- **High** — `docs/proposals/D16-UITEST-PROPOSALS.md:180` drives the hinge under the Memory sheet and checks the frame and device angle, but checks the app's `tf.hinge` only after Cancel at line 191. This lets a stale app readout go undetected during the handoff. Verify a readout reachable under the sheet before adopting this case. The iPad sheet test also needs a consistent strategy for modal accessibility because its `rotate` helper asserts underlying app readouts at lines 517–518.
- **Medium** — `docs/proposals/D16-UITEST-PROPOSALS.md:125` omits closed landscape from `testScrollAndDraftSurviveEveryPosture`. The open-sheet route at line 180 also omits it despite the test name. Visit closed landscape in both routes or name the tested subset.
- **Medium** — `docs/proposals/D16-UITEST-PROPOSALS.md:251` fails for every other non-hinge iPhone, despite the proposal's promised skip at line 38. `requirePhoneWithoutHinge()` at line 330 also lacks the simulator-only guard used by `launchFullSizeIPad()` at line 480. Guard simulator and size eligibility with `XCTSkip` before the test runs.
- **Low** — `docs/proposals/D16-UITEST-PROPOSALS.md:441` skips the iPad offset assertion in landscape although both full-size orientations use the same transcript width. A regression can shift the message while it remains hittable and recover on the return. The existing `TensorFoldIPadTests` checks the offset after each rotation (`UITests/TensorFoldIPadTests.swift:45`).

### `ds/d16-tf-voice-interruption-tests` — needs fix

- **Medium** — `Tests/VoiceCoreTests/InterruptionAndRestartTests.swift:203` claims token order after a restart, but `spokenIn` creates a fresh chunker and never calls `reset()`. Seed an old reply with buffered text and reset each chunker before streaming the replacement. The adjacent restart test at line 168 does exercise `reset()`.
- **Low** — `Tests/VoiceCoreTests/InterruptionAndRestartTests.swift:74` and line 91 describe route changes but only pass an ownership boolean to the pure lease. The avatar's `tryRelease()` computes ownership from the session category and mode (`Sources/Voice/TFAvatarSpeech.swift:91`). Name the unit tests for ownership and release behavior so they do not imply route-notification coverage.

### `ds/d16-tf-voice-tests` — needs fix

- **Medium** — `Tests/VoiceCoreTests/SpeechLifecycleTransitionTests.swift:175` claims to reproduce a stale failure from utterance A, then directly calls the identity-free `TFSpeechStatus.fail(_:)`. The avatar timeout checks the current utterance ID before it can report a failure (`Sources/Voice/TFAvatarSpeech.swift:61`). Treat this as a test of an explicit failure of the current state, or remove it since the suite already covers explicit failures. The current test describes an app-level callback that it never sends.
- **Low** — `Tests/VoiceCoreTests/SentenceChunkerEdgeCaseTests.swift:203` claims a surrogate-pair split. The full family emoji is in the first push and the split is inside the word “family.” Rename for an intact emoji across streamed text, or split a valid grapheme sequence across inputs if the intended coverage is Unicode boundaries.

### `ds/d16-tf-whatsnew` — drop

- **Low** — `docs/WHATS-NEW-NEXT.md:11` and line 34 substantially duplicate the What to Test and What's New copy in `docs/TESTFLIGHT-NOTES-R2.md:9` and `docs/TESTFLIGHT-NOTES-R2.md:19` on `1205689`. Use the revised notes as the single draft after its findings are addressed. The initial draft repeats the reversed locked posture naming at `docs/WHATS-NEW-NEXT.md:14` and line 36.

## Verification limits

The root package stops at the base's `import CryptoKit` on Linux (`Sources/Models/Core/ModelStore.swift:1`). I ran LayoutCore, MemoryCore, and VoiceCore with the unchanged sources and one reviewed branch at a time in a temporary Swift package. ModelDownloadCore's 25 added tests ran with temporary Linux adapters for SHA-256, autorelease pools and Foundation networking, with URL session creation blocked. Those results cover the offline assertions on Linux. The Apple SDK build remains unverified. The proposed UI snippet passed a syntax parse on Linux. Xcode compilation, Simulator behavior, and hardware behavior remain unverified.
