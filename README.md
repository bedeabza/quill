# quill

A minimal macOS meeting recorder + transcriber. One menu-bar
click records your mic and all system audio as two separate tracks; when you
stop, Quill transcribes both and writes a speaker-tagged transcript.
Choose local Parakeet v3 or cloud transcription with ElevenLabs Scribe v2.
Parakeet remains the default; selecting ElevenLabs uploads audio to its API.
Optional transcript cleanup uses your signed-in Codex or Claude Code CLI and
sends transcript text to its cloud provider.

Named for the feather. Sibling of [parrot](https://github.com/digimata/parrot), now packaged as a native macOS
menu-bar app with its own identity, icon, and notification permissions.

## Source

Use [bedeabza/quill](https://github.com/bedeabza/quill) for builds and updates.
This fork includes automatic meeting recording and start/stop banners. The
original [digimata/quill](https://github.com/digimata/quill) is retained as the
upstream project.

## Install

```sh
git clone https://github.com/bedeabza/quill.git
cd quill
swift build -c release
python3 tools/package-app.py
```

macOS ties Accessibility and Screen Recording grants to the app's code
signature. To keep them across rebuilds, create a local signing identity once:

```sh
python3 tools/package-app.py --create-signing-identity
```

This creates a self-signed code-signing identity, **Quill Local Signing**, in
the login keychain (`--keychain PATH` chooses another keychain). Later
`package-app.py` runs reuse it automatically when neither `--signing-identity`
nor `QUILL_SIGNING_IDENTITY` is set, so the app's designated requirement
(identifier plus certificate leaf) stays the same across rebuilds. macOS may ask
once for your login password when codesign first uses the key; choose
**Always Allow**. The first build signed with this identity needs Accessibility
and Screen Recording granted once more; removing old Quill entries from System
Settings first is advised.

Without that identity, packaging signs ad hoc, whose identity changes when the
executable changes, and warns that rebuilds lose macOS permissions.

To sign with a Developer ID certificate instead:

```sh
python3 tools/package-app.py --signing-identity "Developer ID Application: Your Name (TEAMID)"
```

`QUILL_SIGNING_IDENTITY` sets the same option for repeated builds.

Move `.build/Quill.app` to `~/Applications` using Finder. Quit an older copy
before replacing it. Quill keeps recordings and configuration outside the app,
so replacing the app preserves both.

`sh tools/deploy-app.sh` does all of this in one step: it builds and packages
Quill, quits the running copy (never while it records), replaces
`~/Applications/Quill.app`, reopens it (through the login service when it is
installed) and checks that it keeps running.

To keep the terminal command and start Quill at login:

```sh
python3 tools/install-cli.py
"$HOME/Applications/Quill.app/Contents/MacOS/quill" install --launch-at-login
```

Open Quill once and allow Notifications and Microphone when macOS asks. Enable
**Quill** under Privacy & Security > Accessibility for meeting detection. System
audio permission is requested on the first recording. **Quill → Permissions**
shows what is still missing. Only one recording app
instance can run, whether opened from Finder, the terminal, or the login service.
With the login service installed, Quill opened from Finder, `open` or `quill`
in a terminal (without `--out`) hands itself to the service, which relaunches it if it crashes; quitting from the
menu leaves it quit.

Native notification diagnostics:

```sh
quill notifications         # report this app's notification authorization
quill notifications --test  # send a test and confirm Notification Center delivery
```

The app uses Apple's UserNotifications framework directly. Denial and delivery
failures are reported in the log; no AppleScript bridge or separate helper is
used. Desktop banners remain subject to macOS notification and Focus settings.
The terminal launcher executes the app binary by its full path, preserving
macOS bundle identity; a plain symlink does not reliably preserve that identity.

**Requires:** macOS 15+ (Core Audio process taps for system audio — no
virtual device, no kernel extension). Apple Silicon recommended for
transcription speed.

## How to use

1. **Run it** (`quill` in a terminal, or the LaunchAgent).
2. **Click the feather in the menu bar → Start Recording** (⌘R). First use
   prompts for microphone and System Audio Recording permissions. While
   recording, the icon turns red with a running elapsed counter, and macOS shows
   the purple recording indicator.
3. **Click → Stop Recording** when the meeting ends. Transcription starts
   automatically (the menu shows progress); a notification fires when the
   transcript is ready.

The menu stays short. It shows a status line (**Idle** or
**● Recording · 12:34**) and, while something is transcribing, a line such as
**Transcribing <folder> · 1 queued**. Below are **Start/Stop Recording** (⌘R),
**Keep Recording After Meeting Ends** (only while recording), the meeting
detection status, the **Automatic Meeting Recording** toggle, **Open Quill…**
(⌘O) and **Quit Quill** (⌘Q). When a permission is missing, **Allow meeting
detection…** or **Allow Zoom speaker names…** opens the Quill window at
**Permissions**.

**Open Quill…** opens the Quill window. Its sidebar lists **Recordings**, then
a Settings group: **Transcription**, **Meetings**, **Permissions** and
**General**. **Transcription** holds the default engine and ElevenLabs API key
(see [Transcription](#transcription)), transcript cleanup (see
[Optional transcript cleanup](#optional-transcript-cleanup)) and meeting titles.
**Meetings** holds the automatic meeting recording toggle with its live status,
an explanation of **Keep Recording After Meeting Ends** (a one-off action in the
menu while recording), and **Remember speaker voices**. **General** shows the recordings folder with **Show in
Finder**, the configuration file with **Open** (or **Show Folder** before the
file exists), the version, and **Quit Quill**.

**Recordings** lists recording folders newest first, grouped by day: **Today**,
**Yesterday**, then dates; days from another year show the year. Toolbar search
matches generated and original meeting titles, folder names and participants.
Each row shows the title, time, duration and participants. A tag marks
recordings that are **Transcribing**, **Queued**, **Failed**, **Not
transcribed** or **Unfinished**; ready recordings have no tag. Queued, transcribing and failed
messages appear in a banner.

Selecting a recording shows its title with **Generate Title** or **Refresh
Title**, date and time, participants, and the transcript as speaker turns with
timestamps. The transcript shows the verified named copy when one exists, and
otherwise the original transcript with its anonymous labels (Speaker 1,
Speaker 2…). Consecutive segments form one turn only when they are the same
voice with the same name; two voices that share a name stay separate turns.

Under the title, a **Speakers** bar, which stays pinned at the top while the
transcript scrolls, shows one chip per
voice in order of first appearance, with that voice's colour and name ("Speaker
1 · Ana" once a Scribe voice is named). Clicking a chip scrolls to that voice's
first turn and tints it; each further click goes to its next turn, and after
its last turn back to its first. Every voice keeps its own position, and
renaming a voice keeps its position and colour, because both follow the
transcript's voice ID rather than the displayed name. Chips that do not fit
scroll sideways.

When a combined ElevenLabs recording has no named copy, or its named copy
leaves a voice unnamed, the name editor opens under the chips with one row per
voice: "Speaker 1 is [name]", a text field and a menu listing the recording's
participants and **Unknown**. Type any name, including one not in the
participant list, or choose one from the menu. The chips and the transcript
show the new name as you type; nothing is saved yet. Each row is pre-selected
with the most likely name and says why:
the automatic name, the strongest speaking-tile evidence below the gate, the
voice heard mostly on your microphone, or the only participant left. No name is
pre-selected twice. **Cancel** discards the edits and the transcript shows the
saved names again. **Apply Names** writes `transcript-named.json` and
`transcript-named.md` with `manual` attribution, keeps a replaced named copy
under `speaker-label-backup-<id>/`, and never edits `transcript.json`. A name
must be one line of at most 100 characters; words such as "Unknown" or "You"
are not names, so leave the field empty for Unknown.
**Edit Names** in the Speakers bar, or **Name Speakers…** in the actions menu,
reopens the editor for a complete named copy. **Hide Name Editor** closes it to
give the transcript more room; names not applied yet stay in the transcript
until you apply or cancel them, or select another recording.

To listen to a passage, hover a turn and click its timestamp (a play symbol
appears beside it). Playback starts at that turn's start and continues through
the following turns until you pause it or the recording ends. The turn being
spoken is highlighted and the transcript scrolls to keep it in view; scrolling
by hand stops the following until you play a turn again or click **Show
Current** (the list symbol) in the player. The player under the transcript has
play/pause, the current time, a scrubber, the duration and a close button;
Space plays and pauses while the transcript has focus, which playing a turn
gives it. Selecting another recording,
leaving Recordings or closing the window stops playback. Quill plays
`meeting-audio.wav` when the recording has one (the aligned mix sent to
ElevenLabs); otherwise it plays the microphone and system tracks together, each
shifted by its `start_offset_ms` from `meta.json`, the same shift transcript
timestamps use. Without them, or without a readable `meta.json`, the transcript
says **No audio to play** and its tooltip says why. Playback only reads the audio; it never writes to the
recording folder, transcribes or uploads anything. Without headphones the
microphone also picks up the call, so the separate tracks may carry an echo of
it; `meeting-audio.wav` has that echo reduced.

**Show in Finder** in the toolbar opens the recording
folder. The folder menu in the footer browses another recordings folder and
returns to the default one.

A recording's right-click menu, and the actions menu (…) next to its title in
the detail pane, hold **Show in Finder**, **Export HTML…**, **Regenerate…**
(**Transcribe…** for a recording without a transcript) and **Delete…**.

**Export HTML…**, also in the toolbar (the share symbol), saves the transcript
as Recordings shows it to one `.html` file you choose in a save dialog; the
suggested name is the start time and title, for example
`2026-11-09_10-00 - Planning.html`. The file holds the title, date and time
with time zone, the participants, a Speakers bar linking each voice to its
first turn, and every turn with its timestamp, name and text (a named Scribe
voice also shows its "Speaker 1" label); a recording
without a JSON transcript is written as its Markdown text. It uses the named
copy when Recordings shows one. For the selected recording it includes names
typed in the editor but not applied, without saving them; any other recording
uses its saved names. All text is escaped, and the page has no scripts and
loads no images, fonts or other resources, so it opens offline in any browser
and prints without the Speakers bar. The export writes only the chosen file:
the recording's files are not changed, nothing is uploaded and no AI is
requested. Afterwards the detail pane says **Exported <file name>**.
**Delete…**, or Delete (⌫) on the selected recording, asks for confirmation naming its title, date and time, then moves the
whole recording folder to the Trash: audio, transcripts, cached ElevenLabs
responses and regeneration backups. Nothing is erased permanently; **Put Back**
in the Trash restores it. Quill refuses to delete the recording in progress or
one that is queued, transcribing, regenerating or being post-processed, and
holds the recording's processing lock while it moves, so no job can start on it
meanwhile. The next recording is selected afterwards. Voice fingerprints learned
from a deleted recording stay in voice memory.

Titles are generated from meeting content for recordings visible in the list
and saved separately in `recording-title.json`; original transcript
headers/text remain unchanged. **Meeting titles** in **Quill → Transcription**
selects **Local titles**, **Automatic AI**, **Codex** or **Claude Code**. Local
titles are the default. Only AI modes send transcript text: bounded excerpts
from the beginning, middle and end go to an already configured, signed-in text
service, with a simple local keyword title if it is unavailable. Each visible
meeting gets a local title before the independent AI queue starts, so titling
does not block transcription. A matching content checksum reuses an existing
title, even after transcript metadata changes. **Generate Title** and
**Refresh Title** request a title without uploading audio or retranscribing the
meeting. Original meeting titles remain searchable.

**Quill → Permissions** checks Microphone, Accessibility (meeting detection),
Screen Recording (Zoom speaker indicators), System audio, the Recordings folder,
Transcription readiness for the default engine, and Notifications. A row shows a
button only when there is something to do, and **Check Again** refreshes the
checks. The sidebar badge counts the items that need attention. Missing capture
permissions leave the app and window available; they do not block browsing or
transcription of existing audio. A refresh does not record, upload anything, or
prompt for anything. System audio tap permission cannot be verified until
recording; make a short test recording and check `system.aac`. A saved
ElevenLabs key does not prove account quota or speech-to-text permission;
those are confirmed by the transcription response.

To regenerate a transcript, choose **Regenerate…** in the recording's
right-click menu or its actions menu (…). The sheet selects the engine for this run only; the default for
new recordings does not change. With ElevenLabs, matching saved responses are
reused unless **Request a new ElevenLabs transcript** is checked; a new request
uploads audio again and may be billed again. The sheet states that one aligned
recording with echo reduction is sent to ElevenLabs, and that previous
transcripts are backed up before regeneration. The usual Scribe diarization and
95% name mapping rules apply.

Manual regeneration uses the app's serial transcription queue, even when
automatic transcription is disabled. A recording cannot be queued twice; active
or unfinished recordings cannot be regenerated. Previous outputs and saved
responses are copied to a `transcription-backup-…` folder inside the recording.
If audio preparation or transcription fails, the previous transcript and
prepared-audio files are restored. Original captures are never replaced; a
completed combined cloud response stays cached for retry. The regeneration
does not run automatic cleanup or the archive hook.
Processing shares a lock with the CLI, speaker-label and speaker-refresh
commands so they cannot replace the same transcript concurrently.

Each session lands in `~/Recordings/<yyyy.MM.dd-HHmm>/`:

| File | Contents |
|---|---|
| `mic.aac` | your side (default input device, AAC in ADTS; `mic.caf` in recordings made before 2026-12-15) |
| `system.aac` | everything the Mac played — the other side of the call (AAC in ADTS; `system.caf` before) |
| `meta.json` | start/end timestamps, duration, per-track start offsets, `microphone_gaps`; `recovered` when rebuilt after Quill stopped mid-recording |
| `meta.partial.json` | only while recording (or after Quill stopped mid-recording): what `meta.json` will say so far |
| `transcript.json` | canonical transcript — engine provenance + timed, speaker-tagged segments |
| `transcript.md` | the same transcript rendered for reading |
| `meeting-audio.wav` | ElevenLabs only: one aligned 16 kHz mono recording, with playback-reference echo reduction before mixing |
| `meeting-audio.json` | preparation version, original checksums/offsets, combined checksum, duration, energy diagnostics and conservative source windows |
| `elevenlabs-meeting-audio.wav.json` | cached Scribe response for the combined recording |
| `transcript-named.json`, `transcript-named.md` | ElevenLabs only: a separate named copy, created when every combined speaker has a name, either passing the 95% timeline agreement threshold with evidence covering at least 25% of their speech or by one of the labelled inferences below; or chosen by you in the Recordings window |
| `speaker-mapping.json` | ElevenLabs only: per-speaker agreement, observed speech coverage, ambiguity, evidence decision (`accepted`), microphone and remote seconds, and the assigned `name` with its `attribution`; top-level `accepted` means every voice has a name |
| `transcribe.log` | transcription progress/errors for this session |

Two original tracks keep your microphone separate from remote audio. Parakeet
transcribes tracks separately and performs local speaker separation. ElevenLabs
receives one prepared meeting recording and supplies one set of speaker IDs.
Both tracks are AAC in ADTS `.aac` files, where every AAC frame (1024 samples)
carries its own header, so a track cut off mid-recording reads back up to its
last complete frame. If Quill stops without finishing a recording (a crash, a
forced quit), the tracks keep everything but the encoder's last few frames
(about 0.1 s at 48 kHz, up to about 0.25 s at 16 kHz).
While recording, Quill keeps `meta.partial.json` up to date (start offsets,
microphone gaps, meeting title) and holds a lock on `.recording.lock`. At the
next launch, a folder with `meta.partial.json`, no `meta.json` and no recorder
holding the lock is finished automatically: Quill writes `meta.json` from it,
ending at the last audio in the tracks, with a `recovered` note and a microphone
gap if the microphone track ends early. It then queues it like a clean stop (or
runs the `on_stop` hook when transcription is off), so with ElevenLabs selected the recording is uploaded at that launch,
the same audio a clean stop would have sent. A notification says it was
recovered. The tracks are not changed or trimmed: a recording that ran on after
its meeting keeps its quiet tail, which for automatic recordings the
long-silence safety net limits to about 10 minutes. Recordings made before 2026-12-15 used AAC in CAF, whose
packet table is written only on stop; one that crashed is not recovered and
stays **Unfinished** (see `.issues/rca-005-zoom-host-ended-runaway-recording.md`).
A kernel panic or power loss may lose more of the end than a crash, since
recent writes may not have reached the disk. On a volume without file locks
Quill still records but cannot recover the recording after a crash.

ADTS files do not record the encoder's 2112-frame start-up delay, so a decoded
track begins with that much silence (44 ms at 48 kHz). The track start offsets
in `meta.json` count from the start of the file, so transcript timestamps and
the meeting mix stay on the meeting clock; transcript playback, where
AVFoundation skips that delay itself, places the track that much later.

The microphone follows the default input. When it changes during a recording
(AirPods connecting or disconnecting, another input chosen in System Settings),
capture restarts on the new input and continues the same microphone track, resampled
to the track's rate if needed. The time in between, usually under a second, is
written as silence so the track stays aligned with the system track. An input
still switching (no format yet, or a format that doesn't match its hardware)
is never tapped: the restart is retried after 1, 2, then every 5 seconds, and
a restart that delivers no audio within 5 seconds is restarted again. A
recording that starts while the input is switching starts without the
microphone and picks it up the same way; the microphone track then starts
later, by its start offset in `meta.json`. If it never attaches, `meta.json`
lists only the system track.
`microphone_gaps` in `meta.json` lists every stretch the microphone missed, in
seconds on the transcript clock (`[]` when none), including an early stop when
capture could not restart; each transcription writes them to `transcribe.log`.
The Recordings window shows a line under the participants for gaps of at least
5 seconds ("Microphone stopped at 6:27. Your voice after that wasn’t
recorded."). Recordings made before gaps were kept only show an early stop of
at least 60 seconds, measured from the length of `mic.caf`. Speech the
microphone missed is not in any file, so no transcript, upload or speaker
naming can recover it.

## Optional transcript cleanup

This applies to local-engine transcripts. ElevenLabs originals and their
optional timeline-named copies are preserved without automatic cleanup.

**Transcript cleanup** in **Quill → Transcription** offers **Off** (the default),
**Automatic**, **Codex (ChatGPT account)**, and **Claude Code**. It processes new
completed recordings before the archive hook runs. The existing transcription
and archive flow continues when cleanup is off, no compatible signed-in CLI is
available, a provider fails, output fails validation, or the run times out.

This uses the installed `codex` or `claude` command-line harness and its saved
sign-in. Quill also checks a compatible CLI bundled with ChatGPT/Codex desktop
when available; installing a desktop app alone does not guarantee a ready
helper. Incomplete standalone helpers are skipped in favor of another ready
installation of the same provider.
Automatic prefers a compatible signed-in harness associated with an open app;
Codex wins a tie. Otherwise it checks Codex, then Claude Code. An explicit choice
never falls back to the other provider, and a failed model request is not resent
to another provider. Quill never installs a harness or prompts you to sign in.

Enabling this option sends transcript text, speaker labels, recorded participants, and any configured
glossary to the selected harness's cloud provider and uses that account's limits.
It is not local model inference. New runs use the setting in effect after local
transcription finishes; changing the setting does not retract a request already
sent. The CLI's normal default model is used. No additional API key is required.

Text corrections preserve segment boundaries, timestamps, numeric values, and
explicit English/Romanian negations. Invalid proposals are skipped individually.
These checks reduce unwanted rewriting but cannot prove every correction is accurate.
Speaker corrections backed by a verified sole-remote-participant interval or an
explicit user confirmation can update anonymous or inconsistent names automatically.
Manual names remain protected. Unsupported text-only speaker suggestions stay in
the report for review, and a multi-person roster alone cannot establish who spoke.

A successful edit keeps exact originals under `postprocess-backup-<id>/`, updates
`transcript.json` and `transcript.md`, and records edits, speaker suggestions,
provider, and input/output hashes in `postprocess.json`. Repeating a successful
run on the same transcript skips it. The one-off command does not run the archive
hook. Existing recordings are not automatically submitted when cleanup is enabled.

Each proposed correction is checked independently. Valid corrections are applied;
rejected edits leave their original segment unchanged and are listed with a reason
in `postprocess.json`. Rejected speaker suggestions are listed by proposal index.
Conflicting edits for the same segment are all rejected. The edit-size limit guards
against substantial rewrites by a model without audio; it does not stop recording,
transcription, or other valid cleanup edits.

```sh
quill postprocess status
quill postprocess configure --mode auto
quill postprocess configure --mode off
quill postprocess run /path/to/completed/recording --harness claude
```

For a domain glossary or a different timeout, add this to the existing config:

```json
{
  "post_processing": {
    "mode": "off",
    "timeout_seconds": 120,
    "glossary": ["YAROOMS", "Yarvis"]
  }
}
```

Timeouts are bounded to 10–600 seconds per model run. Inputs over 300 KB or 5,000
segments are skipped. Raw transcription, including `quill transcribe --offline`,
never invokes a cloud harness. Codex requires `exec --ignore-user-config`,
`--ephemeral`, and structured output support; Claude Code requires `--safe-mode`
and structured output support. Unsupported older CLIs are skipped. Background
harness runs use a private temporary directory, restrict tools and customizations,
disable session persistence, and terminate the subprocess group on timeout.

## Speaker names

Quill saves a participant roster in `participants.json` while recording and keeps
membership observations in `speaker-observations.jsonl`. Names are collected from
meeting tiles independently of their speaking indicators. The scoped meeting tree
is refreshed during the call, including background browser tabs, so silent people,
late arrivals, and departures can be recorded. Known names survive missing UI data.
Clock-like text such as a call timer (`--:--`, `54:11`, `01:07:30`) is never a name,
and Teams' call control bar never contributes participant names. Older
recordings that saved Teams timer ticks as participants are shown without them;
their `participants.json` is not rewritten.
A name is listed once: entries whose names differ only in letter case or spacing
are one participant, even when the meeting UI marked one as you and another as
remote. This applies while recording and when reading saved rosters, which are
not rewritten.
The transcript and archive list participants before the spoken transcript, and the
coding harness receives that roster plus verified speaker assignments.

A complete participant count and named roster let Quill assign a two-person call's
remote audio to the other participant, including short replies and acoustic
clustering gaps. Unknown membership, blind periods, and multi-person intervals do
not authorize guessing. An explicitly confirmed sole remote speaker covers the
whole recording. Established voice identities no longer require UI evidence for
a fixed fraction of the person's total speaking time as a meeting gets longer.

With Parakeet, speaker separation runs automatically after recording, entirely
on-device, using FluidAudio's offline Pyannote/WeSpeaker/VBx pipeline. Unknown voices
receive stable IDs within that transcript and readable labels such as
`Speaker 1`. Ambiguous overlapping speech remains `Unknown speaker`.

With ElevenLabs, Scribe v2 performs diarization (`diarize=true`). Quill never
runs local diarization or voice-memory matching on that path. `transcript.json`
and `transcript.md` preserve the Scribe text, times and anonymous speakers;
`provider_speaker_id` retains Scribe's original ID from the combined recording.
Readable speaker numbers share one meeting-wide list. Automatic transcript cleanup and
roster-based speaker relabeling do not modify this original.

Quill compares each combined speaker's timed words with recorded active-speaker
UI evidence. An evidence-backed name must account for at least 95% of that
speaker's **observed speech duration**, and **every speaker must have a name**
before Quill writes `transcript-named.json` and `transcript-named.md`. No evidence
or an unknown provider speaker fails the check. Time without observations is excluded from
the agreement denominator, but the observed evidence must cover at least 25% of
that speaker's speech: a few milliseconds of one name never count as 100%
agreement for a whole voice. `speaker-mapping.json` reports agreement and coverage
for each speaker. Duplicated evidence counts once;
conflicting names and overlapping provider voices count as ambiguity. Caption
text, participant lists and saved voice fingerprints do not vote for names.
The named copy changes names and attribution only, retaining speaker IDs,
wording, segment boundaries and timestamps. Only clear local-only or
remote-only audio windows may support the corresponding UI name.

Voices without evidence-backed names can be named by two inferences on the
combined recording, each recorded as the segment's `attribution` and in
`speaker-mapping.json` (`name`, `attribution`, `local_seconds`, `remote_seconds`),
so they stay distinguishable from evidence:

- `local_microphone_majority`: with `local_speaker_name` set and no shared
  microphone, the one voice whose single-source audio is at least 90%
  microphone-only (at least 5 seconds and 25% of its speech) is you, provided no
  other voice is at least 50% microphone-only.
- `roster_elimination`: without a shared microphone, when the number of Scribe
  voices equals the number of distinct names in the recorded roster (you
  included), every assigned name is in that roster, and exactly one voice and one
  name remain, that voice gets that name. A two-person call needs only one known
  voice.

An evidence-backed name is never replaced. Substantial evidence for someone
else (at least 50% agreement over 25% of the voice's speech) blocks either
inference, as does another voice already named as you. The inferences use the
roster, which can miss someone who never appeared in the meeting window; check
inferred names in the named copy. `--no-speakers` disables them. Overlap and uncertain source
windows do not vote. Shared-microphone local tiles cannot establish individual
names. Legacy separate-track recordings retain their original refresh rules.

Both variants include the observed participant roster and, when exposed by the
identified meeting's own window/document/tab, the meeting title. The title is
captured during recording and saved as `meeting_title` in `meta.json` and the
transcripts. Generic app labels, URLs and Meet room codes are not treated as
meeting subjects; unavailable titles remain absent.

For Google Meet, Quill reads each visible speaker tile's name and speaking
indicator through macOS Accessibility. It caches the tile controls during its
regular meeting scan, then reads their state four times per second while
a meeting is present, independently of recording. This works independently of the spoken language and does not
require Meet captions, saved transcripts, or a browser extension.

Recorded speaking tiles provide direct name evidence. Quill can also retain a
name through missing tile samples when that recording's acoustic voice has at
least 10 seconds of consistent UI evidence across multiple turns, sufficient
coverage, and no sustained competing name. Split acoustic clusters may share
the same verified name. Caption text alone never establishes a voice identity.
A mixed acoustic cluster stays unnamed as a whole, but clean windows inside it
can still train a fingerprint when their speaking-tile evidence identifies one
person and the independent voice samples agree.
Conflicting evidence and ambiguous overlapping voices remain unresolved.
Short replies can use a bounded edge of a sustained speaking indicator to
account for UI delay. Words with uncertain evidence keep an anonymous label.
The local tile is excluded from remote naming, and changing tile names invalidate
the cached association until the next scan. Minimized meeting windows cannot
provide tile evidence. The Meet name and activity structure was verified in
Brave; other browsers need live validation.

Teams desktop uses its accessible participant names and speaking-frame state.
This was checked in a two-person call with captions off. Unknown layouts and
explicitly pinned tiles do not contribute names. Teams direct calls (a 1:1 call
started from a chat, titled with the other person's name) have produced no tile
evidence so far; their layout is unverified, and such a recording is named by the
inferences above when they apply. Teams does not expose your own
speaking state: in live captures with your camera on and off, your self tile and
your People-panel row did not change while you spoke, so a combined Teams recording
has no local speaking evidence; your voice is named only by
`local_microphone_majority` or in the Speakers block. Teams also lights a
remote person's frame for background sound on an open microphone; while two frames
are lit, that time counts as ambiguous, and a lit frame that falls into a pause in
another voice cannot name that voice without the 25% coverage above.

Zoom desktop exposes participant names through Accessibility. Quill also needs
Screen Recording permission to read the green/yellow active-speaker borders.
Only the identified Zoom meeting window is captured; frames are processed in
memory and are never saved or uploaded. Keep the meeting window and your own
tile visible. Your Zoom display name must match `local_speaker_name` or the
optional `zoom_local_speaker_name` override. If Quill cannot identify your tile,
it withholds Zoom names. The menu's meeting detection status reports missing
permission or name-match issues; without Screen Recording permission, **Allow
Zoom speaker names…** opens **Quill → Permissions**.
Set `zoom_visual_speaker_detection` to `false` to disable window capture.

Zoom capture and border/name mapping have passed a synthetic window test;
remote speaking-border detection in a live Zoom call still needs validation.
Web Teams and web Zoom do not yet have dedicated tile adapters. A call with
several remote participants also needs live validation.

Captions, when already enabled, remain an optional source of additional evidence.
A unique five-word phrase can match a caption to the local transcript, but a
wrong caption language may prevent that match. Quill no longer enables captions
by default. Set `auto_meeting_captions` to `true` to restore that behavior.

Your microphone uses the configured local name, captured in session metadata
at recording time. For several people sharing your microphone, turn on
**Shared microphone** in **Meetings → Speakers** (it writes `shared_microphone`
in the configuration file). Quill then separates those voices too and does not
name them after you, from a local tile, by microphone majority or by roster
elimination. Each recording keeps the setting it started with; changing it does
not relabel existing recordings.

Optional configuration in `~/.config/quill/config.json`:

```json
{
  "speaker_detection": true,
  "speaker_voice_memory": true,
  "auto_meeting_captions": false,
  "local_speaker_name": "Your name",
  "zoom_visual_speaker_detection": true,
  "shared_microphone": false
}
```

Preview a completed recording without changing it or invoking archive hooks:

```sh
quill transcribe /path/to/recording --output /tmp/speaker-preview
quill meetings --speakers
quill meetings --speaker-boxes
```

Use `--offline` to require cached local models. With Parakeet, `--no-speakers`
skips separation and `--remote-speakers 4` supplies a known count. With ElevenLabs,
`--no-speakers` skips name mapping while Scribe still diarizes; `--remote-speakers`
is rejected. `--force` replaces an
existing transcript and regenerates speaker IDs and names. Automatic counts
are estimates; similar voices, short interjections, echo, and overlapping
speech can still merge or split speakers.

Correct a separated speaker:

```sh
quill speakers label /path/to/recording --speaker system_1 --name "Alice"
```

Corrections make an exact JSON backup and update every matching turn.
A known one-to-one recording can be corrected with `--sole-remote-speaker`
instead of `--speaker`, explicitly confirming that all remote speech is from
that person. This includes otherwise unknown remote segments.
For an ElevenLabs recording, `--speaker meeting_1 --name "Alice"` names that
voice in the named copy with `manual` attribution, keeping the other voices'
names and attribution, as **Apply Names** does for every voice; the
original is unchanged. `--sole-remote-speaker` is refused there, because the
combined recording also contains your voice.
A rerun of diarization does not reuse manual names against potentially changed
speaker IDs. Run your archive sync separately to publish a correction.

Re-evaluate the optional named copy from cached ElevenLabs diarization and
recorded UI evidence, without uploading audio, local diarization or cleanup:

```sh
quill speakers refresh /path/to/recording --output /tmp/speaker-label-preview
quill speakers refresh /path/to/recording
```

Refresh preserves the original transcript and keeps exact backups. It rejects
edited wording, manual corrections and `--remote-speakers`; the same 95% gate
and inferences control the separate named copy. A previous named copy is removed when the
new evidence no longer passes. Older caches created with diarization disabled
cannot be refreshed: explicitly regenerate with `quill transcribe RECORDING
--engine elevenlabs --force`, which uploads audio again. Run archive sync
separately if needed; consumers of `transcript.json` receive the pure original.
Speaker tracking belongs to the running app. Fresh participant membership is
available when a recording starts, and a Meet room change inside the same tab
retains the recording while clearing old tile references and refreshing the
roster. Idle discovery collects UI metadata only, not microphone/system audio.
Turning meeting detection off also stops this discovery.

Quill can remember verified remote voices locally for later recordings. It
learns from sustained speaking-tile evidence or an explicit sole-speaker
confirmation. It averages independent, non-overlapping speech samples into
voice fingerprints; captions and predicted names cannot train the store.
Recognition requires at least nine clean speech windows, agreement across
multiple pooled samples, a strong similarity and runner-up margin, and no
conflicting current speaker or participant evidence. Uncertain voices remain
unnamed. Matches appear as `voice_fingerprint` in transcript attribution.

Fingerprints are stored in a private directory at
`~/Library/Application Support/Quill/SpeakerMemory/profiles.json`, with model
versioning and source-audio hashes to prevent duplicate enrollment and matching
a recording against itself. Audio is not uploaded for fingerprinting. Each
person retains at most 24 prototypes. Matching runs during post-call speaker
analysis; this does not add live audio recording outside calls.

Use **Remember speaker voices** in **Quill → Meetings**, or manage memory with:

```sh
quill speakers memory status
quill speakers memory status --enabled false
quill speakers memory status --enabled true
quill speakers memory learn /path/to/recording
quill speakers memory learn /path/to/recording --sole-remote-speaker "Alice"
quill speakers memory forget "Alice"
```

The `learn` command reads local audio and verified UI evidence without changing
existing transcripts. It skips recordings without enough reliable samples.
Transcription previews can use saved fingerprints but never enroll new ones.
Disabling memory preserves the store and stops automatic learning/matching.
Forgetting a person removes their saved fingerprints; it does not rewrite
previous transcripts.

`speaker-observations.jsonl` contains captured caption/activity evidence;
`speaker-analysis.json` stores turns and name evidence. Transcript schema
v2 preserves `speaker`, `source`, `speaker_name`, and `attribution` separately.
The matching Granola importer preserves those names while retaining legacy
transcript rendering. A diarization failure is logged and marked in the
transcript's `speaker_detection` field while the text is retained.

Tests cover word-boundary alignment, delayed/stale/self captions, conflicting
names, and offline one-, two-, three-, and four-voice audio
fixtures. The audio fixtures come from the public
[meeting-transcriber test suite](https://github.com/pasrom/meeting-transcriber/tree/main/app/MeetingTranscriber/Tests/Fixtures);
the four-voice sample is an AMI ES2004a excerpt (CC BY 4.0).
`tools/download-diarizer.py` can prepare the approximately 21 MB model cache.

## Transcription

Built in, on-device, automatic. The default engine is **Parakeet TDT 0.6B v3**
via [FluidAudio](https://github.com/FluidInference/FluidAudio)'s Core ML port.
It automatically detects and transcribes **English and Romanian** in their
original language, without changing settings between meetings. The
[model supports 25 European languages](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3).
Audio stays on your Mac.

The multilingual models download once on first transcription; `quill doctor`
checks the v3 cache specifically. Upgrading from the English-only v2 engine
requires a new model download, even if the old models are cached. Existing
`"engine": "parakeet"` configurations automatically use v3. Completed
transcripts are left as they are; this change applies to pending and future
transcriptions.

With Parakeet, each track is transcribed separately, shifted by its start
offset and merged by timestamp. ElevenLabs uses one aligned meeting recording.
Jobs run in a serial queue — you can
start a new recording while the last one transcribes. Unfinished jobs resume
on next launch (the filesystem is the queue: a session with `meta.json` but no
`transcript.json` is pending). Failures append to the session's
`transcribe.log` and never block later jobs.

To run the on-device English/Romanian regression after the v3 models are
cached, use `sh tools/test-transcription.sh`. It synthesizes disposable speech
with macOS's Samantha and Ioana voices and checks English, Romanian (including
diacritics), and switching back to English on the same engine. The regular
`swift test` suite skips this model-dependent test.

Choose the default engine in **Quill → Transcription**: **Parakeet v3** (on
this Mac) or **ElevenLabs Scribe v2** (in the cloud). The choice is saved and
applies to the next transcription job, including pending recordings. Choosing
ElevenLabs without a saved key is refused with "Save an ElevenLabs API key
first." Both tracks of a running job use the same engine. There is no silent
engine fallback.

Enter your ElevenLabs API key in the same pane; its status reads **Saved** or
**Not set**, with **Save** and **Remove**. Quill stores the key in
`~/Library/Application Support/Quill/elevenlabs-key`, a plain file only your
user account can read (mode 0600, inside a 0700 folder) and excluded from Time
Machine backups. The file is not encrypted: other processes running as your
user can read it, as with most command-line credentials. No system dialog is
shown when saving or reading it. The app, `quill transcription key set`,
`set --stdin`, `remove` and the transcription engine all use this file, which
is separate from configuration, recordings and the app bundle. The key is never
written to logs or JSON config. Quill refuses to read the file if other
accounts can access it or if it is not a regular file, and asks you to save the
key again. `quill transcription status` reports the file path as
`credential_storage`. Startup checks include the key, since reading it never
prompts.

Keys saved by earlier versions in Keychain are not migrated: after updating,
paste the key once in **Quill → Transcription**. The old Keychain item
**Quill: ElevenLabs API key** (service `com.bedeabza.quill.elevenlabs`) is no
longer read; you may delete it in Keychain Access.

ElevenLabs uses `scribe_v2`, automatic language detection, speaker diarization
and word timestamps.
Quill aligns both tracks using their saved start offsets, uses bundled
SpeexDSP echo cancellation to reduce system playback leaking into the mic,
then mixes the cleaned mic and direct system audio at half gain each into
one 16 kHz mono WAV. A recording with just one declared track is aligned
without mixing or echo cancellation. Missing/invalid declared tracks fail
before any upload. The original tracks remain unchanged.

One combined file is sent in one request, or its matching cached response is
reused. No external audio tools need to be installed. Echo reduction is best
effort: clipping, room acoustics, capture-clock drift and overlapping voices
can still limit accuracy. It does not guarantee the true number of people.
Transcription requests use a five-minute timeout.
Audio preparation and optional timeline-based name mapping run locally. The
selected transcript cleanup mode is skipped to preserve the original. The
archive hook runs after both outputs have been prepared. Standard
ElevenLabs account billing and request retention settings apply.

API failures leave the session pending. Successful responses are saved as
`elevenlabs-meeting-audio.wav.json` alongside the recording, keyed by the
combined audio checksum and model. The preparation manifest also validates
the original checksums, offsets and preparation version. Old per-track
responses remain available for audit and legacy speaker refresh, but are
never combined or reused as a meeting-wide response. Regenerating an old
recording therefore requires a new upload once; **Request a new ElevenLabs
transcript** subsequently invalidates only the combined response. No key is
included in these caches. A network failure after the service accepted a request can still
require a billed retry; the API does not provide exactly-once delivery here.

```bash
quill transcription status
quill transcription key set                  # hidden terminal prompt
quill transcription key set --stdin          # key supplied through stdin
quill transcription configure --engine elevenlabs
quill transcription configure --engine parakeet
quill transcription key remove
quill transcribe ~/Recordings/SESSION --engine elevenlabs --output /tmp/scribe-preview
```

Never pass an API key as a command-line argument. The per-run `--engine` option
does not change the saved selection. Standalone `transcribe` runs neither
cleanup nor archive publication; use `quill postprocess run` to test cleanup
on its output. Completed automatic recordings already follow that sequence.
`--offline` rejects ElevenLabs before any upload and requires cached models
with Parakeet. A missing key leaves recording and the Quill window available.

Whisper has been removed from the app and build. Existing `whisper_cpp` settings
resolve to local Parakeet until another engine is selected; upgrading never
silently enables cloud uploads. Historical transcripts keep their provenance.

## Config

Optional, at `~/.config/quill/config.json`:

```json
{
  "recordings_dir": "~/Recordings",
  "transcription": { "enabled": true, "engine": "parakeet" },
  "on_stop": "my-hook"
}
```

- `recordings_dir` — where sessions land. Resolution order: `--out` flag >
  config > `~/Recordings`.
- `transcription.enabled` — set `false` to just record.
- `transcription.engine`: `parakeet` (local default) or `elevenlabs` (uploads audio); also selectable in **Quill → Transcription**.
- `mic_voice_processing` — Apple's echo cancellation on the mic (default off).
  Set `true` when recording meetings through the speakers, so playback doesn't
  bleed into the mic track and get transcribed twice as "me". The trade: while
  the voice unit is live, macOS ducks other playback slightly (`.min` ducking
  is configured, but it can't be zeroed). On headphones there's no echo to
  cancel, so raw capture is the better default.
- `on_stop` — shell command spawned with the session directory as its
  argument, **after the transcript is written** (or right after recording if
  transcription is disabled). Wire it to whatever comes next: summarization,
  filing, indexing.

## Meeting detection

With **Automatic Meeting Recording** enabled in the menu or in **Quill →
Meetings**, Quill starts detected
meetings automatically and stops 30 seconds after the associated meeting tab or
call window closes. Native macOS notifications announce recording start and stop,
without asking for confirmation. Their appearance and visibility follow macOS
notification preferences and Focus settings. When Accessibility permission is
missing, **Allow meeting detection…** in the menu opens **Quill → Permissions**
to grant it. Turning the toggle off stops an automatically started
recording; manually started recordings remain under manual control. While
recording, the menu also offers **Keep Recording After Meeting Ends**, a
one-off action for that recording. Manually stopping a recording
suppresses automatic restart for that meeting until it ends or the toggle is
turned off and back on. A meeting stopped automatically after its countdown
starts a new recording on the next check (within about 2 seconds) if it
reappears.

Detection uses macOS Accessibility, without browser extensions. Brave, Chrome,
Edge, Safari, Firefox, Arc, and other browsers registered to handle web URLs are
inspected for exposed meeting tabs. Desktop Teams, Zoom, and Slack are inspected for
call controls and their meeting windows. Google Meet, web Teams, web Zoom, and Slack
pages can be recognized when the browser exposes the relevant meeting URL.
Background tab labels maintain a previously identified meeting, but cannot
start recording by themselves.

Slack huddles use the same automatic recording toggle in the desktop app and
browser. Detection requires joined huddle controls, such as Leave huddle or
Leave with microphone controls. Opening Slack, browsing chats, or seeing a
Start/Join huddle button does not start recording. A complete, visible return
to Start/Join controls after leaving begins the usual 30-second stop countdown,
even when the Slack window or tab stays open. Browser huddle controls are read
only from their Slack page. Hidden or incomplete reads do not infer an end.

Slack speaker names come from the huddle's participant grid in the desktop app
and browser. Quill samples each peer's speaking indicator, excludes your local
name, and discovers participants as they join, leave, or change their display
name. Keep the huddle grid visible for live speaker attribution. The native
pop-out supplies speaker evidence even when recording was linked to Slack's
main window. Muting, video state, chat profiles, and roster membership alone
never count as speaking. Ambiguous or unavailable indicators leave speech
unnamed rather than assigning it to another participant.

Desktop Zoom hides its meeting window while you share your screen. Zoom's
share windows (its share toolbar or status bar, a Stop Share, Stop Sharing,
Pause Share or Resume Share button, or a floating panel of participant videos) keep an already detected
meeting present while Zoom runs call audio (Core Audio's per-process running
state; no audio is read); they never start one. A share window without call
audio, or call audio without a recognized window, makes the missing meeting
window an uncertain read: recording continues and the status reads "Meeting
status unavailable". When the meeting window returns, the same meeting and
its speaker tracking continue. Leaving
the meeting closes the window and releases Zoom's audio, which starts the
usual 30-second countdown. When the host ends the meeting, Zoom can keep the
emptied meeting window open behind a separate "The host ended this meeting"
window. That end screen, in any Zoom window, starts the countdown once the
meeting window shows no call controls and Zoom has released its call audio.
An end window already showing while the call had controls (left from an
earlier call) does not count.
The labels of Zoom's share windows and its end window still need confirming
live (see [docs/zoom-screen-sharing-validation.md](docs/zoom-screen-sharing-validation.md)
and [docs/runaway-recording-validation.md](docs/runaway-recording-validation.md)).

Browser/app versions and accessible labels vary. Closed tabs and windows are
end signals; recognized English-language end screens are also supported. A
hidden control, mute, silence, switching tabs, or a failed Accessibility read
does not authorize stopping on its own. If a browser hides its tab
information, or an app keeps the window open without an identifiable end
screen, Quill continues recording and reports that meeting status is
unavailable. Manual stopping stays
available. Calls in other UI languages need matching accessible labels.

A safety net catches a call that ends without Quill noticing. While
recording, Quill measures the sound level of each track's audio buffers
(levels only; nothing is analysed further, stored or uploaded); a buffer at
about -45 dBFS or louder counts as sound. When the recording's meeting has
not read as present for 10 minutes, and the two tracks together had fewer than
30 seconds of sound in those 10 minutes, an automatically started recording
stops, and its stop notification says why. A Zoom meeting whose window is
missing while Zoom still runs call audio counts as a live call, so a silent
screen share is not stopped; a share joined with phone audio (Zoom runs no
call audio) is uncertain, so 10 silent minutes in it do stop an automatic
recording. A manually started recording, or one set to **Keep Recording After
Meeting Ends**, is never stopped this way: Quill sends one "Still recording"
notification per quiet stretch, also with meeting detection off. Kept
recordings and recordings with detection off count those 10 minutes from
their start, not from meeting reads. A recording
stopped this way keeps its silent last 10 minutes; tracks are never trimmed.
The net still needs live validation.

The feature is on by default and can be disabled in the menu, in
**Quill → Meetings**, or with
`"meeting_detection": false` in the existing configuration file. Recordings,
transcription, and `on_stop` archive hooks retain their normal behavior.

Teams meetings in Chrome and other supported browsers start recording only after
joined-call controls are visible in the Teams page. English and Romanian controls,
including popup and microphone-toggle buttons, are recognized. Prejoin/lobby pages
and another tab's controls do not start recording. Quill must already be running
with **Automatic meeting recording** enabled and Accessibility access granted.
See [Teams browser validation and limits](docs/teams-browser-recording-validation.md).

For read-only diagnostics, use `quill meetings` or `quill meetings --watch`.
The output lists app/service and detection state, without meeting content.
`--windows` adds each desktop meeting app's window titles and button labels,
which can include participant names, and whether the app is running audio.

## CLI

```sh
quill                        # run the menu-bar daemon (^C to quit)
quill run --out <dir>        # custom recordings root (default ~/Recordings)
quill doctor                 # check permissions, recordings folder, models
quill install --launch-at-login
quill install --uninstall
```

## Stack

- **Swift** — single SPM executable target
- **Core Audio process tap** (`AudioHardwareCreateProcessTap`, macOS 14.2+) —
  system audio capture via a private aggregate device
- **AVAudioEngine** — mic capture
- **AVAudioFile** — streaming AAC encode into ADTS `.aac`
- **FluidAudio / Parakeet** — on-device Core ML transcription
- **NSStatusItem** — the menu-bar menu, which opens the single Quill window

## Gotchas

- A global tap records *everything* the Mac plays — notification dings,
  music, all of it. Don't play Spotify during meetings (or ask for a
  per-process picker if it bothers you).
- If recordings come out silent, check System Settings → Privacy & Security →
  Screen & System Audio Recording.
- Both current engines recognize English and Romanian automatically. Transcript
  cleanup can correct wording, but still requires review for names and ambiguous speech.
- The app bundle provides Quill's identity and permission descriptions. Ad hoc
  signed rebuilds lose the Accessibility and Screen Recording grants; create the
  local signing identity once (see Install) to keep them.
- SwiftPM normally records the deployment target (15.0) as the SDK version,
  which draws the macOS 15 look. `Package.swift` passes
  `-platform_version macos 15.0 26.0` to the linker, so binaries record SDK 26
  (the current macOS look) while still requiring only macOS 15
  (`otool -l` shows minos 15.0, sdk 26.0).
