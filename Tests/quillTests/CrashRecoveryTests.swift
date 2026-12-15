import AVFoundation
import XCTest
@testable import quill

/// rca-005: a crash left AAC-in-CAF tracks unreadable and no meta.json.
final class CrashRecoveryTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("quill-recovery-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private func tone(rate: Double, seconds: Double, channels: AVAudioChannelCount = 1) -> AVAudioPCMBuffer {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: channels, interleaved: false)!
        let count = AVAudioFrameCount(rate * seconds)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)!
        buffer.frameLength = count
        for channel in 0..<Int(channels) {
            for i in 0..<Int(count) { buffer.floatChannelData![channel][i] = 0.5 * sin(2 * .pi * 440 * Float(i) / Float(rate)) }
        }
        return buffer
    }

    private func writeTrack(_ url: URL, rate: Double, seconds: Double, channels: AVAudioChannelCount = 1) throws {
        try autoreleasepool {
            let buffer = tone(rate: rate, seconds: seconds, channels: channels)
            let file = try AACTrack.create(at: url, format: buffer.format)
            try file.write(from: buffer)
            file.close()
        }
    }

    private func json(_ url: URL) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
    }

    /// The bytes on disk while the track is still open are what a crash or
    /// `kill -9` leaves; they read back to within the encoder's last frames.
    func testTrackReadsBackBeforeItIsFinished() throws {
        let url = root.appendingPathComponent("mic.aac"), crashed = root.appendingPathComponent("crashed.aac")
        try autoreleasepool {
            let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false)!
            let track = MicTrack(file: try AACTrack.create(at: url, format: format))
            for i in 0..<30 { try track.append(tone(rate: 48_000, seconds: 0.1), at: 1_000 + Double(i) * 0.1) }
            try FileManager.default.copyItem(at: url, to: crashed)
            withExtendedLifetime(track) {}
        }
        let file = try AVAudioFile(forReading: crashed)
        // The encoder still holds its last couple of frames: under 0.1 s.
        XCTAssertGreaterThanOrEqual(file.length, 144_000 + Int64(AACTrack.primingFrames) - 4_096)
        let samples = try AudioTestSupport.read(crashed)
        XCTAssertEqual(samples.count, Int(file.length))
        let middle = samples[48_000..<96_000].map { Double($0) / 32_768 }
        XCTAssertEqual((middle.reduce(0) { $0 + $1 * $1 } / Double(middle.count)).squareRoot(), 0.5 / 2.0.squareRoot(), accuracy: 0.03)
    }

    /// ADTS keeps no encoder delay: a click written at frame 10 000 decodes
    /// `primingFrames` later at every rate the microphone uses.
    func testDecodedTrackStartsAfterTheEncoderDelay() throws {
        for rate in [48_000.0, 24_000, 16_000] {
            let url = root.appendingPathComponent("click-\(Int(rate)).aac")
            try autoreleasepool {
                let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false)!
                let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 20_000)!
                buffer.frameLength = 20_000
                for i in 0..<20_000 { buffer.floatChannelData![0][i] = (10_000..<10_008).contains(i) ? 0.8 : 0 }
                let file = try AACTrack.create(at: url, format: format)
                try file.write(from: buffer)
                file.close()
            }
            let samples = try AudioTestSupport.read(url)
            let peak = samples.indices.max { abs(Int(samples[$0])) < abs(Int(samples[$1])) }!
            XCTAssertEqual(Double(peak - 10_004), Double(AACTrack.primingFrames), accuracy: 8, "\(rate) Hz")
        }
    }

    /// While recording, meta.partial.json holds the tracks and offsets and the
    /// lock keeps recovery away; a clean stop replaces it with meta.json.
    func testSessionKeepsAPartialMetaUntilItStops() throws {
        let session = try RecordingSession(root: root)
        session.checkpoint()
        let partial = session.dir.appendingPathComponent(RecordingSession.partialMetaName)
        XCTAssertEqual(try json(partial)["files"] as? [String: String], ["system": "system.aac"])
        XCTAssertNil(try json(partial)["ended"])
        try writeTrack(session.dir.appendingPathComponent("system.aac"), rate: 48_000, seconds: 1, channels: 2)
        XCTAssertEqual(RecordingRecovery.recoverAll(in: root), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: session.dir.appendingPathComponent("meta.json").path))

        session.stop()
        XCTAssertFalse(FileManager.default.fileExists(atPath: partial.path))
        XCTAssertNotNil(try json(session.dir.appendingPathComponent("meta.json"))["ended"])
    }

    /// A recording whose app died: meta.json ends at the last audio, keeps the
    /// partial's offsets and gaps, adds the microphone's early end, and the
    /// queue and window treat it as finished. The tracks are not touched.
    func testRecoveryFinishesAnUnfinishedRecording() throws {
        let dir = root.appendingPathComponent("2026.12.15-0818")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        try writeTrack(dir.appendingPathComponent("system.aac"), rate: 48_000, seconds: 5, channels: 2)
        try writeTrack(dir.appendingPathComponent("mic.aac"), rate: 24_000, seconds: 2)
        let started = Date(timeIntervalSince1970: 1_797_340_690)
        let partial: [String: Any] = [
            "started": ISO8601DateFormatter().string(from: started), "audio_started_at": 1_797_340_690.0,
            "files": ["mic": "mic.aac", "system": "system.aac"], "start_offset_ms": ["mic": 300, "system": 0],
            "microphone_gaps": [["start": 0.5, "end": 0.7]], "shared_microphone": false, "meeting_title": "Standup",
        ]
        try JSONSerialization.data(withJSONObject: partial).write(to: dir.appendingPathComponent(RecordingSession.partialMetaName))
        try JSONEncoder().encode(ParticipantRoster(audio_started_at: 1_797_340_689)).write(to: dir.appendingPathComponent("participants.json"))
        let original = try Data(contentsOf: dir.appendingPathComponent("system.aac"))

        XCTAssertEqual(RecordingRecovery.recoverAll(in: root).map(\.lastPathComponent), [dir.lastPathComponent])

        let meta = try json(dir.appendingPathComponent("meta.json"))
        let systemSeconds = Double(try AVAudioFile(forReading: dir.appendingPathComponent("system.aac")).length) / 48_000
        XCTAssertEqual(meta["ended"] as? String,
                       ISO8601DateFormatter().string(from: started.addingTimeInterval(systemSeconds)))
        XCTAssertEqual(meta["duration_seconds"] as? Int, Int(systemSeconds))
        XCTAssertEqual(meta["meeting_title"] as? String, "Standup")
        XCTAssertEqual(meta["start_offset_ms"] as? [String: Int], ["mic": 300, "system": 0])
        let gaps = try XCTUnwrap(meta["microphone_gaps"] as? [[String: Double]])
        XCTAssertEqual(gaps.count, 2)
        XCTAssertEqual(gaps[0], ["start": 0.5, "end": 0.7])
        XCTAssertEqual(gaps[1]["start"]!, 2.3 + Double(AACTrack.primingFrames) / 24_000, accuracy: 0.05)
        XCTAssertEqual(gaps[1]["end"]!, systemSeconds, accuracy: 0.001)
        XCTAssertEqual((meta["recovered"] as? [String: String])?["note"], RecordingRecovery.note)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent(RecordingSession.partialMetaName).path))
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("system.aac")), original)
        let roster = try JSONDecoder().decode(ParticipantRoster.self, from: Data(contentsOf: dir.appendingPathComponent("participants.json")))
        XCTAssertEqual(roster.audio_started_at, 1_797_340_690)

        XCTAssertEqual(try SessionMeta.read(from: dir).tracks.map(\.file), ["mic.aac", "system.aac"])
        let entry = try XCTUnwrap(RecordingsLibrary.entries(in: root).first)
        XCTAssertTrue(entry.canRegenerate)
        XCTAssertEqual(entry.title, "Standup")
        XCTAssertFalse(try RecordingRecovery.recover(dir))
    }

    /// Recordings from before (no partial meta) and tracks with no readable
    /// audio stay Unfinished and untouched; a microphone that never wrote
    /// audio is one gap over the whole recording.
    func testRecoveryLeavesWhatItCannotReadAndDropsAnEmptyTrack() throws {
        let old = root.appendingPathComponent("2026.10.29-0819")
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: false)
        try Data(repeating: 7, count: 4096).write(to: old.appendingPathComponent("system.caf"))
        let unreadable = root.appendingPathComponent("2026.12.01-1000")
        try FileManager.default.createDirectory(at: unreadable, withIntermediateDirectories: false)
        try Data(repeating: 7, count: 4096).write(to: unreadable.appendingPathComponent("system.aac"))
        let partial: [String: Any] = ["started": "2026-12-01T10:00:00Z", "audio_started_at": 1_796_119_200.0,
                                      "files": ["mic": "mic.aac", "system": "system.aac"], "start_offset_ms": ["mic": 0, "system": 0],
                                      "microphone_gaps": [] as [Any]]
        try JSONSerialization.data(withJSONObject: partial).write(to: unreadable.appendingPathComponent(RecordingSession.partialMetaName))
        let noMic = root.appendingPathComponent("2026.12.01-1100")
        try FileManager.default.createDirectory(at: noMic, withIntermediateDirectories: false)
        try JSONSerialization.data(withJSONObject: partial).write(to: noMic.appendingPathComponent(RecordingSession.partialMetaName))
        try writeTrack(noMic.appendingPathComponent("system.aac"), rate: 48_000, seconds: 1, channels: 2)
        FileManager.default.createFile(atPath: noMic.appendingPathComponent("mic.aac").path, contents: Data())

        XCTAssertEqual(RecordingRecovery.recoverAll(in: root).map(\.lastPathComponent), [noMic.lastPathComponent])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: old.path), ["system.caf"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: unreadable.appendingPathComponent("meta.json").path))
        let meta = try json(noMic.appendingPathComponent("meta.json"))
        XCTAssertEqual(meta["files"] as? [String: String], ["system": "system.aac"])
        XCTAssertEqual((meta["microphone_gaps"] as? [[String: Double]])?.first?["start"], 0)
    }
}
