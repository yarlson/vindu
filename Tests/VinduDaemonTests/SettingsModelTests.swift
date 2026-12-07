import AppKit
import Foundation
import SwiftUI
import Testing
import VinduCore
import VinduDaemonSupport
@testable import vindud

private final class SettingsStubLoginItem: LoginItemManaging {
    var status: LoginItemStatus = .notRegistered
    func setEnabled(_ enabled: Bool) throws { status = enabled ? .enabled : .notRegistered }
    func openSystemSettings() {}
}

private final class SettingsStubSystemChrome: SystemChromeManaging {
    var isSystemMenuBarAutoHidden = false
    var isDockAutoHidden = false

    func setSystemMenuBarAutoHidden(_ hidden: Bool) {
        isSystemMenuBarAutoHidden = hidden
    }

    func setDockAutoHidden(_ hidden: Bool) {
        isDockAutoHidden = hidden
    }
}

@MainActor
struct SettingsModelTests {
    private func makeSnapshot(_ toml: String = "schema = 1\n") throws -> ConfigurationSnapshot {
        try ConfigurationCompiler().compile(Data(toml.utf8)).get()
    }

    private func makeModel(initial: ConfigurationSnapshot) -> (SettingsModel, () -> [ConfigurationSnapshot]) {
        var savedSnapshots: [ConfigurationSnapshot] = []
        let status = ConfigStatus(path: "/tmp/vindu.toml",
                                  daemonState: .running,
                                  activeSchema: 1,
                                  latestAttemptSucceeded: true,
                                  rejectedDiagnostics: [],
                                  runtimeWarnings: [])
        let model = SettingsModel(
            snapshot: initial,
            configPath: "/tmp/vindu.toml",
            status: status,
            connectedMonitors: ["Built-in Retina Display", "Studio Display"],
            runningApps: [RunningAppSummary(name: "Finder", bundleID: "com.apple.finder")],
            loginItemManager: SettingsStubLoginItem(),
            systemChromeManager: SettingsStubSystemChrome(),
            legacyServiceManager: LegacyServiceManager(homeDirectory: "/nonexistent-vindu-home") { _, _ in 0 },
            bundledCLIPath: { nil },
            checkAccessibility: { true },
            saveHandler: { candidate in
                let serialized = ConfigurationSerializer.serialize(candidate)
                switch ConfigurationCompiler().compile(Data(serialized.utf8)) {
                case .success(let validated):
                    savedSnapshots.append(validated)
                    return .activated(validated)
                case .failure(let failure):
                    return .rejected(failure.diagnostics.map {
                        LocatedConfigDiagnostic(file: "/tmp/vindu.toml",
                                                line: $0.line,
                                                schemaPath: $0.keyPath,
                                                message: $0.message)
                    })
                }
            }
        )
        return (model, { savedSnapshots })
    }

    @Test func dragAndDropMovesReordersAndRemovesBarItemsWithoutDuplicates() throws {
        let initial = try makeSnapshot()
        let (model, saved) = makeModel(initial: initial)

        // Move workspaces from right to left before menus.
        model.reorderBarItem(.workspaces, to: .left, over: .menus, persist: true)
        #expect(model.snapshot.ui.bar.left == [.workspaces, .menus])
        #expect(!model.snapshot.ui.bar.right.contains(.workspaces))
        #expect(model.errorMessage == nil)

        // Drag weather into center auto-populates valid coordinates.
        model.reorderBarItem(.weather, to: .center, over: nil, persist: true)
        #expect(model.snapshot.ui.bar.center.contains(.weather))
        #expect(model.snapshot.ui.bar.weather != nil)
        #expect(model.errorMessage == nil)

        // Remove layout from bar returns it to available items.
        model.removeBarItem(.layout)
        #expect(!model.snapshot.ui.bar.allItems.contains(.layout))
        #expect(model.availableBarItems.contains(.layout))
        #expect(saved().count == 3)
    }

    @Test func liveReorderMovesDownwardUpwardAcrossZonesAndCommitsOnce() throws {
        let initial = try makeSnapshot("""
        schema = 1
        [ui.bar]
        enabled = true
        left = ["menus", "application"]
        center = []
        right = ["battery", "volume", "date", "workspaces"]
        """)
        let (model, saved) = makeModel(initial: initial)

        // Dragging index 0 downward onto index 1 in a 2-item zone swaps them.
        model.reorderBarItem(.menus, to: .left, over: .application, persist: false)
        #expect(model.snapshot.ui.bar.left == [.application, .menus])
        #expect(saved().isEmpty)

        // Dragging index 1 back upward onto index 0 restores order.
        model.reorderBarItem(.menus, to: .left, over: .application, persist: false)
        #expect(model.snapshot.ui.bar.left == [.menus, .application])

        // Dragging downward across multiple items in right zone lands on target slot.
        model.reorderBarItem(.battery, to: .right, over: .date, persist: false)
        #expect(model.snapshot.ui.bar.right == [.volume, .date, .battery, .workspaces])

        // Crossing zone background within the same zone does not teleport item to the end.
        model.reorderBarItem(.volume, to: .right, over: nil, persist: false)
        #expect(model.snapshot.ui.bar.right == [.volume, .date, .battery, .workspaces])

        // Crossing into another zone's background appends to that zone.
        model.reorderBarItem(.volume, to: .center, over: nil, persist: false)
        #expect(model.snapshot.ui.bar.center == [.volume])
        #expect(model.snapshot.ui.bar.right == [.date, .battery, .workspaces])
        #expect(saved().isEmpty)

        // Committing persists the final reordered state in a single write.
        model.commitPendingBarReorder()
        #expect(saved().count == 1)
        #expect(saved().last?.ui.bar.center == [.volume])
        #expect(saved().last?.ui.bar.right == [.date, .battery, .workspaces])
    }

    @Test func workspaceAssignmentsAndRuleReorderingRoundTripCleanly() throws {
        let initial = try makeSnapshot("""
        schema = 1
        [windows]
        rules = [
          { match = { bundle_id = "com.example.one" }, floating = true },
          { match = { bundle_id = "com.example.two" }, centered = true },
        ]
        """)
        let (model, _) = makeModel(initial: initial)

        model.assignWorkspace(2, toMonitor: "Studio Display")
        #expect(model.snapshot.workspaces.assignments == [WorkspaceAssignment(id: 2, monitor: "Studio Display")])

        model.moveWindowRules(from: IndexSet(integer: 1), to: 0)
        #expect(model.snapshot.windows.rules.map(\.match.bundleID) == ["com.example.two", "com.example.one"])

        model.removeWorkspaceAssignment(2)
        #expect(model.snapshot.workspaces.assignments.isEmpty)
    }

    @Test func settingsViewRendersEverySectionInHostingController() throws {
        let (model, _) = makeModel(initial: try makeSnapshot())

        for section in SettingsSection.allCases {
            model.selection = section
            let host = NSHostingController(rootView: SettingsView(model: model))
            #expect(host.view.fittingSize.width > 0)
            #expect(host.view.fittingSize.height > 0)
        }
    }

    @Test func configurationOnlyModeLocksRegularSavesAndHandlesNonRGBColors() throws {
        var saveCount = 0
        let brokenStatus = ConfigStatus(
            path: "/tmp/vindu.toml",
            daemonState: .configurationOnly,
            activeSchema: nil,
            latestAttemptSucceeded: false,
            rejectedDiagnostics: [LocatedConfigDiagnostic(file: "/tmp/vindu.toml", message: "invalid TOML")],
            runtimeWarnings: []
        )
        let stubChrome = SettingsStubSystemChrome()
        let model = SettingsModel(
            snapshot: try makeSnapshot(),
            configPath: "/tmp/vindu.toml",
            status: brokenStatus,
            loginItemManager: SettingsStubLoginItem(),
            systemChromeManager: stubChrome,
            legacyServiceManager: LegacyServiceManager(homeDirectory: "/nonexistent-vindu-home") { _, _ in 0 },
            bundledCLIPath: { nil },
            checkAccessibility: { true },
            saveHandler: { candidate in
                saveCount += 1
                return .activated(candidate)
            }
        )

        #expect(model.isReadOnlyConfigurationOnly)
        model.setBackAndForth(false)
        #expect(saveCount == 0)
        #expect(model.errorMessage != nil)

        // System chrome toggles update macOS menu bar & Dock preferences cleanly.
        model.setSystemMenuBarAutoHidden(true)
        model.setDockAutoHidden(true)
        #expect(model.systemMenuBarAutoHidden)
        #expect(model.dockAutoHidden)
        #expect(stubChrome.isSystemMenuBarAutoHidden)
        #expect(stubChrome.isDockAutoHidden)

        // Pattern NSColor has no RGB components; conversion must not throw.
        let pattern = NSColor(patternImage: NSImage(size: NSSize(width: 2, height: 2)))
        let converted = ConfigurationColor(nsColor: pattern)
        #expect(converted.red >= 0 && converted.red <= 1)
    }
}
