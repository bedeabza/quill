import AVFoundation
import Foundation

/// Finishes recordings Quill did not stop (a crash, a forced quit): a folder
/// with `meta.partial.json`, no `meta.json`, and no recorder holding its
/// `.recording.lock`. meta.json is built from the partial one, ending at the
/// last audio in the tracks; the tracks themselves are never changed. Once it
/// exists, the transcription queue picks the recording up like any other.
/// Folders without a partial meta (recordings from before tracks survived a
/// crash) and folders without readable audio are left as they are.
enum RecordingRecovery {
    static let note = "Quill stopped without finishing this recording. meta.json was rebuilt from meta.partial.json; "
        + "the tracks are unchanged and end at the last audio written."

    /// Recovers every recording under `root` that needs it; returns their folders.
    static func recoverAll(in root: URL, now: Date = Date()) -> [URL] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey],
                                                                    options: [.skipsHiddenFiles])) ?? []
        return folders.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { folder in
                do { return try recover(folder, now: now) ? folder : nil } catch {
                    FileHandle.standardError.write(Data("recovery of \(folder.lastPathComponent) failed: \(error)\n".utf8))
                    return nil
                }
            }
    }

    /// Writes meta.json for one unfinished recording. False when there is
    /// nothing to recover: finished, still recording, or no readable audio.
    static func recover(_ directory: URL, now: Date = Date()) throws -> Bool {
        let fm = FileManager.default
        let partial = directory.appendingPathComponent(RecordingSession.partialMetaName)
        guard !fm.fileExists(atPath: directory.appendingPathComponent("meta.json").path),
              fm.fileExists(atPath: partial.path) else { return false }
        let lock = open(directory.appendingPathComponent(RecordingSession.lockName).path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard lock >= 0 else { throw TranscriptionFailure("Could not open \(RecordingSession.lockName).") }
        defer { close(lock) }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { return false }
        defer { flock(lock, LOCK_UN) }
        // A recording that stopped since the first check finished itself.
        guard !fm.fileExists(atPath: directory.appendingPathComponent("meta.json").path),
              fm.fileExists(atPath: partial.path) else { return false }

        guard var meta = (try? JSONSerialization.jsonObject(with: Data(contentsOf: partial))) as? [String: Any],
              let files = meta["files"] as? [String: String], let zero = meta["audio_started_at"] as? Double,
              let started = (meta["started"] as? String).flatMap(RecordingsLibrary.parseDate) else {
            throw TranscriptionFailure("\(RecordingSession.partialMetaName) is unreadable.")
        }
        let offsets = meta["start_offset_ms"] as? [String: Int] ?? [:]
        // Where each readable track ends, in seconds on the meeting clock.
        var ends: [String: Double] = [:]
        for (source, file) in files {
            guard let audio = try? AVAudioFile(forReading: directory.appendingPathComponent(file)), audio.length > 0 else { continue }
            ends[source] = Double(offsets[source] ?? 0) / 1000 + Double(audio.length) / audio.fileFormat.sampleRate
        }
        guard let end = ends.values.max() else { return false }

        let ended = Date(timeIntervalSince1970: zero + end)
        let iso = ISO8601DateFormatter()
        meta["files"] = files.filter { ends[$0.key] != nil }
        meta["start_offset_ms"] = offsets.filter { ends[$0.key] != nil }
        meta["ended"] = iso.string(from: ended)
        meta["duration_seconds"] = max(0, Int(ended.timeIntervalSince(started)))
        // Gaps closed before the stop are in the partial meta; the microphone
        // away when Quill stopped shows as a track that ends early.
        func rounded(_ seconds: Double) -> Double { (seconds * 1000).rounded() / 1000 }
        var gaps = meta["microphone_gaps"] as? [[String: Double]] ?? []
        if let micEnd = ends["mic"] {
            if end - micEnd >= MicTrack.trailingTolerance { gaps.append(["start": rounded(micEnd), "end": rounded(end)]) }
        } else {
            gaps = [["start": 0, "end": rounded(end)]]
        }
        meta["microphone_gaps"] = gaps
        meta["recovered"] = ["at": iso.string(from: now), "note": note]

        let rosterURL = directory.appendingPathComponent("participants.json")
        if let data = try? Data(contentsOf: rosterURL), var roster = try? JSONDecoder().decode(ParticipantRoster.self, from: data) {
            roster.audio_started_at = zero
            try JSONEncoder().encode(roster).write(to: rosterURL, options: .atomic)
        }
        try JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted, .sortedKeys])
            .write(to: directory.appendingPathComponent("meta.json"), options: .atomic)
        try fm.removeItem(at: partial)
        return true
    }
}
