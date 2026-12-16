# TensorFold Duo — draft release copy for the next TestFlight build

Draft notes based on the repository at `origin/tf2/half-fold-swap` (`359ea0b`) and the docs in `docs/`
(`IPAD.md`, `AVATAR.md`, `MEMORY-ASSISTANT.md`). Friendly, plain wording. Items that are still being
verified or are in progress are marked **pending confirmation** so they are not promised before the
build is checked.

## TestFlight — What to Test

```
Thanks for testing TensorFold Duo! A few things to try in this build:

1. Half-fold layouts
Open the Duo half-way in both directions. A wide half-open window (951 x 669) is now the book: the conversation and the controls sit on two pages either side of the vertical fold. A tall half-open window (669 x 951) is now tabletop: the conversation stays above the physical fold, with the composer and controls below it. Layouts follow the live window and hinge — there is no layout menu. Try folding and unfolding slowly, and check the controls stay centered on their page. (Fold and window changes on real hardware: pending confirmation.)

2. Notices as banners
Heat, memory and voice notices now appear as small banners over the chat instead of pushing the conversation around: device notices at the top, voice notices above the composer. Tap the close button to dismiss one. A dismissed heat notice stays hidden until the thermal state changes. Please check VoiceOver reads each banner when it appears. (VoiceOver announcement: pending confirmation.)

3. Avatar in Assistant
Open Assistant, then tap the face button in the navigation bar to switch to the TensorFold avatar. Tap "Read reply" to hear the latest completed answer read aloud with an installed Apple voice, and "Stop speech" to stop. The character's mouth moves only once speech actually starts. Switching modes keeps your conversation and draft. Try it in compact, portrait, landscape and tabletop windows and fold while it's open. (Spoken audio and animation on device: pending confirmation.)

4. Memory and Assistant
Open Assistant from the chat toolbar to view and edit saved Memory, add notes, pin items, or export a JSON copy or clear all items. Save a reply to Memory from its Save to Memory action and edit it before saving. Memory is stored on this device and works offline. Ask a question that uses a saved note and see whether the reply makes use of it — keyword matching can miss different wording for the same idea. (Real-model replies: pending confirmation.)

5. Keeping your place on iPad
Rotate or resize the window while reading, editing a draft, or switching between Assistant and Memory. Your reading position and draft should stay put. If a prefilled draft appears in the composer, tapping it should put the caret at the end so typing continues after the text.

Please report anything that jumps, overlaps the fold, or fails to come back to where you were.
```

## What's New

```
TensorFold Duo gets a new look and smarter help on iPad and Duo.

• Half-fold layouts now match the Duo's hinge: a wide half-open window shows book pages either side of the fold, and a tall one puts the conversation above the fold with the composer below.
• Heat, memory and voice notices appear as dismissible banners over the chat, so the conversation no longer shifts while you read.
• Assistant can now appear as TensorFold's folded-lantern character, with a "Read reply" button that speaks the latest answer using an installed Apple voice. The avatar adapts to compact, portrait, landscape and tabletop windows.
• Memory keeps notes and preferences on this device, works offline, and can be edited, pinned, exported or cleared. Save a reply to Memory and Assistant can refer back to it in later questions.
• TensorFold adapts to your window on iPad as well as Duo, preserving your reading place, drafts and selected memory when you rotate, resize or fold.
```

## Pending confirmation before publishing

- **Runtime layout and place keeping on hardware:** live window resizing, rotation, fold-to-tabletop
  reading-place restoration, pixel-exact caret/selection and scroll behaviour, and tabletop hinge/posture
  checks still need a build run on hardware. `docs/IPAD.md` and `docs/AVATAR.md` record these as not yet
  verified in the docs-only lanes.
- **Avatar speech and animation:** installed-voice audio, interruption handling, mouth animation after
  `didStart`, and VoiceOver on banners have not been exercised at runtime (`docs/AVATAR.md`).
- **Real-model Assistant replies and Memory retrieval:** only pure Swift and synthetic tests back the
  current slice; no model weights are downloaded for verification (`docs/MEMORY-ASSISTANT.md`).
- **Half-open posture orientation:** the wide/tall mapping was swapped in `a035f87` to match the physical
  hinge; UI posture tests and screenshots are compiled but not run in these lanes. Confirm on a Duo.
- **In-progress features from parallel lanes** (not included in the copy above): anything still being
  implemented or verified on other branches should be added or removed once confirmed.

## Notes on limits

- TestFlight "What to Test" accepts up to 4,000 characters; the draft above is about 2,440 characters.
- App Store "What's New" accepts up to 4,000 characters; the draft above is about 960 characters.
- Check exact counts in App Store Connect after any wording change.
