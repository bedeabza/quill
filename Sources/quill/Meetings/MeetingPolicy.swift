import Foundation

struct DetectedMeeting: Equatable, Sendable {
    let id: String
    let app: String
    let service: String
    var title: String? = nil
    var roomCode: String? = nil
}

enum MeetingObservation: Equatable, Sendable {
    case present(DetectedMeeting)
    case ended
    case unknown
}

/// Missing or unreadable observations never authorize stopping audio capture.
struct MeetingPolicy {
    enum Action: Equatable {
        case none, start(DetectedMeeting), countdown(Int), stop, unavailable
    }
    enum SilenceAction: Equatable { case none, stop, notify }

    /// The safety net acts once no meeting has read as present, and both
    /// tracks have been near-silent, for this long.
    static let silenceLimit: TimeInterval = 600
    /// Fewer seconds of sound than this within `silenceLimit` is near-silent:
    /// notification sounds pass, a conversation does not.
    static let audibleAllowance = 30

    private(set) var recordingMeeting: DetectedMeeting?
    private(set) var recording = false
    private(set) var automaticStop = true
    private var automationEnabled = true
    private var automaticRecording = false
    private var endedAt: TimeInterval?
    private var dismissed: Set<String> = []
    /// The later of the recording's start and the last sign of a live call.
    private var quietFrom: TimeInterval = 0
    private var silenceNotified = false

    /// `callAudio` lists meetings whose app is running call audio while their
    /// window is uncertain (Zoom hiding its window); they count as live calls.
    mutating func update(_ observations: [String: MeetingObservation], now: TimeInterval,
                         callAudio: Set<String> = []) -> Action {
        guard automationEnabled else { return .none }
        for (id, observation) in observations where observation == .ended {
            dismissed.remove(id)
        }
        let present = observations.values.compactMap { observation -> DetectedMeeting? in
            if case .present(let meeting) = observation { return meeting }
            return nil
        }.sorted { $0.id < $1.id }
        if recording {
            guard automaticStop else { return .none }
            if recordingMeeting == nil, present.count == 1 { recordingMeeting = present[0] }
            guard let meeting = recordingMeeting else { return .none }
            if callAudio.contains(meeting.id) { callIsLive(at: now) }
            switch observations[meeting.id] ?? .unknown {
            case .present:
                callIsLive(at: now)
                endedAt = nil
                return .none
            case .unknown:
                endedAt = nil
                return .unavailable
            case .ended:
                if let next = present.first {
                    recordingMeeting = next
                    callIsLive(at: now)
                    endedAt = nil
                    return .none
                }
                if endedAt == nil { endedAt = now }
                let remaining = max(0, 30 - Int(now - (endedAt ?? now)))
                return remaining == 0 ? .stop : .countdown(remaining)
            }
        }
        if let meeting = present.first(where: { !dismissed.contains($0.id) }) {
            return .start(meeting)
        }
        return .none
    }

    /// Runaway-recording safety net, checked every second while recording:
    /// no meeting has read as present for `silenceLimit` and both tracks had
    /// fewer than `audibleAllowance` seconds of sound in that time. An automatic
    /// recording with automatic stop stops; any other is announced once per
    /// quiet stretch and keeps recording. `audibleSeconds` counts the last
    /// `silenceLimit` seconds.
    mutating func checkSilence(audibleSeconds: Int, now: TimeInterval) -> SilenceAction {
        guard recording else { return .none }
        if audibleSeconds >= Self.audibleAllowance { silenceNotified = false }
        guard now - quietFrom >= Self.silenceLimit, audibleSeconds < Self.audibleAllowance else { return .none }
        if automaticRecording && automaticStop { return .stop }
        guard !silenceNotified else { return .none }
        silenceNotified = true
        return .notify
    }

    private mutating func callIsLive(at now: TimeInterval) {
        quietFrom = max(quietFrom, now)
        silenceNotified = false
    }

    mutating func startFailed(for meeting: DetectedMeeting) {
        dismissed.insert(meeting.id)
    }

    mutating func setAutomationEnabled(_ enabled: Bool) -> Action {
        if enabled && !automationEnabled { dismissed.removeAll() }
        automationEnabled = enabled
        automaticStop = enabled
        endedAt = nil
        return !enabled && recording && automaticRecording ? .stop : .none
    }

    mutating func recordingStarted(for meeting: DetectedMeeting?, automatic: Bool = false,
                                   now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        recording = true
        quietFrom = now
        silenceNotified = false
        automaticRecording = automatic
        automaticStop = automationEnabled
        recordingMeeting = meeting
        if let meeting { dismissed.insert(meeting.id) }
        endedAt = nil
    }

    /// A stop while the meeting reads as ended (the automatic countdown) leaves it
    /// free to start again at once if it returns. Other stops suppress it until it ends.
    mutating func recordingStopped() {
        if let recordingMeeting, endedAt == nil { dismissed.insert(recordingMeeting.id) }
        recording = false
        automaticRecording = false
        recordingMeeting = nil
        endedAt = nil
    }

    mutating func keepRecording() {
        automaticStop = false
        recordingMeeting = nil
        endedAt = nil
    }
}
