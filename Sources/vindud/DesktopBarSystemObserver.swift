import Carbon
import CoreAudio
import CoreWLAN
import Foundation
import IOKit.ps
import Network

private func desktopBarPowerSourceChanged(_ context: UnsafeMutableRawPointer?) {
    guard let context else { return }
    Unmanaged<DesktopBarSystemObserver>
        .fromOpaque(context)
        .takeUnretainedValue()
        .systemEventChanged(.power)
}

struct DesktopBarSystemEvents: OptionSet, Equatable {
    let rawValue: Int

    static let keyboard = DesktopBarSystemEvents(rawValue: 1 << 0)
    static let power = DesktopBarSystemEvents(rawValue: 1 << 1)
    static let network = DesktopBarSystemEvents(rawValue: 1 << 2)
    static let audio = DesktopBarSystemEvents(rawValue: 1 << 3)
}

final class DesktopBarSystemObserver: NSObject, CWEventDelegate {
    private struct RunningState {
        let events: DesktopBarSystemEvents
        var refreshQueued = false
        var powerSource: CFRunLoopSource?
        var networkMonitor: NWPathMonitor?
        var outputDeviceListeners: [(device: AudioDeviceID, address: AudioObjectPropertyAddress)] = []
    }

    private enum State {
        case stopped
        case running(RunningState)

        var activeEvents: DesktopBarSystemEvents {
            guard case .running(let running) = self else { return [] }
            return running.events
        }
    }

    var onChange: (() -> Void)?

    private var state: State = .stopped
    private let networkQueue = DispatchQueue(label: "com.vindu.desktopbar.network")
    private let wifiClient = CWWiFiClient.shared()
    private let wifiEventTypes: [CWEventType] = [.powerDidChange, .ssidDidChange, .linkDidChange]

    private var defaultOutputAddress = DesktopBarAudioState.defaultOutputDeviceAddress()
    private lazy var defaultOutputListener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
        guard let self, case .running = self.state else { return }
        self.refreshOutputDeviceListeners()
        self.systemEventChanged(.audio)
    }
    private lazy var outputValueListener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
        guard let self, case .running = self.state else { return }
        self.systemEventChanged(.audio)
    }

    func update(events: DesktopBarSystemEvents) {
        guard events != state.activeEvents else { return }
        stop()

        guard !events.isEmpty else { return }
        var running = RunningState(events: events)
        if events.contains(.keyboard) { startKeyboardObserver() }
        if events.contains(.power) { running.powerSource = startPowerObserver() }
        if events.contains(.network) { running.networkMonitor = startNetworkObserver() }
        state = .running(running)
        if events.contains(.audio) { startAudioObserver() }
    }

    func stop() {
        guard case .running(let running) = state else { return }
        state = .stopped

        DistributedNotificationCenter.default().removeObserver(self)
        if let powerSource = running.powerSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), powerSource, .defaultMode)
        }
        stopNetworkObserver(monitor: running.networkMonitor)
        stopAudioObserver(deviceListeners: running.outputDeviceListeners)
    }

    func systemEventChanged(_ event: DesktopBarSystemEvents) {
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  case .running(var running) = self.state,
                  running.events.contains(event),
                  !running.refreshQueued else { return }
            running.refreshQueued = true
            self.state = .running(running)
            DispatchQueue.main.async { [weak self] in
                guard let self, case .running(var current) = self.state else { return }
                current.refreshQueued = false
                self.state = .running(current)
                self.onChange?()
            }
        }
    }

    private func startKeyboardObserver() {
        let name = Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String)
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handleSystemNotification(_:)),
            name: name,
            object: nil
        )
    }

    private func startPowerObserver() -> CFRunLoopSource? {
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let source = IOPSNotificationCreateRunLoopSource(
            desktopBarPowerSourceChanged,
            context
        )?.takeRetainedValue() else {
            return nil
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        return source
    }

    private func startNetworkObserver() -> NWPathMonitor {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] _ in
            self?.systemEventChanged(.network)
        }
        monitor.start(queue: networkQueue)

        wifiClient.delegate = self
        for eventType in wifiEventTypes {
            try? wifiClient.startMonitoringEvent(with: eventType)
        }
        return monitor
    }

    private func stopNetworkObserver(monitor: NWPathMonitor?) {
        monitor?.cancel()
        for eventType in wifiEventTypes {
            try? wifiClient.stopMonitoringEvent(with: eventType)
        }
        if wifiClient.delegate === self {
            wifiClient.delegate = nil
        }
    }

    private func startAudioObserver() {
        _ = AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &defaultOutputAddress,
            DispatchQueue.main,
            defaultOutputListener
        )
        refreshOutputDeviceListeners()
    }

    private func stopAudioObserver(
        deviceListeners: [(device: AudioDeviceID, address: AudioObjectPropertyAddress)]
    ) {
        AudioObjectRemovePropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &defaultOutputAddress,
            DispatchQueue.main,
            defaultOutputListener
        )
        removeOutputDeviceListeners(deviceListeners)
    }

    private func refreshOutputDeviceListeners() {
        guard case .running(var running) = state else { return }
        removeOutputDeviceListeners(running.outputDeviceListeners)
        running.outputDeviceListeners = []

        if let device = DesktopBarAudioState.currentOutputDevice() {
            for address in DesktopBarAudioState.outputChangeAddresses(for: device) {
                var mutable = address
                let status = AudioObjectAddPropertyListenerBlock(
                    device,
                    &mutable,
                    DispatchQueue.main,
                    outputValueListener
                )
                if status == noErr {
                    running.outputDeviceListeners.append((device, address))
                }
            }
        }
        state = .running(running)
    }

    private func removeOutputDeviceListeners(
        _ listeners: [(device: AudioDeviceID, address: AudioObjectPropertyAddress)]
    ) {
        for listener in listeners {
            var address = listener.address
            AudioObjectRemovePropertyListenerBlock(
                listener.device,
                &address,
                DispatchQueue.main,
                outputValueListener
            )
        }
    }

    @objc private func handleSystemNotification(_ notification: Notification) {
        systemEventChanged(.keyboard)
    }

    func powerStateDidChangeForWiFiInterface(withName interfaceName: String) {
        systemEventChanged(.network)
    }

    func ssidDidChangeForWiFiInterface(withName interfaceName: String) {
        systemEventChanged(.network)
    }

    func linkDidChangeForWiFiInterface(withName interfaceName: String) {
        systemEventChanged(.network)
    }
}
