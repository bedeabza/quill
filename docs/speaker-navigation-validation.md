# Speaker navigation and typed speaker names

Validated December 13, 2026. Ported from Emil's PR #3, without voice links,
participant aliases or `speaker-identities.json`.

## Behavior

- Each transcript turn keeps its voice: `TranscriptTurn.speakerID` is the
  transcript segment's `speaker` (`meeting_1`, `system_2`, `me`), separate from
  the displayed name. Consecutive segments merge into one turn only when both
  the speaker ID and the displayed name match, so two voices named "Alex" stay
  separate turns. Navigation and colours key on `speakerID ?? speaker`.
- A **Speakers** bar sits under the header and banner, as the first thing of
  the transcript's section, and pins to the top while the transcript scrolls
  (the title stays first, as before this change): one chip per
  voice in order of first appearance, with its colour dot and name, prefixed by
  its "Speaker N" label when it is a Scribe voice of the name editor and the
  name differs. Clicking a chip scrolls that voice's next turn just below the
  pinned bar and
  tints it in the voice's colour; the first click goes to its first turn, and
  after its last turn the next click returns to the first. Each voice has its
  own cursor (`SpeakerTurnNavigation`), so alternating between chips does not
  reset either. Renaming a voice (an unapplied name or an applied named copy)
  keeps its cursor and colour. Selecting another recording resets all cursors.
  A chip click stops the playback follow, like scrolling by hand. Chips that do
  not fit scroll sideways.
- The name editor opens under the chips and scrolls away with the transcript;
  with many voices its rows scroll inside it (at most 180 points high). Each
  row is "Speaker N is", a text field and a menu with the recording's
  participants and **Unknown**. A typed name need not be a participant. The
  chips and every turn of that voice show it immediately; nothing is written.
  **Cancel** drops the edits. **Apply Names** sends every row's name through the
  existing `SpeakerNames.apply` (empty for Unknown), which writes
  `transcript-named.json`/`.md` with `manual` attribution and backs up a replaced
  named copy under `speaker-label-backup-<id>/`; `transcript.json` is never
  edited. A non-empty field that is not a name (over 100 characters, a line
  break, "Unknown", "You", a clock-like value) is refused with a message instead
  of being saved as Unknown. The unapplied names stay on screen until the
  reloaded named copy shows them, so the transcript does not flash old names.
- **Edit Names** in the Speakers bar (and **Name Speakers…** in the actions
  menu) opens the editor for a complete named copy; **Hide Name Editor** closes
  it while keeping unapplied names in the preview. Background refreshes keep
  the edits; selecting another recording discards them.

## Verification

- `swift build` and `swift test`: 269 tests, 11 skipped, 0 failures.
- `SpeakerNavigationTests` (2): four turns all named "Alex" from two voices
  cycle per voice (0, 1, 2, wrap to 0, 3), a missing voice returns nil, a
  shorter turn list continues after the last position, turns renamed to
  "Bianca" keep the voice's cursor and wrap, and the name is not a route. The
  model test loads a Scribe recording with a mapping report and a microphone
  gap: a typed "Andrei Popescu" shows on both of that voice's turns at once and
  not on the other voice, with no named copy written; chip navigation goes 0, 2,
  and after renaming to "Ana" wraps to 0; Cancel restores "Speaker 1"; Hide Name
  Editor keeps the typed names; a 101-character name is refused; a background
  refresh keeps the edits and the microphone notice; Apply Names writes
  `manual` names "Andrei Popescu", "Bianca", "Andrei Popescu" with
  `transcript.json` byte-identical; and selecting nothing clears the target.
- `RecordingsLibraryTests`: turns carry their speaker ID, and two adjacent
  voices named "Alex" stay two turns.
- Throwaway render (deleted): the real `QuillWindowController` with a synthetic
  three-voice, 24-segment Scribe recording, two names typed and the second
  voice's chip clicked twice, written with `cacheDisplay` to
  `/tmp/quill-speaker-chips.png` (editor open) and
  `/tmp/quill-speaker-chips-collapsed.png` (editor hidden). The chips read
  "Speaker 1 · Ana Popescu", "Speaker 2 · Typed Name", "Speaker 3"; the
  00:02:00 turn (the voice's second) is at the top, tinted orange; the turns
  show the typed names. A second throwaway test, adapted from Emil's window
  test, filled the transcript with 100 turns at 1100×720 and 900×600: every
  sidebar row stayed visible, the transcript scroll view kept at least 100
  points, and the window's minimum size was 900×652, the same as before this
  change.

- Throwaway render after moving the bar back under the header (deleted): a
  60-turn, three-voice Scribe recording in an off-screen 1100×720 window. At
  the top the title, date and banner come first, then the Speakers bar, the
  editor and the transcript. After hiding the editor and clicking the second
  voice's chip five times, its fifth turn (00:01:05) sat just below the pinned
  bar, tinted, with the bar still at the top; reopening the editor kept the bar
  pinned.

## Needs live validation

- Clicking chips and typing names in the installed app on a long recording,
  including scrolling to a turn far below the loaded part of the lazy list.
