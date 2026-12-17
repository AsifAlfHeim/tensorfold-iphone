# Release notes for the next build

## cw17-tfdd-followup

- Buttons in the chat, Memory and Assistant panes are exposed to iOS more reliably, which fixes controls that could stop responding to VoiceOver and other accessibility tools on iOS 27.3.
- In tabletop with the avatar on, a window too short to show the character now gives the conversation its full width instead of leaving an empty column.
- "Or copy it in from a computer" opens without animation when Reduce Motion is on.
- The send, stop and attached-file icons grow with larger text sizes.

## cw20-b5-tf-dual-device-fix3

- No change to the app itself in this build: it fixes the automated iPad rotation test, which could stop the whole test run instead of reporting a normal failure. The test still checks that the selected Memory and an unsaved Memory edit survive rotating the iPad.
