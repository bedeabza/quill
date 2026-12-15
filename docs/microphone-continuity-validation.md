# Microphone continuity across input changes

## Behaviour

- `MicRecorder` records the default input. When the engine reports a
  configuration change it did not survive (`AVAudioEngineConfigurationChange`
  with the engine stopped or the input format changed), or the default input
  device changes, capture restarts on the current default input after 0.3 s
  (one restart per burst of notifications). A restart that fails, for example
  while a Bluetooth input is still connecting or reports no format yet, is
  retried after 1 s, 2 s, then every 5 s; beyond 10 restarts a minute the next
  waits for the minute to pass. Notifications for an engine already replaced
  are ignored. The restart uses the configured `mic_voice_processing`; the
  first-second liveness check runs again and can still fall back to raw
  capture.
- Before tapping, a restart reads the input's hardware format
  (`inputFormat(forBus: 0)`) and client format (`outputFormat(forBus: 0)`) on
  the new engine. Either at 0 Hz or 0 channels, or for raw capture a client
  rate or channel count other than the hardware's, fails the restart as "input
  not ready", retried on the schedule above. `installTap`, the voice
  processing `connect`, `prepare` and `start` run inside an Objective-C
  `@try/@catch` (`QuillObjC`): an AVFAudio exception fails the restart the same
  way instead of aborting the app (rca-004).
- A started engine that delivers no buffer within 5 s (bound to no device
  after `Error setting device on iounit`) is restarted.
- A recording that starts while the input is not ready starts without the
  microphone and retries; `mic.caf` then begins later, by its start offset.
  Other microphone failures at start still fail the recording, as before.
- The restart runs only while recording: the default input listener, the
  engine configuration observer and every scheduled restart are gated on the
  recording and the live engine. Nothing restarts the microphone while idle.
- The same `mic.caf` continues. `MicTrack` resamples a new input to the track's
  rate (set by the first input), flushes the resampler's last milliseconds
  before a restart, and writes the time between the last buffer and the first
  new one as silence, measured on the host clock, so the track
  stays aligned with `system.caf`. The liveness fallback no longer deletes the
  file: the silent second stays in the track at its real time.
- `meta.json` gets `microphone_gaps`: every stretch the microphone missed, in
  seconds on the transcript clock (`[]` when none). A capture that could not
  restart leaves a trailing gap up to the stop; a microphone that never
  delivered audio is one gap over the whole recording.
- Each transcription writes the gaps to `transcribe.log`
  (`microphone not recorded (meeting clock): 387.5–389.1 s`).
- The Recordings detail shows one secondary line under the participants, with
  a `mic.slash` symbol, for gaps of at least 5 s: "Microphone stopped at 6:27.
  Your voice after that wasn’t recorded." for an early stop, otherwise
  "Microphone not recorded 20:00–21:00, …". Recordings without
  `microphone_gaps` (made before this change) only show an early stop of at
  least 60 s, derived from the length of `mic.caf` plus its start offset
  against `duration_seconds`. Across the 158 existing recordings, 51 end their
  microphone 5.6–40.5 s early (the call ended; Quill stopped after its 30 s
  countdown) and 14 lost 1,084–26,318 s; 60 s separates the two.
- Nothing about transcription, uploads, the combined meeting recording, cached
  responses or speaker naming changes.

## Incident

2026.11.11-1136 (Teams with Emil Muthu, 40 min): AirPods connected 6:27 into
the recording. The unified log shows `default input device changed`, then
`AUHAL: Device 718 died!`, and the engine stopped; `mic.caf` ends at 387.2 s
while `system.caf` runs 2383.5 s. Teams lit Dragos's tile for about 1,129 s
after that, none of it recorded anywhere. Scribe heard one voice, correctly
named Emil Muthu.

Two older recordings have the same symptom (`2026.11.02-0915`: 6 s of mic in
3,560 s; `2026.10.22-1129`: 313 s in 2,130 s). The unified log no longer holds
entries for those dates, so their cause could not be confirmed.

## Validation

- `swift test`: 245 tests, 11 skipped, 0 failures. `MicTrackTests`:
  - 1 s at 48 kHz, a restart, then 1 s at 24 kHz starting 2.5 s later: one
    file of 4.5 s at 48 kHz (less the resampler's 20 ms filter latency), the gap
    1.0–3.5 s recorded and silent, the resampled tone at its original level.
  - A stop 0.3 s after the last buffer is no gap; 28 s later is a trailing gap.
  - Proved once with a throwaway test: 1 s at 24 kHz, a restart, then 1 s at
    48 kHz writes exactly 96,000 frames (95,040 without flushing the
    resampler).
  - `microphone_gaps` is read as stored and never re-derived when present
    (even empty); an older recording with a short `mic.caf` yields its early
    stop of 60 s or more, and not a 30 s shortfall; the notice and log texts.
- A real meeting recorded on the deployed build (2026.11.11-1419, 7 min)
  changed input near its end: the unified log shows `default input device
  changed` and `Device 190 died!` at 14:26:23, then capture on the built-in
  microphone. `meta.json` recorded one gap, 419.8–420.1 s; the track is
  digital silence there and speech before and after (−36 and −38 dBFS);
  `mic.caf` ends at 425.1 s on the meeting clock against 424.8 s for
  `system.caf`; `transcribe.log` lists the gap. That build had the first
  version of the restart (without the retry and flush added after review).
- Deployed with `sh tools/deploy-app.sh` and opened the Quill window: the
  2026.11.11-1136 detail shows "Microphone stopped at 6:27. Your voice after
  that wasn’t recorded."; a recording with a complete microphone track shows
  no line.

## Restart safety (rca-004)

2026-12-15: the 08:18 recording lost its microphone when AirPods left at
08:26 (the new engine was bound to no device and never delivered a buffer,
yet counted as restarted), and at 11:58, as AirPods connected, a restart
tapped a 2 ch 44.1 kHz client format against 1 ch 48 kHz hardware. AVFAudio
raised `Failed to create tap due to format mismatch` and Quill aborted. Full
evidence in `.issues/rca-004-mic-restart-format-crash.md`.

- `swift test`: 279 tests, 11 skipped, 0 failures. `MicRecorderTests`:
  - the incident's formats (hardware 1 ch 48 kHz, client 2 ch 44.1 kHz) are
    not ready for a raw tap, nor a rate-only or channel-only mismatch; matching
    formats are; voice processing accepts differing nonzero formats; 0 Hz on
    either side is not ready in both modes;
  - format and exception failures are transient (retried, and a recording
    starts without the microphone); file and engine-start errors are not;
    retry delays 1, 2, 5, 5 s;
  - `QuillObjCException` turns a raised `com.apple.coreaudio.avfaudio`
    exception into an `NSError` with its name and reason;
  - a real AVFAudio exception (a second tap on one mixer bus) inside
    `MicRecorder.catchingObjC` becomes `RecorderError.audioException`;
  - the launch hand-off applies only when the job launchd has loaded (its
    `program` in `launchctl print`, not the plist on disk) runs this same
    executable, and never to launchd's copy; `quill run --out` never hands off;
  - a session whose microphone never attached writes `meta.json` with only
    `system.caf` in `files` and `start_offset_ms`, and one gap over the whole
    recording.
- Proved once: the same tests pass in an optimized build
  (`swift test -c release -Xswiftc -enable-testing --filter MicRecorderTests`),
  so the exception unwinds through optimized Swift frames to the catch.
- On this Mac's built-in microphone a fresh `AVAudioEngine` reports hardware
  and client formats of 1 ch 48 kHz both, so a healthy raw input passes the
  check.
- Deployed with `sh tools/deploy-app.sh`: `open` started the app, which
  handed itself to `com.digimata.quill`; `launchctl print` then shows the job
  running under launchd (`runs` went from 1 to 2, the running pid is the
  job's) and the Quill window opens with the recordings list.

## Live checks (Dragos)

Real device switches cannot be exercised from a worktree:

1. Start a test recording on the laptop microphone, connect AirPods, speak,
   disconnect them, speak, stop.
2. `afinfo mic.caf` and `afinfo system.caf`: durations within about a second.
3. `meta.json` `microphone_gaps`: short gaps (under a second or two) at the two
   switches; no trailing gap.
4. Play `mic.caf` around the switches: your voice on both sides, at the right
   time against `system.caf`.
5. Repeat with `mic_voice_processing` on, and once choosing another input in
   System Settings › Sound mid-recording.
6. While idle, connect and disconnect AirPods a few times: Quill keeps running.
7. Start a recording right as AirPods connect: the recording starts, and
   `mic.caf` has your voice once they are connected.
