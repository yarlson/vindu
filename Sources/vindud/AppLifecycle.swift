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

/// Manages `NSApp.activationPolicy` so Vindu stays out of the Dock and ⌘Tab
/// during daily tiling, yet behaves like a normal macOS app whenever the
/// Onboarding or Settings window is open.
@MainActor
final class WindowPresentationController: NSObject, NSWindowDelegate {
    var onOpenSettings: (() -> Void)?
    var onQuit: (() -> Void)?

    private var presentedWindows: [ObjectIdentifier: NSWindow] = [:]
    private var menuInstalled = false

    func present(_ window: NSWindow) {
        installMainMenuIfNeeded()
        window.delegate = self
        presentedWindows[ObjectIdentifier(window)] = window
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
        presentedWindows.removeValue(forKey: ObjectIdentifier(window))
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
        case copyFailed(String)

        var errorDescription: String? {
            switch self {
            case .notAnAppBundle:
                return "Vindu is not running from an application bundle."
            case .copyFailed(let reason):
                return "Could not move Vindu.app to /Applications: \(reason)"
            }
        }
    }

    static func installToApplicationsAndRelaunch(
        bundleURL: URL = Bundle.main.bundleURL,
        fileManager: FileManager = .default
    ) throws {
        guard bundleURL.pathExtension.lowercased() == "app" else {
            throw RelocationError.notAnAppBundle
        }
        let destination = URL(fileURLWithPath: "/Applications")
            .appendingPathComponent(bundleURL.lastPathComponent)
        do {
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            try fileManager.copyItem(at: bundleURL, to: destination)
        } catch {
            throw RelocationError.copyFailed(error.localizedDescription)
        }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: destination, configuration: configuration) { _, _ in
            DispatchQueue.main.async {
                NSApp.terminate(nil)
            }
        }
    }
}
