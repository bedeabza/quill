import AVFoundation
import QuillObjC
import XCTest
@testable import quill

final class MicRecorderTests: XCTestCase {
    private func format(_ rate: Double, _ channels: AVAudioChannelCount, interleaved: Bool = false) -> AVAudioFormat {
        AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: channels, interleaved: interleaved)!
    }

    /// 2026-12-15 11:58 (rca-004): AirPods routing, a fresh engine kept the
    /// default 2 ch 44.1 kHz client format while the hardware was 1 ch 48 kHz,
    /// and the raw tap raised. That input is not ready: retry, never tap.
    func testStaleClientFormatIsNotReadyForARawTap() {
        let problem = MicRecorder.inputFormatProblem(hardware: format(48_000, 1), client: format(44_100, 2), voiceProcessing: false)
        XCTAssertNotNil(problem)
        XCTAssertTrue(problem!.contains("does not match"), problem!)
        XCTAssertNotNil(MicRecorder.inputFormatProblem(hardware: format(48_000, 1), client: format(44_100, 1), voiceProcessing: false))
        XCTAssertNotNil(MicRecorder.inputFormatProblem(hardware: format(48_000, 1), client: format(48_000, 2), voiceProcessing: false))
    }

    func testCurrentFormatIsReady() {
        XCTAssertNil(MicRecorder.inputFormatProblem(hardware: format(48_000, 1), client: format(48_000, 1), voiceProcessing: false))
        XCTAssertNil(MicRecorder.inputFormatProblem(hardware: format(24_000, 1), client: format(24_000, 1), voiceProcessing: false))
        // Voice processing converts from the device to its own client format.
        XCTAssertNil(MicRecorder.inputFormatProblem(hardware: format(24_000, 2), client: format(48_000, 1), voiceProcessing: true))
    }

    /// Mid-switch either side can read 0 Hz or no channels, in both modes.
    func testZeroHertzOrNoChannelsIsNotReady() {
        let empty = AVAudioFormat(streamDescription: [AudioStreamBasicDescription()])!
        XCTAssertEqual(empty.sampleRate, 0)
        for voice in [false, true] {
            XCTAssertNotNil(MicRecorder.inputFormatProblem(hardware: empty, client: format(48_000, 1), voiceProcessing: voice))
            XCTAssertNotNil(MicRecorder.inputFormatProblem(hardware: format(48_000, 1), client: empty, voiceProcessing: voice))
        }
    }

    /// A format problem or an AVFAudio exception is retried (and lets a
    /// recording start without the microphone); other failures are not.
    func testFormatAndExceptionFailuresAreRetried() {
        XCTAssertTrue(MicRecorder.RecorderError.inputNotReady("switching").isTransient)
        XCTAssertTrue(MicRecorder.RecorderError.audioException(CocoaError(.featureUnsupported)).isTransient)
        XCTAssertFalse(MicRecorder.RecorderError.fileCreationFailed(CocoaError(.fileWriteNoPermission)).isTransient)
        XCTAssertFalse(MicRecorder.RecorderError.engineStartFailed(CocoaError(.featureUnsupported)).isTransient)
        XCTAssertEqual((0...4).map(MicRecorder.retryDelay(attempt:)), [1, 2, 5, 5, 5])
    }

    func testObjCExceptionBecomesASwiftError() {
        XCTAssertThrowsError(try QuillObjCException.catching {
            NSException(name: NSExceptionName("com.apple.coreaudio.avfaudio"), reason: "Failed to create tap due to format mismatch").raise()
        }) { error in
            XCTAssertEqual((error as NSError).domain, "QuillObjCException")
            XCTAssertEqual(error.localizedDescription, "com.apple.coreaudio.avfaudio: Failed to create tap due to format mismatch")
        }
        XCTAssertNoThrow(try QuillObjCException.catching {})
    }

    /// A real AVFAudio exception, raised inside the recorder's wrapper, is
    /// a retryable RecorderError; a thrown Swift error passes through as is.
    func testCatchingObjCConvertsAnAVFAudioException() {
        let engine = AVAudioEngine()
        let mixer = engine.mainMixerNode
        mixer.installTap(onBus: 0, bufferSize: 4096, format: nil) { _, _ in }
        defer { mixer.removeTap(onBus: 0) }
        // A second tap on the same bus raises (required condition is false).
        XCTAssertThrowsError(try MicRecorder.catchingObjC {
            mixer.installTap(onBus: 0, bufferSize: 4096, format: nil) { _, _ in }
        }) { error in
            guard case MicRecorder.RecorderError.audioException(let underlying) = error else { return XCTFail("\(error)") }
            XCTAssertTrue((error as? MicRecorder.RecorderError)?.isTransient == true)
            XCTAssertTrue(underlying.localizedDescription.contains("com.apple.coreaudio.avfaudio"), underlying.localizedDescription)
        }
        XCTAssertThrowsError(try MicRecorder.catchingObjC { throw CocoaError(.fileNoSuchFile) }) { error in
            XCTAssertEqual((error as? CocoaError)?.code, .fileNoSuchFile)
        }
    }

    /// Only an app the login agent runs hands itself to launchd, and never
    /// launchd's own copy.
    func testHandOffToLaunchAgentOnlyForTheAgentsOwnApp() {
        let app = "/Users/me/Applications/Quill.app/Contents/MacOS/quill"
        XCTAssertTrue(Install.shouldHandOff(serviceName: "application.com.bedeabza.quill.1.2", executable: app, agentProgram: app))
        XCTAssertTrue(Install.shouldHandOff(serviceName: nil, executable: app, agentProgram: app))
        XCTAssertFalse(Install.shouldHandOff(serviceName: Install.label, executable: app, agentProgram: app))
        XCTAssertFalse(Install.shouldHandOff(serviceName: nil, executable: "/repo/.build/Quill.app/Contents/MacOS/quill", agentProgram: app))
        XCTAssertFalse(Install.shouldHandOff(serviceName: nil, executable: app, agentProgram: nil))
    }

    /// The loaded job's program, not the plist on disk, is what kickstart runs.
    func testLoadedProgramIsReadFromLaunchctlPrint() {
        let output = "gui/501/com.digimata.quill = {\n\tactive count = 1\n\tpath = /Users/me/Library/LaunchAgents/com.digimata.quill.plist\n"
            + "\ttype = LaunchAgent\n\tstate = running\n\n\tprogram = /Users/me/Applications/Quill.app/Contents/MacOS/quill\n\targuments = {\n"
        XCTAssertEqual(Install.loadedProgram(fromPrint: output), "/Users/me/Applications/Quill.app/Contents/MacOS/quill")
        XCTAssertNil(Install.loadedProgram(fromPrint: "Bad request.\nCould not find service"))
    }

    /// A recording whose microphone never attached lists only the system
    /// track, so transcription does not fail on a missing mic.caf.
    func testMetaListsOnlyTracksThatExist() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("quill-session-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let session = try RecordingSession(root: root)
        session.stop()
        let meta = try JSONSerialization.jsonObject(with: Data(contentsOf: session.dir.appendingPathComponent("meta.json"))) as! [String: Any]
        XCTAssertEqual(meta["files"] as? [String: String], ["system": "system.caf"])
        XCTAssertEqual((meta["start_offset_ms"] as? [String: Int])?.keys.sorted(), ["system"])
        XCTAssertEqual((meta["microphone_gaps"] as? [[String: Double]])?.count, 1)
    }
}
