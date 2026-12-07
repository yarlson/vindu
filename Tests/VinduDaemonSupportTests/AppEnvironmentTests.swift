import Foundation
import Testing
import VinduDaemonSupport

struct AppEnvironmentTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("vindu-env-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func classifiesBundleLocationsAccurately() {
        #expect(AppBundleLocation.classify(bundlePath: "/Applications/Vindu.app",
                                           homeDirectory: "/Users/alice") == .applications)
        #expect(AppBundleLocation.classify(bundlePath: "/Users/alice/Applications/Vindu.app",
                                           homeDirectory: "/Users/alice") == .applications)
        #expect(AppBundleLocation.classify(bundlePath: "/Volumes/Vindu/Vindu.app",
                                           homeDirectory: "/Users/alice") == .diskImage)
        #expect(AppBundleLocation.classify(
            bundlePath: "/private/var/folders/xx/yy/T/AppTranslocation/1234/d/Vindu.app",
            homeDirectory: "/Users/alice"
        ) == .translocated)
        #expect(AppBundleLocation.classify(bundlePath: "/Users/alice/Downloads/Vindu.app",
                                           homeDirectory: "/Users/alice") == .other("/Users/alice/Downloads/Vindu.app"))

        #expect(AppBundleLocation.diskImage.needsInstallRelocation)
        #expect(AppBundleLocation.translocated.needsInstallRelocation)
        #expect(!AppBundleLocation.applications.needsInstallRelocation)
        #expect(!AppBundleLocation.other("/tmp/Vindu.app").needsInstallRelocation)
    }

    @Test func detectsAndRemovesLegacyLaunchAgents() throws {
        let home = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: home) }

        let launchAgents = home.appendingPathComponent("Library/LaunchAgents")
        try FileManager.default.createDirectory(at: launchAgents, withIntermediateDirectories: true)

        let daemonPlist = launchAgents.appendingPathComponent("com.vindu.daemon.plist")
        let brewPlist = launchAgents.appendingPathComponent("homebrew.mxcl.vindu.plist")
        let unrelatedPlist = launchAgents.appendingPathComponent("com.example.other.plist")
        try Data("daemon".utf8).write(to: daemonPlist)
        try Data("brew".utf8).write(to: brewPlist)
        try Data("other".utf8).write(to: unrelatedPlist)

        var commands: [(String, [String])] = []
        let manager = LegacyServiceManager(homeDirectory: home.path, uid: 501) { executable, args in
            commands.append((executable, args))
            return 0
        }

        let detected = manager.detectInstalledAgents()
        #expect(detected.map(\.label) == ["com.vindu.daemon", "homebrew.mxcl.vindu"])

        let result = manager.removeAllInstalledAgents()
        #expect(result.succeeded)
        #expect(result.removedLabels == ["com.vindu.daemon", "homebrew.mxcl.vindu"])
        #expect(commands.count == 2)
        #expect(commands[0].0 == "/bin/launchctl")
        #expect(commands[0].1 == ["bootout", "gui/501/com.vindu.daemon"])
        #expect(commands[1].1 == ["bootout", "gui/501/homebrew.mxcl.vindu"])
        #expect(!FileManager.default.fileExists(atPath: daemonPlist.path))
        #expect(!FileManager.default.fileExists(atPath: brewPlist.path))
        #expect(FileManager.default.fileExists(atPath: unrelatedPlist.path))
    }

    @Test func managesCLISymlinkSafelyWithoutClobberingRegularFiles() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let bundledCLI = root.appendingPathComponent("Vindu.app/Contents/MacOS/vinductl")
        try FileManager.default.createDirectory(at: bundledCLI.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data("#!/bin/sh\n".utf8).write(to: bundledCLI)

        let linkPath = root.appendingPathComponent("bin/vinductl").path
        let installer = CLISymlinkInstaller(linkPath: linkPath)

        #expect(installer.status(bundledCLIPath: nil) == .bundledCLIUnavailable)
        #expect(installer.status(bundledCLIPath: bundledCLI.path) == .notInstalled(linkPath: linkPath))

        let installedPath = try installer.install(bundledCLIPath: bundledCLI.path)
        #expect(installedPath == linkPath)
        #expect(installer.status(bundledCLIPath: bundledCLI.path)
                == .installed(linkPath: linkPath, targetPath: bundledCLI.path))

        // Replacing an older symlink pointing elsewhere succeeds.
        let otherTarget = root.appendingPathComponent("old-vinductl")
        try Data("#!/bin/sh\n".utf8).write(to: otherTarget)
        try FileManager.default.removeItem(atPath: linkPath)
        try FileManager.default.createSymbolicLink(atPath: linkPath, withDestinationPath: otherTarget.path)
        #expect(installer.status(bundledCLIPath: bundledCLI.path)
                == .pointsElsewhere(linkPath: linkPath, existingTarget: otherTarget.path))
        _ = try installer.install(bundledCLIPath: bundledCLI.path)
        #expect(installer.status(bundledCLIPath: bundledCLI.path)
                == .installed(linkPath: linkPath, targetPath: bundledCLI.path))

        // Uninstalling removes only symlinks pointing to our bundled CLI.
        try installer.uninstall(expectedTarget: otherTarget.path)
        #expect(installer.status(bundledCLIPath: bundledCLI.path)
                == .installed(linkPath: linkPath, targetPath: bundledCLI.path))

        try installer.uninstall(expectedTarget: bundledCLI.path)
        #expect(installer.status(bundledCLIPath: bundledCLI.path) == .notInstalled(linkPath: linkPath))

        // Regular files must never be overwritten or deleted.
        try Data("real-binary".utf8).write(to: URL(fileURLWithPath: linkPath))
        #expect(installer.status(bundledCLIPath: bundledCLI.path)
                == .occupiedByRegularFile(linkPath: linkPath))
        #expect(throws: CLISymlinkError.occupiedByRegularFile(linkPath)) {
            try installer.install(bundledCLIPath: bundledCLI.path)
        }
        try installer.uninstall(expectedTarget: bundledCLI.path)
        #expect(FileManager.default.fileExists(atPath: linkPath))
    }
}
