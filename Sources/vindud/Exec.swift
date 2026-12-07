import Foundation
import VinduCore

enum Exec {
    static func run(_ command: CommandSpec) {
        let executable: String
        let arguments: [String]
        switch command.execution {
        case .run(let argv):
            guard let first = argv.first else { return }
            executable = (first as NSString).expandingTildeInPath
            arguments = Array(argv.dropFirst())
        case .shell(let script):
            executable = "/bin/sh"
            arguments = ["-lc", script]
        }
        let environment = ProcessInfo.processInfo.environment.merging(command.environment) {
            _, configured in configured
        }
        launch(executable: executable, arguments: arguments, environment: environment, label: executable)
    }

    /// Runs a retained public dispatcher command through the user's login shell.
    /// Children inherit the daemon environment.
    static func run(_ command: String) {
        launch(executable: "/bin/sh", arguments: ["-lc", command], environment: nil, label: command)
    }

    /// Runs an executable with argv directly — no shell, so arguments (paths
    /// with quotes or spaces, user-supplied text) cannot escape into a
    /// command line.
    static func run(_ executable: String, args: [String]) {
        launch(executable: executable, arguments: args, environment: nil, label: executable)
    }

    /// Best-effort user notification. The daemon is a bare executable (no app
    /// bundle), so UserNotifications is unavailable; osascript does the job.
    /// Argv invocation means only AppleScript string escaping applies.
    static func notify(_ message: String) {
        let esc = message
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        run("/usr/bin/osascript",
            args: ["-e", "display notification \"\(esc)\" with title \"vindu\""])
    }

    private static func launch(executable: String,
                               arguments: [String],
                               environment: [String: String]?,
                               label: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let environment {
            process.environment = environment
        }
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            log("exec failed: \(label): \(error.localizedDescription)")
        }
    }
}

func log(_ message: String) {
    FileHandle.standardError.write(Data("[vindu] \(message)\n".utf8))
}
