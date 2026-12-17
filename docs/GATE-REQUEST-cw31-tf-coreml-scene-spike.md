# Mac gate request: cw31-tf-coreml-scene-spike

Branch `cw/tf-d17-coreml-scene-spike` (from `cw/tf-d16-ipad-live-scene` 1ca480f). Xcode 27.3, iOS 27.3 simulators.
No model is needed. **The app target has never been compiled** (Linux box): expect this to be its first build.

`xcodegen generate` now adds one remote Swift package, `apple/ml-stable-diffusion` 1.1.1 (code only), so package
resolution needs network access.

## Package tests

    swift test --package-path Packages/ChapterSceneCore

## New UI tests, `TensorFoldUITests/TensorFoldSceneReaderTests`

| Test | Simulator |
|---|---|
| `testSceneReaderKeepsPlaceAcrossDuoPostures` | iPhone Duo |
| `testSceneReaderDrawsAheadAndJumps` | any |
| `testSceneReaderWithoutAModelSaysSo` | any (no `SceneModel` folder installed) |
| `testProMaxRotationKeepsPlace` | iPhone Pro Max (skips elsewhere) |
| `testIPadRotationKeepsPlace` | iPad Pro 13-inch (skips elsewhere) |

    scripts/ui_tests.sh "<simulator>" build/uitests -only-testing:TensorFoldUITests/TensorFoldSceneReaderTests

Each posture attaches `scene-reader-<posture>`. In the shared matrix the posture named `.tabletop` is the 951x669
half-open window (reader: `book`) and `.book` is the 669x951 one (reader: `tabletop`).

## Regression

The main screen gained a leading toolbar button (`tf.scene.open`), and the shared anchored scroll view gained a
callback. Please run the whole `TensorFoldUITests` target on the Duo, and the iPad tests on the iPad.

## Also worth a Release build

The test double and demo chapter are inside `#if DEBUG`; a Release build confirms nothing outside refers to them.
