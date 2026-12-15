---
title: "Quill crashes restarting the microphone on a stale input format"
date: 2026-12-15
status: done
affects: "microphone recording, app availability, recording finalization"
---

## Context

Quill 1.5.3 (14), running since 2026-12-13 10:12, aborted at 2026-12-15
11:58:08 while AirPods were connecting. Dragos had an important meeting
minutes later; Quill stayed down until it was relaunched by hand at 15:47.

## Evidence

- Crash report `quill-2026-12-15-115811.ips`: SIGABRT from an uncaught
  `NSException` on the main thread, in
  `MicRecorder.scheduleRestart` → `restart(voiceProcessing:)` →
  `attach(voiceProcessing:)` → `installRawTap` →
  `-[AVAudioNode installTapOnBus:bufferSize:format:error:block:]` →
  `AVAudioEngineGraph::InstallTapOnNode`.
- Unified log, 11:58:08.295: `Format mismatch: input hw <1 ch, 48000 Hz,
  Float32>, client format <2 ch, 44100 Hz, Float32, deinterleaved>`, then
  `Terminating app due to uncaught exception 'com.apple.coreaudio.avfaudio',
  reason: 'Failed to create tap due to format mismatch'`. 2 ch 44.1 kHz
  deinterleaved is AVAudioEngine's default when its input unit is bound to no
  device; just before, `Error setting device on iounit, err = 1852797029`
  ('nope').
- A recording was in progress. `~/Recordings/2026.12.15-0818` has `mic.caf`
  last written 08:26, `system.caf` last written 11:58, and no `meta.json`
  (written only on stop). Its last speaker observation is 08:26:28.
- 08:26:52, AirPods left: `default input device changed`, the engine stopped,
  the restart built a new engine, and that engine logged `Error setting device
  on iounit` ('nope') and a 2 ch 44.1 kHz client format. The restart returned
  success, yet no buffer ever arrived: `mic.caf` stops growing at 08:26 and no
  further restart is logged. The microphone was lost for 3.5 hours without a
  retry. The 11:58 notification came from that same engine.
- `launchctl print gui/501/com.digimata.quill`: `runs = 1`, `last exit code =
  0`, `state = not running`. The plist already has `KeepAlive` with
  `SuccessfulExit` false. The crashed process was started at 10:12:00, a
  minute after the last landing, by `tools/deploy-app.sh`, which reopens Quill
  with `open`: outside launchd, so launchd had nothing to relaunch.

## Root cause

1. `attach` read the input's client format (`outputFormat(forBus: 0)`) and
   checked only that it was non-zero. A fresh engine that cannot bind the new
   device keeps a default client format that no longer matches the hardware.
   AVFAudio raises an Objective-C exception for a tap at such a format, which
   Swift cannot catch, so the app aborted instead of retrying.
2. A started engine that never delivers a buffer counted as a successful
   restart, so nothing retried after 08:26.
3. Every launch path except the login service (Finder, `open`, the deploy
   script) runs Quill outside launchd, which then cannot relaunch it.

The mic restart runs only while recording: `scheduleRestart`, the default
input listener and the engine configuration observer are all gated on
`isRecording` or a live engine generation. Quill does not restart the
microphone while idle; the crash looked idle because the recording that was
running had no `meta.json`.

## Fix

- `MicRecorder.inputFormatProblem` reads the hardware and client formats of
  the input right before tapping: either at 0 Hz or 0 channels, or (raw
  capture) a client rate or channel count other than the hardware's, is
  `inputNotReady`, retried with the existing 1, 2, 5 s backoff.
- `QuillObjC` (a small Objective-C target) wraps `installTap`, the voice
  processing `connect`, `prepare` and `start` in `@try/@catch`; an exception
  becomes `RecorderError.audioException`, also retried.
- A started engine that delivers no buffer within 5 s is restarted.
- A recording that starts while the input is not ready starts without the
  microphone and retries, rather than failing. If the microphone never
  attaches, `meta.json` lists only `system.caf`.
- Quill opened outside launchd while the loaded login service runs the same
  executable starts the service with `launchctl kickstart` and exits, so launchd
  supervises every copy (`tools/deploy-app.sh` inherits this through `open`).

Not touched: `TranscriptPlayback` plays through `AVPlayer` and a composition,
with no `AVAudioEngine` graph or taps; `SystemAudioRecorder` captures through a
Core Audio process tap and an IOProc, also without `AVAudioEngine`.

## Open

- Why the 08:18 recording kept running for 3.5 hours after the call ended at
  about 08:26 is not explained by this crash. The meeting policy stops only
  when the meeting reads as ended; an unreadable observation never stops.
  Worth a separate look.
- `2026.12.15-0818` has no `meta.json`, so it is not transcribed. Its audio
  is intact on disk.

## Validation

See `docs/microphone-continuity-validation.md`, "Restart safety (rca-004)".
