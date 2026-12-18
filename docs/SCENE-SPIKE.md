# Chapter-to-Scene Reader: spike notes (cw31, 17 Dec 2026)

Goal: import a book chapter, and have real illustrations drawn on the device ahead of the reader, on the iPhone Duo
and the M4 iPad Pro. Pictures come from a diffusion model or there is no picture: no placeholders.

**State of this spike:** the slice is wired end to end, but no picture has been generated yet. No model has been
downloaded, the app target has not been built with Xcode (parse-checked only), and nothing has run on a device.

## Pipeline

Apple's [ml-stable-diffusion](https://github.com/apple/ml-stable-diffusion) Swift package (tag 1.1.1, MIT, code only,
no third-party runtime dependency) with **Stable Diffusion 1.5, 6-bit palettized, `split_einsum_v2`, compiled**.

| | |
|---|---|
| Size on disk | 1.57 GB ([repo folder](https://huggingface.co/apple/coreml-stable-diffusion-v1-5-palettized/tree/main/split_einsum_v2/compiled)) |
| Output | 512 x 512, 20 steps of DPM-Solver++, guidance 7.5 |
| Compute units | `.cpuAndNeuralEngine` (no GPU, see Background) |
| Memory mode | `reduceMemory: true`, which Apple's README says to use on iOS |
| Peak RAM | Apple's README FAQ puts it at over 2 GB, depending on compute units; not measured here |
| Safety checker | included in the model folder and required by the app |
| Entitlement | `com.apple.developer.kernel.increased-memory-limit`, already in `Resources/TensorFold.entitlements` |

### Seconds per picture

Apple's published figures ([README](https://github.com/apple/ml-stable-diffusion#-image-generation-with-diffusion-models)):
SD **2.1 base**, 512 x 512, 20 steps, CPU + Neural Engine, iOS 17 betas, August 2023.

| Device | End to end |
|---|---|
| iPhone 13 (memory-saving mode) | 10.8 s |
| iPhone 14 Pro Max (A16) | 7.9 s |
| iPad Pro M2 | 7.0 s |

**No published figure was found for A19 or M4.** Expecting about 5 to 10 s per picture on both is an estimate from
the older chips, for a model of about the same UNet size. The first load also compiles for the Neural Engine and takes
much longer. Measure both before relying on any of this.

### Alternatives considered

- **SD 2.1 base palettized:** 1.14 GB and the model Apple benchmarks, but its folder has no safety checker. Pictures
  come from whatever book is imported, so 1.5 is the pick.
- **SDXL / SDXL-Turbo:** several times the memory and weights next to an app that also hosts a language model; the
  package's schedulers (PNDM, DPM-Solver++) are not the few-step sampler Turbo is built for; Stability's own license.
- **MLX Swift diffusion:** runs on the GPU. iOS does not let a background app submit GPU work on iPhone, which rules
  out drawing in the background.

## Background drawing

- `BGProcessingTask` `com.asifalfheim.tensorfold.scene-render`: draws the rest of the current chapter when iOS
  chooses to run it. Scheduling is at the system's discretion; it is not a promise of "ready by morning".
- On leaving the app mid-picture, `beginBackgroundTask` buys about half a minute to finish it.
- `BGContinuedProcessingTask` is not used: developers report background GPU access is unavailable on iPhone
  ([forum](https://developer.apple.com/forums/thread/816774)).
- Not verified: that Core ML keeps using the Neural Engine at full speed in the background. One developer reports a
  4 to 5 times slowdown for CPU and Neural Engine work under continued processing
  ([forum](https://developer.apple.com/forums/thread/807957)). Needs a device test.

Guards (`SceneRenderGuard`): pause at `serious` thermal state; look ahead one scene only when `fair` or in Low Power
Mode; pause below 15 % battery (30 % in the background) off the charger; pause if under 1.5 GB is free before loading.

## Memory beside the chat model

The chat model and the image model cannot comfortably both be resident. While the reader is open with a scene model
installed, an idle chat model is unloaded and it reloads when the reader closes. While a reply is streaming or the
chat model is loading, drawing waits.

## Design

| Part | Where |
|---|---|
| Import (paste, `.txt`, `.epub`), beats, prompts, queue, cache, guards, layout math | `Packages/ChapterSceneCore` |
| Core ML pipeline, background task, listen mode, reader UI | `Sources/Story` |

- **Beats:** break at scene separators, otherwise about 180 words (at most 320). Id = position + hash of the words.
- **Prompts:** a heuristic, not a language model: style words first (CLIP reads 77 tokens), then the most picturable
  sentence, then notes for up to two characters present. Each scene's seed is the chapter-and-style seed plus its scene number.
- **Queue:** the scene being read, then four ahead, then one behind. A jump cancels the picture in hand unless it is
  also the most urgent at the new place.
- **Cache:** `chapter hash / model-style-notes / beat id`; 500 MB, other chapters trimmed first.
- **Layout:** from the live window and hinge only. Stacked, side by side, book (split at width / 2) or tabletop
  (split at height / 2). The two panes are the same views in all four, and the text uses the app's anchored scroll
  view, so the place survives.
- **Styles** (watercolor, ink, painterly) are per chapter. **Listen** reads aloud with `AVSpeechSynthesizer` and the
  scene follows paragraph by paragraph.

## Known limits

- Character consistency is words only (the notes); each scene has its own seed. Faces and clothes will drift between scenes.
- The prompt heuristic is English-only and will sometimes pick a dull or abstract sentence.
- SD 1.5 at 512 px is soft on a 13-inch screen. No upscaling yet.
- EPUB: chapters are spine documents with 40 words or more; some books split one chapter over several.
- Stage Manager window sizes are covered by layout unit tests only.

## Next

1. Approve the model download ([SCENE-MODEL-SETUP.md](SCENE-MODEL-SETUP.md)).
2. Mac gate ([GATE-REQUEST](GATE-REQUEST-cw31-tf-coreml-scene-spike.md)): first real compile of the app target.
3. Device test on Duo and M4: seconds per picture, peak memory, a background run, and whether the pictures are good
   enough to continue.
