# TensorFold UI tests

Target `TensorFoldUITests` (project.yml), run by the `TensorFold` scheme's test action. Model-free: they run in the
iOS Simulator.

```sh
scripts/ui_tests.sh "<Duo simulator name or UDID>"
# one test:
scripts/ui_tests.sh <UDID> build/uitests -only-testing:TensorFoldUITests/TensorFoldPlaceTests
```

Screenshots are attachments in `build/uitests/TensorFold-UITests.xcresult` (`posture-<name>`, `place-<name>`).

## What the app does with `-tfUITesting`

`Sources/App/TFUITesting.swift`. Debug builds only: in Release `TFUITesting.isOn` is the constant `false` (`#if DEBUG`),
so the launch argument does nothing there.

- `AppModel.start()` loads no engine and no model. It shows 40 demo messages ("Demo 01 · ..." to "Demo 40 · ..."), the
  draft "Draft from the UI test" and the status "UI test demo · no model loaded"; the phase is `.ready` so the
  composer takes text.
- `VoiceChat.micTapped()` does nothing: no microphone or speech-recognition prompt. Nothing else asks for them.
- `AppModel.sendDraft()` and `modelsChanged()` do nothing, so there is no send without an engine and no reload.
- Invisible readouts, only in this mode: `tf.workspace` (`expanded` or `standard`), `tf.layout` (value: `compact`, `portrait`, `landscape`, `tabletop`, the
  layout on screen) and `tf.hinge` (value: hinge status @ whole radians, `1@0` closed, `2@1` half open, `3@3` open,
  `none` without a hinge). SwiftUI's `DeviceHinge` gives the status only, so `tf.hinge` is derived from the posture
  the app settled on (`TFPlaceState.posture`, half open after its 0.6 s hold): it shows what the layout used.
- Always there: `tf.conversation` (the conversation's scroll view) and `tf.composer` (the text field).

## Engine library in the Simulator

`vendor/ios/libtfqwen4.a` (staged by `scripts/build_ios.sh`) is built for iPhone hardware only; there is no
iphonesimulator slice. Upstream already handles this and this branch keeps it as is:

- `project.yml` sets `"OTHER_LDFLAGS[sdk=iphonesimulator*]": ""`, so a Simulator build does not link `-ltfqwen4`.
- `Sources/Engine/Simulator/tfqwen4_simulator_stub.c` (`#if TARGET_OS_SIMULATOR`) defines every `tf_qwen4_*` call as an
  error; on a phone it compiles to nothing. `SimulatorStandInEngine.swift` (with `TF_SIM_STANDIN=1`) is a fake engine
  for trying the chat by hand; the UI tests do not need it because `-tfUITesting` never loads an engine.
- The bridging header selects `Sources/Engine/Simulator/tfqwen4_simulator.h` only on Simulator. This private
  stub contract is not the engine ABI. Hardware still includes the pinned engine's `vendor/ios/tfqwen4.h`.
  A generic Simulator build needs no external checkout, library, or model.

## Writing checks that cannot crash the runner

With `continueAfterFailure = false`, a failed `XCTAssert*`, an `XCTFail`, or a read of `.frame`, `.value` or `.isSelected`
on an element that is not in the accessibility tree raises an Objective-C exception. That can end the run as
"Critical process xctest crashed" instead of one failed test. In those tests (all but `TensorFoldPostureTests` and
`TensorFoldPhoneOrientationTests`, which keep going after a failure) use the throwing helpers in `TFUITestSupport.swift`:
`ensure`, `checkEqual`, `checkClose`, `requireValue`, `requireSelected`, `requireFrame`, `requireReadout`, `requireWindow`,
`requireHittable`. They read from snapshots and throw `TFUIFailure`, so the test fails with a message and teardown runs.

- Never use `app.windows.firstMatch` for the app's size: with a sheet up it can be the sheet's window. Use
  `appWindowFrame` / `requireWindowFrame` (the largest window).
- The `tf.layout`, `tf.hinge` and `tf.workspace` readouts live in the workspace behind a sheet, so they are not in the
  accessibility tree while the memory editor is up. Check them again after the sheet closes.
- Press the editor's Cancel through `editorCancelButton(in:)` (navigation bar), not `app.buttons["Cancel"]`.

## Postures (`TensorFoldPostureTests`, one test per row)

Locked protocol (HANDBOOK, 15 Dec 2026): `XCUIDevice.shared.hinge.angle` in radians, then
`XCUIDevice.shared.orientation`, 1.5 s pause after each, then assert the app window's frame (the largest window, 0.5 pt tolerance),
the hinge angle, `tf.hinge`, `tf.layout`, and a screenshot. Never simctl fold/rotate, duoctl or private HID. Each test ends closed, upright.

| Test | Hinge | Orientation | Window | tf.hinge | tf.layout |
|---|---|---|---|---|---|
| closed-portrait | 0 | portrait | 466 x 678 | 1@0 | compact |
| closed-landscape | 0 | landscapeLeft | 678 x 466 | 1@0 | compact |
| tabletop | pi/2 | landscapeLeft | 669 x 951 | 2@1 | tabletop |
| book | pi/2 | portrait | 951 x 669 | 2@1 | landscape |
| open-landscape | pi | portrait | 951 x 669 | 3@3 | landscape |
| open-portrait | pi | landscapeLeft | 669 x 951 | 3@3 | portrait |

The inner display's fold crosses the long side of the window. The wide half-open window has a vertical fold and uses the
landscape arrangement with a book split. The tall half-open window has a horizontal fold and uses tabletop.
`testBothHalfOpenPostures` visits both in one launch and attaches `halfopen-book-951x669` and `halfopen-tabletop-669x951`.

Hinge API use is behind `#available(iOS 27.3, *)` (XCUIHinge is new in Xcode 27.3). Without a hinge
(`XCUIDevice.shared.hinge == nil`) or before iOS 27.3 the tests throw `XCTSkip`.

## Place (`TensorFoldPlaceTests`)

On the cover screen, drag "Demo 20" toward the top of the conversation, then type into the composer. Then go through
open landscape, folded portrait, tabletop and back to open landscape. Check each window and layout, that the message
remains hittable, the draft matches exactly, and the message returns to the same position in open landscape.

## Non-folding iPhone (`TensorFoldPhoneOrientationTests`)

Two tests cover portrait and landscape with no hinge, checking the window, layout, conversation and composer.

## iPad (`TensorFoldIPadTests`)

Three tests cover the 13-inch 1032 × 1376 and 1024 × 1366 window sizes: all four orientations, the portrait shelf
and landscape rail, conversation position with a focused draft, and Memory selection plus an unsaved editor
through rotation. Other devices skip these tests. The tests are compiled by `build-for-testing`; they have not
been run in the iPad lane. Run them only with an exclusively reserved, already available Simulator.

For build-only validation with Xcode 27.3, without booting or selecting a Simulator:

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodegen generate --quiet
xcodebuild build-for-testing -project TensorFold.xcodeproj -scheme TensorFold -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath build/ipad1/dd CODE_SIGNING_ALLOWED=NO
```
