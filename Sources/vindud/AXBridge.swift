import AppKit
import ApplicationServices
import VinduCore

/// Private but long-stable API (used by every macOS tiling WM) that maps an
/// accessibility element to its CGWindowID.
@_silgen_name("_AXUIElementGetWindow")
@discardableResult
func _AXUIElementGetWindow(_ element: AXUIElement, _ wid: inout CGWindowID) -> AXError

func windowGeometryAccessError(from error: AXError) -> WindowGeometryAccessError? {
    switch error {
    case .success: return nil
    case .invalidUIElement: return .elementUnavailable
    case .attributeUnsupported, .notImplemented: return .attributeUnsupported
    case .cannotComplete: return .cannotComplete
    default: return .apiFailure(Int32(error.rawValue))
    }
}

/// What kind of surface an AXWindow is: standard windows use their resize
/// capability and WindowServer level for default placement, dialogs default to
/// floating, and chromeless auxiliary surfaces (autocomplete dropdowns,
/// tooltips) are never managed, so window-manager focus stays with their parent.
enum WindowKind {
    case standard
    case dialog
    case auxiliary
}

enum WindowResizeCapability {
    case resizable
    case fixed
    case unknown
}

let finderBundleIdentifier = "com.apple.finder"

/// Finder owns the desktop, so activating it is how macOS focuses an empty
/// desktop.
func activateFinder() {
    guard let finder = NSRunningApplication
        .runningApplications(withBundleIdentifier: finderBundleIdentifier).first else { return }
    if #available(macOS 14.0, *) {
        finder.activate()
    } else {
        finder.activate(options: [])
    }
}

func shouldRefreshSystemFocus(registeredPID: pid_t, frontmostPID: pid_t?) -> Bool {
    registeredPID == frontmostPID
}

struct WindowSnapshot {
    let id: WindowID
    let pid: pid_t
    let bundleID: String?
    let clazz: String
    let title: String
    let frame: CGRect
    let kind: WindowKind
    let resizeCapability: WindowResizeCapability
    let windowLevel: Int?
    let isMinimized: Bool

    var defaultFloating: Bool {
        switch kind {
        case .standard:
            let isElevated = windowLevel.map {
                $0 > Int(CGWindowLevelForKey(.normalWindow))
            } ?? false
            return resizeCapability == .fixed || isElevated
        case .dialog: return true
        case .auxiliary: return false
        }
    }

    var borderEligible: Bool {
        kind == .standard && resizeCapability == .resizable
    }
}

protocol AXBridgeDelegate: AnyObject {
    func windowAppeared(_ snap: WindowSnapshot)
    func windowElementReplaced(_ id: WindowID, frame: CGRect)
    func windowDestroyed(_ id: WindowID)
    func windowFocused(_ id: WindowID)
    func systemFocusedSurfaceChanged(_ id: WindowID?)
    func windowMovedOrResized(_ id: WindowID, frame: CGRect)
    func windowTitleChanged(_ id: WindowID, title: String)
    func windowMinimized(_ id: WindowID)
    func windowDeminimized(_ id: WindowID)
}

private let axObserverCallback: AXObserverCallback = { _, element, notification, refcon in
    guard let refcon else { return }
    let app = Unmanaged<AXBridge.AppHandle>.fromOpaque(refcon).takeUnretainedValue()
    app.bridge?.handle(notification: notification as String, element: element, app: app)
}

/// Owns per-application AX observers and translates accessibility events into
/// window lifecycle callbacks. Main-thread only.
final class AXBridge {
    weak var delegate: AXBridgeDelegate?

    final class AppHandle {
        let pid: pid_t
        let element: AXUIElement
        let name: String
        let bundleID: String?
        var observer: AXObserver?
        var windows: [(element: AXUIElement, id: WindowID)] = []
        var pendingRegistrationIDs: Set<WindowID> = []
        weak var bridge: AXBridge?

        init(pid: pid_t, name: String, bundleID: String?, bridge: AXBridge) {
            self.pid = pid
            self.name = name
            self.bundleID = bundleID
            self.element = AXUIElementCreateApplication(pid)
            self.bridge = bridge
        }
    }

    private static let registrationRetryDelays: [TimeInterval] = [0.1, 0.5, 1.5]
    private static let windowNotifications = [
        kAXUIElementDestroyedNotification,
        kAXWindowMovedNotification,
        kAXWindowResizedNotification,
        kAXTitleChangedNotification,
        kAXWindowMiniaturizedNotification,
        kAXWindowDeminiaturizedNotification,
    ]
    private var apps: [pid_t: AppHandle] = [:]
    /// Consecutive reconcile passes a tracked window was absent from the
    /// window server's list. Two misses = really gone.
    private var missCounts: [WindowID: Int] = [:]
    let ownPID = ProcessInfo.processInfo.processIdentifier

    func start() {
        // AX destroy notifications are unreliable (destroyed elements lose
        // CFEqual identity; some apps never send one). The window server's
        // list is authoritative, so reap against it periodically.
        Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.reconcile()
        }
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification,
                           object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self?.attachWhenReady(app)
        }
        center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification,
                           object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self?.detach(pid: app.processIdentifier)
        }
        center.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                           object: nil, queue: .main) { [weak self] note in
            guard let self,
                  let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            guard let handle = self.apps[app.processIdentifier] else {
                self.delegate?.systemFocusedSurfaceChanged(nil)
                return
            }
            self.reportFocusedWindow(of: handle)
        }

        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            attach(app)
        }
    }

    /// Apps register with the accessibility server asynchronously after launch;
    /// retry window discovery a few times so early windows are not missed.
    private func attachWhenReady(_ app: NSRunningApplication) {
        guard app.activationPolicy == .regular else { return }
        attach(app)
        for delay in [0.5, 1.5, 3.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, let handle = self.apps[app.processIdentifier] else { return }
                self.scanWindows(of: handle)
            }
        }
    }

    private func attach(_ app: NSRunningApplication) {
        let pid = app.processIdentifier
        guard pid != ownPID, apps[pid] == nil else { return }
        let handle = AppHandle(pid: pid,
                               name: app.localizedName ?? "unknown",
                               bundleID: app.bundleIdentifier,
                               bridge: self)

        var observer: AXObserver?
        guard AXObserverCreate(pid, axObserverCallback, &observer) == .success, let observer else {
            return
        }
        handle.observer = observer
        let refcon = Unmanaged.passUnretained(handle).toOpaque()
        AXObserverAddNotification(observer, handle.element, kAXWindowCreatedNotification as CFString, refcon)
        AXObserverAddNotification(observer, handle.element, kAXFocusedWindowChangedNotification as CFString, refcon)
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)

        apps[pid] = handle
        scanWindows(of: handle)
    }

    private func detach(pid: pid_t) {
        guard let handle = apps.removeValue(forKey: pid) else { return }
        if let observer = handle.observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        }
        for id in handle.windows.map(\.id) {
            removeTrackedWindow(id, from: handle)
        }
    }

    @discardableResult
    private func removeTrackedWindow(_ id: WindowID, from app: AppHandle) -> Bool {
        guard let index = app.windows.firstIndex(where: { $0.id == id }) else { return false }
        removeWindowNotifications(app.windows[index].element, from: app)
        app.windows.remove(at: index)
        missCounts.removeValue(forKey: id)
        delegate?.windowDestroyed(id)
        return true
    }

    private func scanWindows(of handle: AppHandle) {
        guard let list: [AXUIElement] = axValue(handle.element, kAXWindowsAttribute) else { return }
        for element in list {
            register(element: element, app: handle)
        }
        refreshSystemFocusIfFrontmost(handle)
    }

    @discardableResult
    private func register(element: AXUIElement, app: AppHandle) -> WindowID? {
        guard (axValue(element, kAXRoleAttribute) as String?) == kAXWindowRole else { return nil }
        var wid: CGWindowID = 0
        guard _AXUIElementGetWindow(element, &wid) == .success, wid != 0 else { return nil }
        if let index = app.windows.firstIndex(where: { $0.id == wid }) {
            app.pendingRegistrationIDs.remove(wid)
            guard !CFEqual(app.windows[index].element, element) else { return wid }
            let kind = classify(element)
            guard kind != .auxiliary else { return wid }
            guard let snapshot = snapshot(element: element, id: wid, app: app, kind: kind) else {
                scheduleRegistrationRetry(element: element, id: wid, app: app, attempt: 0)
                return wid
            }
            removeWindowNotifications(app.windows[index].element, from: app)
            app.windows[index].element = element
            addWindowNotifications(element, to: app)
            delegate?.windowElementReplaced(wid, frame: snapshot.frame)
            return wid
        }
        let kind = classify(element)
        guard kind != .auxiliary else {
            app.pendingRegistrationIDs.remove(wid)
            return nil
        }
        guard let snapshot = snapshot(element: element, id: wid, app: app, kind: kind) else {
            scheduleRegistrationRetry(element: element, id: wid, app: app, attempt: 0)
            return nil
        }

        guard app.observer != nil else {
            app.pendingRegistrationIDs.remove(wid)
            return nil
        }
        addWindowNotifications(element, to: app)
        app.pendingRegistrationIDs.remove(wid)
        app.windows.append((element: element, id: wid))
        delegate?.windowAppeared(snapshot)
        return wid
    }

    private func scheduleRegistrationRetry(element: AXUIElement, id: WindowID,
                                           app: AppHandle, attempt: Int) {
        guard attempt < Self.registrationRetryDelays.count else {
            app.pendingRegistrationIDs.remove(id)
            return
        }
        if attempt == 0 {
            guard app.pendingRegistrationIDs.insert(id).inserted else { return }
        } else {
            guard app.pendingRegistrationIDs.contains(id) else { return }
        }

        let delay = Self.registrationRetryDelays[attempt]
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak app] in
            guard let self, let app,
                  self.apps[app.pid] === app,
                  app.pendingRegistrationIDs.contains(id) else { return }
            guard let windows: [AXUIElement] = axValue(app.element, kAXWindowsAttribute) else {
                self.scheduleRegistrationRetry(element: element, id: id, app: app,
                                               attempt: attempt + 1)
                return
            }
            guard windows.contains(where: { CFEqual($0, element) }) else {
                self.scheduleRegistrationRetry(element: element, id: id, app: app,
                                               attempt: attempt + 1)
                return
            }
            var currentID: CGWindowID = 0
            guard _AXUIElementGetWindow(element, &currentID) == .success else {
                self.scheduleRegistrationRetry(element: element, id: id, app: app,
                                               attempt: attempt + 1)
                return
            }
            guard currentID == id else {
                app.pendingRegistrationIDs.remove(id)
                return
            }
            if self.register(element: element, app: app) != nil {
                self.refreshSystemFocusIfFrontmost(app)
            } else if app.pendingRegistrationIDs.contains(id) {
                self.scheduleRegistrationRetry(element: element, id: id, app: app,
                                               attempt: attempt + 1)
            }
        }
    }

    fileprivate func handle(notification: String, element: AXUIElement, app: AppHandle) {
        switch notification {
        case kAXWindowCreatedNotification:
            if register(element: element, app: app) != nil {
                refreshSystemFocusIfFrontmost(app)
            }
        case kAXFocusedWindowChangedNotification:
            reportFocused(element: element, app: app)
        case kAXUIElementDestroyedNotification:
            if let idx = app.windows.firstIndex(where: { CFEqual($0.element, element) }) {
                removeTrackedWindow(app.windows[idx].id, from: app)
            } else {
                // Destroyed elements can lose CFEqual identity; the window id
                // usually still resolves.
                var wid: CGWindowID = 0
                if _AXUIElementGetWindow(element, &wid) == .success, wid != 0,
                   let entry = app.windows.first(where: { $0.id == wid }),
                   Unmanaged.passUnretained(entry.element).toOpaque()
                       == Unmanaged.passUnretained(element).toOpaque() {
                    removeTrackedWindow(wid, from: app)
                }
            }
        case kAXWindowMovedNotification, kAXWindowResizedNotification:
            if let entry = app.windows.first(where: { CFEqual($0.element, element) }),
               let frame = frame(of: element) {
                delegate?.windowMovedOrResized(entry.id, frame: frame)
            }
        case kAXTitleChangedNotification:
            if let entry = app.windows.first(where: { CFEqual($0.element, element) }) {
                delegate?.windowTitleChanged(entry.id, title: axValue(element, kAXTitleAttribute) ?? "")
            }
        case kAXWindowMiniaturizedNotification:
            if let entry = app.windows.first(where: { CFEqual($0.element, element) }) {
                delegate?.windowMinimized(entry.id)
            }
        case kAXWindowDeminiaturizedNotification:
            if let entry = app.windows.first(where: { CFEqual($0.element, element) }) {
                delegate?.windowDeminimized(entry.id)
            }
        default:
            break
        }
    }

    private func addWindowNotifications(_ element: AXUIElement, to app: AppHandle) {
        guard let observer = app.observer else { return }
        let refcon = Unmanaged.passUnretained(app).toOpaque()
        for note in Self.windowNotifications {
            AXObserverAddNotification(observer, element, note as CFString, refcon)
        }
    }

    private func removeWindowNotifications(_ element: AXUIElement, from app: AppHandle) {
        guard let observer = app.observer else { return }
        for note in Self.windowNotifications {
            AXObserverRemoveNotification(observer, element, note as CFString)
        }
    }

    private func classify(_ element: AXUIElement) -> WindowKind {
        // Real windows can become the app's main window. Input-method
        // candidate panels, picker HUDs, and other non-activating system
        // surfaces refuse — never manage those.
        var mainSettable = DarwinBoolean(false)
        if AXUIElementIsAttributeSettable(element, kAXMainAttribute as CFString, &mainSettable) == .success,
           !mainSettable.boolValue {
            return .auxiliary
        }
        let subrole: String? = axValue(element, kAXSubroleAttribute)
        if subrole == kAXStandardWindowSubrole as String {
            return .standard
        }
        if subrole == kAXDialogSubrole as String
            || subrole == kAXSystemDialogSubrole as String
            || subrole == kAXFloatingWindowSubrole as String {
            return .dialog
        }
        // Unknown or missing subrole: real windows still carry chrome (a title
        // or a close button); chromeless AXWindows are popups — autocomplete
        // dropdowns, tooltips — and must stay invisible to the WM.
        let title: String = axValue(element, kAXTitleAttribute) ?? ""
        let hasCloseButton = (axValue(element, kAXCloseButtonAttribute) as AXUIElement?) != nil
        if hasCloseButton || !title.isEmpty {
            return subrole == nil ? .standard : .dialog
        }
        return .auxiliary
    }

    private func snapshot(element: AXUIElement, id: WindowID, app: AppHandle,
                          kind: WindowKind) -> WindowSnapshot? {
        guard let frame = frame(of: element) else { return nil }
        return WindowSnapshot(
            id: id,
            pid: app.pid,
            bundleID: app.bundleID,
            clazz: app.name,
            title: axValue(element, kAXTitleAttribute) ?? "",
            frame: frame,
            kind: kind,
            resizeCapability: resizeCapability(element),
            windowLevel: windowLevel(id),
            isMinimized: (axValue(element, kAXMinimizedAttribute) as Bool?) ?? false
        )
    }

    private func windowLevel(_ id: WindowID) -> Int? {
        guard let info = (CGWindowListCopyWindowInfo(.optionIncludingWindow, id)
                          as? [[String: Any]])?.first,
              (info[kCGWindowNumber as String] as? UInt32) == id else {
            return nil
        }
        return info[kCGWindowLayer as String] as? Int
    }

    private func resizeCapability(_ element: AXUIElement) -> WindowResizeCapability {
        var settable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(element,
                                             kAXSizeAttribute as CFString,
                                             &settable) == .success else {
            return .unknown
        }
        return settable.boolValue ? .resizable : .fixed
    }

    /// Reaps tracked windows the window server no longer lists. A window must
    /// be absent on two consecutive passes before it is declared dead, so a
    /// transient gap in the list can't kill a live window.
    private func reconcile() {
        guard let list = CGWindowListCopyWindowInfo(.excludeDesktopElements,
                                                    kCGNullWindowID) as? [[String: Any]] else {
            return
        }
        let alive = Set(list.compactMap { $0[kCGWindowNumber as String] as? UInt32 })
        for app in apps.values {
            for id in app.windows.map(\.id) {
                if alive.contains(id) {
                    missCounts.removeValue(forKey: id)
                    continue
                }
                let misses = (missCounts[id] ?? 0) + 1
                missCounts[id] = misses
                guard misses >= 2 else { continue }
                removeTrackedWindow(id, from: app)
            }
        }
    }

    // MARK: - Element queries

    func element(for id: WindowID) -> (element: AXUIElement, pid: pid_t)? {
        for (_, app) in apps {
            if let entry = app.windows.first(where: { $0.id == id }) {
                return (entry.element, app.pid)
            }
        }
        return nil
    }

    private func reportFocusedWindow(of app: AppHandle) {
        guard let element: AXUIElement = axValue(app.element, kAXFocusedWindowAttribute) else {
            delegate?.systemFocusedSurfaceChanged(nil)
            return
        }
        reportFocused(element: element, app: app)
    }

    private func refreshSystemFocusIfFrontmost(_ app: AppHandle) {
        guard apps[app.pid] === app,
              shouldRefreshSystemFocus(
                  registeredPID: app.pid,
                  frontmostPID: NSWorkspace.shared.frontmostApplication?.processIdentifier
              ) else { return }
        reportFocusedWindow(of: app)
    }

    private func reportFocused(element: AXUIElement, app: AppHandle) {
        var wid: CGWindowID = 0
        guard _AXUIElementGetWindow(element, &wid) == .success, wid != 0 else {
            delegate?.systemFocusedSurfaceChanged(nil)
            return
        }
        delegate?.systemFocusedSurfaceChanged(wid)
        let known = app.windows.contains { $0.id == wid }
        if known || register(element: element, app: app) != nil {
            delegate?.windowFocused(wid)
        }
    }

    func reportSystemFocus() {
        guard let front = NSWorkspace.shared.frontmostApplication,
              let handle = apps[front.processIdentifier] else {
            delegate?.systemFocusedSurfaceChanged(nil)
            return
        }
        reportFocusedWindow(of: handle)
    }

    // MARK: - Window operations (top-left-origin global coordinates)

    func frame(of element: AXUIElement) -> CGRect? {
        try? checkedFrame(of: element).get()
    }

    private func checkedFrame(
        of element: AXUIElement
    ) -> Result<CGRect, WindowGeometryAccessError> {
        let posValue: AXValue
        switch geometryValue(element, kAXPositionAttribute) {
        case .success(let value): posValue = value
        case .failure(let error): return .failure(error)
        }
        let sizeValue: AXValue
        switch geometryValue(element, kAXSizeAttribute) {
        case .success(let value): sizeValue = value
        case .failure(let error): return .failure(error)
        }
        var p = CGPoint.zero
        var s = CGSize.zero
        guard AXValueGetValue(posValue, .cgPoint, &p),
              AXValueGetValue(sizeValue, .cgSize, &s) else {
            return .failure(.invalidGeometry)
        }
        let frame = CGRect(origin: p, size: s)
        return isValidWindowFrame(frame) ? .success(frame) : .failure(.invalidGeometry)
    }

    private func geometryValue(
        _ element: AXUIElement,
        _ attribute: String
    ) -> Result<AXValue, WindowGeometryAccessError> {
        var ref: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &ref)
        if let error = windowGeometryAccessError(from: error) {
            return .failure(error)
        }
        guard let ref, CFGetTypeID(ref) == AXValueGetTypeID() else {
            return .failure(.invalidGeometry)
        }
        return .success(unsafeBitCast(ref, to: AXValue.self))
    }

    func focus(_ id: WindowID) {
        guard let (el, pid) = element(for: id) else { return }
        AXUIElementSetAttributeValue(el, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(el, kAXRaiseAction as CFString)
        guard let app = NSRunningApplication(processIdentifier: pid) else { return }
        if #available(macOS 14.0, *) {
            app.activate()
        } else {
            app.activate(options: [])
        }
    }

    func raise(_ id: WindowID) {
        guard let (el, _) = element(for: id) else { return }
        AXUIElementPerformAction(el, kAXRaiseAction as CFString)
    }

    func close(_ id: WindowID) {
        guard let (el, _) = element(for: id) else { return }
        if let button: AXUIElement = axValue(el, kAXCloseButtonAttribute) {
            AXUIElementPerformAction(button, kAXPressAction as CFString)
        }
    }

    func setMinimized(_ id: WindowID, _ minimized: Bool) {
        guard let (el, _) = element(for: id) else { return }
        AXUIElementSetAttributeValue(el, kAXMinimizedAttribute as CFString,
                                     minimized ? kCFBooleanTrue : kCFBooleanFalse)
    }

    /// True while the window is in native macOS fullscreen (its own Space).
    func isNativeFullscreen(_ id: WindowID) -> Bool {
        guard let (el, _) = element(for: id) else { return false }
        return (axValue(el, "AXFullScreen") as Bool?) ?? false
    }


    /// Topmost normal window at a point (top-left-origin), excluding our own
    /// overlay panels.
    func windowID(at point: CGPoint) -> WindowID? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        for info in list {
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != ownPID,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: boundsDict),
                  rect.contains(point),
                  let num = info[kCGWindowNumber as String] as? UInt32 else {
                continue
            }
            return num
        }
        return nil
    }
}

extension AXBridge: WindowGeometryBackend {
    func readFrame(_ id: WindowID) -> Result<CGRect, WindowGeometryAccessError> {
        guard let (element, _) = element(for: id) else { return .failure(.elementUnavailable) }
        return checkedFrame(of: element)
    }

    func writeSize(_ size: CGSize,
                   to id: WindowID) -> Result<Void, WindowGeometryAccessError> {
        guard size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0 else { return .failure(.invalidGeometry) }
        guard let (element, _) = element(for: id) else { return .failure(.elementUnavailable) }
        var value = size
        guard let axValue = AXValueCreate(.cgSize, &value) else {
            return .failure(.invalidGeometry)
        }
        let error = AXUIElementSetAttributeValue(
            element,
            kAXSizeAttribute as CFString,
            axValue
        )
        if let error = windowGeometryAccessError(from: error) {
            return .failure(error)
        }
        return .success(())
    }

    func writePosition(_ position: CGPoint,
                       to id: WindowID) -> Result<Void, WindowGeometryAccessError> {
        guard isValidWindowPoint(position) else { return .failure(.invalidGeometry) }
        guard let (element, _) = element(for: id) else { return .failure(.elementUnavailable) }
        var value = position
        guard let axValue = AXValueCreate(.cgPoint, &value) else {
            return .failure(.invalidGeometry)
        }
        let error = AXUIElementSetAttributeValue(
            element,
            kAXPositionAttribute as CFString,
            axValue
        )
        if let error = windowGeometryAccessError(from: error) {
            return .failure(error)
        }
        return .success(())
    }
}

/// Typed AX attribute read.
func axValue<T>(_ element: AXUIElement, _ attribute: String) -> T? {
    var ref: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, attribute as CFString, &ref) == .success else {
        return nil
    }
    return ref as? T
}
