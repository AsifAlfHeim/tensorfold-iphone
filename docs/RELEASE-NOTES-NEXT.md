# Next TestFlight build

## cw16-tf-polish3

- Folding, unfolding and rotating keep your reading position, chat draft and selected Memory item. An open Memory editor keeps unsaved text.
- The chat and composer align across phone and iPad layouts. Cards and controls make more room at larger text sizes.
- The empty chat shows prompts to get started. Downloads show when they’re waiting for data, with progress and controls still visible.
- VoiceOver reads who sent each message and reports download progress. The Assistant avatar stays still with Reduce Motion.

## cw19-b5-tf-place-fold-caret-gatefail

- Selecting text in the message box with a long press now stays selected. Before, a selection made right as the keyboard opened could snap back to a plain cursor.

## cw17-tfdd-followup

- Buttons in the chat, Memory and Assistant panes are exposed to iOS more reliably, which fixes controls that could stop responding to VoiceOver and other accessibility tools on iOS 27.3.
- In tabletop with the avatar on, a window too short to show the character now gives the conversation its full width instead of leaving an empty column.
- "Or copy it in from a computer" opens without animation when Reduce Motion is on.
- The send, stop and attached-file icons grow with larger text sizes.

## cw20-b5-tf-dual-device-fix3

- No change to the app itself in this build: it fixes the automated iPad rotation test, which could stop the whole test run instead of reporting a normal failure. The test still checks that the selected Memory and an unsaved Memory edit survive rotating the iPad.

## cx25-biz2-b5-tf-ipad-live-scene

- When the Duo speaks through an iPad, Live Scene illustrates the reply as it arrives. The iPad’s on-device model directs the scene when available, with offline scenes available on every supported iPad.
- Switch between Live Scene and Lantern Avatar without losing your captions. Reduce Motion keeps each scene still, and the stage remembers your place when you rotate or resize.
