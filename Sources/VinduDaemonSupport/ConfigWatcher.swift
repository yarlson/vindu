import Foundation

/// Watches one config file and re-arms after atomic-save renames while running.
public final class ConfigWatcher {
    private enum State {
        case stopped
        case waitingToArm(retry: DispatchWorkItem, reloadWhenArmed: Bool)
        case armed(source: DispatchSourceFileSystemObject, debounce: DispatchWorkItem?)
        case rearming(reloadWhenArmed: Bool)
    }

    private let path: String
    private let onChange: () -> Void
    private var state: State = .stopped

    public init(path: String, onChange: @escaping () -> Void) {
        self.path = path
        self.onChange = onChange
    }

    public func start() {
        guard case .stopped = state else { return }
        arm(reloadWhenArmed: false)
    }

    public func stop() {
        let previous = state
        state = .stopped
        switch previous {
        case .stopped, .rearming:
            break
        case .waitingToArm(let retry, _):
            retry.cancel()
        case .armed(let source, let debounce):
            debounce?.cancel()
            source.cancel()
        }
    }

    private func arm(reloadWhenArmed: Bool) {
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else {
            scheduleArm(after: 2.0, reloadWhenArmed: true)
            return
        }

        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .delete, .rename], queue: .main)
        src.setEventHandler { [weak self, weak src] in
            guard let self, let src,
                  case .armed(let current, let debounce) = self.state,
                  current === src else { return }
            let flags = src.data
            guard flags.contains(.delete) || flags.contains(.rename) else {
                self.scheduleReload()
                return
            }
            debounce?.cancel()
            self.state = .rearming(reloadWhenArmed: true)
            src.cancel()
        }
        src.setCancelHandler { [weak self] in
            close(fd)
            guard let self, case .rearming(let shouldReload) = self.state else { return }
            self.scheduleArm(after: 0.2, reloadWhenArmed: shouldReload)
        }
        state = .armed(source: src, debounce: nil)
        src.resume()
        if reloadWhenArmed {
            scheduleReload()
        }
    }

    private func scheduleArm(after delay: TimeInterval, reloadWhenArmed: Bool) {
        if case .waitingToArm(let existing, _) = state {
            existing.cancel()
        }
        var scheduled: DispatchWorkItem!
        scheduled = DispatchWorkItem { [weak self] in
            guard let self,
                  case .waitingToArm(let current, let shouldReload) = self.state,
                  current === scheduled else { return }
            self.arm(reloadWhenArmed: shouldReload)
        }
        state = .waitingToArm(retry: scheduled, reloadWhenArmed: reloadWhenArmed)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: scheduled)
    }

    private func scheduleReload() {
        guard case .armed(let source, let existing) = state else { return }
        existing?.cancel()
        var scheduled: DispatchWorkItem!
        scheduled = DispatchWorkItem { [weak self] in
            guard let self,
                  case .armed(let currentSource, let currentDebounce) = self.state,
                  currentDebounce === scheduled else { return }
            self.state = .armed(source: currentSource, debounce: nil)
            self.onChange()
        }
        state = .armed(source: source, debounce: scheduled)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: scheduled)
    }
}
