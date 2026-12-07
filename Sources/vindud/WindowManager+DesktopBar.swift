import AppKit
import VinduCore

extension WindowManager {
    // MARK: - Cheat sheet

    func toggleCheatSheet() {
        guard let monitor = monitorMgr.byID(focusedMonitorID) ?? monitorMgr.primary else { return }
        cheatSheet.toggle(rows: BindDisplay.rows(
            configuration.keyboard.bindings,
            pointerBindings: configuration.keyboard.pointerBindings
        ),
                          monitorFrame: monitor.usable,
                          primaryHeight: monitorMgr.primaryHeight)
    }

    func showCheatSheetIfHidden() {
        guard let monitor = monitorMgr.byID(focusedMonitorID) ?? monitorMgr.primary else { return }
        cheatSheet.showIfHidden(rows: BindDisplay.rows(
            configuration.keyboard.bindings,
            pointerBindings: configuration.keyboard.pointerBindings
        ),
                                monitorFrame: monitor.usable,
                                primaryHeight: monitorMgr.primaryHeight)
    }

    // MARK: - Desktop bar

    func refreshDesktopBar() {
        guard !shutdownRequested, configuration.ui.bar.enabled else {
            desktopBarRefreshQueued = false
            desktopBar.hide()
            return
        }
        guard !desktopBarRefreshQueued else { return }
        desktopBarRefreshQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.desktopBarRefreshQueued = false
            self.renderDesktopBar()
        }
    }

    private func renderDesktopBar() {
        guard !shutdownRequested, configuration.ui.bar.enabled else {
            desktopBar.hide()
            return
        }
        desktopBar.update(configuration: configuration.ui.bar,
                          snapshot: desktopBarSnapshot(),
                          primaryHeight: monitorMgr.primaryHeight)
    }

    func desktopBarSnapshot() -> DesktopBarSnapshot {
        let existing = registry.sorted.filter { !$0.isSpecial }
        let positiveIDs = Set(Array(1...9) + existing.map(\.id).filter { $0 > 0 }).sorted()
        let namedIDs = existing.map(\.id).filter { $0 <= 0 }
        let workspaces = (positiveIDs + namedIDs).map { id -> DesktopBarWorkspace in
            if let ws = registry.existing(id) {
                let app = ws.representativeWindow.flatMap { windows[$0] }
                return DesktopBarWorkspace(id: id, name: ws.name, windows: ws.allWindows.count,
                                           appProcessIdentifier: app?.pid, appName: app?.clazz ?? "")
            }
            return DesktopBarWorkspace(id: id, name: String(id), windows: 0,
                                       appProcessIdentifier: nil, appName: "")
        }

        let active = focusedWindow.flatMap { windows[$0] }
        let frontmost = NSWorkspace.shared.frontmostApplication
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let ownKeyWindow = NSApp.keyWindow
        let resolvedApp = Self.resolveActiveApplication(
            managedWindow: active.map { ($0.pid, $0.clazz, $0.title) },
            systemFocusedSurface: systemFocusedSurface,
            frontmost: frontmost.map { ($0.processIdentifier, $0.localizedName ?? "") },
            ownPID: ownPID,
            ownKeyWindowTitle: ownKeyWindow?.title ?? ""
        )
        let ownMonitorID: CGDirectDisplayID? = {
            if let screenNumber = ownKeyWindow?.screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                return CGDirectDisplayID(screenNumber.uint32Value)
            }
            return monitorMgr.byID(focusedMonitorID)?.id ?? monitorMgr.primary?.id
        }()
        let requests = DesktopBarSystemInfoRequests(configuration: configuration.ui.bar)
        return DesktopBarSnapshot(
            monitors: monitorMgr.monitors,
            workspaces: workspaces,
            activeWorkspaces: activeWS,
            appProcessIdentifier: resolvedApp.pid,
            appName: resolvedApp.appName,
            windowTitle: resolvedApp.windowTitle,
            menuBarOwner: frontmost.map {
                DesktopBarMenuBarOwner(
                    processIdentifier: $0.processIdentifier,
                    focusedSurface: systemFocusedSurface,
                    monitorID: $0.processIdentifier == ownPID ? ownMonitorID : nil
                )
            },
            layout: configuration.layout.kind,
            submap: tap.activeMode == "default" ? "" : tap.activeMode,
            paused: paused,
            system: DesktopBarSystemInfo.current(requests: requests,
                                                 weather: desktopBarRefresh.currentWeather),
            plugins: desktopBarRefresh.currentPlugins
        )
    }

    static func resolveActiveApplication(
        managedWindow: (pid: pid_t, appName: String, windowTitle: String)?,
        systemFocusedSurface: WindowID?,
        frontmost: (pid: pid_t, name: String)?,
        ownPID: pid_t,
        ownKeyWindowTitle: String
    ) -> (pid: pid_t?, appName: String, windowTitle: String) {
        if let frontmost, frontmost.pid == ownPID {
            let name = frontmost.name.isEmpty ? VinduAppIdentity.displayName : frontmost.name
            return (ownPID, name, ownKeyWindowTitle)
        }
        if let managedWindow,
           systemFocusedSurface != nil || frontmost == nil || managedWindow.pid == frontmost?.pid {
            return (managedWindow.pid, managedWindow.appName, managedWindow.windowTitle)
        }
        if let frontmost {
            return (frontmost.pid, frontmost.name, "")
        }
        return (nil, "", "")
    }
}
