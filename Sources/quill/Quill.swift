import AppKit
import AVFoundation
import ArgumentParser
import Foundation

@main
struct Quill: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "quill",
        abstract: "Meeting recorder + transcriber. Records mic and system audio, then transcribes locally or with ElevenLabs.",
        subcommands: [Run.self, Doctor.self, Install.self, Meetings.self, Notifications.self, Transcribe.self, Transcription.self, Speakers.self, Postprocess.self],
        defaultSubcommand: Run.self
    )
}

struct Notifications: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Check Quill's native notifications or send a test.")
    @Flag(help: "Send a test and confirm Notification Center delivery.")
    var test = false

    func run() throws {
        let test = self.test
        MainActor.assumeIsolated {
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            Task {
                do {
                    var result = try await NativeNotifications.shared.status()
                    if test {
                        let id = try await NativeNotifications.shared.send(title: "Quill: Notifications are ready", body: "Recording start and stop will appear here.")
                        result = try await NativeNotifications.shared.status()
                        result["status"] = "delivered"
                        result["notification_id"] = id
                    }
                    let data = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
                    FileHandle.standardOutput.write(data + Data("\n".utf8))
                    Darwin.exit(0)
                } catch {
                    FileHandle.standardError.write(Data("Quill notification check failed: \(error)\n".utf8))
                    Darwin.exit(1)
                }
            }
            app.run()
        }
    }
}

struct Meetings: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Inspect meeting detection without starting a recording.")

    @Flag(help: "Continuously print detection changes until interrupted.")
    var watch = false

    @Flag(help: "Include currently exposed active-speaker names for diagnostics.")
    var speakers = false
    @Flag(help: "Inspect meeting tile accessibility classes without changing the meeting.")
    var speakerBoxes = false
    @Flag(help: "List desktop meeting-app windows with their titles and button labels, which may include names.")
    var windows = false

    func run() throws {
        let watch = self.watch
        let speakers = self.speakers
        let speakerBoxes = self.speakerBoxes
        let windows = self.windows
        _ = MainActor.assumeIsolated {
            NSApplication.shared.setActivationPolicy(.accessory)
        }
        Task { @MainActor in
            do { try await Self.inspect(watch: watch, speakers: speakers, speakerBoxes: speakerBoxes, windows: windows) }
            catch {
                FileHandle.standardError.write(Data("Meeting inspection failed: \(error)\n".utf8))
                Darwin.exit(1)
            }
            Darwin.exit(0)
        }
        dispatchMain()
    }

    @MainActor private static func inspect(watch: Bool, speakers: Bool, speakerBoxes: Bool, windows: Bool) async throws {
        let scanner = MeetingScanner()
        repeat {
            let apps = MeetingApp.running()
            let scan = await scanner.scan(apps: apps, captureSpeakers: speakers || speakerBoxes, inspectBoxes: speakerBoxes,
                                          inspectWindows: windows)
            var rows: [[String: String]] = []
            var tileSpeakers: [String: [String]] = [:]
            for (id, observation) in scan.observations.sorted(by: { $0.key < $1.key }) {
                switch observation {
                case .present(let meeting): rows.append(["id": id, "state": "present", "app": meeting.app, "service": meeting.service])
                case .ended: rows.append(["id": id, "state": "ended"])
                case .unknown: rows.append(["id": id, "state": "unknown"])
                }
                if speakers || speakerBoxes, let activity = await scanner.speakerActivity(for: id) {
                    tileSpeakers[id] = activity.names
                }
            }
            var output: [String: Any] = ["needs_accessibility_permission": scan.needsPermission,
                                         "needs_zoom_screen_permission": scan.needsZoomScreenPermission,
                                         "apps": apps.map(\.name), "meetings": rows, "active_speakers": scan.speakers,
                                         "speaker_capture": scan.speakerCaptureStatus,
                                         "speaker_boxes": scan.speakerBoxes,
                                         "participants": scan.rosters.map { observation -> [String: Any] in
                                             ["meeting_id": observation.meeting_id,
                                              "names": (observation.participants ?? []).map(\.name),
                                              "reported_count": observation.participant_count ?? 0,
                                              "complete": observation.roster_complete ?? false]
                                         },
                                         "tile_speakers": tileSpeakers, "observed_at": scan.observedAt,
                                         "zoom_border_scores": await scanner.zoomBorderScores(),
                                         "zoom_capture_status": await scanner.zoomCaptureStatus(),
                                         "captions": scan.captions.map { ["speaker": $0.names.first ?? "", "text": $0.text ?? ""] }]
            if windows {
                output["windows"] = scan.appWindows.map { window -> [String: Any] in
                    ["app": window.app, "title": window.title, "buttons": window.buttons, "video_tiles": window.videoTiles,
                     "call_controls": window.callControls, "zoom_share": window.zoomShare, "audio_running": window.audioRunning]
                }
            }
            let data = try JSONSerialization.data(withJSONObject: output, options: [.sortedKeys])
            FileHandle.standardOutput.write(data + Data("\n".utf8))
            if watch { try await Task.sleep(for: .seconds(2)) }
        } while watch
    }
}

struct Run: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "run",
        abstract: "Run the menu-bar daemon (default)."
    )

    @Option(name: .long, help: "Recordings root directory (overrides the config file).")
    var out: String?

    func run() throws {
        try MainActor.assumeIsolated { try runMain() }
    }

    @MainActor
    private func runMain() throws {
        // A custom root is a terminal run the login service would not honour.
        if out == nil, Install.handOffToLaunchAgent() { return }
        guard let runLock = try AppRunLock.acquire() else {
            print("Quill is already running.")
            return
        }
        let root = Config.resolveRoot(cliOverride: out)

        // Keep the menu and permissions checker available even when capture
        // access is denied. Existing recordings can still be transcribed.
        let checks = DoctorReport.run(recordingsRoot: root, checkKey: true)
        if !DoctorReport.allOK(checks) {
            FileHandle.standardError.write(Data("startup checks need attention — see Quill → Permissions (Open Quill… in the menu):\n".utf8))
            DoctorReport.print(checks)
        }

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.mainMenu = ApplicationMenu.make()

        let controller = AppController(root: root)
        app.delegate = controller
        Task {
            do { try await NativeNotifications.shared.authorize() }
            catch { FileHandle.standardError.write(Data("Quill notifications: \(error)\n".utf8)) }
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                _ = await AVCaptureDevice.requestAccess(for: .audio)
            }
        }

        let terminationSignals = [SIGINT, SIGTERM].map { number in
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler {
                FileHandle.standardError.write(Data("\nshutting down\n".utf8))
                MainActor.assumeIsolated { controller.shutdown() }
            }
            source.resume()
            signal(number, SIG_IGN)
            return source
        }

        FileHandle.standardError.write(Data(
            "quill up · recordings → \(root.path) · ^C to quit\n".utf8
        ))
        withExtendedLifetime((runLock, terminationSignals, controller)) { app.run() }
    }
}

struct Doctor: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Check microphone, system audio, and recordings folder."
    )

    func run() throws {
        let checks = DoctorReport.run(recordingsRoot: Config.resolveRoot(cliOverride: nil))
        DoctorReport.print(checks)
        if !DoctorReport.allOK(checks) {
            throw ExitCode(1)
        }
    }
}

/// Owns the menu bar, the current recording session, and the elapsed-time
/// ticker. All state transitions happen on the main actor.
@MainActor
final class AppController: NSObject, NSApplicationDelegate {
    private let root: URL
    let appState: AppState
    private let menuBar: MenuBarController
    private let transcription = TranscriptionCoordinator()
    private let meetings = MeetingAssistant()
    private var session: RecordingSession?
    private var ticker: Timer?
    private var window: QuillWindowController?

    init(root: URL) {
        self.root = root
        let appState = AppState()
        self.appState = appState
        menuBar = MenuBarController(appState: appState)
        super.init()
        menuBar.onOpen = { [weak self] section in self?.showWindow(section) }
        appState.quit = { [weak self] in self?.shutdown() }
        appState.toggleRecording = { [weak self] in self?.toggle() }
        appState.toggleDetection = { [weak self] in self?.meetings.toggleEnabled() }
        appState.keepRecording = { [weak self] in self?.meetings.keepRecording() }
        meetings.onStart = { [weak self] in
            guard let self, self.session == nil else { return false }
            return self.startSession()
        }
        meetings.onStop = { [weak self] in self?.stopSession() }
        meetings.onStatus = { [weak self] text, enabled in
            self?.appState.detectionText = text
            self?.appState.detectionEnabled = enabled
        }
        meetings.onSpeakers = { [weak self] observation in self?.session?.recordSpeakers(observation) }
        meetings.onMeeting = { [weak self] meeting in self?.session?.recordMeeting(meeting) }
        meetings.start()

        Task { [transcription, root] in
            await transcription.setStatusHandler { status in
                Task { @MainActor [weak self] in
                    self?.showTranscription(status)
                }
            }
            // Before the queue rescans, so recovered recordings join it.
            let recovered = await Task.detached(priority: .utility) { RecordingRecovery.recoverAll(in: root) }.value
            for dir in recovered {
                FileHandle.standardError.write(Data("recovered unfinished recording \(dir.path)\n".utf8))
                notifyUser(title: "quill — recording recovered", body: "\(dir.lastPathComponent): Quill stopped while recording. "
                    + (Config.transcriptionEnabled() ? "The audio up to that moment is queued for transcription." : "The audio up to that moment is kept."))
                // As a clean stop: transcribed, or the on_stop hook when transcription is off.
                await transcription.enqueue(dir)
            }
            await transcription.resumePending(root: root)
        }
    }

    /// Stop any live session cleanly (finalizing files) and exit.
    func shutdown() {
        meetings.shutdown()
        stopSession()
        NSApp.terminate(nil)
    }

    func applicationWillTerminate(_ notification: Notification) {
        stopSession()
    }

    private func toggle() {
        if session == nil {
            startSession()
        } else {
            stopSession()
        }
    }

    @discardableResult private func startSession() -> Bool {
        do {
            let newSession = try RecordingSession(root: root)
            try newSession.start()
            session = newSession
            FileHandle.standardError.write(Data("● recording → \(newSession.dir.path)\n".utf8))
        } catch {
            FileHandle.standardError.write(Data("recording start failed: \(error)\n".utf8))
            notifyUser(title: "quill — recording failed", body: "\(error)")
            return false
        }

        showRecording(true, elapsed: "0:00")
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        meetings.recordingStarted()
        return true
    }

    private func stopSession() {
        guard let session else { return }
        session.stop()
        let elapsed = Self.format(Date().timeIntervalSince(session.startedAt))
        FileHandle.standardError.write(Data(
            "○ stopped · \(elapsed) · \(session.dir.path)\n".utf8
        ))
        self.session = nil
        meetings.recordingStopped()
        ticker?.invalidate()
        ticker = nil
        showRecording(false, elapsed: nil)

        let dir = session.dir
        Task { [transcription] in await transcription.enqueue(dir) }
    }

    private func showTranscription(_ status: TranscriptionCoordinator.Status) {
        window?.refreshRecordings()
        appState.transcriptionStatus = AppState.transcriptionText(status)
    }

    private func tick() {
        guard let session else { return }
        session.checkpoint()
        showRecording(true, elapsed: Self.format(Date().timeIntervalSince(session.startedAt)))
        let since = ProcessInfo.processInfo.systemUptime - MeetingPolicy.silenceLimit
        meetings.checkSilence(audibleSeconds: session.sound.audibleSeconds(since: since))
    }

    private func showRecording(_ recording: Bool, elapsed: String?) {
        appState.recording = recording
        appState.elapsed = elapsed
    }

    /// The Quill window, created on first use and reused.
    private func showWindow(_ section: QuillSection) {
        if window == nil {
            window = QuillWindowController(appState: appState,
                                           recordings: RecordingsModel(root: root, transcription: transcription,
                                                                       recordingDirectory: { [weak self] in self?.session?.dir }),
                                           permissions: PermissionsModel(root: root),
                                           settings: SettingsModel(appState: appState))
        }
        window?.show(section: section)
    }

    private static func format(_ interval: TimeInterval) -> String {
        let total = Int(interval)
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0
            ? String(format: "%d:%02d:%02d", h, m, s)
            : String(format: "%d:%02d", m, s)
    }
}
