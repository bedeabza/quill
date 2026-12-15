---
title: "A Zoom call ended by the host kept recording for 3.5 hours"
date: 2026-12-15
status: done
affects: "meeting detection, automatic stop, recording durability"
---

## Context

`~/Recordings/2026.12.15-0818` was started automatically for a Zoom call at
08:18:10 and never stopped. The call ended at about 08:26:30; Quill kept
recording until it crashed at 11:58 (rca-004). The crash left no `meta.json`
and two unreadable tracks, so the window showed the recording as unfinished.

## Evidence

- Meeting ID `92408:9`: pid 92408 is `/Applications/zoom.us.app` (desktop
  Zoom), still running today with the same pid.
- Zoom released its call audio at 08:26:28.5: `zoom.us` logged
  `setPlayState Stopped` for output and input, and `coreaudiod` logged
  `Report client 92408 running: no`. Zoom did not start call audio again
  before 11:59. The system track is digital silence from 08:26:30.
- Quill's screen-capture permission check (`TCCAccessRequest`), which runs
  every 2 s only while the known Zoom meeting window lists video tiles, ran
  until 08:26:26 and never again. The last speaker observation is 08:26:28.
- Zoom still has a window named "The host ended this meeting" (CoreGraphics
  window 1095826, created just before the meeting window 1095827, which is
  gone today). The host ended the meeting; Zoom showed that window.
- `MeetingEvidence.isEndMessage` knew "the host has ended this meeting" but
  not "The host ended this meeting", and the scanner looked for end messages
  only inside the meeting window itself.
- Quill's stderr went to `/dev/null` (the process was not under launchd), so
  the scanner's reads after 08:26:28 were not recorded. A meeting window that
  closed while Zoom's audio was released would have read as ended and stopped
  30 s later; it did not stop, so the meeting kept reading as uncertain (or
  present) for 3.5 hours.
- 08:29–09:02, Brave's audio helper used the microphone, most likely a
  browser call. Its remote audio is in the untrimmed `system.caf` kept
  in the recording's backup; no separate recording started because one was
  still running.

## Root cause

The end of the call produced no read that Quill accepts as an end, and an
uncertain read never stops a recording. Two Zoom states can do this, and the
logs cannot tell which one happened:

1. Zoom kept its emptied meeting window open behind the separate "The host
   ended this meeting" window: no call controls and no recognized end message
   in the meeting window read as **unknown**.
2. The meeting window closed but a Zoom share window (toolbar or status bar)
   was still listed: since 8b40fa7 that read as **present**, even with Zoom's
   call audio released.

Nothing bounded either state: with no positive end read, the recording ran
until the app crashed.

The crash then exposed a second problem: both tracks are AAC in CAF, whose
packet table AVAudioFile writes only when the file is closed. The tracks had
3.5 hours of data but no packet table, so AVAudioFile, `afinfo` (0 s) and
FFmpeg ("Missing packet table") could not read them. The comments and README
claimed CAF "needs no finalization pass".

## Fix

- "The host ended this meeting", "This meeting has been ended by host" and
  "…by the host" are end messages. For desktop Zoom, an end message in any Zoom
  window ends the meeting when the meeting window shows no call controls and
  Zoom has released its call audio (`MeetingEvidence.ZoomEndWindows`); end
  windows already listed while the call had controls are ignored.
- A Zoom share window keeps a meeting present only while Zoom runs call audio;
  without it the read is uncertain (`MeetingEvidence.closedCallWindow`).
- Safety net (`MeetingPolicy.checkSilence`, `SoundActivity`): when no meeting
  has read as present for 10 minutes and both tracks together had fewer than
  30 seconds of sound (buffers at -45 dBFS or louder) in that time, an
  automatic recording stops; a manual or "keep recording" one gets one
  "Still recording" notification per quiet stretch. A Zoom meeting whose
  window is missing while Zoom runs call audio counts as live.
- README and code comments no longer claim CAF tracks survive a crash.

Replaying this recording's levels through the net: the call was the last
present read (08:26:28); 732 seconds after it had sound (the Brave call and
notification sounds); the net would have stopped the recording at 09:11:02.

## Recovery of 2026.12.15-0818

Dragos chose to recover 08:18–08:27 only.

1. Exact backup first: `recovery-backup-20261215161101/` inside the recording
   holds the four original files, SHA-256 verified.
2. FFmpeg's AAC decoder decodes a whole CAF data chunk sent as one packet: it
   consumes one raw AAC block per frame and keeps the rest. A small C program
   against Homebrew's libavcodec (ASC `1308` mic, `1190` system, data offsets
   16384 and 28672) decoded both tracks without errors: mic 518.78 s
   (08:18:13 to the AirPods disconnect at 08:26:52), system 13 196.6 s
   (08:18:10 to the 11:58 crash).
3. Alignment: the last non-zero system sample, at 498.35 s, matches Zoom's
   audio stop at 08:26:28.475, putting the system track's start at 08:18:10.13,
   the session start. The mic started about 3.3 s later (capture start logs;
   ±0.2 s).
4. Trimmed to 08:26:33 (meeting clock 502.87 s), written as ALAC CAF of the
   decoded audio (lossless from here on), with `meta.json` as
   `RecordingSession` writes it plus a `recovered` note.
5. `MeetingAudio.prepare` on a staging copy produced `meeting-audio.wav` of
   502.87 s; that file (same SHA-256) is what ElevenLabs received when Quill's
   startup queue transcribed the recording.

`quill recover` was not built: reading these tracks needs an AAC bitstream
parser (FFmpeg), which Quill does not ship.

## Open

- Recording durability: done in a follow-up. Tracks are ADTS `.aac`, a
  partial meta is kept while recording, and Quill finishes an unfinished
  recording at its next launch (`docs/crash-recovery-validation.md`).
  `2026.10.29-0819`, an earlier crash (about 16 minutes of system audio in
  CAF), stays Unfinished by Dragos's choice.
- Which of the two Zoom states held this recording; `quill meetings --windows`
  after the next host-ended Zoom call shows it (see the validation doc).
