import AppKit
import Foundation
import SwiftUI
import Testing
import VinduCore
import VinduDaemonSupport
@testable import vindud

private final class StubLoginItemManager: LoginItemManaging {
    var status: LoginItemStatus = .notRegistered
    var openSettingsCount = 0

    func setEnabled(_ enabled: Bool) throws {
        status = enabled ? .enabled : .notRegistered
    }

    func openSystemSettings() {
        openSettingsCount += 1
    }
}

@MainActor
struct OnboardingTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("vindu-onboarding-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func detectsLegacyServicesAndBlocksWelcomeAdvanceUntilCleared() throws {
        let home = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: home) }

        let agentsDir = home.appendingPathComponent("Library/LaunchAgents")
        try FileManager.default.createDirectory(at: agentsDir, withIntermediateDirectories: true)
        let plist = agentsDir.appendingPathComponent("homebrew.mxcl.vindu.plist")
        try Data("plist".utf8).write(to: plist)

        var clearedCount = 0
        let legacy = LegacyServiceManager(homeDirectory: home.path, uid: 501) { _, _ in 0 }
        let model = OnboardingModel(
            bundleLocation: .applications,
            legacyServiceManager: legacy,
            loginItemManager: StubLoginItemManager(),
            cliInstaller: CLISymlinkInstaller(linkPath: home.appendingPathComponent("bin/vinductl").path),
            bundledCLIPath: { nil },
            checkAccessibility: { false },
            markCompleted: {},
            onLegacyServicesCleared: { clearedCount += 1 }
        )

        #expect(model.legacyAgents.map(\.label) == ["homebrew.mxcl.vindu"])
        #expect(!model.canAdvanceFromWelcome)
        model.selectStep(.permissions)
        #expect(model.step == .welcome)

        model.removeLegacyServices()
        #expect(model.legacyAgents.isEmpty)
        #expect(model.canAdvanceFromWelcome)
        #expect(clearedCount == 1)
        model.selectStep(.permissions)
        #expect(model.step == .permissions)
        model.stopAccessibilityPolling()
    }

    @Test func accessibilityGrantUpdatesStateAndNotifiesDelegate() {
        var trusted = false
        var grantedCount = 0

        let model = OnboardingModel(
            bundleLocation: .applications,
            legacyServiceManager: LegacyServiceManager(homeDirectory: "/nonexistent-vindu-home") { _, _ in 0 },
            loginItemManager: StubLoginItemManager(),
            bundledCLIPath: { nil },
            checkAccessibility: { trusted },
            markCompleted: {},
            onAccessibilityGranted: { grantedCount += 1 }
        )

        #expect(!model.accessibilityGranted)
        #expect(!model.refreshAccessibilityStatus())
        #expect(grantedCount == 0)

        trusted = true
        #expect(model.refreshAccessibilityStatus())
        #expect(model.accessibilityGranted)
        #expect(grantedCount == 1)
    }

    @Test func finishAppliesSelectedPreferencesAndRendersAllSteps() {
        var appliedLayout: LayoutKind?
        var appliedBar: Bool?
        var finished = false
        let login = StubLoginItemManager()

        var markedCompleted = false
        let model = OnboardingModel(
            bundleLocation: .applications,
            legacyServiceManager: LegacyServiceManager(homeDirectory: "/nonexistent-vindu-home") { _, _ in 0 },
            loginItemManager: login,
            bundledCLIPath: { nil },
            checkAccessibility: { true },
            applyInitialPreferences: { layout, bar in
                appliedLayout = layout
                appliedBar = bar
                return []
            },
            markCompleted: { markedCompleted = true },
            onFinish: { finished = true }
        )

        // Sync before user edits updates preferences without flagging user modification.
        model.syncInitialPreferencesIfUnmodified(layout: .master, barEnabled: false)
        #expect(model.selectedLayout == .master)
        #expect(appliedBar == nil)

        // Flipping enableDesktopBar applies immediately (not only on Finish).
        model.enableDesktopBar = true
        #expect(appliedLayout == .master)
        #expect(appliedBar == true)

        model.syncInitialPreferencesIfUnmodified(layout: .dwindle, barEnabled: false)
        #expect(model.selectedLayout == .master)
        #expect(model.enableDesktopBar == true)

        model.setLoginItemEnabled(true)
        #expect(login.status == .enabled)

        for step in OnboardingModel.Step.allCases {
            model.selectStep(step)
            let host = NSHostingController(rootView: OnboardingView(model: model))
            #expect(host.view.fittingSize.width > 0)
            #expect(host.view.fittingSize.height > 0)
        }

        model.finish()
        #expect(appliedLayout == .master)
        #expect(appliedBar == true)
        #expect(markedCompleted)
        #expect(finished)

        let statusIcon = StatusItem.makeStatusIcon()
        #expect(statusIcon.isTemplate)
        #expect(statusIcon.size == NSSize(width: 18, height: 15))
    }
}
