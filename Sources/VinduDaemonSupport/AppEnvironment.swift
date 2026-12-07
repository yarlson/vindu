import Foundation

/// Classifies where the running Vindu bundle lives on disk so onboarding can
/// guard against App Translocation or direct launches from a mounted DMG.
public enum AppBundleLocation: Equatable {
    case applications
    case diskImage
    case translocated
    case other(String)

    public static func classify(bundlePath: String,
                                homeDirectory: String = NSHomeDirectory()) -> AppBundleLocation {
        let standardized = (bundlePath as NSString).standardizingPath
        if standardized.contains("/AppTranslocation/") {
            return .translocated
        }
        if standardized.hasPrefix("/Volumes/") {
            return .diskImage
        }
        let userApps = ((homeDirectory as NSString).appendingPathComponent("Applications") as NSString).standardizingPath
        if standardized.hasPrefix("/Applications/") || standardized.hasPrefix(userApps + "/") {
            return .applications
        }
        return .other(standardized)
    }

    public var needsInstallRelocation: Bool {
        switch self {
        case .diskImage, .translocated:
            return true
        case .applications, .other:
            return false
        }
    }
}

public struct LegacyLaunchAgent: Equatable, Identifiable {
    public let label: String
    public let plistPath: String

    public var id: String { label }

    public init(label: String, plistPath: String) {
        self.label = label
        self.plistPath = plistPath
    }
}

public struct LegacyServiceCleanupResult: Equatable {
    public let removedLabels: [String]
    public let failures: [String]

    public var succeeded: Bool { failures.isEmpty }

    public init(removedLabels: [String], failures: [String]) {
        self.removedLabels = removedLabels
        self.failures = failures
    }
}

/// Detects and retires LaunchAgents created by older CLI (`--install-service`)
/// or Homebrew Formula (`brew services start vindu`) installations.
public struct LegacyServiceManager {
    public static let knownLabels = [
        "com.vindu.daemon",
        "homebrew.mxcl.vindu",
    ]

    public typealias CommandRunner = (_ executable: String, _ arguments: [String]) -> Int32

    private let fileManager: FileManager
    private let homeDirectory: String
    private let uid: uid_t
    private let runCommand: CommandRunner

    public init(fileManager: FileManager = .default,
                homeDirectory: String = NSHomeDirectory(),
                uid: uid_t = getuid(),
                runCommand: @escaping CommandRunner = LegacyServiceManager.defaultCommandRunner) {
        self.fileManager = fileManager
        self.homeDirectory = homeDirectory
        self.uid = uid
        self.runCommand = runCommand
    }

    public func detectInstalledAgents() -> [LegacyLaunchAgent] {
        let launchAgentsDir = (homeDirectory as NSString).appendingPathComponent("Library/LaunchAgents")
        return Self.knownLabels.compactMap { label in
            let path = (launchAgentsDir as NSString).appendingPathComponent("\(label).plist")
            guard fileManager.fileExists(atPath: path) else { return nil }
            return LegacyLaunchAgent(label: label, plistPath: path)
        }
    }

    @discardableResult
    public func removeAllInstalledAgents() -> LegacyServiceCleanupResult {
        let installed = detectInstalledAgents()
        var removed: [String] = []
        var failures: [String] = []

        for agent in installed {
            // Best-effort bootout: a plist may exist even when not currently loaded.
            _ = runCommand("/bin/launchctl", ["bootout", "gui/\(uid)/\(agent.label)"])
            do {
                try fileManager.removeItem(atPath: agent.plistPath)
                removed.append(agent.label)
            } catch {
                failures.append("\(agent.label): \(error.localizedDescription)")
            }
        }
        return LegacyServiceCleanupResult(removedLabels: removed, failures: failures)
    }

    public static func defaultCommandRunner(_ executable: String, _ arguments: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return 1
        }
        process.waitUntilExit()
        return process.terminationStatus
    }
}

public enum CLISymlinkStatus: Equatable {
    case installed(linkPath: String, targetPath: String)
    case notInstalled(linkPath: String)
    case pointsElsewhere(linkPath: String, existingTarget: String)
    case occupiedByRegularFile(linkPath: String)
    case bundledCLIUnavailable
}

public enum CLISymlinkError: Error, Equatable, CustomStringConvertible {
    case bundledCLIMissing(String)
    case occupiedByRegularFile(String)
    case filesystemFailed(String)

    public var description: String {
        switch self {
        case .bundledCLIMissing(let path):
            return "bundled vinductl not found at \(path)"
        case .occupiedByRegularFile(let path):
            return "\(path) already exists as a regular file"
        case .filesystemFailed(let reason):
            return reason
        }
    }
}

/// Inspects and manages a `vinductl` symlink pointing to the binary bundled
/// inside `Vindu.app/Contents/MacOS/vinductl` for direct-DMG users.
public struct CLISymlinkInstaller {
    private let fileManager: FileManager
    private let linkPath: String

    public init(fileManager: FileManager = .default,
                linkPath: String? = nil,
                homeDirectory: String = NSHomeDirectory()) {
        self.fileManager = fileManager
        if let linkPath {
            self.linkPath = linkPath
        } else {
            self.linkPath = Self.defaultLinkPath(fileManager: fileManager, homeDirectory: homeDirectory)
        }
    }

    public static func defaultLinkPath(fileManager: FileManager = .default,
                                       homeDirectory: String = NSHomeDirectory()) -> String {
        for directory in ["/opt/homebrew/bin", "/usr/local/bin"] {
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: directory, isDirectory: &isDirectory),
               isDirectory.boolValue,
               fileManager.isWritableFile(atPath: directory) {
                return (directory as NSString).appendingPathComponent("vinductl")
            }
        }
        return ((homeDirectory as NSString)
            .appendingPathComponent(".local/bin") as NSString)
            .appendingPathComponent("vinductl")
    }

    public static func bundledCLIPath(executableURL: URL? = Bundle.main.executableURL) -> String? {
        guard let executableURL else { return nil }
        let sibling = executableURL.deletingLastPathComponent().appendingPathComponent("vinductl").path
        return FileManager.default.isExecutableFile(atPath: sibling) ? sibling : nil
    }

    public func status(bundledCLIPath: String?) -> CLISymlinkStatus {
        guard let bundledCLIPath, fileManager.fileExists(atPath: bundledCLIPath) else {
            return .bundledCLIUnavailable
        }
        let normalizedTarget = (bundledCLIPath as NSString).standardizingPath
        if let destination = try? fileManager.destinationOfSymbolicLink(atPath: linkPath) {
            let resolvedDestination: String
            if destination.hasPrefix("/") {
                resolvedDestination = (destination as NSString).standardizingPath
            } else {
                let parent = (linkPath as NSString).deletingLastPathComponent
                resolvedDestination = ((parent as NSString).appendingPathComponent(destination) as NSString).standardizingPath
            }
            if resolvedDestination == normalizedTarget {
                return .installed(linkPath: linkPath, targetPath: normalizedTarget)
            }
            return .pointsElsewhere(linkPath: linkPath, existingTarget: resolvedDestination)
        }
        if fileManager.fileExists(atPath: linkPath) {
            return .occupiedByRegularFile(linkPath: linkPath)
        }
        return .notInstalled(linkPath: linkPath)
    }

    @discardableResult
    public func install(bundledCLIPath: String) throws -> String {
        guard fileManager.fileExists(atPath: bundledCLIPath) else {
            throw CLISymlinkError.bundledCLIMissing(bundledCLIPath)
        }
        let normalizedTarget = (bundledCLIPath as NSString).standardizingPath
        let directory = (linkPath as NSString).deletingLastPathComponent
        let currentStatus = status(bundledCLIPath: normalizedTarget)
        switch currentStatus {
        case .installed(let path, _):
            return path
        case .occupiedByRegularFile(let path):
            throw CLISymlinkError.occupiedByRegularFile(path)
        case .pointsElsewhere, .notInstalled:
            break
        case .bundledCLIUnavailable:
            throw CLISymlinkError.bundledCLIMissing(normalizedTarget)
        }

        do {
            try fileManager.createDirectory(atPath: directory, withIntermediateDirectories: true)
            let tempLink = (directory as NSString)
                .appendingPathComponent(".vinductl.tmp.\(UUID().uuidString)")
            try fileManager.createSymbolicLink(atPath: tempLink, withDestinationPath: normalizedTarget)
            if Darwin.rename(tempLink, linkPath) != 0 {
                let reason = String(cString: strerror(errno))
                try? fileManager.removeItem(atPath: tempLink)
                throw CLISymlinkError.filesystemFailed(reason)
            }
        } catch let error as CLISymlinkError {
            throw error
        } catch {
            throw CLISymlinkError.filesystemFailed(error.localizedDescription)
        }
        return linkPath
    }

    public func uninstall(expectedTarget: String) throws {
        guard case .installed(let path, _) = status(bundledCLIPath: expectedTarget) else {
            return
        }
        do {
            try fileManager.removeItem(atPath: path)
        } catch {
            throw CLISymlinkError.filesystemFailed(error.localizedDescription)
        }
    }
}
