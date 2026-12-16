# TensorFold Duo — TestFlight notes for the next build

Plain-language release copy for the next TF Duo TestFlight build from base
`tf2/half-fold-swap` @ `359ea0b` (Batch 5, build 202612152314). It combines the
draft release copy and the release checklist with what the d16 review and test
reports say is actually in this base. Items that still need a check on real
hardware are marked **check on device**.

## What's New (App Store / TestFlight description)

TensorFold Duo gets a new look and smarter help on iPad and Duo.

- Half-fold layouts now match the Duo's hinge: a wide half-open window shows book pages either side of the fold, and a tall one puts the conversation above the fold with the composer below.
- Heat, memory and voice notices appear as dismissible banners over the chat, so the conversation no longer shifts while you read.
- Assistant can now appear as TensorFold's folded-lantern character, with a "Read reply" button that speaks the latest answer using an installed Apple voice. The avatar adapts to compact, portrait, landscape and tabletop windows.
- Memory keeps notes and preferences on this device, works offline, and can be edited, pinned, exported or cleared. Save a reply to Memory and Assistant can refer back to it in later questions.
- TensorFold adapts to your window on iPad as well as Duo, preserving your reading place, drafts and selected memory when you rotate, resize or fold.

## What to Test (TestFlight notes)

Thanks for testing TensorFold Duo! A few things to try in this build:

1. **Half-fold layouts.** Open the Duo half-way in both directions. A wide half-open window (951 x 669) is the book: the conversation and the controls sit on two pages either side of the vertical fold. A tall half-open window (669 x 951) is tabletop: the conversation stays above the physical fold, with the composer and controls below it. Layouts follow the live window and hinge — there is no layout menu. Try folding and unfolding slowly, and check the controls stay centred on their page. *Check on device:* fold and window changes on real hardware, and that the wide/tall mapping matches the physical hinge.

2. **Notices as banners.** Heat, memory and voice notices now appear as small banners over the chat instead of pushing the conversation around: device notices at the top, voice notices above the composer. Tap the close button to dismiss one. A dismissed heat notice stays hidden until the thermal state changes. *Check on device:* that VoiceOver reads each banner when it appears, and that the banner does not block scrolling in the chat underneath.

3. **Avatar in Assistant.** Open Assistant, then tap the face button in the navigation bar to switch to the TensorFold avatar. Tap "Read reply" to hear the latest completed answer read aloud with an installed Apple voice, and "Stop speech" to stop. The character's mouth moves only once speech actually starts. Switching modes keeps your conversation and draft. Try it in compact, portrait, landscape and tabletop windows and fold while it's open. *Check on device:* spoken audio, interruption handling and the mouth animation.

4. **Memory and Assistant.** Open Assistant from the chat toolbar to view and edit saved Memory, add notes, pin items, or export a JSON copy or clear all items. Save a reply to Memory from its Save to Memory action and edit it before saving. Memory is stored on this device and works offline. Ask a question that uses a saved note and see whether the reply makes use of it — keyword matching can miss different wording for the same idea. *Check on device:* real-model replies and Memory retrieval.

5. **Keeping your place on iPad.** Rotate or resize the window while reading, editing a draft, or switching between Assistant and Memory. Your reading position and draft should stay put. If a prefilled draft appears in the composer, tapping it should put the caret at the end so typing continues after the text. *Check on device:* pixel-exact caret, selection and scroll behaviour in a live window.

Please report anything that jumps, overlaps the fold, or fails to come back to where you were.

## What landed in this base (d16 reports vs commits)

Landed on `tf2/half-fold-swap` @ `359ea0b` (newest first):

- `359ea0b` Heat, memory and voice notices show as banners over the chat (overlay; transcript frame kept).
- `a035f87` Swapped the two half-open layouts to match the Duo's physical hinge (wide half-open = book, tall = tabletop).
- `70681ab` A scroll restore restarts if text reflows while it is running.
- `e8f8320` Editing a prefilled draft puts the caret after the text.
- Earlier in the same base: native iPad workspace and place keeping, the native TensorFold avatar with adaptive layouts and local speech, and the Memory/Assistant store and prompt core (`docs/IPAD.md`, `docs/AVATAR.md`, `docs/MEMORY-ASSISTANT.md`).

Prepared on separate d16 branches (not merged into this base at `359ea0b`):

- `ds/d16-tf-layoutcore-boundary-tests` `60981a6`: 27 new LayoutCore boundary tests (thresholds, iPad splits, avatar/tabletop geometry) — full LayoutCore suite 114 tests, 0 failures via a Linux harness.
- `ds/d16-tf-memory-tests` `aa2be9c`: 12 new MemoryCore hardening tests — 25 tests, 0 failures in an isolated package.
- `ds/d16-tf-voice-tests` `1e10029`: 35 SentenceChunker edge-case and 23 speech lifecycle tests — 77 VoiceCore tests, 0 failures in an isolated package.
- `ds/d16-tf-release-checklist` `2dabf71`: `docs/RELEASE-CHECKLIST.md` (pre-upload checks, per-device tester script).
- `ds/d16-tf-whatsnew` `6d1d9b3`: first draft of the What's New / What to Test copy.
- `ds/d16-tf-uitest-proposals` `fb9f9b6`: proposed Duo posture/place, Pro Max and iPad 13-inch UI tests (`docs/proposals/D16-UITEST-PROPOSALS.md`).

## Known gaps and checks before upload

- **Build number:** `project.yml:32` has `CURRENT_PROJECT_VERSION: "202612151700"`, but Batch 5 was reported as `202612152314`. Bump or confirm the build number on the release branch before archiving.
- **Mac/device verification:** the Linux box cannot run the root `swift test` (the unrelated `ModelDownloadCore` target needs `CryptoKit`) or Xcode. Run the root tests, build-for-testing and the UI suites on the Mac before uploading.
- **Accessibility hit-testing (open finding, not fixed in base):** `Sources/UI/TFLayoutHost.swift:164-168` `paneVisible` and the roots in `TFAvatarStage.swift:80-81`, `TFWorkspaceViews.swift:52-53` and `TFMemoryScreen.swift:75-76` apply `.accessibilityHidden(false)` to whole containers, the same pattern that failed the dual-device gate on iOS 27.3. Check the five UI test classes on the Mac Duo/iPad simulator.
- **Reduce Motion (open finding, not fixed in base):** the copy-steps disclosure in `Sources/UI/TFFirstRunCard.swift:327` still animates with Reduce Motion on.
- **Layout nit (pinned by tests, not fixed):** in `Sources/Layout/TFLayoutPlan.swift:168-175`, a very short tabletop window (< 56 pt chat height) skips the avatar but still shifts the conversation.
- **Still to verify on hardware:** VoiceOver on banners, Dynamic Type at the largest sizes, hardware keyboard shortcuts, microphone/speech behaviour, real-model inference and model download. Never download model weights just to run this checklist unless you choose to on your device.

## Tester script

Use a fresh install or keep one saved memory item and one short chat. Record pass/fail and screenshots for anything that looks off. Do not upload or share model files.

### Duo — folded, unfolded and half-fold

1. Folded portrait (466 x 678): confirm compact layout, status above chat, composer below; type a draft with the keyboard up.
2. Folded landscape: controls reachable, no clipped text at large text sizes.
3. Unfold to open landscape (951 x 669): chat and composer left, controls/Memory rail right, draft unchanged.
4. Half open wide with the vertical fold: book split either side of the fold, same message stays in place.
5. Half open tall with the horizontal fold: tabletop — chat above the fold, composer/controls below, keyboard clear of the fold.
6. Return to open landscape: same message back in place and tappable.
7. Open Assistant, select a Memory item, start editing, then fold/unfold: draft and selection survive.
8. With a long chat scrolled mid-thread, show and dismiss a notice: it overlays without jumping the transcript.
9. Rotate once and confirm the half-open layouts still match the physical hinge.

### iPhone 16 Pro Max

1. Portrait: compact/standard layout fits; the keyboard does not hide the composer.
2. Scroll mid-thread, type a draft, rotate to landscape and back: draft exact, message back in place.
3. Landscape: no clipped controls and 44-point tap targets.
4. Assistant and Memory: tabs, add/edit/pin/delete, export and delete-all confirmation work; chat place is kept.
5. If a model is already installed, run one short typed turn and one Assistant query; confirm missing-model guidance when none is installed.
6. Check VoiceOver labels and largest Dynamic Type on composer, status and Memory rows.

### iPad 13-inch

1. Portrait (1032 x 1376 or 1024 x 1366): heading, centred reading column (720-point max), bounded composer, lower model/Memory shelf; Assistant shows Memory below.
2. Landscape (1376 x 1032 or 1366 x 1024): reading column/composer left, model/voice/Memory right; Assistant shows the Memory library on the right.
3. Rotate with a focused draft and a scrolled chat: place and draft survive, message spacing and margins stay identical.
4. Open Memory, select an item, start editing, rotate: selection and unsaved editor survive.
5. Narrow window/stage (e.g. 507 x 1032): tabs return and transcript width stays bounded.
6. Confirm a flat iPad never shows hinge/tabletop UI; test Command-Return, Command-N and Command-J with a hardware keyboard if attached.

## Limits

- TestFlight "What to Test" accepts up to 4,000 characters; the draft above is about 2,500 characters.
- App Store "What's New" accepts up to 4,000 characters; the draft above is about 1,000 characters.
- Check the exact counts in App Store Connect after any wording change.
- Process only: this file does not upload, sign, download models, or call any external service. See `docs/RELEASE-CHECKLIST.md` on `ds/d16-tf-release-checklist` for the full pre-upload checklist.
