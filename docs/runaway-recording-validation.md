# Runaway recordings end

## Behaviour

- **Zoom host-ended screen.** "The host ended this meeting", "This meeting has
  been ended by host" and "This meeting has been ended by the host" are end
  messages. For an established desktop Zoom meeting whose window is still
  listed, an end message in any Zoom window (Zoom shows it in its own window)
  reads as **ended** when the meeting window shows no call controls and Zoom
  is not running call audio. The usual 30-second countdown follows. A live
  call (call controls or call audio) never ends on a lingering end window, and
  end windows already listed while the call had controls (left from an
  earlier call) are ignored for that meeting.
- **Zoom share windows need call audio.** For a Zoom meeting whose window is
  gone: another call window → present; a share window while Zoom runs call
  audio → present; a share window without call audio, or call audio without a
  share window → unknown (recording continues); neither → ended. Before, a
  share window alone read as present.
- **Long-silence safety net.** `SoundActivity` marks each second in which a
  mic or system buffer had an RMS of -45 dBFS or more (levels only; buffers
  are not kept). Every second while recording, `MeetingPolicy.checkSilence`
  looks at the last 10 minutes:
  - it acts only when the recording's meeting has not read as present for 10
    minutes (counted from the recording's start or its last present read;
    kept recordings and detection off count from the start only) and the two tracks
    together had fewer than 30 seconds with sound;
  - a recording meeting whose window is missing while Zoom runs call audio
    counts as present (live call), so a silent screen share is never stopped.
    A share joined with phone audio (no Zoom call audio) reads uncertain, so 10
    silent minutes in it stop an automatic recording;
  - an automatic recording with automatic stop on stops. Its stop
    notification reads "No meeting and no sound for 10 minutes. Your recording
    is being prepared for transcription." The meeting stays dismissed, so an
    uncertain meeting cannot restart it;
  - a manual recording, a "Keep Recording After Meeting Ends" one, or any
    recording with meeting detection off is never stopped: one "Quill: Still
    recording" notification per quiet stretch. Sound for 30 seconds or a
    present read starts a new stretch;
  - unreadable buffer formats count as sound, so they can never stop a
    recording. Tracks are not trimmed; a stopped recording keeps its silent
    last 10 minutes.
- Unchanged: an uncertain read alone never stops a recording; the 30-second
  countdown on a confirmed end; the mic watchdog (rca-004) restarts the
  microphone, and a dead microphone simply counts as silent.

## Incident

See `.issues/rca-005-zoom-host-ended-runaway-recording.md`. Zoom call
`92408:9` (2026.12.15-0818): the host ended it at 08:26:28, Zoom released its
audio, Zoom showed "The host ended this meeting", and Quill recorded until it
crashed at 11:58.

## Validation

- `swift test`: 287 tests, 11 skipped, 0 failures. New, in
  `RunawayRecordingTests`:
  - `testZoomHostEndedScreenEndsTheMeetingOnceCallAudioIsReleased`: the
    phrasing is an end message; the end screen ends only without call controls
    and without call audio.
  - `testLeftoverZoomEndWindowDoesNotEndALaterCall` (review finding): an end
    window listed while the call had controls never ends it; a new one does.
  - `testAutomaticRecordingStopsAfterTenQuietMinutesWithoutAMeeting`: the
    incident's shape, present until 500 s, unknown after: no stop at 1099 s,
    stop at 1100 s with 29 audible seconds.
  - `testSoundOrAPresentMeetingKeepsRecording`,
    `testZoomCallAudioWithHiddenWindowIsNeverSilenceStopped` (an hour of
    unknown reads with call audio and no sound never stops),
    `testManualAndKeptRecordingsAreAnnouncedOnceButNeverStopped`,
    `testSilenceStopDoesNotRestartTheUncertainMeeting`,
    `testSoundActivityCountsSpeechSecondsNotRoomNoise` (-60 dBFS is not
    sound, -29 dBFS is, mono and interleaved stereo; an Int16 buffer counts as
    sound).
  - `ZoomMeetingEvidenceTests.testSharingNeverEndsAnEstablishedZoomMeeting`
    now asserts share window + call audio → present, share window alone →
    unknown.
- Proved once: the 0818 recording's decoded tracks replayed through the net's
  rules (10 ms system buffers, 85 ms mic buffers, -45 dBFS, mic offset 3 s).
  732 seconds after the call's last present read had sound (a browser call
  08:29–09:02 and notification sounds); the net would have stopped the
  recording at 09:11:02 instead of running to 11:58.
- Measured on the same recording, for the threshold: 100 ms mic windows
  during the call have a median of -52.7 dBFS (quiet room) and 75th
  percentile -21.5 dBFS (speech); 43% are at -45 dBFS or more. The system
  track's quiet hour (09:20–10:40) is digital silence except 183 windows of
  notification sounds.

## Live checks (Dragos)

On the packaged app (`swift build -c release && python3 tools/package-app.py`,
or the deployed `~/Applications/Quill.app`):

1. Next Zoom call the host ends: the recording stops about 30 s after the
   "The host ended this meeting" window appears. If it does not, run
   `quill meetings --windows` while that window shows and keep the output.
2. Leave a Zoom call yourself: still stops within about 30 s.
3. Share your screen in Zoom for a minute: recording continues, one meeting.
4. Start a recording manually, stay silent for 10 minutes (no music): one
   "Quill: Still recording" notification; the recording continues.
5. Optional: after an automatic recording's meeting reads "Meeting status
   unavailable", 10 quiet minutes stop it with the "No meeting and no sound"
   notification.
