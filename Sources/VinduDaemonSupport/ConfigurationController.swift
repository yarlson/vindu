import Foundation
import VinduCore

public enum ConfigurationActivationResult: Equatable {
    case activated(ConfigurationSnapshot)
    case configurationOnly([LocatedConfigDiagnostic])
    case rejected([LocatedConfigDiagnostic])
}

public final class ConfigurationController {
    private enum ReloadOutcome {
        case succeeded
        case failed([LocatedConfigDiagnostic])
    }

    private struct ActiveState {
        var snapshot: ConfigurationSnapshot
        var runtimeWarnings: [LocatedConfigDiagnostic] = []
        var latestAttempt: ReloadOutcome = .succeeded
    }

    private enum State {
        case unloaded(rejectedDiagnostics: [LocatedConfigDiagnostic])
        case active(ActiveState)
    }

    public let path: String
    public private(set) var lastLoadWroteCanonicalDefault = false

    private let loader: NativeConfigurationFileLoader
    private var state: State = .unloaded(rejectedDiagnostics: [])

    public var activeSnapshot: ConfigurationSnapshot? {
        guard case .active(let active) = state else { return nil }
        return active.snapshot
    }

    public init(path: String, loader: NativeConfigurationFileLoader = NativeConfigurationFileLoader()) {
        self.path = path
        self.loader = loader
    }

    public func status(daemonState: ConfigDaemonState) -> ConfigStatus {
        switch state {
        case .unloaded(let diagnostics):
            return ConfigStatus(
                path: path,
                daemonState: daemonState,
                activeSchema: nil,
                latestAttemptSucceeded: false,
                rejectedDiagnostics: diagnostics,
                runtimeWarnings: []
            )
        case .active(let active):
            let latestAttemptSucceeded: Bool
            let rejectedDiagnostics: [LocatedConfigDiagnostic]
            switch active.latestAttempt {
            case .succeeded:
                latestAttemptSucceeded = true
                rejectedDiagnostics = []
            case .failed(let diagnostics):
                latestAttemptSucceeded = false
                rejectedDiagnostics = diagnostics
            }
            return ConfigStatus(
                path: path,
                daemonState: daemonState,
                activeSchema: active.snapshot.schema,
                latestAttemptSucceeded: latestAttemptSucceeded,
                rejectedDiagnostics: rejectedDiagnostics,
                runtimeWarnings: active.runtimeWarnings
            )
        }
    }

    @discardableResult
    public func loadDefault(legacyPath: String,
                            canonicalDefault: Data) -> ConfigurationActivationResult {
        lastLoadWroteCanonicalDefault = false
        do {
            switch try loader.loadDefault(nativePath: path,
                                          legacyPath: legacyPath,
                                          canonicalDefault: canonicalDefault) {
            case .loaded(let loaded):
                lastLoadWroteCanonicalDefault = loaded.wroteDefault
                return activate(loaded.snapshot)
            case .legacyOnly(let nativePath, let legacyPath):
                let diagnostic = LocatedConfigDiagnostic(
                    file: legacyPath,
                    message: "legacy configuration exists at \(legacyPath); create \(nativePath) to configure vindu"
                )
                return reject([diagnostic])
            }
        } catch {
            return reject(diagnostics(for: error))
        }
    }

    @discardableResult
    public func loadExplicit() -> ConfigurationActivationResult {
        attempt { try loader.loadExplicit(path: path).snapshot }
    }

    @discardableResult
    public func reload() -> ConfigurationActivationResult {
        loadExplicit()
    }

    @discardableResult
    public func save(_ snapshot: ConfigurationSnapshot) -> ConfigurationActivationResult {
        attempt { try loader.save(snapshot, to: path) }
    }

    public func replaceRuntimeWarnings(_ warnings: [LocatedConfigDiagnostic]) {
        guard case .active(var active) = state else { return }
        active.runtimeWarnings = warnings
        state = .active(active)
    }

    private func attempt(_ operation: () throws -> ConfigurationSnapshot)
        -> ConfigurationActivationResult {
        lastLoadWroteCanonicalDefault = false
        do {
            return activate(try operation())
        } catch {
            return reject(diagnostics(for: error))
        }
    }

    private func activate(_ snapshot: ConfigurationSnapshot) -> ConfigurationActivationResult {
        state = .active(ActiveState(snapshot: snapshot))
        return .activated(snapshot)
    }

    private func reject(_ diagnostics: [LocatedConfigDiagnostic]) -> ConfigurationActivationResult {
        switch state {
        case .unloaded:
            state = .unloaded(rejectedDiagnostics: diagnostics)
            return .configurationOnly(diagnostics)
        case .active(var active):
            active.latestAttempt = .failed(diagnostics)
            state = .active(active)
            return .rejected(diagnostics)
        }
    }

    private func diagnostics(for error: Error) -> [LocatedConfigDiagnostic] {
        guard let loadError = error as? NativeConfigurationLoadError else {
            return [LocatedConfigDiagnostic(file: path, message: error.localizedDescription)]
        }
        switch loadError {
        case .invalid(let file, let failure):
            return failure.diagnostics.map {
                LocatedConfigDiagnostic(file: file,
                                        line: $0.line,
                                        schemaPath: $0.keyPath,
                                        message: $0.message)
            }
        case .missing(let file):
            return [LocatedConfigDiagnostic(file: file, message: "configuration does not exist")]
        case .danglingSymlink(let file, let target):
            return [LocatedConfigDiagnostic(file: file,
                                            message: "configuration symlink points to missing \(target)")]
        case .readFailed(let file, let reason):
            return [LocatedConfigDiagnostic(file: file, message: "cannot read configuration: \(reason)")]
        case .writeFailed(let file, let reason):
            return [LocatedConfigDiagnostic(file: file, message: "cannot write configuration: \(reason)")]
        }
    }
}
