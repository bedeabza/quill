import AVFoundation
import XCTest
@testable import quill

/// 2026.12.15-0818: the host ended a Zoom call at 08:26:28, Zoom released its
/// audio, but the meeting read as uncertain and Quill recorded until 11:58.
final class RunawayRecordingTests: XCTestCase {
    let zoom = DetectedMeeting(id: "92408:9", app: "zoom.us", service: "Zoom")

    func testZoomHostEndedScreenEndsTheMeetingOnceCallAudioIsReleased() {
        XCTAssertTrue(MeetingEvidence.isEndMessage("The host ended this meeting"))
        XCTAssertTrue(MeetingEvidence.isEndMessage("This meeting has been ended by host"))
        var call = MeetingEvidence.ZoomEndWindows()
        XCTAssertFalse(call.ended(endWindows: [], callControls: true, callAudioRunning: { true }))
        // A live call never ends on an end window: not with controls, not with call audio.
        XCTAssertFalse(call.ended(endWindows: [7], callControls: true, callAudioRunning: { false }))
        XCTAssertFalse(call.ended(endWindows: [8], callControls: false, callAudioRunning: { true }))
        XCTAssertFalse(call.ended(endWindows: [], callControls: false, callAudioRunning: { false }))
        XCTAssertTrue(call.ended(endWindows: [8], callControls: false, callAudioRunning: { false }))
    }

    // Review finding: an end window left over from an earlier call, already
    // listed while this call had controls, must not end it.
    func testLeftoverZoomEndWindowDoesNotEndALaterCall() {
        var call = MeetingEvidence.ZoomEndWindows()
        XCTAssertFalse(call.ended(endWindows: [1095826], callControls: true, callAudioRunning: { true }))
        XCTAssertFalse(call.ended(endWindows: [1095826], callControls: false, callAudioRunning: { false }))
        XCTAssertTrue(call.ended(endWindows: [1095826, 1200000], callControls: false, callAudioRunning: { false }))
    }

    func testAutomaticRecordingStopsAfterTenQuietMinutesWithoutAMeeting() {
        var policy = MeetingPolicy()
        policy.recordingStarted(for: zoom, automatic: true, now: 0)
        _ = policy.update([zoom.id: .present(zoom)], now: 500)
        XCTAssertEqual(policy.update([zoom.id: .unknown], now: 502), .unavailable)
        XCTAssertEqual(policy.checkSilence(audibleSeconds: 0, now: 1099), .none)
        XCTAssertEqual(policy.checkSilence(audibleSeconds: Self.allowance - 1, now: 1100), .stop)
    }

    func testSoundOrAPresentMeetingKeepsRecording() {
        var policy = MeetingPolicy()
        policy.recordingStarted(for: zoom, automatic: true, now: 0)
        XCTAssertEqual(policy.checkSilence(audibleSeconds: Self.allowance, now: 5000), .none)
        _ = policy.update([zoom.id: .present(zoom)], now: 5000)
        XCTAssertEqual(policy.checkSilence(audibleSeconds: 0, now: 5599), .none)
        XCTAssertEqual(policy.checkSilence(audibleSeconds: 0, now: 5600), .stop)
    }

    // Zoom hides its window while sharing; its running call audio is a live call
    // even when nobody speaks (the 2026.11.11 share fix).
    func testZoomCallAudioWithHiddenWindowIsNeverSilenceStopped() {
        var policy = MeetingPolicy()
        policy.recordingStarted(for: zoom, automatic: true, now: 0)
        for second in stride(from: 0, through: 3600, by: 2) {
            _ = policy.update([zoom.id: .unknown], now: Double(second), callAudio: [zoom.id])
            XCTAssertEqual(policy.checkSilence(audibleSeconds: 0, now: Double(second)), .none)
        }
    }

    func testManualAndKeptRecordingsAreAnnouncedOnceButNeverStopped() {
        var manual = MeetingPolicy()
        manual.recordingStarted(for: nil, now: 0)
        XCTAssertEqual(manual.checkSilence(audibleSeconds: 0, now: 600), .notify)
        XCTAssertEqual(manual.checkSilence(audibleSeconds: 0, now: 601), .none)
        XCTAssertEqual(manual.checkSilence(audibleSeconds: Self.allowance, now: 700), .none)
        XCTAssertEqual(manual.checkSilence(audibleSeconds: 0, now: 1400), .notify)

        var kept = MeetingPolicy()
        kept.recordingStarted(for: zoom, automatic: true, now: 0)
        kept.keepRecording()
        XCTAssertEqual(kept.checkSilence(audibleSeconds: 0, now: 600), .notify)

        var detectionOff = MeetingPolicy()
        _ = detectionOff.setAutomationEnabled(false)
        detectionOff.recordingStarted(for: nil, now: 0)
        XCTAssertEqual(detectionOff.checkSilence(audibleSeconds: 0, now: 600), .notify)
    }

    func testSilenceStopDoesNotRestartTheUncertainMeeting() {
        var policy = MeetingPolicy()
        policy.recordingStarted(for: zoom, automatic: true, now: 0)
        _ = policy.update([zoom.id: .unknown], now: 2)
        XCTAssertEqual(policy.checkSilence(audibleSeconds: 0, now: 600), .stop)
        policy.recordingStopped()
        XCTAssertEqual(policy.update([zoom.id: .present(zoom)], now: 602), .none)
    }

    func testSoundActivityCountsSpeechSecondsNotRoomNoise() throws {
        let mono = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1))
        XCTAssertFalse(SoundActivity.isSound(Self.buffer(mono, amplitude: 0.001)))
        XCTAssertTrue(SoundActivity.isSound(Self.buffer(mono, amplitude: 0.05)))
        let stereo = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: true))
        XCTAssertFalse(SoundActivity.isSound(Self.buffer(stereo, amplitude: 0)))
        XCTAssertTrue(SoundActivity.isSound(Self.buffer(stereo, amplitude: 0.05)))
        let int16 = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: false))
        let unreadable = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: int16, frameCapacity: 160))
        unreadable.frameLength = 160
        XCTAssertTrue(SoundActivity.isSound(unreadable), "an unreadable level must never count as silence")

        let activity = SoundActivity()
        activity.observe(Self.buffer(mono, amplitude: 0.05), at: 100.2)
        activity.observe(Self.buffer(mono, amplitude: 0.05), at: 100.7)
        activity.observe(Self.buffer(mono, amplitude: 0.001), at: 101.5)
        activity.observe(Self.buffer(mono, amplitude: 0.05), at: 700.1)
        XCTAssertEqual(activity.audibleSeconds(since: 100), 2)
        XCTAssertEqual(activity.audibleSeconds(since: 100.5), 1)
    }

    private static let allowance = MeetingPolicy.audibleAllowance

    private static func buffer(_ format: AVAudioFormat, amplitude: Float) -> AVAudioPCMBuffer {
        let frames = AVAudioFrameCount(format.sampleRate / 10)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        let channels = Int(format.channelCount)
        let pointers = format.isInterleaved ? [buffer.floatChannelData![0]] : (0..<channels).map { buffer.floatChannelData![$0] }
        let count = format.isInterleaved ? Int(frames) * channels : Int(frames)
        for pointer in pointers {
            for i in 0..<count { pointer[i] = amplitude * sin(Float(i) * 0.3) }
        }
        return buffer
    }
}
