import Foundation
import VinduCore
import VinduDaemonSupport

enum DaemonStartResult: Equatable {
    case running
    case failed(exitStatus: Int32)
}

final class DaemonCoordinator {
    private struct ControlPlane {
        let ipc: IPCServer
        let events: EventBroadcaster
        let watcher: ConfigWatcher

        func stop() {
            watcher.stop()
            ipc.stop()
            events.stop()
        }
    }

    private enum AccessibilityState {
        case unknown
        case requested
        case granted
    }

    private enum RuntimePhase {
        case configurationOnly(accessibility: AccessibilityState)
        case waitingForAccessibility(accessibility: AccessibilityState, wroteCanonicalDefault: Bool)
        case running(WindowManager)

        var windowManager: WindowManager? {
            guard case .running(let manager) = self else { return nil }
            return manager
        }

        var daemonState: ConfigDaemonState {
            switch self {
            case .configurationOnly: return .configurationOnly
            case .waitingForAccessibility: return .waitingForAccessibility
            case .running: return .running
            }
        }
    }

    private enum LifecycleState {
        case idle
        case active(ControlPlane, RuntimePhase)
        case shuttingDown
    }

    private struct PendingSaveEcho {
        let data: Data
        let savedAt: CFAbsoluteTime
    }

    var onStateChanged: (() -> Void)?
    var onOpenSettings: (() -> Void)?

    private let controller: ConfigurationController
    private let usesDefaultPath: Bool
    private let requestAccessibility: () -> Void
    private let terminateApplication: () -> Void
    private var lifecycle: LifecycleState = .idle
    private var pendingSaveEcho: PendingSaveEcho?
    private(set) var lastStartFailedDueToRunningInstance = false

    init(configPath: String,
         usesDefaultPath: Bool,
         requestAccessibility: @escaping () -> Void,
         terminateApplication: @escaping () -> Void) {
        controller = ConfigurationController(path: configPath)
        self.usesDefaultPath = usesDefaultPath
        self.requestAccessibility = requestAccessibility
        self.terminateApplication = terminateApplication
    }

    var configPath: String { controller.path }
    var activeSnapshot: ConfigurationSnapshot? { controller.activeSnapshot }
    var currentStatus: ConfigStatus { controller.status(daemonState: daemonState) }
    var isWaitingForAccessibility: Bool { daemonState == .waitingForAccessibility }
    var connectedMonitorNames: [String] {
        activeWindowManager?.monitorMgr.monitors.map(\.name) ?? []
    }

    func start() -> DaemonStartResult {
        lastStartFailedDueToRunningInstance = false
        let eventBroadcaster = EventBroadcaster(path: VinduPaths.eventSocketPath)
        let server = IPCServer(path: VinduPaths.commandSocketPath) { [weak self] request in
            self?.handleIPC(request) ?? "err: shutting down"
        }
        do {
            try eventBroadcaster.start()
            try server.start()
        } catch {
            if case SecureSocketError.alreadyRunning = error {
                lastStartFailedDueToRunningInstance = true
            }
            log("\(error)")
            server.stop()
            eventBroadcaster.stop()
            return .failed(exitStatus: Self.startupExitStatus(for: error))
        }

        let result = usesDefaultPath
            ? controller.loadDefault(legacyPath: VinduPaths.legacyConfigPath,
                                     canonicalDefault: Data(defaultConfigTemplate.utf8))
            : controller.loadExplicit()

        let configWatcher = ConfigWatcher(path: controller.path) { [weak self] in
            self?.reloadFromWatcher()
        }
        configWatcher.start()

        let controlPlane = ControlPlane(ipc: server, events: eventBroadcaster, watcher: configWatcher)
        lifecycle = .active(controlPlane, .configurationOnly(accessibility: .unknown))
        handleActivation(result, wroteCanonicalDefault: controller.lastLoadWroteCanonicalDefault)
        return .running
    }

    static func startupExitStatus(for error: Error) -> Int32 {
        if case SecureSocketError.alreadyRunning = error {
            return 0
        }
        return 1
    }

    func accessibilityDidBecomeAvailable() {
        guard case .active(let controlPlane, let phase) = lifecycle else { return }
        switch phase {
        case .configurationOnly:
            lifecycle = .active(controlPlane, .configurationOnly(accessibility: .granted))
        case .waitingForAccessibility(_, let wroteDefault):
            if let snapshot = controller.activeSnapshot {
                startWindowManager(snapshot: snapshot,
                                   wroteCanonicalDefault: wroteDefault,
                                   controlPlane: controlPlane)
            } else {
                lifecycle = .active(controlPlane,
                                    .waitingForAccessibility(accessibility: .granted,
                                                             wroteCanonicalDefault: wroteDefault))
            }
        case .running:
            break
        }
        onStateChanged?()
    }

    @discardableResult
    func saveConfiguration(_ snapshot: ConfigurationSnapshot) -> ConfigurationActivationResult {
        let result = controller.save(snapshot)
        if case .activated(let saved) = result {
            pendingSaveEcho = PendingSaveEcho(
                data: Data(ConfigurationSerializer.serialize(saved).utf8),
                savedAt: CFAbsoluteTimeGetCurrent()
            )
        }
        handleActivation(result, wroteCanonicalDefault: false)
        return result
    }

    func shutdown() {
        let previous = lifecycle
        guard case .shuttingDown = previous else {
            lifecycle = .shuttingDown
            if case .active(let controlPlane, let phase) = previous {
                phase.windowManager?.shutdownRuntime()
                controlPlane.stop()
            }
            log("exiting")
            terminateApplication()
            return
        }
    }

    private func handleActivation(_ result: ConfigurationActivationResult,
                                  wroteCanonicalDefault: Bool) {
        switch result {
        case .activated(let snapshot):
            guard case .active(let controlPlane, let phase) = lifecycle else { break }
            switch phase {
            case .running(let windowManager):
                windowManager.applyConfiguration(snapshot)
            case .configurationOnly(let accessibility):
                activateBeforeRunning(snapshot: snapshot,
                                      accessibility: accessibility,
                                      wroteCanonicalDefault: wroteCanonicalDefault,
                                      controlPlane: controlPlane)
            case .waitingForAccessibility(let accessibility, let priorWroteDefault):
                activateBeforeRunning(snapshot: snapshot,
                                      accessibility: accessibility,
                                      wroteCanonicalDefault: priorWroteDefault || wroteCanonicalDefault,
                                      controlPlane: controlPlane)
            }
        case .configurationOnly(let diagnostics), .rejected(let diagnostics):
            report(diagnostics)
        }
        onStateChanged?()
    }

    private func activateBeforeRunning(snapshot: ConfigurationSnapshot,
                                       accessibility: AccessibilityState,
                                       wroteCanonicalDefault: Bool,
                                       controlPlane: ControlPlane) {
        switch accessibility {
        case .unknown:
            lifecycle = .active(controlPlane,
                                .waitingForAccessibility(accessibility: .requested,
                                                         wroteCanonicalDefault: wroteCanonicalDefault))
            requestAccessibility()
        case .requested:
            lifecycle = .active(controlPlane,
                                .waitingForAccessibility(accessibility: .requested,
                                                         wroteCanonicalDefault: wroteCanonicalDefault))
        case .granted:
            startWindowManager(snapshot: snapshot,
                               wroteCanonicalDefault: wroteCanonicalDefault,
                               controlPlane: controlPlane)
        }
    }

    private func startWindowManager(snapshot: ConfigurationSnapshot,
                                    wroteCanonicalDefault: Bool,
                                    controlPlane: ControlPlane) {
        let manager = WindowManager(
            configuration: snapshot,
            configPath: controller.path,
            wroteCanonicalDefault: wroteCanonicalDefault,
            broadcastEvent: { [weak self] event in self?.broadcastEvent(event) },
            runtimeWarningsChanged: { [weak self] warnings in
                self?.controller.replaceRuntimeWarnings(warnings)
                self?.onStateChanged?()
            },
            quit: { [weak self] in self?.shutdown() },
            focusDesktop: activateFinder,
            openSettings: { [weak self] in self?.onOpenSettings?() }
        )
        lifecycle = .active(controlPlane, .running(manager))
        manager.bootstrap()
        onStateChanged?()
    }

    private func broadcastEvent(_ event: WMEvent) {
        guard case .active(let controlPlane, _) = lifecycle else { return }
        controlPlane.events.broadcast(event)
    }

    private func reloadFromWatcher() {
        if let echo = pendingSaveEcho,
           CFAbsoluteTimeGetCurrent() - echo.savedAt < 1.5,
           let current = try? Data(contentsOf: URL(fileURLWithPath: controller.path)),
           current == echo.data {
            pendingSaveEcho = nil
            return
        }
        _ = reloadConfiguration()
    }

    @discardableResult
    private func reloadConfiguration() -> Bool {
        let result = controller.reload()
        handleActivation(result, wroteCanonicalDefault: false)
        if case .activated = result {
            return true
        }
        return false
    }

    private func handleIPC(_ raw: String) -> String {
        var request = raw
        var json = false
        if let stripped = request.removingPrefix("j/") {
            request = stripped
            json = true
        }
        switch request {
        case "config status":
            return renderStatus(json: json)
        case "config reload":
            return reloadConfiguration() ? "ok" : "err: config reload failed"
        default:
            guard let windowManager = activeWindowManager else {
                return "err: vindu has no active configuration"
            }
            return windowManager.handleIPC(raw)
        }
    }

    private func renderStatus(json: Bool) -> String {
        let status = controller.status(daemonState: daemonState)
        if json {
            return encodeJSON(status)
        }
        var lines = [
            "path: \(status.path)",
            "daemon state: \(status.daemonState.rawValue)",
            "active schema: \(status.activeSchema.map(String.init) ?? "none")",
            "latest attempt: \(status.latestAttemptSucceeded ? "success" : "rejected")",
        ]
        lines.append(contentsOf: status.rejectedDiagnostics.map { "error: \(format($0))" })
        lines.append(contentsOf: status.runtimeWarnings.map { "warning: \(format($0))" })
        return lines.joined(separator: "\n")
    }

    private var activeWindowManager: WindowManager? {
        guard case .active(_, let phase) = lifecycle else { return nil }
        return phase.windowManager
    }

    private var daemonState: ConfigDaemonState {
        if case .active(_, let phase) = lifecycle {
            return phase.daemonState
        }
        return controller.activeSnapshot != nil ? .waitingForAccessibility : .configurationOnly
    }

    private func report(_ diagnostics: [LocatedConfigDiagnostic]) {
        for diagnostic in diagnostics.prefix(5) {
            log(format(diagnostic))
        }
    }

    private func format(_ diagnostic: LocatedConfigDiagnostic) -> String {
        var location = diagnostic.file
        if let line = diagnostic.line { location += ":\(line)" }
        if let schemaPath = diagnostic.schemaPath { location += " [\(schemaPath)]" }
        return "\(location): \(diagnostic.message)"
    }
}
