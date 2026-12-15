import Foundation

/// One meeting recording: a timestamped folder holding two independent tracks
/// (mic = you, system = them) plus a meta.json written on clean stop. Tracks
/// are separate on purpose — whisper does better on clean single-source audio,
/// and two tracks give free two-party diarization.
///
/// While recording, `meta.partial.json` holds what meta.json would say so far
/// (start offsets, microphone gaps, title), and `.recording.lock` stays locked.
/// If Quill stops without finishing, `RecordingRecovery` builds meta.json from
/// them at the next launch.
final class RecordingSession {
    static let partialMetaName = "meta.partial.json"
    static let lockName = ".recording.lock"

    let dir: URL
    let startedAt = Date()
    private var lock: Int32 = -1
    private var lastCheckpoint: Data?

    private let mic = MicRecorder()
    private let system = SystemAudioRecorder()
    /// Sound on either track, for the long-silence safety net.
    let sound = SoundActivity()
    private let localSpeakerName = Config.localSpeakerName()
    private let sharedMicrophone = Config.sharedMicrophone()
    private var seenCaptions: Set<String> = []
    private var roster: ParticipantRoster?
    private var lastRosterObservation = -Double.infinity
    private var lastRosterWrite = -Double.infinity
    private var meetingTitle: String?
    private var meetingID: String?

    func recordMeeting(_ meeting: DetectedMeeting) {
        let key = meeting.id + "/" + (meeting.roomCode ?? "")
        if meetingID != key { meetingTitle = nil }
        meetingID = key
        if let title = meeting.title { meetingTitle = title }
    }

    func recordSpeakers(_ observation: SpeakerObservation) {
        guard observation.observed_at >= startedAt.timeIntervalSince1970 else { return }
        if observation.source == "meeting_roster" {
            guard observation.observed_at > lastRosterObservation else { return }
            lastRosterObservation = observation.observed_at
        }
        if let text = observation.text {
            let key = observation.meeting_id + "\n" + observation.names.joined(separator: "\n") + "\n" + text
            guard seenCaptions.insert(key).inserted else { return }
        }
        let url = dir.appendingPathComponent("speaker-observations.jsonl")
        do {
            let data = try JSONEncoder().encode(observation) + Data("\n".utf8)
            if !FileManager.default.fileExists(atPath: url.path) {
                try data.write(to: url, options: .atomic)
            } else {
                let handle = try FileHandle(forWritingTo: url)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: data)
            }
            if observation.participants != nil || !observation.names.isEmpty {
                roster?.observe(observation, localName: localSpeakerName)
                if let roster, observation.observed_at - lastRosterWrite >= 2 {
                    try JSONEncoder().encode(roster).write(to: dir.appendingPathComponent("participants.json"), options: .atomic)
                    lastRosterWrite = observation.observed_at
                }
            }
        } catch {
            FileHandle.standardError.write(Data("speaker observation write failed: \(error)\n".utf8))
        }
    }

    private static let folderFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy.MM.dd-HHmm"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    /// Create the session folder under `root` (yyyy.MM.dd-HHmm, suffixed on
    /// collision) without starting capture yet.
    init(root: URL) throws {
        let base = Self.folderFormat.string(from: startedAt)
        var candidate = root.appendingPathComponent(base, isDirectory: true)
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = root.appendingPathComponent("\(base)-\(n)", isDirectory: true)
            n += 1
        }
        try FileManager.default.createDirectory(at: candidate, withIntermediateDirectories: true)
        dir = candidate
        // Held until stop; the kernel releases it if Quill dies, which is how
        // recovery tells a crashed recording from a live one. A volume
        // without locks still records; recovery cannot lock it either, so it
        // never touches the folder.
        lock = open(candidate.appendingPathComponent(Self.lockName).path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        if lock >= 0, flock(lock, LOCK_EX | LOCK_NB) != 0 {
            let error = errno
            close(lock)
            lock = -1
            if error == EWOULDBLOCK { throw POSIXError(.EWOULDBLOCK) }
            FileHandle.standardError.write(Data("recording lock unavailable (errno \(error)); this recording cannot be recovered after a crash\n".utf8))
        }
        roster = ParticipantRoster(audio_started_at: startedAt.timeIntervalSince1970)
        if let name = localSpeakerName, !sharedMicrophone {
            roster?.observe(SpeakerObservation(observed_at: startedAt.timeIntervalSince1970, meeting_id: "local", names: [name],
                                               source: "local_microphone", is_local: true), localName: name)
        }
        if let roster { try JSONEncoder().encode(roster).write(to: dir.appendingPathComponent("participants.json"), options: .atomic) }
    }

    deinit { releaseLock() }

    /// Start both tracks. If the mic fails after the system tap started, the
    /// tap is torn down. An input still switching devices is the exception:
    /// the mic starts late, and `microphone_gaps` records any time it missed.
    func start() throws {
        mic.sound = sound
        system.sound = sound
        try system.start(writingTo: dir.appendingPathComponent("system.aac"))
        do {
            try mic.start(writingTo: dir.appendingPathComponent("mic.aac"))
        } catch {
            system.stop()
            throw error
        }
    }

    /// Writes meta.partial.json when what it says has changed (the first
    /// buffers, a microphone gap, a meeting title). Called every second.
    func checkpoint() {
        guard let data = try? JSONSerialization.data(withJSONObject: meta(ended: nil), options: [.prettyPrinted, .sortedKeys]),
              data != lastCheckpoint else { return }
        do {
            try data.write(to: dir.appendingPathComponent(Self.partialMetaName), options: .atomic)
            lastCheckpoint = data
        } catch {
            FileHandle.standardError.write(Data("recording checkpoint failed: \(error)\n".utf8))
        }
    }

    /// Stop both tracks and write meta.json.
    func stop() {
        mic.stop()
        system.stop()

        let ended = Date()
        let meta = meta(ended: ended)
        roster?.audio_started_at = meta["audio_started_at"] as! Double
        if let roster, let data = try? JSONEncoder().encode(roster) {
            try? data.write(to: dir.appendingPathComponent("participants.json"), options: .atomic)
        }
        if let data = try? JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted, .sortedKeys]),
           (try? data.write(to: dir.appendingPathComponent("meta.json"), options: .atomic)) != nil {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(Self.partialMetaName))
        }
        releaseLock()
    }

    private func releaseLock() {
        guard lock >= 0 else { return }
        flock(lock, LOCK_UN)
        close(lock)
        lock = -1
    }

    /// meta.json as of now; `ended` is nil while recording.
    private func meta(ended: Date?) -> [String: Any] {
        // The tracks don't start on the same buffer; record how far each
        // lags the earliest so transcript timestamps share one clock. A
        // track's file starts `AACTrack.primingFrames` before its first sample.
        func fileStart(_ first: Date?, _ rate: Double?) -> Date {
            guard let first else { return startedAt }
            guard let rate, rate > 0 else { return first }
            return AACTrack.fileStart(firstSample: first, sampleRate: rate)
        }
        let micStart = fileStart(mic.firstBufferAt, mic.sampleRate)
        let systemStart = fileStart(system.firstBufferAt, system.sampleRate)
        let earliest = min(micStart, systemStart)

        // A mic that never attached (the input kept switching) wrote no file;
        // list only tracks that exist, so transcription uses the system track.
        let hasMic = FileManager.default.fileExists(atPath: dir.appendingPathComponent("mic.aac").path)
        var files = ["system": "system.aac"]
        var offsets = ["system": Int(systemStart.timeIntervalSince(earliest) * 1000)]
        if hasMic {
            files["mic"] = "mic.aac"
            offsets["mic"] = Int(micStart.timeIntervalSince(earliest) * 1000)
        }
        let iso = ISO8601DateFormatter()
        var meta: [String: Any] = [
            "started": iso.string(from: startedAt),
            "audio_started_at": earliest.timeIntervalSince1970,
            "shared_microphone": sharedMicrophone,
            "files": files,
            "start_offset_ms": offsets,
        ]
        if let ended {
            meta["ended"] = iso.string(from: ended)
            meta["duration_seconds"] = Int(ended.timeIntervalSince(startedAt))
        }
        // On the meeting clock, like transcript timestamps. A mic that never
        // delivered audio missed the whole recording (recovery measures that
        // from the tracks).
        let micOffset = (mic.firstBufferAt ?? startedAt).timeIntervalSince(earliest)
        let gaps = mic.firstBufferAt == nil ? ended.map { [MicTrack.Gap(start: 0, end: $0.timeIntervalSince(earliest))] } ?? []
            : mic.gapsSoFar.map { MicTrack.Gap(start: $0.start + micOffset, end: $0.end + micOffset) }
        meta["microphone_gaps"] = gaps.map { ["start": ($0.start * 1000).rounded() / 1000, "end": ($0.end * 1000).rounded() / 1000] }
        if let localSpeakerName, !sharedMicrophone { meta["local_speaker_name"] = localSpeakerName }
        if let meetingTitle { meta["meeting_title"] = meetingTitle }
        return meta
    }
}
