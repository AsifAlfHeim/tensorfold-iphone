# TensorFold Memory and Assistant

## What TensorFold remembers

Memory holds facts the user supplies, preferences, past runs or results, and notes.
Any item can be pinned. Each item has an ID, text, kind, creation date, and pin status.
Items are saved explicitly. Chat replies offer a Save to Memory action that opens an
editable draft of kind Result. The user confirms before it is stored.

## Where it lives

The app stores a JSON file in a dedicated directory in its private Application Support
container. On iOS, the directory is excluded from backups and the file uses complete data
protection. A save replaces the file atomically. Memory works offline, with no account,
network requests, cloud sync, or telemetry containing memory text. The app's engine log
records turn sizes and timings. The app holds the chat and unsent drafts in process memory.

## Viewing and managing memory

Open Assistant from the chat toolbar. In compact and portrait windows, switch between
Assistant and Memory. In landscape, Memory is alongside the chat. In tabletop, it sits
below the composer on the lower display. A full-size iPad keeps Memory visible below the conversation in portrait
and beside it in landscape; narrow iPad windows return to the tabs. The layout follows the live window and hinge.
Folding preserves the drafts, scroll anchors, and selected memory item.

Memory lists pinned items first, then most recent. Tap a row to edit its text, kind,
or pin status. Add creates a new item. Row actions pin, unpin, or delete individual
items. The Memory menu exports a JSON snapshot through the system file picker or
deletes all saved items after confirmation. Exported files are controlled by the user
and may contain private information. Already exported copies remain wherever saved.

## Sending to Assistant

On each typed Assistant send, TensorFold compares query words with saved item text
on this device. It normalizes case and accents, ignores common words, and ranks
positive matches by distinct overlapping words, then pin status and recency. It
includes up to four short excerpts in a bounded prompt, marking them as reference
material and keeping the user's actual message distinct. The chat shows the typed
message. An unrelated memory has no effect on retrieval. Keyword scoring can miss
synonyms and similar ideas that use different words.

The existing installed on-device model and engine stream the result as text.
Assistant shares the active conversation and engine with regular chat, which keeps
follow-ups available with one loaded model. The user can start a new chat to clear
that conversation. Edits and deletions take effect in subsequent retrieval. A model
may still refer to excerpts it received earlier in the active chat until New Chat
clears the conversation. If the selected model is missing, Assistant explains that
a local model is required. Memory remains available and Assistant starts no downloads.

## Scope

This slice supports typed Assistant turns and explicit memory. Automatic extraction
or recording, embeddings, persistent transcripts, import, sync, background actions,
tool calling, and memory retrieval for voice and documents are out of scope.
