# TensorFold on iPad

The native SwiftUI app targets iPhone and iPad. iPad supports portrait, upside-down portrait, and both landscape
orientations, with no full-screen requirement. The app uses the current window, including keyboard-covered space,
not a device model, screen orientation flag, size class, or user-selected layout. There is no WebView.

## Layouts

| Window | Arrangement |
| --- | --- |
| Compact, including 320-point iPad windows and the 466 × 678 Duo cover | Status above chat, composer below; Assistant and Memory tabs share the available space. |
| Portrait below workspace size, including 507 × 1032 and Duo 669 × 951 | Reading column, telemetry, composer; Assistant and Memory tabs. |
| Full iPad portrait, 1032 × 1376 or 1024 × 1366 | Heading and centered reading column, bounded composer, lower model/Memory shelf. Assistant keeps Memory visible in the lower pane. |
| Full iPad landscape, 1376 × 1032 or 1366 × 1024 | Reading column and composer on the left, model/voice/Memory controls on the right. In Assistant, the right pane is the live Memory library. |
| Duo landscape, 951 × 669 | Existing conversation and composer beside the 324-point controls/Memory rail. Half open, the two become book pages on either side of the vertical fold. |
| Tabletop, tall half-open window (Duo 669 × 951) | Conversation above the physical fold, composer and controls or Memory below it. Keyboard-aware geometry keeps the fold clear. A flat iPad has no hinge and does not enter this posture. |

The hinge never picks a layout by itself; `TFLayoutResolver` combines the settled posture (closed, half open, open)
with the live window. A window with a long side under 740 points or a width under 344 is compact, as is a closed phone
whose window short side is under 600. A half-open window taller than wide is tabletop, because the Duo's fold then runs
left to right; a half-open window wider than tall is landscape, with the fold as the gutter of a book. Everything else
follows the window's shape. 24 points of size slack and 6% of squareness slack stop a resizing window from flickering.
An iPad reports no hinge. In a DEBUG build, the environment variables `TF_HINGE_POSTURE` (`closed`, `halfOpen`, `open`)
and `TF_LAYOUT` (`compact`, `portrait`, `landscape`, `tabletop`) force either input; release builds have neither.

Workspace geometry starts at a 760-point window short side and at least 760 available points across. Keyboard
height reduces available content, not the window used to select the layout. The portrait shelf yields before
the composer and can scroll. At XXL and above, shelf cards stack and the landscape rail widens. Actions have
44-point minimum targets. The 320-point boundary enters compact even when resizing from a larger window.

Both full-size iPad orientations use a 720-point maximum transcript width, 20-point margins, and identical
message spacing. The composer aligns to the same bounded column. Command-Return sends, Command-N starts a
new chat, and Command-J opens or closes Assistant, subject to the existing enabled states.

## Keeping the place

Conversation and composer retain their positions in the same SwiftUI `Layout` child list. Memory remains in
the same child position when moving from tabs to shelf to rail. App-owned state retains drafts, reading anchors,
selected memory, attached documents, and presented sheets. The Memory library holds the open editor and its unsaved draft.
The model, voice session, and memory store are never recreated by rotation or resizing.

The scroll keeper now restores after a height-only resize as well as text reflow. This fixes the case where a
taller window clamps a near-end reading offset and shrinking it again fails to return. Full-size iPad rotation
keeps identical line breaks, allowing exact offset restoration. When text actually reflows in a narrow window,
the inherited anchor is a message ID plus a length-adjusted fraction within the row; it is not a character-level
TextKit anchor. Its existing regression test allows two lines during reflow and checks return-to-original offset.
Pixel-exact text selection/caret and scroll behavior in a live iPad window still need runtime verification.

## Validation and limits

Pure Swift tests cover both 13-inch sizes, continuous resizing, keyboard room, accessibility metrics, no
overlapping regions, exact offset restoration at unchanged text width, and the existing Duo geometry. The
Memory store and Assistant retrieval tests remain in the same local test suite.

The Xcode 27.3 unsigned generic iOS Simulator `build-for-testing` compiles the app, previews, existing Duo UI
tests, and new iPad UI tests without launching a Simulator. The local Simulator-only C header removes the need
for another engine checkout during this build; hardware still imports the vendor engine header and library.
Signing settings and entitlements are unchanged.

No simulator was booted, erased, deleted, or used to run tests in this lane. No physical-device execution, live
window-manager resizing, screenshot review, VoiceOver interaction, hardware-keyboard use, real-model inference,
microphone/speech behavior, or model download was verified. Preview fixtures use only in-memory sample notes.

The optional native Assistant avatar is described in [AVATAR.md](AVATAR.md).
