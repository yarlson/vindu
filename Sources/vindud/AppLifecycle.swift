import AppKit
import ServiceManagement
import VinduDaemonSupport

enum VinduAppIdentity {
    static let bundleIdentifier = "dev.yarlson.vindu"
    static let displayName = "Vindu"
    static let accessibilitySettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    )!
    static let onboardingCompletedDefaultsKey = "VinduOnboardingCompleted"

    static var isRunningFromAppBundle: Bool {
        Bundle.main.bundleURL.pathExtension.lowercased() == "app"
    }
}

enum LoginItemStatus: Equatable {
    case enabled
    case requiresApproval
    case notRegistered
    case unavailable
}

protocol LoginItemManaging {
    var status: LoginItemStatus { get }
    func setEnabled(_ enabled: Bool) throws
    func openSystemSettings()
}

struct LoginItemManager: LoginItemManaging {
    private let isAppBundle: () -> Bool

    init(isAppBundle: @escaping () -> Bool = { VinduAppIdentity.isRunningFromAppBundle }) {
        self.isAppBundle = isAppBundle
    }

    var status: LoginItemStatus {
        guard isAppBundle() else { return .unavailable }
        switch SMAppService.mainApp.status {
        case .enabled:
            return .enabled
        case .requiresApproval:
            return .requiresApproval
        case .notRegistered, .notFound:
            return .notRegistered
        @unknown default:
            return .notRegistered
        }
    }

    func setEnabled(_ enabled: Bool) throws {
        guard isAppBundle() else { return }
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }

    func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}

protocol SystemChromeManaging {
    var isSystemMenuBarAutoHidden: Bool { get }
    var isDockAutoHidden: Bool { get }
    func setSystemMenuBarAutoHidden(_ hidden: Bool)
    func setDockAutoHidden(_ hidden: Bool)
}

/// Reads and toggles macOS system menu bar (`_HIHideMenuBar`) and Dock
/// (`com.apple.dock autohide`) auto-hiding without requiring Automation
/// permissions or private framework links.
struct SystemChromeManager: SystemChromeManaging {
    private static let dockDomain = "com.apple.dock" as CFString
    private static let menuBarKey = "_HIHideMenuBar" as CFString
    private static let dockAutoHideKey = "autohide" as CFString
    private static let menuBarChangedNotification = CFNotificationName(
        "AppleInterfaceMenuBarHidingChangedNotification" as CFString
    )

    var isSystemMenuBarAutoHidden: Bool {
        CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
        return CFPreferencesCopyAppValue(Self.menuBarKey, kCFPreferencesAnyApplication) as? Bool ?? false
    }

    var isDockAutoHidden: Bool {
        CFPreferencesAppSynchronize(Self.dockDomain)
        return CFPreferencesCopyAppValue(Self.dockAutoHideKey, Self.dockDomain) as? Bool ?? false
    }

    func setSystemMenuBarAutoHidden(_ hidden: Bool) {
        CFPreferencesSetValue(Self.menuBarKey,
                              hidden ? kCFBooleanTrue : kCFBooleanFalse,
                              kCFPreferencesAnyApplication,
                              kCFPreferencesCurrentUser,
                              kCFPreferencesAnyHost)
        CFPreferencesSynchronize(kCFPreferencesAnyApplication,
                                 kCFPreferencesCurrentUser,
                                 kCFPreferencesAnyHost)
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDistributedCenter(),
            Self.menuBarChangedNotification,
            nil,
            nil,
            true
        )
    }

    func setDockAutoHidden(_ hidden: Bool) {
        CFPreferencesSetValue(Self.dockAutoHideKey,
                              hidden ? kCFBooleanTrue : kCFBooleanFalse,
                              Self.dockDomain,
                              kCFPreferencesCurrentUser,
                              kCFPreferencesAnyHost)
        CFPreferencesSynchronize(Self.dockDomain,
                                 kCFPreferencesCurrentUser,
                                 kCFPreferencesAnyHost)
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
            process.arguments = ["Dock"]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try? process.run()
            process.waitUntilExit()
        }
    }
}

/// Manages `NSApp.activationPolicy` so Vindu stays out of the Dock and ⌘Tab
/// during daily tiling, yet behaves like a normal macOS app whenever the
/// Onboarding or Settings window is open.
@MainActor
final class WindowPresentationController: NSObject, NSWindowDelegate {
    var onOpenSettings: (() -> Void)?
    var onQuit: (() -> Void)?

    private var presentedWindows: [ObjectIdentifier: NSWindow] = [:]
    private var closeHandlers: [ObjectIdentifier: () -> Void] = [:]
    private var menuInstalled = false

    func present(_ window: NSWindow, onClose: (() -> Void)? = nil) {
        installMainMenuIfNeeded()
        window.delegate = self
        let key = ObjectIdentifier(window)
        presentedWindows[key] = window
        if let onClose {
            closeHandlers[key] = onClose
        }
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func dismiss(_ window: NSWindow) {
        window.close()
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        let key = ObjectIdentifier(window)
        presentedWindows.removeValue(forKey: key)
        let handler = closeHandlers.removeValue(forKey: key)
        handler?()
        if presentedWindows.isEmpty {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.presentedWindows.isEmpty else { return }
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }

    private func installMainMenuIfNeeded() {
        guard !menuInstalled else { return }
        menuInstalled = true

        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: VinduAppIdentity.displayName)
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettingsMenu), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        appMenu.addItem(.separator())
        let quitItem = NSMenuItem(title: "Quit \(VinduAppIdentity.displayName)",
                                  action: #selector(quitMenu),
                                  keyEquivalent: "q")
        quitItem.target = self
        appMenu.addItem(quitItem)
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close Window",
                           action: #selector(NSWindow.performClose(_:)),
                           keyEquivalent: "w")
        windowMenu.addItem(withTitle: "Minimize",
                           action: #selector(NSWindow.performMiniaturize(_:)),
                           keyEquivalent: "m")
        windowItem.submenu = windowMenu
        mainMenu.addItem(windowItem)

        NSApp.mainMenu = mainMenu
    }

    @objc private func openSettingsMenu() {
        onOpenSettings?()
    }

    @objc private func quitMenu() {
        onQuit?()
    }
}

/// Copies a DMG-mounted or translocated `Vindu.app` into `/Applications` and
/// relaunches the installed copy.
enum AppBundleRelocator {
    enum RelocationError: Error, LocalizedError {
        case notAnAppBundle
        case alreadyAtDestination
        case copyFailed(String)

        var errorDescription: String? {
            switch self {
            case .notAnAppBundle:
                return "Vindu is not running from an application bundle."
            case .alreadyAtDestination:
                return "Vindu is already installed in /Applications."
            case .copyFailed(let reason):
                return "Could not move Vindu.app to /Applications: \(reason)"
            }
        }
    }

    static func installToApplicationsAndRelaunch(
        bundleURL: URL = Bundle.main.bundleURL,
        fileManager: FileManager = .default,
        onLaunchFailure: @escaping (String) -> Void = { _ in }
    ) throws {
        guard bundleURL.pathExtension.lowercased() == "app" else {
            throw RelocationError.notAnAppBundle
        }
        let destination = URL(fileURLWithPath: "/Applications")
            .appendingPathComponent(bundleURL.lastPathComponent)
        guard bundleURL.standardizedFileURL != destination.standardizedFileURL else {
            throw RelocationError.alreadyAtDestination
        }

        do {
            let stagingDir = try fileManager.url(
                for: .itemReplacementDirectory,
                in: .userDomainMask,
                appropriateFor: destination,
                create: true
            )
            defer { try? fileManager.removeItem(at: stagingDir) }

            let stagedBundle = stagingDir.appendingPathComponent(bundleURL.lastPathComponent)
            try fileManager.copyItem(at: bundleURL, to: stagedBundle)
            stripQuarantine(at: stagedBundle.path)

            if fileManager.fileExists(atPath: destination.path) {
                _ = try fileManager.replaceItemAt(destination, withItemAt: stagedBundle)
            } else {
                try fileManager.moveItem(at: stagedBundle, to: destination)
            }
        } catch {
            throw RelocationError.copyFailed(error.localizedDescription)
        }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: destination, configuration: configuration) { _, error in
            DispatchQueue.main.async {
                if let error {
                    onLaunchFailure("Copied to /Applications, but relaunch failed: \(error.localizedDescription)")
                } else {
                    NSApp.terminate(nil)
                }
            }
        }
    }

    private static func stripQuarantine(at path: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        process.arguments = ["-dr", "com.apple.quarantine", path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
        process.waitUntilExit()
    }
}
