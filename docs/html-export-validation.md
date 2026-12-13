# Exporting a recording as HTML

Validated December 13, 2026. Ported from Emil's PR #3 (local export only).

## Behavior

- **Export HTML…** is in the Recordings toolbar (share symbol), a recording's
  right-click menu and the detail pane's actions menu (…). It is disabled for a
  recording without a transcript and while an export is in progress.
- The document is built before the save dialog opens, from what Recordings
  shows: the named copy when the preview uses it, otherwise the original, and
  for the selected recording the speaker names typed in the editor but not
  applied (each turn's displayed name). Another recording, exported from its
  right-click menu, is read from its files with its saved names only; the
  selected recording's unapplied names never leak into it. Selecting another
  recording or a background refresh while the dialog is open does not change
  what is written.
- The page is one UTF-8 file: title, date and time with time zone, recorded
  participants, a Speakers bar linking each voice to its first turn, and every
  turn with a timestamp link, the displayed name in that voice's colour and the
  text. A named Scribe voice also shows its "Speaker N" label, so two voices with
  the same name remain distinguishable; they also keep separate colours and
  links because voices are keyed by the transcript's speaker ID. A recording
  with only `transcript.md` is written as preformatted literal text.
- Every title, name, participant and transcript string is HTML-escaped (`&`,
  `<`, `>`, `"`, `'`). The page has no scripts and loads nothing: a
  `Content-Security-Policy` of `default-src 'none'; style-src 'unsafe-inline'`
  and `referrer` `no-referrer`. It has narrow-screen and print styles; printing
  hides the Speakers bar.
- The suggested file name is `yyyy-MM-dd_HH-mm - <title>.html` in local time,
  with `<>:"/\|?*` and control characters replaced, whitespace collapsed, and
  the title bounded to 120 characters and 180 UTF-8 bytes. The save dialog only
  allows `.html`; writing refuses any other extension, so an export can never
  replace `transcript.json` or audio. The write is atomic.
- The export writes only the chosen file. Recording files are not changed,
  nothing is uploaded, no transcription or AI service is called and no
  credential is read. Afterwards the detail pane says **Exported <file name>**.
  Errors (no speech, empty transcript, unreadable transcript) appear in an alert.

## Verification

- `swift build` and `swift test`: 269 tests, 11 skipped, 0 failures.
  `RecordingHTMLExportTests` (5): escaping of a title, a name and transcript
  text containing `<script>`, quotes and ampersands, with Romanian diacritics
  kept as UTF-8; a named and an unnamed voice (the named one carries its
  "Speaker 1" label, the unnamed one its label once); two voices sharing the
  name "Alex" keeping separate links, colours and labels; Markdown fallback as
  literal text and refusal of empty, missing and turn-less previews; a portable
  filename for a title with `../`, `:`, `/`, `?` and a newline, a 150-emoji title
  under 255 bytes, and a write to `transcript.json` refused with its contents
  intact; and the model exporting a named copy with an unapplied name, a second
  recording without that name, and all eight transcript files byte-identical
  afterwards.
- Throwaway test (deleted): a synthetic three-voice Scribe recording opened in
  the real `QuillWindowController`, two names typed in the editor, then
  `htmlExport(for:)` written to `/tmp`. The toolbar items were
  `Export HTML…`, `Show in Finder`, `Search`. The file was opened in a browser
  and inspected: title, date with `EST`, Speakers bar with "Ana Popescu",
  "Typed Name", "Speaker 3", and turns showing the typed names beside their
  "Speaker 1/2" labels. Suggested name: `2026-11-09_03-00 - Autumn launch planning.html`.

## Needs live validation

- The save dialog in the installed app: opening from the toolbar and from a
  row's right-click menu when Quill is not active, Cancel, and the
  **Exported** notice.
