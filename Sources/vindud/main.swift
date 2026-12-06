import AppKit
import VinduCore
import VinduDaemonSupport

let usage = """
vindud — the vindu tiling window manager daemon

USAGE: vindud [-c|--config <path>] [--version] [--help]
       vindud [-c|--config <path>] --install-service
       vindud --uninstall-service   stop starting at login

Config default: \(VinduPaths.defaultConfigPath)
Control it with `vinductl`.
Requires the Accessibility permission (System Settings → Privacy & Security).
"""

enum StartupAction {
    case run
    case installService
    case uninstallService
}

var configPath = VinduPaths.defaultConfigPath
var usesDefaultConfigPath = true
var action = StartupAction.run
var argIndex = 1
let argv = CommandLine.arguments
while argIndex < argv.count {
    let argument = argv[argIndex]
    if argument.hasPrefix("-psn_") {
        argIndex += 1
        continue
    }
    switch argument {
    case "-c", "--config":
        argIndex += 1
        guard argIndex < argv.count else {
            log("missing path after \(argv[argIndex - 1])")
            exit(2)
        }
        configPath = ConfigurationPathResolver.resolve(argv[argIndex])
        usesDefaultConfigPath = false
    case "--version":
        print("vindu \(VinduVersion.string)")
        exit(0)
    case "--install-service":
        action = .installService
    case "--uninstall-service":
        action = .uninstallService
    case "-h", "--help":
        print(usage)
        exit(0)
    default:
        log("unknown argument: \(argument)")
        print(usage)
        exit(2)
    }
    argIndex += 1
}

switch action {
case .run:
    break
case .installService:
    exit(Service.install(configPath: usesDefaultConfigPath ? nil : configPath))
case .uninstallService:
    exit(Service.uninstall())
}

// Event-socket clients that vanish must not kill the daemon.
signal(SIGPIPE, SIG_IGN)

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var coordinator: DaemonCoordinator!
    private let presentation = WindowPresentationController()
    private lazy var onboardingWindow = OnboardingWindowController(presentation: presentation)
    private lazy var settingsWindow = SettingsWindowController(presentation: presentation)
    private let legacyServiceManager = LegacyServiceManager()
    private var settingsModel: SettingsModel?
    private var onboardingModel: OnboardingModel?
    private var accessibilityTimer: Timer?
    private var signalSources: [DispatchSourceSignal] = []
    private var shuttingDown = false
    private var coordinatorStarted = false
    private var launching = false

    init(configPath: String, usesDefaultConfigPath: Bool) {
        super.init()
        coordinator = DaemonCoordinator(
            configPath: configPath,
            usesDefaultPath: usesDefaultConfigPath,
            requestAccessibility: { [weak self] in self?.waitForAccessibility() },
            terminateApplication: { NSApplication.shared.terminate(nil) }
        )
        coordinator.onOpenSettings = { [weak self] in self?.showSettings() }
        coordinator.onOpenOnboarding = { [weak self] in self?.showOnboarding() }
        coordinator.onStateChanged = { [weak self] in self?.syncSettingsModel() }
        presentation.onOpenSettings = { [weak self] in self?.showSettings() }
        presentation.onQuit = { [weak self] in self?.shutdown() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        installSignalHandlers()
        let legacyAgents = legacyServiceManager.detectInstalledAgents()
        let bundleLocation = AppBundleLocation.classify(bundlePath: Bundle.main.bundlePath)

        // Never bind runtime sockets while running from a DMG or App Translocation;
        // otherwise relaunching the copied /Applications/Vindu.app hits alreadyRunning.
        if VinduAppIdentity.isRunningFromAppBundle && bundleLocation.needsInstallRelocation {
            showOnboarding(initialStep: .welcome)
            return
        }

        launching = true
        let startResult = coordinator.start()
        launching = false

        switch startResult {
        case .running:
            coordinatorStarted = true
            let completed = UserDefaults.standard.bool(forKey: VinduAppIdentity.onboardingCompletedDefaultsKey)
            if VinduAppIdentity.isRunningFromAppBundle
                && (!legacyAgents.isEmpty
                    || !completed
                    || coordinator.isWaitingForAccessibility) {
                showOnboarding()
            }
        case .failed(let exitStatus):
            if coordinator.lastStartFailedDueToRunningInstance,
               VinduAppIdentity.isRunningFromAppBundle,
               !legacyAgents.isEmpty {
                showOnboarding(initialStep: .welcome)
                return
            }
            exit(exitStatus)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            if coordinatorStarted, coordinator.activeSnapshot != nil, AXIsProcessTrusted() {
                showSettings()
            } else {
                showOnboarding()
            }
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        shutdown()
    }

    private func waitForAccessibility() {
        if AXIsProcessTrusted() {
            coordinator.accessibilityDidBecomeAvailable()
            return
        }
        if VinduAppIdentity.isRunningFromAppBundle {
            if !launching && onboardingModel == nil {
                showOnboarding(initialStep: .permissions)
            }
            startBackgroundAccessibilityPolling()
            return
        }
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if AXIsProcessTrustedWithOptions(options) {
            coordinator.accessibilityDidBecomeAvailable()
            return
        }
        log("waiting for Accessibility permission (System Settings → Privacy & Security → Accessibility)")
        startBackgroundAccessibilityPolling()
    }

    private func startBackgroundAccessibilityPolling() {
        guard accessibilityTimer == nil else { return }
        accessibilityTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] timer in
            Task { @MainActor [weak self] in
                if AXIsProcessTrusted() {
                    timer.invalidate()
                    self?.accessibilityTimer = nil
                    self?.coordinator.accessibilityDidBecomeAvailable()
                }
            }
        }
    }

    private func showOnboarding(initialStep: OnboardingModel.Step? = nil) {
        onboardingModel?.stopAccessibilityPolling()
        let initialLayout = coordinator.activeSnapshot?.layout.kind ?? .dwindle
        let initialBarEnabled = coordinator.activeSnapshot?.ui.bar.enabled ?? false
        let model = OnboardingModel(
            initialLayout: initialLayout,
            initialBarEnabled: initialBarEnabled,
            applyInitialPreferences: { [weak self] layout, enableBar in
                self?.applyOnboardingPreferences(layout: layout, enableBar: enableBar) ?? []
            },
            onAccessibilityGranted: { [weak self] in
                self?.accessibilityTimer?.invalidate()
                self?.accessibilityTimer = nil
                self?.coordinator.accessibilityDidBecomeAvailable()
            },
            onLegacyServicesCleared: { [weak self] in
                self?.retryCoordinatorStartAfterLegacyCleanup(remainingAttempts: 15)
            },
            onFinish: { [weak self] in
                self?.onboardingWindow.close()
                self?.onboardingModel = nil
            }
        )
        if let initialStep {
            model.selectStep(initialStep)
        } else if !model.canAdvanceFromWelcome {
            model.selectStep(.welcome)
        } else if !model.accessibilityGranted {
            model.selectStep(.permissions)
        }
        onboardingModel = model
        onboardingWindow.show(model: model) { [weak self] in
            guard let self else { return }
            self.onboardingModel = nil
            if !self.coordinatorStarted && !self.shuttingDown {
                NSApp.terminate(nil)
            }
        }
    }

    private func retryCoordinatorStartAfterLegacyCleanup(remainingAttempts: Int) {
        guard !coordinatorStarted else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self, !self.coordinatorStarted, !self.shuttingDown else { return }
            self.launching = true
            let result = self.coordinator.start()
            self.launching = false
            if case .running = result {
                self.coordinatorStarted = true
                if let active = self.coordinator.activeSnapshot {
                    self.onboardingModel?.syncInitialPreferencesIfUnmodified(
                        layout: active.layout.kind,
                        barEnabled: active.ui.bar.enabled
                    )
                }
                return
            }
            if remainingAttempts > 1 {
                self.retryCoordinatorStartAfterLegacyCleanup(remainingAttempts: remainingAttempts - 1)
            } else {
                self.onboardingModel?.errorMessage = "Could not start Vindu after removing legacy services. Quit any running vindud process and retry."
            }
        }
    }

    private func applyOnboardingPreferences(layout: LayoutKind, enableBar: Bool) -> [LocatedConfigDiagnostic] {
        guard let current = coordinator.activeSnapshot else { return [] }
        guard current.layout.kind != layout || current.ui.bar.enabled != enableBar else { return [] }
        let updated = ConfigurationSnapshot(
            schema: current.schema,
            layout: LayoutConfiguration(kind: layout,
                                        innerGap: current.layout.innerGap,
                                        outerGap: current.layout.outerGap,
                                        dwindle: current.layout.dwindle,
                                        master: current.layout.master),
            focus: current.focus,
            workspaces: current.workspaces,
            ui: UIConfiguration(
                menuBar: current.ui.menuBar,
                focusBorder: current.ui.focusBorder,
                bar: NativeBarConfiguration(enabled: enableBar,
                                            position: current.ui.bar.position,
                                            height: current.ui.bar.height,
                                            left: current.ui.bar.left,
                                            center: current.ui.bar.center,
                                            right: current.ui.bar.right,
                                            colors: current.ui.bar.colors,
                                            workspaceAppIcon: current.ui.bar.workspaceAppIcon,
                                            weather: current.ui.bar.weather,
                                            plugins: current.ui.bar.plugins)
            ),
            keyboard: current.keyboard,
            startup: current.startup,
            windows: current.windows
        )
        switch coordinator.saveConfiguration(updated) {
        case .activated:
            return []
        case .rejected(let diagnostics), .configurationOnly(let diagnostics):
            return diagnostics
        }
    }

    private func showSettings() {
        let snapshot: ConfigurationSnapshot
        if let active = coordinator.activeSnapshot {
            snapshot = active
        } else if case .success(let fallback) = ConfigurationCompiler().compile(Data(defaultConfigTemplate.utf8)) {
            snapshot = fallback
        } else {
            return
        }

        if let existing = settingsModel {
            syncSettingsModel()
            settingsWindow.show(model: existing)
            return
        }

        let model = SettingsModel(
            snapshot: snapshot,
            configPath: coordinator.configPath,
            status: coordinator.currentStatus,
            connectedMonitors: connectedMonitorNames(),
            runningApps: runningRegularApps(),
            saveHandler: { [weak self] candidate in
                self?.coordinator.saveConfiguration(candidate) ?? .rejected([])
            },
            resetHandler: { [weak self] in
                guard let self,
                      case .success(let defaults) = ConfigurationCompiler().compile(Data(defaultConfigTemplate.utf8)) else {
                    return .rejected([])
                }
                return self.coordinator.saveConfiguration(defaults)
            },
            openOnboarding: { [weak self] in
                self?.showOnboarding()
            },
            openConfigFile: { [weak self] in
                guard let path = self?.coordinator.configPath else { return }
                Exec.run("/usr/bin/open", args: ["-t", path])
            },
            revealConfigFile: { [weak self] in
                guard let path = self?.coordinator.configPath else { return }
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            }
        )
        settingsModel = model
        settingsWindow.show(model: model)
    }

    private func syncSettingsModel() {
        settingsModel?.syncExternal(
            snapshot: coordinator.activeSnapshot,
            status: coordinator.currentStatus,
            connectedMonitors: connectedMonitorNames(),
            runningApps: runningRegularApps()
        )
    }

    private func connectedMonitorNames() -> [String] {
        let managed = coordinator.connectedMonitorNames
        if !managed.isEmpty { return managed }
        return NSScreen.screens.map(\.localizedName)
    }

    private func runningRegularApps() -> [RunningAppSummary] {
        var seen: Set<String> = []
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app in
                guard let bundleID = app.bundleIdentifier,
                      let name = app.localizedName,
                      seen.insert(bundleID).inserted else { return nil }
                return RunningAppSummary(name: name, bundleID: bundleID)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func installSignalHandlers() {
        signal(SIGTERM, SIG_IGN)
        signal(SIGINT, SIG_IGN)
        for sig in [SIGTERM, SIGINT] {
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { [weak self] in self?.shutdown() }
            source.resume()
            signalSources.append(source)
        }
    }

    private func shutdown() {
        guard !shuttingDown else { return }
        shuttingDown = true
        accessibilityTimer?.invalidate()
        accessibilityTimer = nil
        onboardingModel?.stopAccessibilityPolling()
        signalSources.removeAll()
        coordinator.shutdown()
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = AppDelegate(configPath: configPath, usesDefaultConfigPath: usesDefaultConfigPath)
    app.delegate = delegate
    app.run()
}
