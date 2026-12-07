import Foundation
import VinduCore

public final class DesktopBarPluginService {
    public typealias Logger = (String) -> Void
    typealias ProcessFactory = (DesktopBarPluginRunRequest) -> DesktopBarPluginRunning

    public var onChange: (() -> Void)?

    private struct Refresh {
        let reason: String
        let eventName: String
        let eventPayload: String
    }

    private enum Execution {
        case idle
        case running(DesktopBarPluginRunning, pending: Refresh?)

        var activeRun: DesktopBarPluginRunning? {
            guard case .running(let run, _) = self else { return nil }
            return run
        }
    }

    private final class PluginEntry {
        let config: NativeBarPlugin
        var current: BarPluginValue?
        var timer: Timer?
        var execution: Execution = .idle

        init(config: NativeBarPlugin) {
            self.config = config
        }
    }

    private let log: Logger
    private let makeProcess: ProcessFactory
    private var entries: [String: PluginEntry] = [:]
    private var terminatingRuns: [ObjectIdentifier: DesktopBarPluginRunning] = [:]

    public var current: [String: BarPluginValue] {
        entries.compactMapValues(\.current)
    }

    public convenience init(log: @escaping Logger = { _ in }) {
        self.init(log: log, makeProcess: { DesktopBarPluginProcess(request: $0) })
    }

    init(log: @escaping Logger,
         makeProcess: @escaping ProcessFactory) {
        self.log = log
        self.makeProcess = makeProcess
    }

    @discardableResult
    public func sync(configuration: NativeBarConfiguration, enabled: Bool) -> Set<String> {
        guard enabled else {
            stop()
            return []
        }

        let active = Set(configuration.pluginIDs)
        var restarted: Set<String> = []
        var changed = false
        for id in Array(entries.keys) where !active.contains(id) {
            changed = stop(id: id) || changed
        }

        for id in active.sorted() {
            guard let config = configuration.plugins[id] else {
                changed = stop(id: id) || changed
                log("bar plugin \(id): missing command")
                continue
            }
            if let entry = entries[id], entry.config == config {
                continue
            }
            changed = stop(id: id) || changed
            let entry = PluginEntry(config: config)
            entries[id] = entry
            restarted.insert(id)
            scheduleTimer(id: id, entry: entry)
            refresh(id: id, Refresh(reason: "startup", eventName: "", eventPayload: ""))
        }

        if changed {
            onChange?()
        }
        return restarted
    }

    public func stop() {
        let hadValues = entries.values.contains { $0.current != nil }
        for id in Array(entries.keys) {
            _ = stop(id: id)
        }
        if hadValues {
            onChange?()
        }
    }

    public func shutdown() {
        let hadValues = entries.values.contains { $0.current != nil }
        let activeEntries = Array(entries.values)
        var runs: [DesktopBarPluginRunning] = []
        for entry in activeEntries {
            entry.timer?.invalidate()
            if case .running(let run, _) = entry.execution {
                runs.append(run)
            }
            entry.execution = .idle
        }
        runs.append(contentsOf: terminatingRuns.values)
        for run in runs {
            run.terminateForShutdown()
        }
        entries.removeAll()
        terminatingRuns.removeAll()
        if hadValues {
            onChange?()
        }
    }

    public func refresh(id: String) -> Bool {
        guard entries[id] != nil else { return false }
        refresh(id: id, Refresh(reason: "manual", eventName: "", eventPayload: ""))
        return true
    }

    public func handle(event: WMEvent, excluding excludedIDs: Set<String> = []) {
        for (id, entry) in entries
        where !excludedIDs.contains(id) && entry.config.events.contains(event.name) {
            refresh(id: id, Refresh(reason: "event",
                                    eventName: event.name,
                                    eventPayload: event.payload))
        }
    }

    private func scheduleTimer(id: String, entry: PluginEntry) {
        guard entry.config.refreshSeconds > 0 else { return }
        entry.timer = Timer.scheduledTimer(withTimeInterval: TimeInterval(entry.config.refreshSeconds),
                                           repeats: true) { [weak self] _ in
            self?.refresh(id: id, Refresh(reason: "interval", eventName: "", eventPayload: ""))
        }
    }

    private func refresh(id: String, _ refresh: Refresh) {
        guard let entry = entries[id] else { return }
        switch entry.execution {
        case .running(let activeRun, _):
            entry.execution = .running(activeRun, pending: refresh)
            return
        case .idle:
            break
        }

        let request = DesktopBarPluginRunRequest(id: id,
                                                 command: entry.config.command,
                                                 timeoutMs: entry.config.timeoutMs,
                                                 reason: refresh.reason,
                                                 eventName: refresh.eventName,
                                                 eventPayload: refresh.eventPayload)
        let run = makeProcess(request)
        entry.execution = .running(run, pending: nil)
        do {
            try run.start { [weak self, weak run] result in
                self?.finish(result, run: run)
            }
        } catch {
            entry.execution = .idle
            log("bar plugin \(id): start failed: \(error.localizedDescription)")
        }
    }

    private func finish(_ result: DesktopBarPluginRunResult,
                        run: DesktopBarPluginRunning?) {
        if let run {
            terminatingRuns.removeValue(forKey: ObjectIdentifier(run))
        }
        guard let entry = entries[result.id],
              case .running(let activeRun, let pending) = entry.execution,
              activeRun === run else { return }
        entry.execution = .idle

        if result.timedOut {
            log("bar plugin \(result.id): timed out")
        } else if result.exitCode != 0 {
            log("bar plugin \(result.id): exited \(result.exitCode)")
        } else {
            applyOutput(result.stdout, to: result.id, entry: entry)
        }

        if let pending {
            refresh(id: result.id, pending)
        }
    }

    private func applyOutput(_ data: Data, to id: String, entry: PluginEntry) {
        switch BarPluginOutput.parse(data) {
        case .success(let value):
            if entry.current != value {
                entry.current = value
                onChange?()
            }
        case .failure(let error):
            log("bar plugin \(id): \(error.message)")
        }
    }

    private func stop(id: String) -> Bool {
        guard let entry = entries.removeValue(forKey: id) else { return false }
        entry.timer?.invalidate()
        if let run = entry.execution.activeRun {
            terminatingRuns[ObjectIdentifier(run)] = run
            run.terminate()
        }
        entry.execution = .idle
        return entry.current != nil
    }
}
