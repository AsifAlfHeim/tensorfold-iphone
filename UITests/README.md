# TensorFold UI tests

Target `TensorFoldUITests` (project.yml), run by the `TensorFold` scheme's test action. Model-free: they run in the
iOS Simulator.

```sh
QWEN_REPO=<engine checkout> scripts/ui_tests.sh "<Duo simulator name or UDID>"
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
- Two invisible readouts, only in this mode: `tf.layout` (value: `compact`, `portrait`, `landscape`, `tabletop`, the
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
- The bridging header still includes `tfqwen4.h`, so a Simulator build needs the header (not the library) in
  `vendor/ios/`. `scripts/ui_tests.sh` copies it from `QWEN_REPO`.

## Postures (`TensorFoldPostureTests`, one test per row)

Locked protocol (HANDBOOK, 15 Dec 2026): `XCUIDevice.shared.hinge.angle` in radians, then
`XCUIDevice.shared.orientation`, 1.5 s pause after each, then assert `app.windows.firstMatch.frame` (2 pt tolerance),
`tf.hinge`, `tf.layout`, screenshot. Never simctl fold/rotate, duoctl or private HID. Each test ends closed, upright.

| Test | Hinge | Orientation | Window | tf.hinge | tf.layout |
|---|---|---|---|---|---|
| closed-portrait | 0 | portrait | 466 x 678 | 1@0 | compact |
| closed-landscape | 0 | landscapeLeft | 678 x 466 | 1@0 | compact |
| tabletop | pi/2 | portrait | 951 x 669 | 2@1 | landscape |
| book | pi/2 | landscapeLeft | 669 x 951 | 2@1 | tabletop |
| open-landscape | pi | portrait | 951 x 669 | 3@3 | landscape |
| open-portrait | pi | landscapeLeft | 669 x 951 | 3@3 | portrait |

Layouts follow the UX-LAYOUTS.md table and `TFLayoutResolver`: a half-open phone on its side (951 x 669, the
"tabletop" posture) gets the landscape layout with its divider on the fold; the tabletop layout belongs to the
half-open phone held upright (669 x 951, "book"). Folded landscape (678 x 466) was not in the measured protocol run of
15 Dec; an older handbook note says the cover window stayed 466 x 678 there. If `testClosedLandscape` fails on the
window size, that is the simulator, not the app.

Hinge API use is behind `#available(iOS 27.3, *)` (XCUIHinge is new in Xcode 27.3). Without a hinge
(`XCUIDevice.shared.hinge == nil`) or before iOS 27.3 the tests throw `XCTSkip`.

## Place (`TensorFoldPlaceTests`)

Open landscape; type into the composer; drag message "Demo 20" to a quarter of the way down the visible conversation;
then folded portrait -> tabletop -> open landscape. After each change: window size and layout as in the table,
"Demo 20" still hittable, composer value exactly as typed.

## Checked here, not run

No Mac on the box. App sources: `sdk-check.sh` against the iOS 27.2 SDK, debug and release, 0 errors (same 6 warnings
as tf2/base). UI tests: parsed, and type-checked against a minimal XCTest stand-in that has only the APIs used here
(the box has no XCTest); XCUIHinge/`XCUIDevice.hinge` signatures are taken from the working probe test of 15 Dec
(`h.angle = CGFloat(angle)`, `hinge` optional). First real run: on the Mac with the command above.
