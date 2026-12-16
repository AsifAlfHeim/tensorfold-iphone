# TensorFold avatar first slice

Open Assistant, then tap the face button in the navigation bar. The text-bubble button returns to text Assistant.
Avatar mode shares the same conversation, draft, streaming/cancellation pipeline, saved Memory, and reading anchor.
The choice remains on when visiting Memory, leaving Assistant, or resizing the window; it is session state, not a
new persisted preference. Regular chat and text Assistant retain their existing behavior.

TensorFold's placeholder character is an original folded lantern made from SwiftUI paths, capsules, an ellipse,
and a small floating crown. No art, image generation, models, or WebView are involved. Idle breathing and blinking
use a paused-when-hidden/backgrounded timeline; Reduce Motion makes the character still. The per-turn personality
is curious, quietly playful, concise, and practical. It retains the existing bounded memory retrieval and quoted-data
instructions and does not change the user's visible message or save anything automatically.

## Automatic layouts

| Live window / posture | Presentation | Avatar arrangement |
| --- | --- | --- |
| Compact | Strip | One row above the transcript: small character, state, icon-only speech button. Assistant/Memory tabs remain. |
| Portrait | Stage | Centered character, state and labeled speech button above the transcript; up to 208 pt and at most 30% of the reading area. |
| Portrait workspace (both sides at least 760 pt) | Card | Character shares the lower shelf, to the left of Memory. The transcript frame is identical to text Assistant. |
| Landscape | Card | Character at the top of the companion rail, with Memory below; transcript width is unchanged. |
| Tabletop | Standing | Tall figure standing on the fold, beside the transcript on the upright half; composer and Memory on the deck. |

Any layout whose stage is shorter than 188 pt uses the strip. A stage under 56 pt is not shown and takes no room.

The existing window/hinge resolver selects the layout and `TFAvatarPresentation` selects the presentation from the
space that results; there is no layout menu. A flat iPad uses compact, portrait, or landscape according to its window.
Tabletop still requires a half-open hinge and a tall window, and shows the avatar only if the upright half is at least 480 pt wide. That
is decided by width alone, so opening the keyboard does not change the transcript's line breaks. Conversation and
composer remain the first two children of one Layout; the avatar is a stable third child. Avatar mode does not replace
or recreate the transcript. The pre-existing Duo layouts remain unchanged when avatar mode is off.

The existing scroll keeper restores a message ID and a length-adjusted fraction within its row. At unchanged text
width it restores the same offset; narrow-window reflow is still a fractional row anchor, not a character-level text
anchor. Full-size 13-inch iPad avatar portrait/landscape preserve the same 720-point transcript maximum width.
Runtime pixel-exact selection, caret, and scrolling across actual window changes remain to be verified.

## Local speech

Speech is explicit: tap **Read reply** for the latest completed assistant message, or **Stop speech** to stop.
It does not automatically read streamed replies or open a microphone. Only an already enumerated standard Apple
voice matching the detected reply language is used. There is no language/default-voice constructor fallback,
custom voice provider, Personal Voice permission, download flow, or capture path. If no suitable voice exists, or
speech fails to start, the stage explains that the text remains available.

Apple documents [speechVoices()](https://developer.apple.com/documentation/avfaudio/avspeechsynthesisvoice/speechvoices())
as enumerating available voices on the device, and [speech synthesis](https://developer.apple.com/documentation/avfoundation/speech-synthesis)
as occurring on device. This slice additionally restricts playback to standard Apple voices.

The mouth opens only after the synthesizer's didStart callback, never merely because text is generating or queued.
An utterance identity prevents late callbacks from restarting animation after cancellation. Completion, cancellation,
new generation/chat, exiting avatar/Assistant, backgrounding, and audio interruption stop playback. Resize and
rotation do not recreate the app-owned speech controller. Existing regular-chat voice behavior is unchanged.

A failure notice belongs to the read that failed: stopping, a new read, a new generation or chat, leaving avatar mode
or Assistant, and backgrounding all clear it. The controller deactivates only an audio session it activated. If
deactivation fails because audio is still winding down, it retries (on the synthesizer's callback and on a short
timer), and it backs off if voice chat has reconfigured the session in the meantime.

## Verification

Host tests exercise all four avatar geometries through tiny windows, keyboard room, large drafts, and accessibility
metrics, the workspace threshold, presentation selection, and the scroll keeper's reading place across avatar layout
changes. They cover speech notice transitions and audio-session release/retry logic with fakes. They also check that
personality composition preserves the original user text and retrieved memory IDs.
The existing layout/place, Memory, voice, and synthetic downloader regression suites remain applicable.

Avatar UI tests cover iPad rotation, reading offset, focused drafts, mode retention, and the Duo posture/Memory
matrix. They are compiled with the app using unsigned generic Simulator build-for-testing. No Simulator is booted
or used to execute them in this lane. SwiftUI previews cover compact, portrait, landscape, tabletop, and AX3.
Real-model responses, visual animation, installed-voice audio, interruption handling, VoiceOver, and interactive
window resizing require subsequent runtime verification. No models are downloaded for these checks.
