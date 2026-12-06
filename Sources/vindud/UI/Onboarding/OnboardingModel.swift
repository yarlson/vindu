import AppKit
import Foundation
import Observation
import VinduCore
import VinduDaemonSupport

@MainActor
@Observable
final class OnboardingModel {
    enum Step: Int, CaseIterable, Identifiable {
        case welcome
        case permissions
        case setup

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .welcome: return "Welcome"
            case .permissions: return "Permissions"
            case .setup: return "Quick Setup"
            }
        }

        var symbolName: String {
            switch self {
            case .welcome: return "sparkles"
            case .permissions: return "hand.raised.fill"
            case .setup: return "slider.horizontal.3"
            }
        }
    }

    var step: Step = .welcome
    var bundleLocation: AppBundleLocation
    var legacyAgents: [LegacyLaunchAgent] = []
    var accessibilityGranted: Bool
    var loginItemStatus: LoginItemStatus
    var cliStatus: CLISymlinkStatus
    var selectedLayout: LayoutKind {
        didSet {
            if !suppressPreferenceTracking {
                userModifiedPreferences = true
                applyLivePreferences()
            }
        }
    }
    var enableDesktopBar: Bool {
        didSet {
            if !suppressPreferenceTracking {
                userModifiedPreferences = true
                applyLivePreferences()
            }
        }
    }
    var statusMessage: String?
    var errorMessage: String?

    private var userModifiedPreferences = false
    private var suppressPreferenceTracking = false
    private let legacyServiceManager: LegacyServiceManager
    private let loginItemManager: LoginItemManaging
    private let cliInstaller: CLISymlinkInstaller
    private let bundledCLIPath: () -> String?
    private let checkAccessibility: () -> Bool
    private let promptAccessibility: () -> Void
    private let openAccessibilitySettingsAction: () -> Void
    private let relocateToApplicationsAction: (@escaping (String) -> Void) throws -> Void
    private let applyInitialPreferencesAction: (LayoutKind, Bool) -> [LocatedConfigDiagnostic]
    private let markCompletedAction: () -> Void
    private let onAccessibilityGranted: () -> Void
    private let onLegacyServicesCleared: () -> Void
    private let onFinish: () -> Void
    @ObservationIgnored nonisolated(unsafe) private var pollTimer: Timer?

    init(bundleLocation: AppBundleLocation = AppBundleLocation.classify(bundlePath: Bundle.main.bundlePath),
         legacyServiceManager: LegacyServiceManager = LegacyServiceManager(),
         loginItemManager: LoginItemManaging = LoginItemManager(),
         cliInstaller: CLISymlinkInstaller = CLISymlinkInstaller(),
         bundledCLIPath: @escaping () -> String? = { CLISymlinkInstaller.bundledCLIPath() },
         initialLayout: LayoutKind = .dwindle,
         initialBarEnabled: Bool = false,
         checkAccessibility: @escaping () -> Bool = { AXIsProcessTrusted() },
         promptAccessibility: @escaping () -> Void = {
             let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
             _ = AXIsProcessTrustedWithOptions(options)
         },
         openAccessibilitySettings: @escaping () -> Void = {
             NSWorkspace.shared.open(VinduAppIdentity.accessibilitySettingsURL)
         },
         relocateToApplications: @escaping (@escaping (String) -> Void) throws -> Void = { onFailure in
             try AppBundleRelocator.installToApplicationsAndRelaunch(onLaunchFailure: onFailure)
         },
         applyInitialPreferences: @escaping (LayoutKind, Bool) -> [LocatedConfigDiagnostic] = { _, _ in [] },
         markCompleted: @escaping () -> Void = {
             UserDefaults.standard.set(true, forKey: VinduAppIdentity.onboardingCompletedDefaultsKey)
         },
         onAccessibilityGranted: @escaping () -> Void = {},
         onLegacyServicesCleared: @escaping () -> Void = {},
         onFinish: @escaping () -> Void = {}) {
        self.bundleLocation = bundleLocation
        self.legacyServiceManager = legacyServiceManager
        self.loginItemManager = loginItemManager
        self.cliInstaller = cliInstaller
        self.bundledCLIPath = bundledCLIPath
        self.suppressPreferenceTracking = true
        self.selectedLayout = initialLayout
        self.enableDesktopBar = initialBarEnabled
        self.suppressPreferenceTracking = false
        self.checkAccessibility = checkAccessibility
        self.promptAccessibility = promptAccessibility
        self.openAccessibilitySettingsAction = openAccessibilitySettings
        self.relocateToApplicationsAction = relocateToApplications
        self.applyInitialPreferencesAction = applyInitialPreferences
        self.markCompletedAction = markCompleted
        self.onAccessibilityGranted = onAccessibilityGranted
        self.onLegacyServicesCleared = onLegacyServicesCleared
        self.onFinish = onFinish

        self.accessibilityGranted = checkAccessibility()
        self.loginItemStatus = loginItemManager.status
        self.cliStatus = cliInstaller.status(bundledCLIPath: bundledCLIPath())
        self.legacyAgents = legacyServiceManager.detectInstalledAgents()
    }

    deinit {
        pollTimer?.invalidate()
    }

    func syncInitialPreferencesIfUnmodified(layout: LayoutKind, barEnabled: Bool) {
        guard !userModifiedPreferences else { return }
        suppressPreferenceTracking = true
        selectedLayout = layout
        enableDesktopBar = barEnabled
        suppressPreferenceTracking = false
    }

    var canAdvanceFromWelcome: Bool {
        !bundleLocation.needsInstallRelocation && legacyAgents.isEmpty
    }

    var isLoginItemEnabled: Bool {
        loginItemStatus == .enabled
    }

    func refreshEnvironment() {
        legacyAgents = legacyServiceManager.detectInstalledAgents()
        loginItemStatus = loginItemManager.status
        cliStatus = cliInstaller.status(bundledCLIPath: bundledCLIPath())
        refreshAccessibilityStatus()
    }

    func moveToApplications() {
        errorMessage = nil
        do {
            try relocateToApplicationsAction { [weak self] failure in
                self?.statusMessage = nil
                self?.errorMessage = failure
            }
            statusMessage = "Moving Vindu.app to /Applications and relaunching…"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func removeLegacyServices() {
        errorMessage = nil
        let result = legacyServiceManager.removeAllInstalledAgents()
        legacyAgents = legacyServiceManager.detectInstalledAgents()
        if result.succeeded {
            if !result.removedLabels.isEmpty {
                statusMessage = "Removed legacy service: \(result.removedLabels.joined(separator: ", "))."
            }
            onLegacyServicesCleared()
        } else {
            errorMessage = result.failures.joined(separator: "; ")
        }
    }

    func requestAccessibilityAccess() {
        promptAccessibility()
        openAccessibilitySettingsAction()
        startAccessibilityPolling()
    }

    func openAccessibilitySettings() {
        openAccessibilitySettingsAction()
        startAccessibilityPolling()
    }

    func startAccessibilityPolling(interval: TimeInterval = 0.5) {
        guard !accessibilityGranted else { return }
        stopAccessibilityPolling()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshAccessibilityStatus()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    func stopAccessibilityPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    @discardableResult
    func refreshAccessibilityStatus() -> Bool {
        let trusted = checkAccessibility()
        if trusted != accessibilityGranted {
            accessibilityGranted = trusted
        }
        if trusted {
            stopAccessibilityPolling()
            onAccessibilityGranted()
        }
        return trusted
    }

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

    func installCLISymlink() {
        errorMessage = nil
        guard let target = bundledCLIPath() else {
            errorMessage = "Bundled vinductl binary was not found in this app."
            return
        }
        do {
            let linkPath = try cliInstaller.install(bundledCLIPath: target)
            cliStatus = cliInstaller.status(bundledCLIPath: target)
            statusMessage = "Installed vinductl symlink at \(linkPath)."
        } catch {
            errorMessage = "\(error)"
        }
    }

    func selectStep(_ target: Step) {
        errorMessage = nil
        if target != .welcome && !canAdvanceFromWelcome {
            return
        }
        step = target
        if target == .permissions {
            if !accessibilityGranted {
                startAccessibilityPolling()
            }
        } else {
            stopAccessibilityPolling()
        }
    }

    func advanceStep() {
        errorMessage = nil
        switch step {
        case .welcome:
            selectStep(.permissions)
        case .permissions:
            selectStep(.setup)
        case .setup:
            finish()
        }
    }

    func previousStep() {
        errorMessage = nil
        switch step {
        case .welcome:
            break
        case .permissions:
            selectStep(.welcome)
        case .setup:
            selectStep(.permissions)
        }
    }

    private func applyLivePreferences() {
        let diagnostics = applyInitialPreferencesAction(selectedLayout, enableDesktopBar)
        if !diagnostics.isEmpty {
            errorMessage = diagnostics.map(\.message).joined(separator: "; ")
        } else {
            errorMessage = nil
        }
    }

    func finish() {
        errorMessage = nil
        if userModifiedPreferences {
            let diagnostics = applyInitialPreferencesAction(selectedLayout, enableDesktopBar)
            if !diagnostics.isEmpty {
                errorMessage = diagnostics.map(\.message).joined(separator: "; ")
                return
            }
        }
        stopAccessibilityPolling()
        markCompletedAction()
        onFinish()
    }
}
