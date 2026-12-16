# TensorFold Mac gate

Run this on the M5 Mac with Xcode 27.3+ (iOS 27.3 SDK) from the repo root. Nothing here needs a model, a real
device, or network access; UI tests launch with `-tfUITesting`.

## 1. Host unit tests

The downloader tests use `python3` on `PATH` for their local fixtures. Set `TF_TEST_PYTHON` to an absolute path to use a different interpreter.

```sh
swift test
```

Expected: four test targets pass, including these coverage files:

- `MemoryCoreTests/MemoryStoreCoverageTests` (7 tests): all four memory kinds, file/export round-trip, trimming,
  max-length and blank guards, update-by-ID dedupe, ordering, nested-directory creation and delete-all.
- `MemoryCoreTests/MemoryAssistantRoutingTests` (8 tests): retrieval normalization, common/single-character words,
  whole-word matching, limits, ranking tie-breakers, NUL replacement, byte-budget skipping, UTF-8 excerpt boundary
  and TensorFold personality composition/submission.
- `MemoryCoreTests/MemoryStoreTests` (6 tests), `MemoryAssistantTests` (5 tests), `AvatarPersonalityTests` (2 tests).
- `LayoutCoreTests/PostureMatrixAndDeviceTests` (10 tests): the locked six-row Duo matrix (window + layout +
  readout), hysteresis, Pro Max / large iPhone sizes, 13-inch iPad and Stage Manager windows, threshold
  boundaries, keyboard-inset geometry, and the 0 -> pi/2 -> pi -> 0 posture settler sweep.
- `LayoutCoreTests/AssistantRoutingTests` (9 tests): tabs vs workspace vs landscape rail vs tabletop deck,
  portrait workspace shelf sizing, and avatar presentation boundaries.
- `LayoutCoreTests/PlaceStateCoverageTests` (7 tests): scroll place + draft kept across the 0 -> pi/2 -> pi -> 0
  reflow, anchor fraction, sample merging, viewport replacement restore, draft transitions, status short form.
- `LayoutCoreTests/LayoutResolverTests` (25), `LayoutPlanTests` (12), `IPadLayoutTests` (7),
  `AvatarLayoutTests` (8), `AvatarThresholdTests` (2), `ScrollKeeperTests` (27), `ComposerDraftTests` (4),
  `StatusTextTests` (2).
- `VoiceCoreTests/AvatarSpeechStateTests` (6 tests): idle / pending / speaking / failed transitions, late
  callbacks, error notice clearing, audio lease acquire/retry/takeover; plus `SpeechLifecycleTests` (10) and
  `SentenceChunkerTests` (9).
- `ModelDownloadCoreTests`: existing downloader/unit suites.

Optional per-target runs: `swift test --filter LayoutCoreTests`, `--filter MemoryCoreTests`,
`--filter VoiceCoreTests`, `--filter ModelDownloadCoreTests`.

## 2. Build-for-testing (unsigned simulator)

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodegen generate --quiet
xcodebuild build-for-testing -project TensorFold.xcodeproj -scheme TensorFold -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath build/gate/dd CODE_SIGNING_ALLOWED=NO
```

Do this once before the simulator runs; it compiles `TensorFoldUITests` including the Duo posture and hinge-sweep
tests.

## 3. UI tests on the iPhone Duo simulator

Required: an iPhone Duo simulator with Xcode 27.3 / iOS 27.3 (the hinge API is behind `#available(iOS 27.3, *)`;
without a hinge every posture test throws `XCTSkip`). Run serially, not parallel on one simulator:

```sh
scripts/ui_tests.sh <Duo-simulator-UDID-or-name> build/gate/uitests \
  -only-testing:TensorFoldUITests/TensorFoldPostureTests \
  -only-testing:TensorFoldUITests/TensorFoldPlaceTests \
  -only-testing:TensorFoldUITests/TensorFoldAssistantLayoutTests \
  -only-testing:TensorFoldUITests/TensorFoldAvatarTests/testAvatarRetainsDraftAndModeAcrossDuoLayoutsAndMemory
```

`TensorFoldPostureTests` (radians only, never degrees; 1.5 s settle after each hinge/orientation change):

- `testClosedPortrait` -> window 466 x 678, `tf.hinge` 1@0, `tf.layout` compact, screenshot `posture-closed-portrait`
- `testClosedLandscape` -> 678 x 466, 1@0, compact, `posture-closed-landscape`
- `testTabletop` -> 669 x 951, 2@1, tabletop, `posture-tabletop`
- `testBook` -> 951 x 669, 2@1, landscape, `posture-book`
- `testOpenLandscape` -> 951 x 669, 3@3, landscape, `posture-open-landscape`
- `testOpenPortrait` -> 669 x 951, 3@3, portrait, `posture-open-portrait`
- `testBothHalfOpenPostures` -> visits book then tabletop; screenshots `halfopen-book-951x669` and
  `halfopen-tabletop-669x951`
- `testDraftAndScrollSurviveHingeSweep` -> 0 (closed portrait) -> pi/2 (book landscape) -> pi (open landscape) ->
  0 (closed portrait); asserts window, hinge angle, `tf.hinge`, `tf.layout`, draft text and demo message 20
  position at each step; screenshots `sweep-book`, `sweep-open-landscape`, `sweep-closed-portrait-return`.

Each posture test also asserts `app.windows.firstMatch.frame` within 0.5 pt, the hinge angle within 0.01 rad, and
that `tf.conversation` and `tf.composer` exist. `TensorFoldPlaceTests/testPlaceSurvivesFoldAndUnfold` additionally
covers draft + scroll across open landscape, closed portrait, tabletop and back (`place-1-*` to `place-4-*`).
`TensorFoldAssistantLayoutTests` covers compact tabs and wide dual-pane Assistant/Memory place across the cover
handoff. `TensorFoldAvatarTests/testAvatarRetainsDraftAndModeAcrossDuoLayoutsAndMemory` covers avatar mode on the
Duo. All Duo tests end restored to closed portrait.

## 4. Non-folding iPhone Pro Max simulator

On an iPhone Pro Max (e.g. 440 x 956; not a Duo):

```sh
scripts/ui_tests.sh <Pro-Max-simulator-UDID-or-name> build/gate/uitests-pro-max \
  -only-testing:TensorFoldUITests/TensorFoldPhoneOrientationTests
```

- `testPortrait` -> `tf.hinge` none, `tf.layout` portrait, `tf.conversation` present, `tf.composer` hittable;
  screenshot `phone-portrait`
- `testLandscape` -> `tf.hinge` none, `tf.layout` landscape, window wider than tall, composer hittable;
  screenshot `phone-landscape`

(Duo posture tests skip here because `XCUIDevice.shared.hinge` is nil.)

## 5. 13-inch iPad simulator

Reserve the iPad simulator exclusively; do not run other lanes on it.

```sh
scripts/ui_tests.sh <iPad-13-simulator-UDID-or-name> build/gate/uitests-ipad \
  -only-testing:TensorFoldUITests/TensorFoldIPadTests \
  -only-testing:TensorFoldUITests/TensorFoldAvatarTests/testAvatarIPadRotationKeepsReadingAnchorAndFocusedDraft
```

- `TensorFoldIPadTests`:
  - `testThirteenInchPortraitAndLandscapeShowNativeWorkspace` -> screenshots `ipad-1`..`ipad-4`
  - `testReadingPositionAndFocusedDraftSurviveRotation`
  - `testAssistantMemorySelectionAndUnsavedEditorSurviveRotation`
  - `testMemoryReadingOffsetSurvivesClosingAndReopeningAssistant`
- `TensorFoldAvatarTests/testAvatarIPadRotationKeepsReadingAnchorAndFocusedDraft`

Tests requiring a 13-inch full-size window skip on other iPads.

## 6. Stills to capture / review

Attachments in the `.xcresult` (set `-resultBundlePath` via `scripts/ui_tests.sh`):
`posture-<closed-portrait|closed-landscape|tabletop|book|open-landscape|open-portrait>`,
`halfopen-book-951x669`, `halfopen-tabletop-669x951`, `sweep-book`, `sweep-open-landscape`,
`sweep-closed-portrait-return`, `place-1-open-landscape`, `place-2-closed-portrait`, `place-3-tabletop`, `place-4-open-landscape`,
`phone-portrait`, `phone-landscape`, `ipad-<1..4>`.

## 7. Manual checks (not automated on this branch)

- Reduce Motion ON (Settings > Accessibility > Motion): the lantern is still and layout/assistant transitions use
  opacity only; speech button labels still read "Read reply"/"Stop speech".
- VoiceOver: avatar exposes label "TensorFold avatar" and value Speaking/Idle; `tf.*` readouts are absent outside
  `-tfUITesting` Debug builds.
- Dynamic Type: large text in compact/portrait/landscape/tabletop; rail widens and no region overlaps.
- Note: on the Linux box the full `swift test` cannot compile `ModelDownloadCore` because it imports `CryptoKit`;
  core suites were run in a trimmed Swift package and all 166 tests passed. Simulator UI tests require the Mac.
