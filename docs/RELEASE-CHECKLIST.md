# TensorFold Duo TestFlight release checklist

Use this before uploading the next TensorFold Duo TestFlight build and again during
device testing. This document is process only: it does not upload, sign, download
models, or call any external service.

## Build identity (must not change)

- Display name: **TF Duo**.
- Bundle id: `com.asifalfheim.tensorfold` (UI tests: `com.asifalfheim.tensorfold.uitests`).
- Icons, signing team/profiles and entitlements stay as on the shipping branch.
- `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `project.yml`. Confirm the
  build number is strictly higher than the last uploaded TestFlight build
  (Batch 5 was reported as `202612152314`; `project.yml` in this branch reads
  `202612151700`, so verify which value the release branch actually carries and
  bump it before archiving).
- No engine pin, bundle-id, display-name or signing change rides along in a docs-only
  or UI-only build unless it was reviewed separately.

## Automated checks before upload

Run on the Mac build host, not from this Linux worktree:

1. Root package tests (no model weights needed):
   ```sh
   swift test
   ```
   Covers `LayoutCore`, `MemoryCore`, `VoiceCore`, `ModelDownloadCore`, including
   layout selection, keyboard room, accessibility metrics, no-overlap checks, exact
   scroll restoration at unchanged text width, memory store and retrieval.
2. Xcode build-for-testing compiles the app, previews, Duo UI tests and iPad UI tests
   without launching a Simulator:
   ```sh
   xcodegen generate --quiet
   xcodebuild build-for-testing -project TensorFold.xcodeproj -scheme TensorFold \
     -configuration Debug -destination 'generic/platform=iOS Simulator' \
     -derivedDataPath build/release/dd CODE_SIGNING_ALLOWED=NO
   ```
3. If a Simulator is exclusively reserved on the Mac, run the posture, place and iPad
   UI suites via `scripts/ui_tests.sh` (see `UITests/README.md`). Never fold/rotate
   via `simctl`, `duoctl` or private HID; use `XCUIDevice.shared.hinge.angle` and
   `XCUIDevice.shared.orientation` only.
4. Confirm no debug-only `-tfUITesting` behavior can appear in Release
   (`TFUITesting.isOn` is `false` in Release), and that no test fixture, fake token or
   sample memory text ships in the app bundle.
5. Archive with the unchanged signing settings, verify the build number and bundle id
   in the archive, then upload through the normal release channel. Do not upload
   from an agent lane.

## Pre-upload feature checks

### Layouts

- Layout follows the live window size and hinge; there is no manual layout menu.
- Priority checks: unfolded Duo landscape 951 × 669, folded Duo portrait 466 × 678,
  then iPhone 16 Pro Max, then iPad 13-inch.
- Compact (including 320-point windows and folded Duo 466 × 678): status above chat,
  composer below, Assistant and Memory share the tab area.
- Portrait below workspace size (including 507 × 1032 and Duo 669 × 951): reading
  column, telemetry, composer, Assistant/Memory tabs.
- Full iPad portrait (1032 × 1376, 1024 × 1366): heading, centered reading column,
  bounded composer, lower model/Memory shelf; Assistant keeps Memory visible below.
- Full iPad landscape (1376 × 1032, 1366 × 1024): reading column and composer left,
  model/voice/Memory controls right; Assistant shows the Memory library on the right.
- Duo landscape 951 × 669: conversation and composer beside a 324-point controls/Memory
  rail. Half open with the vertical fold, the two become book pages either side.
- Tabletop (Duo 669 × 951 half open, horizontal fold): conversation above the fold,
  composer and controls/Memory below; keyboard-aware geometry keeps the fold clear.
  A flat iPad without a hinge never enters tabletop.
- Workspace geometry requires a 760-point short side and at least 760 available
  points across; keyboard height reduces available content, not the window.
- Full-size iPad orientations use a 720-point maximum transcript width, 20-point
  margins and identical message spacing; the composer aligns to the same column.
- Half-open layouts match the Duo's physical hinge: wide half-open is the landscape
  book split, tall half-open is tabletop.
- Heat, low-memory and voice notices appear as banners overlaying the chat; the
  transcript keeps its frame and reading place when a banner appears or is dismissed.
- No WebView; fully native SwiftUI.

### Place keeping

- Rotate, resize, fold and unfold with a conversation scrolled to a mid-thread message:
  the same message stays in place and remains hittable, including after a height-only
  resize or keyboard show/hide.
- Scroll restore restarts when text reflows during the restore; narrow windows allow
  small anchor drift, full-size iPad rotation keeps identical line breaks and exact
  offset.
- Typed draft survives every layout change exactly; prefilled draft puts the caret
  after the text when editing begins.
- Memory selection, an open unsaved memory editor, attached documents and presented
  sheets survive layout changes; Assistant/Memory stays in the same child position
  moving between tabs, shelf and rail.
- Back from Assistant to chat and back to the same postures keeps place and draft.
- Model, voice session and memory store are not recreated by rotation or resizing.

### Accessibility

- Dynamic Type at the largest sizes: shelf cards stack, landscape rail widens, banner
  stacks scroll when room is short, no clipped controls or overlapping regions.
- All interactive actions have at least 44-point targets; controls fit larger text.
- VoiceOver: labels for model status, memory and voice controls; transcript messages
  are readable and actions have hints; announcements fire for state changes.
- Reduce Motion: banner transitions fall back to opacity.
- Hardware keyboard: Command-Return sends, Command-N starts a new chat, Command-J
  opens/closes Assistant subject to enabled state.
- Contrast and focus order are sane in every layout orientation.

### Memory and Assistant

- Memory opens from the Assistant toolbar; pinned first, then most recent.
- Add, edit text/kind/pin, pin/unpin, delete row, export JSON through the system picker
  and delete-all with confirmation work; export warns that files may be private.
- Memory works offline with no account, cloud sync or network request; stored file is
  in Application Support, excluded from backups and uses complete file protection.
- Typed Assistant send retrieves up to four matching excerpts, ranked by distinct
  overlapping words then pin status and recency; unrelated memory has no effect.
- Chat reply Save to Memory opens an editable Result draft; nothing is stored until
  confirmed.
- Missing model: Assistant explains a local model is required and starts no download.
- Folding preserves drafts, scroll anchors and selected memory item.

### Memory / Voice notices and runtime behavior

- Heat warning appears when thermal state is serious/critical, can be dismissed until
  thermal state changes, and does not move the transcript.
- Low-memory warning appears with guidance to reduce expert cache; dismiss works.
- Voice microphone button is disabled until the chat phase is ready; voice notices
  appear at the bottom as banners and can be dismissed individually.
- No microphone or speech prompt occurs in a model-free or UI-testing state.
- Known runtime gaps to verify on real hardware before calling a build done: pixel-exact
  text selection/caret and scroll in a live window, VoiceOver interaction, hardware
  keyboard, real-model inference, microphone/speech behavior, and model download.
  Never download model weights as part of this checklist unless a tester explicitly
  chooses to do so on their device.

## Tester script (short)

Use a fresh install or keep one saved memory item and one short chat. Record pass/fail
and screenshots for anything that looks off. Do not upload or share model files.

### Duo — folded and unfolded

1. Folded portrait (466 × 678): open the app. Confirm compact layout, status above
   chat, composer below. Type a draft and leave the keyboard up; confirm the composer
   and chat stay visible.
2. Folded landscape: confirm compact layout still fits, controls are reachable and no
   text clips at large text sizes.
3. Unfold to open landscape (951 × 669): confirm the conversation and composer sit
   left, the controls/Memory rail right, and your draft is unchanged.
4. Half open wide with the vertical fold: confirm the book split (two pages either
   side of the fold) and that the same message stays in place.
5. Half open tall with the horizontal fold: confirm tabletop — conversation above the
   fold, composer/controls below, keyboard clear of the fold.
6. Return to open landscape: confirm the same conversation message is back at the same
   position and is hittable.
7. Open Assistant, select a Memory item, start editing, then fold/unfold: confirm the
   draft and selection survive.
8. Check banners: with a long chat scrolled mid-thread, trigger or observe a notice
   (heat/low memory/voice) and confirm it overlays without jumping the transcript.
9. Rotate once and confirm the half-open layouts still match the physical hinge.

### iPhone 16 Pro Max

1. Portrait: confirm compact/standard layout, status, chat and composer fit; keyboard
   does not hide the composer.
2. Scroll to a mid-thread message, type a draft, rotate to landscape and back:
   confirm draft is exact and the message returns in place.
3. Landscape: confirm no clipped controls and 44-point targets.
4. Open Assistant and Memory: confirm tabs work, add/edit/pin/delete and export/delete
   confirmation behave; return to chat with place preserved.
5. If a model is already installed, run one short typed turn and one Assistant query;
   do not download weights just for this check. Confirm phase label, stop button and
   missing-model guidance when no model is installed.
6. Check VoiceOver labels and largest Dynamic Type on composer, status and Memory rows.

### iPad 13-inch

1. Portrait (1032 × 1376 or 1024 × 1366): confirm heading, centered reading column
   with 720-point max width, bounded composer and lower model/Memory shelf; Assistant
   shows Memory below.
2. Landscape (1376 × 1032 or 1366 × 1024): confirm reading column/composer left and
   model/voice/Memory right; Assistant shows the Memory library on the right.
3. Rotate with a focused draft and a scrolled conversation: confirm place and draft
   survive and message spacing/margins stay identical.
4. Open Memory, select an item, start editing, rotate: confirm selection and unsaved
   editor survive.
5. Test stage/resize if available (e.g. 507 × 1032 narrow window): confirm tabs return
   and transcript width stays bounded.
6. Confirm a flat iPad never shows hinge/tabletop UI, and Command-Return, Command-N
   and Command-J behave with a hardware keyboard if attached.

## Release sign-off

- [ ] Build number verified and bumped on the release branch.
- [ ] `swift test` passes; build-for-testing succeeds; any run UI suites pass.
- [ ] Bundle id, display name, icons, signing unchanged.
- [ ] Duo folded/half-open/open, Pro Max and iPad script completed or known gaps
      recorded in the release notes.
- [ ] No secrets, fixtures or debug artifacts in the archive.
