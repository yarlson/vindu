import AppKit
import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers
import VinduCore
import VinduDaemonSupport

enum SettingsSection: String, CaseIterable, Identifiable {
    case bar
    case layout
    case workspaces
    case rules
    case shortcuts
    case general

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bar: return "Desktop Bar"
        case .layout: return "Layout & Border"
        case .workspaces: return "Workspaces"
        case .rules: return "Window Rules"
        case .shortcuts: return "Shortcuts & Focus"
        case .general: return "General"
        }
    }

    var symbolName: String {
        switch self {
        case .bar: return "menubar.rectangle"
        case .layout: return "rectangle.split.2x1"
        case .workspaces: return "squares.leading.rectangle"
        case .rules: return "slider.horizontal.below.square.filled.and.square"
        case .shortcuts: return "keyboard"
        case .general: return "gearshape"
        }
    }
}

enum BarZone: String, CaseIterable, Identifiable {
    case left
    case center
    case right

    var id: String { rawValue }

    var title: String {
        switch self {
        case .left: return "Left"
        case .center: return "Center"
        case .right: return "Right"
        }
    }
}

extension UTType {
    static let vinduWorkspaceChip = UTType(exportedAs: "dev.yarlson.vindu.workspace-chip", conformingTo: .data)
}

struct DraggedWorkspace: Codable, Hashable, Transferable {
    let workspaceID: Int

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .vinduWorkspaceChip)
    }
}

struct RunningAppSummary: Identifiable, Hashable {
    let name: String
    let bundleID: String

    var id: String { bundleID }
}

extension NativeBarItem {
    var displayTitle: String {
        switch self {
        case .menus: return "Menus"
        case .workspaces: return "Workspaces"
        case .application: return "App"
        case .layout: return "Layout"
        case .windows: return "Windows"
        case .pause: return "Pause"
        case .mode: return "Mode"
        case .network: return "Network"
        case .battery: return "Battery"
        case .volume: return "Volume"
        case .keyboard: return "Input"
        case .weather: return "Weather"
        case .date: return "Clock"
        case .plugin(let id): return id
        }
    }

    var symbolName: String {
        switch self {
        case .menus: return "apple.logo"
        case .workspaces: return "square.grid.2x2"
        case .application: return "app.dashed"
        case .layout: return "rectangle.split.2x1"
        case .windows: return "macwindow.on.rectangle"
        case .pause: return "pause.circle"
        case .mode: return "command.circle"
        case .network: return "wifi"
        case .battery: return "battery.75percent"
        case .volume: return "speaker.wave.2"
        case .keyboard: return "globe"
        case .weather: return "cloud.sun"
        case .date: return "clock"
        case .plugin: return "puzzlepiece.extension"
        }
    }
}

@MainActor
@Observable
final class SettingsModel: SystemIntegrationControlling {
    var selection: SettingsSection = .bar
    var snapshot: ConfigurationSnapshot
    var configPath: String
    var status: ConfigStatus
    var connectedMonitors: [String]
    var runningApps: [RunningAppSummary]
    var accessibilityGranted: Bool
    var loginItemStatus: LoginItemStatus
    var cliStatus: CLISymlinkStatus
    var legacyAgents: [LegacyLaunchAgent]
    var systemMenuBarAutoHidden: Bool
    var dockAutoHidden: Bool
    var errorMessage: String?
    var statusMessage: String?

    private let saveHandler: (ConfigurationSnapshot) -> ConfigurationActivationResult
    private let resetHandler: () -> ConfigurationActivationResult
    let loginItemManager: LoginItemManaging
    private let systemChromeManager: SystemChromeManaging
    let cliInstaller: CLISymlinkInstaller
    private let legacyServiceManager: LegacyServiceManager
    let bundledCLIPath: () -> String?
    var cliInstallSuccessFormat: (String) -> String { { "Installed vinductl at \($0)." } }
    private let checkAccessibility: () -> Bool
    private let openAccessibilitySettingsAction: () -> Void
    private let openOnboardingAction: () -> Void
    private let openConfigFileAction: () -> Void
    private let revealConfigFileAction: () -> Void
    private enum BarDragPreview {
        case clean
        case previewing(rollback: ConfigurationSnapshot)
    }

    private var barDragPreview: BarDragPreview = .clean

    init(snapshot: ConfigurationSnapshot,
         configPath: String,
         status: ConfigStatus,
         connectedMonitors: [String] = [],
         runningApps: [RunningAppSummary] = [],
         loginItemManager: LoginItemManaging = LoginItemManager(),
         systemChromeManager: SystemChromeManaging = SystemChromeManager(),
         cliInstaller: CLISymlinkInstaller = CLISymlinkInstaller(),
         legacyServiceManager: LegacyServiceManager = LegacyServiceManager(),
         bundledCLIPath: @escaping () -> String? = { CLISymlinkInstaller.bundledCLIPath() },
         checkAccessibility: @escaping () -> Bool = { AXIsProcessTrusted() },
         saveHandler: @escaping (ConfigurationSnapshot) -> ConfigurationActivationResult,
         resetHandler: @escaping () -> ConfigurationActivationResult = { .rejected([]) },
         openAccessibilitySettings: @escaping () -> Void = {
             NSWorkspace.shared.open(VinduAppIdentity.accessibilitySettingsURL)
         },
         openOnboarding: @escaping () -> Void = {},
         openConfigFile: @escaping () -> Void = {},
         revealConfigFile: @escaping () -> Void = {}) {
        self.snapshot = snapshot
        self.configPath = configPath
        self.status = status
        self.connectedMonitors = connectedMonitors
        self.runningApps = runningApps
        self.loginItemManager = loginItemManager
        self.systemChromeManager = systemChromeManager
        self.cliInstaller = cliInstaller
        self.legacyServiceManager = legacyServiceManager
        self.bundledCLIPath = bundledCLIPath
        self.checkAccessibility = checkAccessibility
        self.saveHandler = saveHandler
        self.resetHandler = resetHandler
        self.openAccessibilitySettingsAction = openAccessibilitySettings
        self.openOnboardingAction = openOnboarding
        self.openConfigFileAction = openConfigFile
        self.revealConfigFileAction = revealConfigFile

        self.accessibilityGranted = checkAccessibility()
        self.loginItemStatus = loginItemManager.status
        self.cliStatus = cliInstaller.status(bundledCLIPath: bundledCLIPath())
        self.legacyAgents = legacyServiceManager.detectInstalledAgents()
        self.systemMenuBarAutoHidden = systemChromeManager.isSystemMenuBarAutoHidden
        self.dockAutoHidden = systemChromeManager.isDockAutoHidden
    }

    var isReadOnlyConfigurationOnly: Bool {
        status.activeSchema == nil
    }

    func syncExternal(snapshot: ConfigurationSnapshot?,
                      status: ConfigStatus,
                      connectedMonitors: [String],
                      runningApps: [RunningAppSummary]) {
        if let snapshot {
            self.snapshot = snapshot
        }
        self.status = status
        self.connectedMonitors = connectedMonitors
        self.runningApps = runningApps
        self.accessibilityGranted = checkAccessibility()
        self.loginItemStatus = loginItemManager.status
        self.cliStatus = cliInstaller.status(bundledCLIPath: bundledCLIPath())
        self.legacyAgents = legacyServiceManager.detectInstalledAgents()
        self.systemMenuBarAutoHidden = systemChromeManager.isSystemMenuBarAutoHidden
        self.dockAutoHidden = systemChromeManager.isDockAutoHidden
    }

    // MARK: - Bar zone drag and drop

    func barItems(in zone: BarZone) -> [NativeBarItem] {
        switch zone {
        case .left: return snapshot.ui.bar.left
        case .center: return snapshot.ui.bar.center
        case .right: return snapshot.ui.bar.right
        }
    }

    var availableBarItems: [NativeBarItem] {
        let placed = Set(snapshot.ui.bar.allItems)
        let configuredPlugins = snapshot.ui.bar.plugins.keys.sorted().map(NativeBarItem.plugin)
        return (NativeBarItem.allBuiltins + configuredPlugins).filter { !placed.contains($0) }
    }

    /// Direction-aware live reorder for drag-and-drop across pills and zones.
    ///
    /// - When `target` is in the same zone as `item`, moves `item` into `target`'s
    ///   slot using Swift's `Array.move` semantics (so dragging downward by 1 slot
    ///   actually swaps instead of reinserting at the same index).
    /// - When `target` is nil (zone background), appends `item` only if it is
    ///   coming from another zone or the dock, avoiding accidental jumps while
    ///   crossing gaps between pills in the same zone.
    /// - Pass `persist: false` during hover preview, then call
    ///   `commitPendingBarReorder()` on drop so disk writes happen once.
    func reorderBarItem(_ item: NativeBarItem,
                        to zone: BarZone,
                        over target: NativeBarItem? = nil,
                        persist: Bool = true) {
        guard !isReadOnlyConfigurationOnly else { return }
        if case .plugin(let id) = item, snapshot.ui.bar.plugins[id] == nil {
            return
        }

        var left = snapshot.ui.bar.left
        var center = snapshot.ui.bar.center
        var right = snapshot.ui.bar.right

        func zoneArray(_ z: BarZone) -> [NativeBarItem] {
            switch z {
            case .left: return left
            case .center: return center
            case .right: return right
            }
        }

        func setZoneArray(_ z: BarZone, _ items: [NativeBarItem]) {
            switch z {
            case .left: left = items
            case .center: center = items
            case .right: right = items
            }
        }

        var destination = zoneArray(zone)
        if let fromIndex = destination.firstIndex(of: item) {
            guard let target,
                  let toIndex = destination.firstIndex(of: target),
                  fromIndex != toIndex else {
                return
            }
            destination.move(
                fromOffsets: IndexSet(integer: fromIndex),
                toOffset: toIndex > fromIndex ? toIndex + 1 : toIndex
            )
            setZoneArray(zone, destination)
        } else {
            left.removeAll { $0 == item }
            center.removeAll { $0 == item }
            right.removeAll { $0 == item }

            var updatedDestination = zoneArray(zone)
            if let target, let index = updatedDestination.firstIndex(of: target) {
                updatedDestination.insert(item, at: index)
            } else {
                updatedDestination.append(item)
            }
            setZoneArray(zone, updatedDestination)
        }

        var weather = snapshot.ui.bar.weather
        if item == .weather && weather == nil {
            weather = NativeBarWeather(latitude: 37.7749, longitude: -122.4194, refreshMinutes: 15)
        }

        let updated = snapshot.updating(
            ui: snapshot.ui.updating(
                bar: snapshot.ui.bar.updating(
                    left: left,
                    center: center,
                    right: right,
                    weather: .some(weather)
                )
            )
        )

        if persist {
            barDragPreview = .clean
            apply(updated)
        } else {
            if case .clean = barDragPreview {
                barDragPreview = .previewing(rollback: snapshot)
            }
            snapshot = updated
        }
    }

    func commitPendingBarReorder() {
        guard case .previewing(let rollback) = barDragPreview else { return }
        barDragPreview = .clean
        if !apply(snapshot) {
            snapshot = rollback
        }
    }

    func removeBarItem(_ item: NativeBarItem) {
        barDragPreview = .clean
        updateBar { bar in
            bar.updating(
                left: bar.left.filter { $0 != item },
                center: bar.center.filter { $0 != item },
                right: bar.right.filter { $0 != item }
            )
        }
    }

    func updateBar(_ transform: (NativeBarConfiguration) -> NativeBarConfiguration) {
        apply(snapshot.updating(ui: snapshot.ui.updating(bar: transform(snapshot.ui.bar))))
    }

    // MARK: - Layout & border

    func updateLayout(_ transform: (LayoutConfiguration) -> LayoutConfiguration) {
        apply(snapshot.updating(layout: transform(snapshot.layout)))
    }

    func updateFocusBorder(_ transform: (FocusBorderConfiguration) -> FocusBorderConfiguration) {
        apply(snapshot.updating(ui: snapshot.ui.updating(focusBorder: transform(snapshot.ui.focusBorder))))
    }

    // MARK: - Workspaces & rules

    func setBackAndForth(_ enabled: Bool) {
        updateWorkspaces { $0.updating(backAndForth: enabled) }
    }

    func assignWorkspace(_ id: Int, toMonitor monitor: String) {
        let trimmed = monitor.trimmingCharacters(in: .whitespacesAndNewlines)
        guard id > 0, !trimmed.isEmpty else { return }
        updateWorkspaces { workspaces in
            var assignments = workspaces.assignments.filter { $0.id != id }
            assignments.append(WorkspaceAssignment(id: id, monitor: trimmed))
            assignments.sort { $0.id < $1.id }
            return workspaces.updating(assignments: assignments)
        }
    }

    func removeWorkspaceAssignment(_ id: Int) {
        updateWorkspaces { workspaces in
            workspaces.updating(assignments: workspaces.assignments.filter { $0.id != id })
        }
    }

    private func updateWorkspaces(_ transform: (WorkspacesConfiguration) -> WorkspacesConfiguration) {
        apply(snapshot.updating(workspaces: transform(snapshot.workspaces)))
    }

    func moveWindowRules(from source: IndexSet, to destination: Int) {
        var rules = snapshot.windows.rules
        rules.move(fromOffsets: source, toOffset: destination)
        updateWindows(rules)
    }

    @discardableResult
    func addWindowRule(_ rule: NativeWindowRule) -> Bool {
        var rules = snapshot.windows.rules
        rules.append(rule)
        return updateWindows(rules)
    }

    func removeWindowRule(at index: Int) {
        guard snapshot.windows.rules.indices.contains(index) else { return }
        var rules = snapshot.windows.rules
        rules.remove(at: index)
        _ = updateWindows(rules)
    }

    @discardableResult
    private func updateWindows(_ rules: [NativeWindowRule]) -> Bool {
        apply(snapshot.updating(windows: WindowsConfiguration(rules: rules)))
    }

    // MARK: - Focus & menu bar

    func updateFocus(followsPointer: Bool? = nil, allowAppActivation: Bool? = nil) {
        apply(snapshot.updating(
            focus: FocusConfiguration(
                followsPointer: followsPointer ?? snapshot.focus.followsPointer,
                allowAppActivation: allowAppActivation ?? snapshot.focus.allowAppActivation
            )
        ))
    }

    func setMenuBarEnabled(_ enabled: Bool) {
        apply(snapshot.updating(ui: snapshot.ui.updating(menuBar: MenuBarConfiguration(enabled: enabled))))
    }

    // MARK: - System actions

    func setSystemMenuBarAutoHidden(_ hidden: Bool) {
        systemChromeManager.setSystemMenuBarAutoHidden(hidden)
        systemMenuBarAutoHidden = hidden
    }

    func setDockAutoHidden(_ hidden: Bool) {
        systemChromeManager.setDockAutoHidden(hidden)
        dockAutoHidden = hidden
    }

    func uninstallCLISymlink() {
        errorMessage = nil
        guard let target = bundledCLIPath() else { return }
        do {
            try cliInstaller.uninstall(expectedTarget: target)
            cliStatus = cliInstaller.status(bundledCLIPath: target)
            statusMessage = "Removed vinductl symlink."
        } catch {
            errorMessage = "\(error)"
        }
    }

    func removeLegacyAgents() {
        errorMessage = nil
        let result = legacyServiceManager.removeAllInstalledAgents()
        legacyAgents = legacyServiceManager.detectInstalledAgents()
        if result.succeeded {
            statusMessage = "Removed legacy LaunchAgents."
        } else {
            errorMessage = result.failures.joined(separator: "; ")
        }
    }

    func openAccessibilitySettings() { openAccessibilitySettingsAction() }
    func openOnboarding() { openOnboardingAction() }
    func openConfigFile() { openConfigFileAction() }
    func revealConfigFile() { revealConfigFileAction() }

    func resetToDefaults() {
        errorMessage = nil
        statusMessage = nil
        switch resetHandler() {
        case .activated(let saved):
            snapshot = saved
            statusMessage = "Restored default configuration."
        case .rejected(let diagnostics), .configurationOnly(let diagnostics):
            errorMessage = diagnostics.map(\.message).joined(separator: "; ")
        }
    }

    @discardableResult
    private func apply(_ candidate: ConfigurationSnapshot) -> Bool {
        errorMessage = nil
        statusMessage = nil
        guard !isReadOnlyConfigurationOnly else {
            errorMessage = "vindu.toml has errors and is locked against overwriting. Fix it in an editor or click Reset to Defaults."
            return false
        }
        switch saveHandler(candidate) {
        case .activated(let validated):
            snapshot = validated
            return true
        case .rejected(let diagnostics), .configurationOnly(let diagnostics):
            errorMessage = diagnostics.map(\.message).joined(separator: "; ")
            return false
        }
    }
}
