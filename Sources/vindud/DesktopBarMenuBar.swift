import AppKit
import ApplicationServices
import VinduCore

/// The app that owns the macOS menu bar. Apps often finish building their
/// menus after they activate, so a focus change inside the app reads them again.
struct DesktopBarMenuBarOwner: Equatable {
    let processIdentifier: pid_t
    let focusedSurface: WindowID?
    let monitorID: CGDirectDisplayID?

    init(processIdentifier: pid_t,
         focusedSurface: WindowID?,
         monitorID: CGDirectDisplayID? = nil) {
        self.processIdentifier = processIdentifier
        self.focusedSurface = focusedSurface
        self.monitorID = monitorID
    }
}

enum DesktopBarMenuTitleKind: Equatable {
    case apple
    case application
    case regular
}

struct DesktopBarMenuTitle: Equatable {
    let title: String
    /// Where the system menu bar keeps the title, in top-left global
    /// coordinates, even while it is hidden. `.zero` for in-process
    /// `NSApp.mainMenu` titles laid out with intrinsic button sizing.
    let frame: CGRect
    let kind: DesktopBarMenuTitleKind?

    init(title: String, frame: CGRect, kind: DesktopBarMenuTitleKind? = nil) {
        self.title = title
        self.frame = frame
        self.kind = kind
    }

    func resolvedKind(at index: Int) -> DesktopBarMenuTitleKind {
        if let kind { return kind }
        if index == 0 { return .apple }
        if index == 1 { return .application }
        return .regular
    }
}

struct DesktopBarMenus: Equatable {
    var titles: [DesktopBarMenuTitle] = []
    var openIndex: Int?
    /// Monitor that hosts in-process `NSApp.mainMenu` titles when `titles` do
    /// not carry system AX menu-bar frames.
    var targetMonitorID: CGDirectDisplayID?

    var usesSystemFrames: Bool {
        titles.first.map { $0.frame.width > 0 } ?? false
    }

    /// The owner's menus belong to one display's menu bar.
    func isShown(on monitor: Monitor) -> Bool {
        if let targetMonitorID {
            return !titles.isEmpty && monitor.id == targetMonitorID
        }
        return titles.first.map { monitor.frame.contains($0.frame.origin) } ?? false
    }

    func titleIndex(at point: CGPoint) -> Int? {
        guard usesSystemFrames else { return nil }
        return titles.firstIndex { $0.frame.contains(point) }
    }
}

/// Opens the menu bar owner's own dropdowns through Accessibility, so the
/// desktop bar shows exactly the menus of the hidden system menu bar.
/// When Vindu itself owns the menu bar (Settings / Onboarding), reads
/// `NSApp.mainMenu` directly in-process to avoid AX self-deadlock.
/// Main-thread only.
final class DesktopBarMenuBar {
    var onChange: (() -> Void)?
    private(set) var menus = DesktopBarMenus()

    /// Per element, so an unresponsive owner stalls the main thread for this
    /// long instead of the system default.
    private static let messagingTimeout: Float = 0.5
    private static let trackingInterval: TimeInterval = 0.05
    private static let openingTimeout: TimeInterval = 0.5

    private var owner: DesktopBarMenuBarOwner?
    private var menuBar: AXUIElement?
    private var items: [AXUIElement] = []
    private var localSubmenus: [NSMenu] = []
    private var tracking: Timer?
    private var pending: (index: Int, pressedAt: Date)?
    private var hovered: Int?

    func sync(owner: DesktopBarMenuBarOwner?) {
        guard owner != self.owner else { return }
        self.owner = owner
        tracking?.invalidate()
        tracking = nil
        pending = nil
        hovered = nil
        read(owner)
    }

    /// Behaves like a click on the system menu bar: it opens the title's
    /// dropdown, switches to it from another open one, or closes it when open.
    func toggle(_ index: Int, anchorView: NSView? = nil) {
        if localSubmenus.indices.contains(index) {
            openLocalMenu(index, anchorView: anchorView)
            return
        }
        guard items.indices.contains(index) else { return }
        let open = selectedIndex()
        if let open {
            cancel(open)
        }
        guard open != index else {
            stopTracking()
            return
        }
        press(index)
    }

    private func openLocalMenu(_ index: Int, anchorView: NSView?) {
        guard let anchorView else { return }
        let submenu = localSubmenus[index]
        setOpenIndex(index)
        submenu.popUp(positioning: nil,
                      at: NSPoint(x: 0, y: anchorView.bounds.minY - 4),
                      in: anchorView)
        setOpenIndex(nil)
    }

    private func read(_ owner: DesktopBarMenuBarOwner?) {
        menuBar = nil
        items = []
        localSubmenus = []
        menus = DesktopBarMenus()
        guard let owner else { return }
        // An Accessibility request to our own process would wait on the main
        // thread that sends it, so read NSApp.mainMenu directly in-process.
        if owner.processIdentifier == ProcessInfo.processInfo.processIdentifier {
            readLocalMainMenu(targetMonitorID: owner.monitorID)
            return
        }
        let app = AXUIElementCreateApplication(owner.processIdentifier)
        guard let menuBar: AXUIElement = value(app, kAXMenuBarAttribute),
              let children: [AXUIElement] = value(menuBar, kAXChildrenAttribute) else {
            return
        }
        var titles: [DesktopBarMenuTitle] = []
        for child in children {
            guard let title: String = value(child, kAXTitleAttribute),
                  let frame = frame(of: child), frame.width > 0 else { continue }
            let kind: DesktopBarMenuTitleKind = titles.isEmpty
                ? .apple
                : (titles.count == 1 ? .application : .regular)
            titles.append(DesktopBarMenuTitle(title: title, frame: frame, kind: kind))
            items.append(child)
        }
        self.menuBar = menuBar
        menus = DesktopBarMenus(titles: titles)
    }

    private func readLocalMainMenu(targetMonitorID: CGDirectDisplayID?) {
        guard let mainMenu = NSApp.mainMenu else { return }
        var titles: [DesktopBarMenuTitle] = []
        var submenus: [NSMenu] = []
        for item in mainMenu.items where !item.isHidden {
            guard let submenu = item.submenu, !submenu.items.isEmpty else { continue }
            let title = submenu.title.isEmpty ? item.title : submenu.title
            guard !title.isEmpty else { continue }
            let kind: DesktopBarMenuTitleKind = titles.isEmpty ? .application : .regular
            titles.append(DesktopBarMenuTitle(title: title, frame: .zero, kind: kind))
            submenus.append(submenu)
        }
        guard !titles.isEmpty else { return }
        localSubmenus = submenus
        menus = DesktopBarMenus(titles: titles, targetMonitorID: targetMonitorID)
    }

    private func press(_ index: Int) {
        let result = AXUIElementPerformAction(items[index], kAXPressAction as CFString)
        if result != .success {
            log("menu '\(menus.titles[index].title)': press failed with AX error \(result.rawValue)")
        }
        // A timed-out press can still open the dropdown, so tracking decides.
        pending = (index, Date())
        guard tracking == nil else { return }
        let timer = Timer(timeInterval: Self.trackingInterval, repeats: true) { [weak self] _ in
            self?.track()
        }
        RunLoop.main.add(timer, forMode: .common)
        tracking = timer
    }

    /// Follows the open dropdown until it closes, and switches dropdowns when
    /// the pointer moves onto another title, as the system menu bar does. A
    /// pointer that stays on one title leaves keyboard navigation alone.
    private func track() {
        let open = selectedIndex()
        if let pending {
            let opening = open != pending.index
                && Date().timeIntervalSince(pending.pressedAt) < Self.openingTimeout
            if opening { return }
            self.pending = nil
        }
        guard let open else {
            stopTracking()
            return
        }
        let previous = hovered
        hovered = CGEvent(source: nil).flatMap { menus.titleIndex(at: $0.location) }
        if let hovered, hovered != previous, hovered != open {
            cancel(open)
            press(hovered)
            return
        }
        setOpenIndex(open)
    }

    private func stopTracking() {
        tracking?.invalidate()
        tracking = nil
        pending = nil
        hovered = nil
        setOpenIndex(nil)
    }

    private func setOpenIndex(_ index: Int?) {
        guard menus.openIndex != index else { return }
        menus.openIndex = index
        onChange?()
    }

    private func selectedIndex() -> Int? {
        guard let menuBar,
              let selected: [AXUIElement] = value(menuBar, kAXSelectedChildrenAttribute),
              let first = selected.first else { return nil }
        return items.firstIndex { CFEqual($0, first) }
    }

    /// Cancel works on the open dropdown itself, not on its title.
    private func cancel(_ index: Int) {
        guard let dropdown = (value(items[index], kAXChildrenAttribute) as [AXUIElement]?)?.first else {
            return
        }
        AXUIElementSetMessagingTimeout(dropdown, Self.messagingTimeout)
        let result = AXUIElementPerformAction(dropdown, kAXCancelAction as CFString)
        if result != .success {
            log("menu '\(menus.titles[index].title)': cancel failed with AX error \(result.rawValue)")
        }
    }

    private func value<T>(_ element: AXUIElement, _ attribute: String) -> T? {
        AXUIElementSetMessagingTimeout(element, Self.messagingTimeout)
        return axValue(element, attribute)
    }

    private func frame(of element: AXUIElement) -> CGRect? {
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard let originValue = geometryValue(element, kAXPositionAttribute),
              let sizeValue = geometryValue(element, kAXSizeAttribute),
              AXValueGetValue(originValue, .cgPoint, &origin),
              AXValueGetValue(sizeValue, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    private func geometryValue(_ element: AXUIElement, _ attribute: String) -> AXValue? {
        guard let ref: CFTypeRef = value(element, attribute),
              CFGetTypeID(ref) == AXValueGetTypeID() else { return nil }
        return unsafeBitCast(ref, to: AXValue.self)
    }
}

/// The menu titles, each placed over the frame the system menu bar keeps for
/// it so the app's dropdown opens directly below the title (or laid out using
/// intrinsic widths for in-process `NSApp.mainMenu` items).
final class DesktopBarMenusView: NSView {
    init(menus: DesktopBarMenus, colors: NativeBarColors, metrics: DesktopBarMetrics,
         onSelect: @escaping (Int, NSView) -> Void) {
        super.init(frame: .zero)
        let totalWidth: CGFloat
        if menus.usesSystemFrames {
            let start = menus.titles.first?.frame.minX ?? 0
            let end = menus.titles.last?.frame.maxX ?? start
            for (index, title) in menus.titles.enumerated() {
                let button = DesktopBarMenuButton(title: title.title, index: index,
                                                  kind: title.resolvedKind(at: index),
                                                  open: menus.openIndex == index,
                                                  colors: colors, metrics: metrics)
                button.frame = NSRect(x: title.frame.minX - start, y: 0,
                                      width: title.frame.width, height: metrics.pillHeight)
                button.onClick = onSelect
                addSubview(button)
            }
            totalWidth = max(0, end - start)
        } else {
            var cursorX: CGFloat = 0
            let horizontalPadding: CGFloat = 14
            for (index, title) in menus.titles.enumerated() {
                let button = DesktopBarMenuButton(title: title.title, index: index,
                                                  kind: title.resolvedKind(at: index),
                                                  open: menus.openIndex == index,
                                                  colors: colors, metrics: metrics)
                let width = ceil(button.fittingSize.width) + horizontalPadding
                button.frame = NSRect(x: cursorX, y: 0, width: width, height: metrics.pillHeight)
                button.onClick = onSelect
                addSubview(button)
                cursorX += width
            }
            totalWidth = cursorX
        }
        wantsLayer = true
        layer?.masksToBounds = true
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: metrics.pillHeight).isActive = true
        let width = widthAnchor.constraint(equalToConstant: totalWidth)
        width.priority = .defaultHigh
        width.isActive = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

final class DesktopBarMenuButton: NSButton {
    let index: Int
    var onClick: ((Int, NSView) -> Void)?

    init(title: String, index: Int, kind: DesktopBarMenuTitleKind, open: Bool,
         colors: NativeBarColors, metrics: DesktopBarMetrics) {
        self.index = index
        super.init(frame: .zero)

        let foreground = NSColor(vinduColor: colors.foreground.displayColor)
        switch kind {
        case .apple:
            image = NSImage(systemSymbolName: "apple.logo", accessibilityDescription: title)?
                .withSymbolConfiguration(.init(pointSize: metrics.iconPointSize, weight: .regular))
            imagePosition = .imageOnly
            self.title = ""
            setAccessibilityLabel(title)
        case .application, .regular:
            attributedTitle = NSAttributedString(string: title, attributes: [
                .font: NSFont.systemFont(ofSize: metrics.primaryFontSize,
                                         weight: kind == .application ? .bold : .regular),
                .foregroundColor: foreground,
            ])
        }
        isBordered = false
        bezelStyle = .regularSquare
        setButtonType(.momentaryChange)
        contentTintColor = foreground
        target = self
        action = #selector(selectMenu)
        wantsLayer = true
        layer?.cornerRadius = metrics.cornerRadius
        layer?.backgroundColor = open
            ? foreground.withAlphaComponent(0.2).cgColor
            : NSColor.clear.cgColor
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func selectMenu() {
        onClick?(index, self)
    }
}
