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
- Add `-tfUIDemoBanners` to seed the heat, low-memory, and zero-volume notices without changing system settings.
- Add `-tfUIDemoScreen empty`, `-tfUIDemoScreen downloading` or `-tfUIDemoScreen stalled` to open those states directly.
  Download fixtures use bundled manifest metadata and fixed progress. Demo mode creates no background download sessions.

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
| tabletop | pi/2 | portrait | 951 x 669 | 2@1 | landscape |
| book | pi/2 | landscapeLeft | 669 x 951 | 2@1 | tabletop |
| open-landscape | pi | portrait | 951 x 669 | 3@3 | landscape |
| open-portrait | pi | landscapeLeft | 669 x 951 | 3@3 | portrait |

The inner display's fold crosses the long side of the window. The wide half-open window has a vertical fold and uses the
landscape arrangement with a book split. The tall half-open window has a horizontal fold and uses tabletop.
The test and attachment names use the locked posture labels above.
`testBothHalfOpenPostures` visits both in one launch and attaches `halfopen-tabletop-951x669` and `halfopen-book-669x951`.

Hinge API use is behind `#available(iOS 27.3, *)` (XCUIHinge is new in Xcode 27.3). Without a hinge
(`XCUIDevice.shared.hinge == nil`) or before iOS 27.3 the tests throw `XCTSkip`.

## Floating banners (`TensorFoldBannerTests`)

One test per row of the locked Duo matrix. Each checks the window and hinge readouts, captures all three banners in
`banners-<posture>`, and taps each close button. The transcript frame must match before and after every dismissal,
and dismissing one banner must keep the others visible.

## Place (`TensorFoldPlaceTests`)

On the cover screen, drag "Demo 20" toward the top of the conversation, type into the composer, and select the final word
through the `tf.composer.selectLastWord` control (Shift–Left key events need a hardware keyboard). The control and the
`tf.composer.selection` readout (`location+length:text`, UTF-16) exist only with `-tfUISelectionProbe`. The selection is
asserted before the first fold and again in every posture, so a failure names the step that lost it. Visit all
six postures and return to the cover. Check the window, layout, hinge, visible message, unchanged draft, reading offsets
on both displays, and that typing replaces the selected word on return.

`TensorFoldAssistantLayoutTests.testOpenMemoryEditorAndSelectionSurviveFolding` keeps a Memory sheet open while moving
between the cover, inner display and both half-open orientations. It checks the editor’s `tf.editor.hinge` readout, the
unsaved text, and the selected row and its reading offset after Cancel. Attachments are named `memory-editor-<step>-<posture>`.

## Empty chat and downloads (`TensorFoldStateTests`)

Capture `state-empty-chat`, `state-downloading`, `state-stalled` and the corresponding Download Options screens.
The transfer tests check that the saved progress and Pause are available, including while waiting for data.

## Non-folding iPhone (`TensorFoldPhoneOrientationTests`)

Two tests cover portrait and landscape with no hinge, checking the window, layout, conversation and composer.

## iPad (`TensorFoldIPadTests`)

Four tests cover the 13-inch 1032 × 1376 and 1024 × 1366 window sizes: all four orientations, the portrait shelf
and landscape rail, conversation position with a focused draft, and Memory selection plus an unsaved editor
through rotation or after reopening Assistant. Other devices skip these tests. Run them with the simulator gate.

For build-only validation with Xcode 27.3, without booting or selecting a Simulator:

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodegen generate --quiet
xcodebuild build-for-testing -project TensorFold.xcodeproj -scheme TensorFold -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath build/ipad1/dd CODE_SIGNING_ALLOWED=NO
```
