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
    static let vinduBarItem = UTType(exportedAs: "dev.yarlson.vindu.bar-item", conformingTo: .data)
    static let vinduWorkspaceChip = UTType(exportedAs: "dev.yarlson.vindu.workspace-chip", conformingTo: .data)
}

struct DraggedBarItem: Codable, Hashable, Transferable {
    let configName: String

    init(_ item: NativeBarItem) {
        self.configName = item.configName
    }

    init(configName: String) {
        self.configName = configName
    }

    var item: NativeBarItem? {
        switch configName {
        case "workspaces": return .workspaces
        case "application": return .application
        case "menus": return .menus
        case "pause": return .pause
        case "mode": return .mode
        case "layout": return .layout
        case "windows": return .windows
        case "date": return .date
        case "battery": return .battery
        case "network": return .network
        case "keyboard": return .keyboard
        case "volume": return .volume
        case "weather": return .weather
        default:
            guard let id = configName.removingPrefix("plugin:"), !id.isEmpty else { return nil }
            return .plugin(id)
        }
    }

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .vinduBarItem)
    }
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
final class SettingsModel {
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
    private let loginItemManager: LoginItemManaging
    private let systemChromeManager: SystemChromeManaging
    private let cliInstaller: CLISymlinkInstaller
    private let legacyServiceManager: LegacyServiceManager
    private let bundledCLIPath: () -> String?
    private let checkAccessibility: () -> Bool
    private let openAccessibilitySettingsAction: () -> Void
    private let openOnboardingAction: () -> Void
    private let openConfigFileAction: () -> Void
    private let revealConfigFileAction: () -> Void
    private var pendingBarCommit = false
    private var preDragSnapshot: ConfigurationSnapshot?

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

    func moveBarItem(_ item: NativeBarItem, to zone: BarZone, before target: NativeBarItem? = nil) {
        if case .plugin(let id) = item, snapshot.ui.bar.plugins[id] == nil {
            return
        }
        var left = snapshot.ui.bar.left.filter { $0 != item }
        var center = snapshot.ui.bar.center.filter { $0 != item }
        var right = snapshot.ui.bar.right.filter { $0 != item }

        func insert(into items: inout [NativeBarItem]) {
            if let target, let index = items.firstIndex(of: target) {
                items.insert(item, at: index)
            } else {
                items.append(item)
            }
        }

        switch zone {
        case .left: insert(into: &left)
        case .center: insert(into: &center)
        case .right: insert(into: &right)
        }

        var weather = snapshot.ui.bar.weather
        if item == .weather && weather == nil {
            weather = NativeBarWeather(latitude: 37.7749, longitude: -122.4194, refreshMinutes: 15)
        }

        updateBar { bar in
            NativeBarConfiguration(
                enabled: bar.enabled,
                position: bar.position,
                height: bar.height,
                left: left,
                center: center,
                right: right,
                colors: bar.colors,
                workspaceAppIcon: bar.workspaceAppIcon,
                weather: weather,
                plugins: bar.plugins
            )
        }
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

        let updatedBar = NativeBarConfiguration(
            enabled: snapshot.ui.bar.enabled,
            position: snapshot.ui.bar.position,
            height: snapshot.ui.bar.height,
            left: left,
            center: center,
            right: right,
            colors: snapshot.ui.bar.colors,
            workspaceAppIcon: snapshot.ui.bar.workspaceAppIcon,
            weather: weather,
            plugins: snapshot.ui.bar.plugins
        )
        let updated = ConfigurationSnapshot(
            schema: snapshot.schema,
            layout: snapshot.layout,
            focus: snapshot.focus,
            workspaces: snapshot.workspaces,
            ui: UIConfiguration(menuBar: snapshot.ui.menuBar,
                                focusBorder: snapshot.ui.focusBorder,
                                bar: updatedBar),
            keyboard: snapshot.keyboard,
            startup: snapshot.startup,
            windows: snapshot.windows
        )

        if persist {
            pendingBarCommit = false
            preDragSnapshot = nil
            apply(updated)
        } else {
            if preDragSnapshot == nil {
                preDragSnapshot = snapshot
            }
            snapshot = updated
            pendingBarCommit = true
        }
    }

    func commitPendingBarReorder() {
        guard pendingBarCommit else { return }
        pendingBarCommit = false
        let candidate = snapshot
        let rollback = preDragSnapshot
        preDragSnapshot = nil
        if !apply(candidate), let rollback {
            snapshot = rollback
        }
    }

    func removeBarItem(_ item: NativeBarItem) {
        pendingBarCommit = false
        preDragSnapshot = nil
        updateBar { bar in
            NativeBarConfiguration(
                enabled: bar.enabled,
                position: bar.position,
                height: bar.height,
                left: bar.left.filter { $0 != item },
                center: bar.center.filter { $0 != item },
                right: bar.right.filter { $0 != item },
                colors: bar.colors,
                workspaceAppIcon: bar.workspaceAppIcon,
                weather: bar.weather,
                plugins: bar.plugins
            )
        }
    }

    func updateBar(_ transform: (NativeBarConfiguration) -> NativeBarConfiguration) {
        let updated = ConfigurationSnapshot(
            schema: snapshot.schema,
            layout: snapshot.layout,
            focus: snapshot.focus,
            workspaces: snapshot.workspaces,
            ui: UIConfiguration(menuBar: snapshot.ui.menuBar,
                                focusBorder: snapshot.ui.focusBorder,
                                bar: transform(snapshot.ui.bar)),
            keyboard: snapshot.keyboard,
            startup: snapshot.startup,
            windows: snapshot.windows
        )
        apply(updated)
    }

    // MARK: - Layout & border

    func updateLayout(_ transform: (LayoutConfiguration) -> LayoutConfiguration) {
        let updated = ConfigurationSnapshot(
            schema: snapshot.schema,
            layout: transform(snapshot.layout),
            focus: snapshot.focus,
            workspaces: snapshot.workspaces,
            ui: snapshot.ui,
            keyboard: snapshot.keyboard,
            startup: snapshot.startup,
            windows: snapshot.windows
        )
        apply(updated)
    }

    func updateFocusBorder(_ transform: (FocusBorderConfiguration) -> FocusBorderConfiguration) {
        let updated = ConfigurationSnapshot(
            schema: snapshot.schema,
            layout: snapshot.layout,
            focus: snapshot.focus,
            workspaces: snapshot.workspaces,
            ui: UIConfiguration(menuBar: snapshot.ui.menuBar,
                                focusBorder: transform(snapshot.ui.focusBorder),
                                bar: snapshot.ui.bar),
            keyboard: snapshot.keyboard,
            startup: snapshot.startup,
            windows: snapshot.windows
        )
        apply(updated)
    }

    // MARK: - Workspaces & rules

    func setBackAndForth(_ enabled: Bool) {
        updateWorkspaces {
            WorkspacesConfiguration(backAndForth: enabled, assignments: $0.assignments)
        }
    }

    func assignWorkspace(_ id: Int, toMonitor monitor: String) {
        let trimmed = monitor.trimmingCharacters(in: .whitespacesAndNewlines)
        guard id > 0, !trimmed.isEmpty else { return }
        updateWorkspaces { workspaces in
            var assignments = workspaces.assignments.filter { $0.id != id }
            assignments.append(WorkspaceAssignment(id: id, monitor: trimmed))
            assignments.sort { $0.id < $1.id }
            return WorkspacesConfiguration(backAndForth: workspaces.backAndForth,
                                           assignments: assignments)
        }
    }

    func removeWorkspaceAssignment(_ id: Int) {
        updateWorkspaces { workspaces in
            WorkspacesConfiguration(
                backAndForth: workspaces.backAndForth,
                assignments: workspaces.assignments.filter { $0.id != id }
            )
        }
    }

    private func updateWorkspaces(_ transform: (WorkspacesConfiguration) -> WorkspacesConfiguration) {
        let updated = ConfigurationSnapshot(
            schema: snapshot.schema,
            layout: snapshot.layout,
            focus: snapshot.focus,
            workspaces: transform(snapshot.workspaces),
            ui: snapshot.ui,
            keyboard: snapshot.keyboard,
            startup: snapshot.startup,
            windows: snapshot.windows
        )
        apply(updated)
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
        let updated = ConfigurationSnapshot(
            schema: snapshot.schema,
            layout: snapshot.layout,
            focus: snapshot.focus,
            workspaces: snapshot.workspaces,
            ui: snapshot.ui,
            keyboard: snapshot.keyboard,
            startup: snapshot.startup,
            windows: WindowsConfiguration(rules: rules)
        )
        return apply(updated)
    }

    // MARK: - Focus & menu bar

    func updateFocus(followsPointer: Bool? = nil, allowAppActivation: Bool? = nil) {
        let updated = ConfigurationSnapshot(
            schema: snapshot.schema,
            layout: snapshot.layout,
            focus: FocusConfiguration(
                followsPointer: followsPointer ?? snapshot.focus.followsPointer,
                allowAppActivation: allowAppActivation ?? snapshot.focus.allowAppActivation
            ),
            workspaces: snapshot.workspaces,
            ui: snapshot.ui,
            keyboard: snapshot.keyboard,
            startup: snapshot.startup,
            windows: snapshot.windows
        )
        apply(updated)
    }

    func setMenuBarEnabled(_ enabled: Bool) {
        let updated = ConfigurationSnapshot(
            schema: snapshot.schema,
            layout: snapshot.layout,
            focus: snapshot.focus,
            workspaces: snapshot.workspaces,
            ui: UIConfiguration(menuBar: MenuBarConfiguration(enabled: enabled),
                                focusBorder: snapshot.ui.focusBorder,
                                bar: snapshot.ui.bar),
            keyboard: snapshot.keyboard,
            startup: snapshot.startup,
            windows: snapshot.windows
        )
        apply(updated)
    }

    // MARK: - System actions

    func setLoginItemEnabled(_ enabled: Bool) {
        errorMessage = nil
        do {
            try loginItemManager.setEnabled(enabled)
            loginItemStatus = loginItemManager.status
        } catch {
            errorMessage = "Could not update Login Item: \(error.localizedDescription)"
            loginItemStatus = loginItemManager.status
        }
    }

    func openLoginItemsSettings() {
        loginItemManager.openSystemSettings()
    }

    func setSystemMenuBarAutoHidden(_ hidden: Bool) {
        systemChromeManager.setSystemMenuBarAutoHidden(hidden)
        systemMenuBarAutoHidden = hidden
    }

    func setDockAutoHidden(_ hidden: Bool) {
        systemChromeManager.setDockAutoHidden(hidden)
        dockAutoHidden = hidden
    }

    func installCLISymlink() {
        errorMessage = nil
        guard let target = bundledCLIPath() else {
            errorMessage = "Bundled vinductl binary was not found in this app."
            return
        }
        do {
            let link = try cliInstaller.install(bundledCLIPath: target)
            cliStatus = cliInstaller.status(bundledCLIPath: target)
            statusMessage = "Installed vinductl at \(link)."
        } catch {
            errorMessage = "\(error)"
        }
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
