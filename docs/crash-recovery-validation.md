# Recordings survive a crash

## Behaviour

- **Tracks are ADTS.** New recordings write `mic.aac` and `system.aac`: the
  same AAC encoder, sample rates, channels and bitrate as the CAF tracks
  before (`AACTrack.create`), about 73 MB per hour together. Every AAC frame
  carries its own header, so a file cut off at any point reads back to its
  last complete frame with AVAudioFile, `afconvert` and AVFoundation playback.
  AAC in CAF (and M4A) stayed unreadable until close, because their packet
  table or index is written then (rca-005).
- **Encoder delay.** ADTS does not record the encoder's 2112-frame start-up
  delay (`AACTrack.primingFrames`, the same at 16, 24 and 48 kHz): a decoded
  track begins with that much silence. `RecordingSession` takes each track's
  start as its first buffer's time minus that delay, so `start_offset_ms` and
  `audio_started_at` describe file time 0 and transcript timestamps, the
  meeting mix and speaker evidence stay on the meeting clock. Microphone gaps
  are shifted from the first real sample, as before. AVFoundation skips the
  delay when it plays an ADTS track, so transcript playback places `.aac`
  tracks that much after their offset.
- **While recording.** The session holds an exclusive `flock` on
  `.recording.lock` from creating its folder until stop (on a volume without
  locks it records unlocked and logs that the recording cannot be recovered;
  recovery cannot lock such a folder either, so it never touches it). Every second it
  rebuilds what `meta.json` would say without `ended` and `duration_seconds`
  (tracks, offsets, gaps closed so far, title, local speaker name, shared
  microphone) and writes `meta.partial.json` atomically when that changed.
  A clean stop writes `meta.json` atomically, removes `meta.partial.json` and
  releases the lock. `meta.json` still means "finished", so the transcription
  queue and every reader of it are unchanged.
- **At launch,** before the transcription queue rescans, `RecordingRecovery`
  looks at each folder in the recordings root with `meta.partial.json` and no
  `meta.json`, and skips any whose lock another process holds (the kernel
  drops the lock of a process that died), and checks again under the lock
  that the recording did not finish meanwhile. For the rest:
  - each listed track is opened; tracks with no readable audio are dropped,
    and a folder with none is left as it is;
  - `ended` is `audio_started_at` plus the latest track end (its offset plus
    its length), `duration_seconds` follows from `started`;
  - the partial's microphone gaps are kept; a microphone track ending at least
    1 s before the end adds a trailing gap; no readable microphone track is
    one gap over the whole recording;
  - `recovered` holds the time and a note; `participants.json` gets the
    recording's `audio_started_at`, as a clean stop does;
  - `meta.json` is written, `meta.partial.json` removed, and one notification
    says the recording was recovered. It is queued like a clean stop (with
    transcription off, the `on_stop` hook runs instead): with ElevenLabs selected that is one upload at that launch of
    the same audio a clean stop would have sent.
- **Never changed:** the tracks themselves (no trimming, no re-encoding), and
  folders without `meta.partial.json`: recordings from before this change,
  including the crashed CAF `2026.10.29-0819`, stay **Unfinished**.
- **Fixed spots that named `.caf`:** the Recordings list accepts folders with
  `mic.aac`, `system.aac` or `meta.partial.json`; `quill transcribe --output`
  links the `.aac` tracks into its preview folder; the Permissions hint
  names `system.aac`; `tools/deploy-app.sh` refuses to quit Quill while it has
  an `.aac` or `.caf` file open for writing. Everything else reads the files
  listed in `meta.json`, so old `.caf` recordings keep working unchanged, with
  the same checksums and cached responses.

## Validation

- `swift test`: 293 tests, 11 skipped, 0 failures. New, in
  `CrashRecoveryTests`:
  - `testTrackReadsBackBeforeItIsFinished`: 3 s written through `MicTrack`
    into an open ADTS track; a copy of the bytes on disk before close (what a
    crash leaves) reads back to within 4096 frames, at the tone's level.
  - `testDecodedTrackStartsAfterTheEncoderDelay`: a click at frame 10 000
    decodes 2112 ± 8 frames later at 48, 24 and 16 kHz.
  - `testSessionKeepsAPartialMetaUntilItStops`: a real `RecordingSession`
    writes `meta.partial.json`, recovery leaves it alone while the session
    holds its lock, and stop replaces it with `meta.json`.
  - `testRecoveryFinishesAnUnfinishedRecording`: `ended`, duration, offsets,
    title, the partial's gap plus a trailing microphone gap, the `recovered`
    note, the roster's `audio_started_at`, unchanged track bytes; the queue's
    `SessionMeta` and the Recordings list read it as finished; a second run
    does nothing.
  - `TranscriptPlaybackTests.testCompositionPlacesAnADTSTrackAfterItsEncoderDelay`:
    a 24 kHz ADTS track at offset 0.5 s is first heard at 0.588 s (0.500
    without the correction, measured).
  - `testRecoveryLeavesWhatItCannotReadAndDropsAnEmptyTrack`: a pre-change
    CAF folder and a folder with an unreadable track are untouched; an empty
    microphone file is dropped and becomes one gap.
- Formats under `kill -9` (scratch writer using `AVAudioFile` with Quill's
  settings, a 440 Hz tone in 4096-frame buffers at real time, killed after
  7 s, read with `afinfo`, AVAudioFile, AVURLAsset and `afconvert`):

  | Track | After `kill -9` | Size per hour |
  |---|---|---|
  | AAC in CAF (before) | 0 s, unreadable everywhere | 29 MB mic, 44 MB system |
  | AAC in CAF with `kAudioFilePropertyDeferSizeUpdates` 0 | 0 s, unreadable | same |
  | AAC in M4A | cannot open | same |
  | **ADTS `.aac`** | every written frame reads back | same as CAF |
  | LPCM 16-bit CAF | reads back | about 1 GB |
  | IMA4 CAF | reads back | about 280 MB |

  Eight more kills at random moments while writing stereo ADTS at 300× real
  time all read back every written frame. A file cut 137 bytes into its last
  frame reads back without that frame. A one-hour ADTS track (29 MB) opens
  and decodes fully in 0.7 s.
- End to end, once: a scratch recorder built from `AACTrack.swift` held
  `.recording.lock`, wrote `meta.partial.json`, and wrote a 24 kHz mono and a
  48 kHz stereo track in real time. While it ran, `RecordingRecovery.recoverAll`
  returned nothing. After `kill -9` at 21.7 s written, it recovered the folder:
  `meta.json` with `duration_seconds` 22 and the `recovered` note, both tracks
  21.67 s (including the encoder delay), `MeetingAudio.prepare` on a copy
  (local only, no upload) made 21.67 s of meeting audio, transcript playback
  composed 21.63 s, and the Recordings list showed it as finished and
  regenerable.

## Live checks (Dragos)

- A short real recording writes `mic.aac` and `system.aac`; it transcribes,
  plays from a turn in time with the speech, and the meeting mix sounds right.
- AirPods connecting mid-recording still continue the same microphone track.
- `sh tools/deploy-app.sh` still refuses to quit Quill while it records.
- Optional: during a throwaway manual recording, `kill -9` Quill; at the next
  launch a "recording recovered" notification appears and the recording is
  transcribed.
