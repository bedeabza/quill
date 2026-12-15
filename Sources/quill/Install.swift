import ArgumentParser
import Foundation

/// Manage quill's LaunchAgent so the daemon starts at login.
///
/// Keep the existing LaunchAgent label so upgrading to Quill.app does not
/// introduce a second login service.
struct Install: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Install or remove the launch-at-login LaunchAgent."
    )

    @Flag(name: .long, help: "Register quill to start at login.")
    var launchAtLogin: Bool = false

    @Flag(name: .long, help: "Remove the launch-at-login agent.")
    var uninstall: Bool = false

    func run() throws {
        if launchAtLogin == uninstall {
            FileHandle.standardError.write(Data(
                "specify exactly one of --launch-at-login or --uninstall\n".utf8
            ))
            throw ExitCode(64)
        }

        if uninstall {
            try removeAgent()
        } else {
            try writeAgent()
        }
    }

    // MARK: -

    static let label = "com.digimata.quill"

    private var plistURL: URL { Self.plistURL }

    private static var plistURL: URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
            .appendingPathComponent("\(Self.label).plist")
    }

    /// Only launchd relaunches Quill after a crash (`KeepAlive` with
    /// `SuccessfulExit` false), and only a Quill it started itself: one opened
    /// from Finder, `open` or a deploy runs outside it and stays down after a
    /// crash (rca-004). When the loaded login agent runs this same executable,
    /// start it through launchd and return true; the caller then exits. Called
    /// before the run lock is taken, so the launchd copy never finds it held.
    static func handOffToLaunchAgent() -> Bool {
        guard Bundle.main.bundleURL.pathExtension == "app",
              ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] != label else { return false }
        let service = "gui/\(getuid())/\(label)"
        // The job launchd loaded, which can differ from the plist on disk
        // until the next login.
        let loaded = runLaunchctl(["print", service])
        guard loaded.status == 0,
              shouldHandOff(serviceName: ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"],
                            executable: Bundle.main.executableURL?.path,
                            agentProgram: loadedProgram(fromPrint: loaded.stdout))
        else { return false }
        let result = runLaunchctl(["kickstart", service])
        if result.status != 0 {
            FileHandle.standardError.write(Data("note: launchctl kickstart exited \(result.status); running outside launchd\n".utf8))
            return false
        }
        print("Quill started through the login service (\(label)).")
        return true
    }

    /// The `program = …` line of `launchctl print`.
    static func loadedProgram(fromPrint output: String) -> String? {
        output.split(separator: "\n").lazy
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.hasPrefix("program = ") }
            .map { String($0.dropFirst("program = ".count)) }
    }

    /// Not already launchd's copy, and the agent runs this executable (not
    /// another build, which a deploy or a test run may be).
    static func shouldHandOff(serviceName: String?, executable: String?, agentProgram: String?) -> Bool {
        guard serviceName != label, let executable, let agentProgram else { return false }
        return URL(fileURLWithPath: executable).resolvingSymlinksInPath().path
            == URL(fileURLWithPath: agentProgram).resolvingSymlinksInPath().path
    }

    private func writeAgent() throws {
        let binary = try resolveBinaryPath()

        let plist: [String: Any] = [
            "Label": Self.label,
            "ProgramArguments": [binary, "run"],
            "RunAtLoad": true,
            "KeepAlive": ["SuccessfulExit": false] as [String: Any],
            "ProcessType": "Interactive",
            "StandardOutPath": "/tmp/quill.out.log",
            "StandardErrorPath": "/tmp/quill.err.log",
        ]

        let url = plistURL
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let data = try PropertyListSerialization.data(
            fromPropertyList: plist,
            format: .xml,
            options: 0
        )
        try data.write(to: url, options: .atomic)

        // Never unload an existing service here: it may be recording.
        // An already loaded job will use the updated plist on the next login.
        let result = runLaunchctl(["bootstrap", "gui/\(uid())", url.path])
        if result.status != 0 {
            FileHandle.standardError.write(Data(
                "warning: launchctl bootstrap exited \(result.status):\n\(result.stderr)\n".utf8
            ))
        }

        print("✓ launch-at-login installed")
        print("  plist:  \(url.path)")
        print("  binary: \(binary)")
        print("  logs:   /tmp/quill.out.log, /tmp/quill.err.log")
    }

    private func removeAgent() throws {
        let url = plistURL
        if FileManager.default.fileExists(atPath: url.path) {
            _ = runLaunchctl(["bootout", "gui/\(uid())", url.path])
            try FileManager.default.removeItem(at: url)
            print("✓ launch-at-login removed")
        } else {
            print("nothing to remove (no agent at \(url.path))")
        }
    }

    private func resolveBinaryPath() throws -> String {
        if Bundle.main.bundleURL.pathExtension == "app", let executable = Bundle.main.executableURL {
            return executable.path
        }
        // /usr/local/bin/quill is the canonical install path. Honor a real
        // location if running from elsewhere (e.g. dev).
        let candidate = "/usr/local/bin/quill"
        if FileManager.default.isExecutableFile(atPath: candidate) {
            return candidate
        }
        // Fall back to the running executable's resolved path.
        let argv0 = CommandLine.arguments.first ?? "quill"
        if argv0.hasPrefix("/"), FileManager.default.isExecutableFile(atPath: argv0) {
            FileHandle.standardError.write(Data(
                "note: /usr/local/bin/quill not found; using \(argv0)\n".utf8
            ))
            return argv0
        }
        FileHandle.standardError.write(Data(
            "couldn't locate the quill binary. install it to /usr/local/bin/quill first.\n".utf8
        ))
        throw ExitCode(1)
    }

    private func uid() -> uid_t { getuid() }

    private func runLaunchctl(_ args: [String]) -> (status: Int32, stderr: String) {
        let result = Self.runLaunchctl(args)
        return (result.status, result.stderr)
    }

    private static func runLaunchctl(_ args: [String]) -> (status: Int32, stdout: String, stderr: String) {
        let task = Process()
        task.launchPath = "/bin/launchctl"
        task.arguments = args
        let outPipe = Pipe(), errPipe = Pipe()
        task.standardOutput = outPipe
        task.standardError = errPipe
        do {
            try task.run()
        } catch {
            return (-1, "", "\(error)")
        }
        // Read before waiting, so a long `print` cannot fill the pipe and block.
        let out = outPipe.fileHandleForReading.readDataToEndOfFile()
        let err = errPipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return (task.terminationStatus, String(decoding: out, as: UTF8.self), String(decoding: err, as: UTF8.self))
    }
}
