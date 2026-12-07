import AppKit
import VinduCore
import VinduDaemonSupport

struct DesktopBarWorkspace {
    let id: Int
    let name: String
    let windows: Int
    let appProcessIdentifier: pid_t?
    let appName: String
}

struct DesktopBarSnapshot {
    let monitors: [Monitor]
    let workspaces: [DesktopBarWorkspace]
    let activeWorkspaces: [CGDirectDisplayID: Int]
    let appProcessIdentifier: pid_t?
    let appName: String
    let windowTitle: String
    let menuBarOwner: DesktopBarMenuBarOwner?
    let layout: LayoutKind
    let submap: String
    let paused: Bool
    let system: DesktopBarSystemInfo
    let plugins: [String: BarPluginValue]
}

struct OnScreenMenuBarWindow: Equatable {
    let layer: Int
    let bounds: CGRect
    let alpha: Double
    let ownerPID: pid_t
}

enum DesktopBarLevelPolicy {
    static let mainMenuLayer = Int(CGWindowLevelForKey(.mainMenuWindow))
    static let aboveHiddenMenuBarLevel = NSWindow.Level(
        rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1
    )

    /// Returns whether the macOS system menu bar is currently visible over
    /// `barRect` (top-left global CG coordinates).
    ///
    /// On macOS 27+, `MenuBarAgent` keeps an invisible `stripTap` catcher at
    /// `kCGStatusWindowLevel` (25) even while the menu bar is hidden, while the
    /// visible menu bar itself is at `kCGMainMenuWindowLevel` (24) and is only
    /// onscreen when revealed. On macOS 15–26, Window Server's `Menubar` window
    /// is also at `kCGMainMenuWindowLevel` (24) and moves offscreen when hidden.
    static func isSystemMenuBarVisible(
        in barRect: CGRect,
        onScreenWindows: [OnScreenMenuBarWindow],
        ownPID: pid_t
    ) -> Bool {
        onScreenWindows.contains { window in
            guard window.layer == mainMenuLayer,
                  window.ownerPID != ownPID,
                  window.alpha > 0.01 else { return false }
            let overlap = window.bounds.intersection(barRect)
            return !overlap.isNull && overlap.width > 0 && overlap.height > 2
        }
    }

    /// Chooses the panel window level for a desktop bar:
    /// - Bottom bars stay at `.floating`.
    /// - Top bars sit one level above `kCGStatusWindowLevel` (26) while the
    ///   system menu bar is hidden so clicks reach Vindu instead of hitting
    ///   `MenuBarAgent`'s `stripTap` window (level 25), and yield to `.floating`
    ///   (3) whenever the system menu bar is revealed so it can appear on top.
    static func panelLevel(
        position: BarPosition,
        barRect: CGRect,
        onScreenWindows: [OnScreenMenuBarWindow],
        ownPID: pid_t
    ) -> NSWindow.Level {
        guard position == .top else { return .floating }
        if isSystemMenuBarVisible(in: barRect, onScreenWindows: onScreenWindows, ownPID: ownPID) {
            return .floating
        }
        return aboveHiddenMenuBarLevel
    }

    static func currentOnScreenMainMenuWindows() -> [OnScreenMenuBarWindow] {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID)
                as? [[String: Any]] else {
            return []
        }
        var windows: [OnScreenMenuBarWindow] = []
        for entry in info {
            guard let layer = entry[kCGWindowLayer as String] as? Int,
                  layer == mainMenuLayer,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict),
                  let ownerPID = entry[kCGWindowOwnerPID as String] as? pid_t else {
                continue
            }
            let alpha = (entry[kCGWindowAlpha as String] as? Double) ?? 1.0
            windows.append(OnScreenMenuBarWindow(layer: layer, bounds: bounds,
                                                 alpha: alpha, ownerPID: ownerPID))
        }
        return windows
    }
}

/// Same-process desktop bar. It deliberately uses vindu's own state instead of
/// subscribing to the public IPC stream from inside the daemon.
final class DesktopBar {
    var onWorkspaceSelected: ((Int, CGDirectDisplayID) -> Void)?
    var onMenusChange: (() -> Void)? {
        didSet { menuBar.onChange = onMenusChange }
    }

    private var panels: [CGDirectDisplayID: NSPanel] = [:]
    private var views: [CGDirectDisplayID: DesktopBarView] = [:]
    private var appIcons: [pid_t: NSImage] = [:]
    private let menuBar = DesktopBarMenuBar()
    private let systemChrome = SystemChromeManager()
    private var currentPosition: BarPosition = .top
    private var topBarRects: [CGDirectDisplayID: CGRect] = [:]
    private var hoveredTopMonitors: Set<CGDirectDisplayID> = []
    private var temporarilyYieldedMonitors: Set<CGDirectDisplayID> = []
    private var menuBarRevealTimer: Timer?
    private var distributedObserver: NSObjectProtocol?
    private var spaceObserver: NSObjectProtocol?

    init() {
        distributedObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceMenuBarHidingChangedNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleSystemMenuBarPreferenceChanged()
        }
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.syncPanelLevels()
        }
    }

    deinit {
        menuBarRevealTimer?.invalidate()
        if let distributedObserver {
            DistributedNotificationCenter.default().removeObserver(distributedObserver)
        }
        if let spaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver)
        }
    }

    func update(configuration: NativeBarConfiguration, snapshot: DesktopBarSnapshot,
                primaryHeight: Double) {
        guard configuration.enabled else {
            hide()
            return
        }

        currentPosition = configuration.position
        refreshAppIcons(configuration: configuration, snapshot: snapshot)
        menuBar.sync(owner: configuration.contains(.menus) ? snapshot.menuBarOwner : nil)
        let live = Set(snapshot.monitors.map(\.id))
        for id in Array(panels.keys) where !live.contains(id) {
            removePanel(for: id)
        }

        var nextTopBarRects: [CGDirectDisplayID: CGRect] = [:]
        for monitor in snapshot.monitors {
            let panel = panel(for: monitor.id)
            let view = view(for: monitor.id)
            view.onWorkspaceSelected = { [weak self] workspaceID in
                self?.onWorkspaceSelected?(workspaceID, monitor.id)
            }
            view.onMenuButtonSelected = { [weak self] index, anchor in
                self?.menuBar.toggle(index, anchorView: anchor)
            }
            view.onPointerHoverChanged = { [weak self] hovering in
                self?.handlePointerHoverChanged(hovering, monitorID: monitor.id)
            }
            let topLeftRect = BarGeometry.barRect(displayFrame: monitor.frame, usable: monitor.usable,
                                                  configuration: configuration)
            if configuration.position == .top {
                nextTopBarRects[monitor.id] = topLeftRect
            }
            panel.setFrame(Self.appKitFrame(fromTopLeft: topLeftRect, primaryHeight: primaryHeight),
                           display: true)
            view.render(configuration: configuration, snapshot: snapshot, monitor: monitor,
                        appIcons: appIcons, menus: menuBar.menus)
            panel.orderFrontRegardless()
        }
        topBarRects = nextTopBarRects
        syncPanelLevels()
    }

    func hide() {
        for id in Array(panels.keys) {
            removePanel(for: id)
        }
        appIcons.removeAll()
        topBarRects.removeAll()
        hoveredTopMonitors.removeAll()
        temporarilyYieldedMonitors.removeAll()
        menuBarRevealTimer?.invalidate()
        menuBarRevealTimer = nil
        menuBar.sync(owner: nil)
    }

    private func handlePointerHoverChanged(_ hovering: Bool, monitorID: CGDirectDisplayID) {
        if hovering {
            hoveredTopMonitors.insert(monitorID)
        } else {
            hoveredTopMonitors.remove(monitorID)
        }
        syncPanelLevels()
    }

    private func handleSystemMenuBarPreferenceChanged() {
        syncPanelLevels()
        // macOS animates the menu bar sliding in or out; re-check once settled.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.syncPanelLevels()
        }
    }

    private func syncPanelLevels() {
        guard currentPosition == .top, !topBarRects.isEmpty else {
            for panel in panels.values where panel.level != .floating {
                panel.level = .floating
            }
            temporarilyYieldedMonitors.removeAll()
            updateMenuBarRevealTimer()
            return
        }

        let onScreenWindows = DesktopBarLevelPolicy.currentOnScreenMainMenuWindows()
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let autoHidden = systemChrome.isSystemMenuBarAutoHidden

        for (id, barRect) in topBarRects {
            guard let panel = panels[id] else { continue }
            let targetLevel = DesktopBarLevelPolicy.panelLevel(
                position: .top,
                barRect: barRect,
                onScreenWindows: onScreenWindows,
                ownPID: ownPID
            )
            if panel.level != targetLevel {
                panel.level = targetLevel
                if targetLevel == DesktopBarLevelPolicy.aboveHiddenMenuBarLevel {
                    panel.orderFrontRegardless()
                }
            }
            if targetLevel == .floating, autoHidden {
                temporarilyYieldedMonitors.insert(id)
            } else {
                temporarilyYieldedMonitors.remove(id)
            }
        }
        updateMenuBarRevealTimer()
    }

    private func updateMenuBarRevealTimer() {
        let shouldMonitor = currentPosition == .top
            && !topBarRects.isEmpty
            && (!hoveredTopMonitors.isEmpty || !temporarilyYieldedMonitors.isEmpty)
        if shouldMonitor {
            guard menuBarRevealTimer == nil else { return }
            let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
                self?.syncPanelLevels()
            }
            RunLoop.main.add(timer, forMode: .common)
            menuBarRevealTimer = timer
        } else {
            menuBarRevealTimer?.invalidate()
            menuBarRevealTimer = nil
        }
    }

    static func appIconProcessIdentifiers(configuration: NativeBarConfiguration,
                                          snapshot: DesktopBarSnapshot) -> Set<pid_t> {
        var pids: Set<pid_t> = []
        if configuration.contains(.application), let pid = snapshot.appProcessIdentifier {
            pids.insert(pid)
        }
        if configuration.workspaceAppIcon != nil, configuration.contains(.workspaces) {
            pids.formUnion(snapshot.workspaces.compactMap(\.appProcessIdentifier))
        }
        return pids
    }

    /// Reading `icon` from a fresh `NSRunningApplication` takes about 0.25 ms,
    /// and the bar renders every pill on each focus and title change.
    private func refreshAppIcons(configuration: NativeBarConfiguration,
                                 snapshot: DesktopBarSnapshot) {
        let pids = Self.appIconProcessIdentifiers(configuration: configuration, snapshot: snapshot)
        appIcons = appIcons.filter { pids.contains($0.key) }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        for pid in pids where appIcons[pid] == nil {
            if pid == ownPID {
                appIcons[pid] = NSApp.applicationIconImage
                    ?? NSRunningApplication(processIdentifier: pid)?.icon
            } else {
                appIcons[pid] = NSRunningApplication(processIdentifier: pid)?.icon
            }
        }
    }

    static func contentRect(for monitor: Monitor,
                            configuration: NativeBarConfiguration) -> CGRect {
        BarGeometry.contentRect(displayFrame: monitor.frame, usable: monitor.usable,
                                configuration: configuration)
    }

    private func panel(for id: CGDirectDisplayID) -> NSPanel {
        if let panel = panels[id] { return panel }
        let panel = UnconstrainedPanel(contentRect: .zero,
                                       styleMask: [.borderless, .nonactivatingPanel],
                                       backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panels[id] = panel
        return panel
    }

    private func view(for id: CGDirectDisplayID) -> DesktopBarView {
        if let view = views[id] { return view }
        let view = DesktopBarView()
        views[id] = view
        panels[id]?.contentView = view
        return view
    }

    private func removePanel(for id: CGDirectDisplayID) {
        panels[id]?.orderOut(nil)
        panels.removeValue(forKey: id)
        views.removeValue(forKey: id)
        topBarRects.removeValue(forKey: id)
        hoveredTopMonitors.remove(id)
        temporarilyYieldedMonitors.remove(id)
    }

    private static func appKitFrame(fromTopLeft topLeft: CGRect,
                                    primaryHeight: Double) -> CGRect {
        CGRect(x: topLeft.minX,
               y: primaryHeight - topLeft.maxY,
               width: topLeft.width,
               height: topLeft.height)
    }
}

private final class UnconstrainedPanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

final class DesktopBarView: NSView {
    var onWorkspaceSelected: ((Int) -> Void)?
    var onMenuSelected: ((Int) -> Void)?
    var onMenuButtonSelected: ((Int, NSView) -> Void)?
    var onPointerHoverChanged: ((Bool) -> Void)?

    private let left = NSStackView()
    private let center = NSStackView()
    private let appView = DesktopBarAppView()
    private let right = NSStackView()
    private var hoverTrackingArea: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onPointerHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onPointerHoverChanged?(false)
    }

    func render(configuration: NativeBarConfiguration, snapshot: DesktopBarSnapshot,
                monitor: Monitor, appIcons: [pid_t: NSImage], menus: DesktopBarMenus) {
        let metrics = DesktopBarMetrics(
            height: BarGeometry.resolvedHeight(displayFrame: monitor.frame,
                                               usable: monitor.usable,
                                               configuration: configuration)
        )
        wantsLayer = true
        layer?.backgroundColor = NSColor(vinduColor: configuration.colors.background.displayColor)
            .cgColor
        for stack in [left, center, right] {
            stack.spacing = metrics.spacing
        }
        // The system opens each dropdown under the frame its menu bar keeps
        // for the title, so leading menus start where that menu bar starts.
        if configuration.left.first == .menus, menus.usesSystemFrames, menus.isShown(on: monitor),
           let first = menus.titles.first {
            leftLeading?.constant = first.frame.minX - monitor.frame.minX
        } else {
            leftLeading?.constant = metrics.horizontalPadding
        }
        rightTrailing?.constant = -metrics.horizontalPadding
        leftToRightGap?.constant = -metrics.horizontalPadding

        reset(left)
        reset(center)
        reset(right)
        center.isHidden = false

        render(configuration.left, into: left, configuration: configuration,
               snapshot: snapshot, monitor: monitor, metrics: metrics, appIcons: appIcons,
               menus: menus)
        render(configuration.center, into: center, configuration: configuration,
               snapshot: snapshot, monitor: monitor, metrics: metrics, appIcons: appIcons,
               menus: menus)
        render(configuration.right, into: right, configuration: configuration,
               snapshot: snapshot, monitor: monitor, metrics: metrics, appIcons: appIcons,
               menus: menus)

        layoutSubtreeIfNeeded()
        center.isHidden = !BarZoneGeometry.centerIsVisible(
            barWidth: Double(bounds.width),
            horizontalPadding: Double(metrics.horizontalPadding),
            minimumGap: Double(metrics.horizontalPadding),
            leftWidth: Double(left.fittingSize.width),
            centerWidth: Double(center.fittingSize.width),
            rightWidth: Double(right.fittingSize.width),
            position: configuration.position,
            topObstruction: monitor.topObstruction
        )
    }

    private var leftLeading: NSLayoutConstraint?
    private var rightTrailing: NSLayoutConstraint?
    private var leftToRightGap: NSLayoutConstraint?

    private func configure() {
        wantsLayer = true

        for stack in [left, center, right] {
            stack.orientation = .horizontal
            stack.alignment = .centerY
            stack.spacing = 6
            stack.translatesAutoresizingMaskIntoConstraints = false
            addSubview(stack)
        }

        let leftLeading = left.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12)
        let rightTrailing = right.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12)
        let leftToRightGap = left.trailingAnchor.constraint(lessThanOrEqualTo: right.leadingAnchor,
                                                            constant: -12)
        self.leftLeading = leftLeading
        self.rightTrailing = rightTrailing
        self.leftToRightGap = leftToRightGap

        NSLayoutConstraint.activate([
            leftLeading,
            left.centerYAnchor.constraint(equalTo: centerYAnchor),
            leftToRightGap,

            center.centerXAnchor.constraint(equalTo: centerXAnchor),
            center.centerYAnchor.constraint(equalTo: centerYAnchor),

            rightTrailing,
            right.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    private func reset(_ stack: NSStackView) {
        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
    }

    private func render(_ items: [NativeBarItem], into stack: NSStackView,
                        configuration: NativeBarConfiguration,
                        snapshot: DesktopBarSnapshot, monitor: Monitor,
                        metrics: DesktopBarMetrics, appIcons: [pid_t: NSImage],
                        menus: DesktopBarMenus) {
        for item in items {
            switch item {
            case .workspaces:
                for workspace in snapshot.workspaces {
                    let active = snapshot.activeWorkspaces[monitor.id] == workspace.id
                    let button = WorkspaceButton(workspace: workspace,
                                                 active: active,
                                                 appIcon: workspace.appProcessIdentifier
                                                     .flatMap { appIcons[$0] },
                                                 appIconStyle: configuration.workspaceAppIcon,
                                                 colors: configuration.colors,
                                                 metrics: metrics)
                    button.onClick = { [weak self] id in self?.onWorkspaceSelected?(id) }
                    stack.addArrangedSubview(button)
                }
            case .application:
                appView.render(title: appTitle(snapshot, configuration: configuration,
                                               metrics: metrics),
                               icon: snapshot.appProcessIdentifier.flatMap { appIcons[$0] },
                               metrics: metrics)
                stack.addArrangedSubview(appView)
            case .menus:
                guard menus.isShown(on: monitor) else { continue }
                stack.addArrangedSubview(DesktopBarMenusView(
                    menus: menus, colors: configuration.colors, metrics: metrics,
                    onSelect: { [weak self] index, anchor in
                        self?.onMenuSelected?(index)
                        self?.onMenuButtonSelected?(index, anchor)
                    }
                ))
            default:
                guard let presentation = indicatorPresentation(
                    item, snapshot: snapshot, monitor: monitor,
                    configuration: configuration
                ) else { continue }
                stack.addArrangedSubview(
                    DesktopBarIndicatorView(presentation: presentation, metrics: metrics)
                )
            }
        }
    }

    private func appTitle(_ snapshot: DesktopBarSnapshot,
                          configuration: NativeBarConfiguration,
                          metrics: DesktopBarMetrics) -> NSAttributedString {
        let app = snapshot.appName.isEmpty ? "No active window" : snapshot.appName
        let title = snapshot.windowTitle.isEmpty ? "" : " - \(snapshot.windowTitle)"
        let out = NSMutableAttributedString(string: app, attributes: [
            .font: NSFont.systemFont(ofSize: metrics.primaryFontSize, weight: .semibold),
            .foregroundColor: NSColor(vinduColor: configuration.colors.foreground.displayColor),
        ])
        out.append(NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: metrics.primaryFontSize, weight: .regular),
            .foregroundColor: NSColor(vinduColor: configuration.colors.inactive.displayColor),
        ]))
        return out
    }

    private func indicatorPresentation(_ item: NativeBarItem, snapshot: DesktopBarSnapshot,
                                       monitor: Monitor,
                                       configuration: NativeBarConfiguration)
        -> DesktopBarIndicatorPresentation? {
        switch item {
        case .plugin(let id):
            guard let value = snapshot.plugins[id] else { return nil }
            return DesktopBarIndicatorPresentation(text: value.text,
                                                   color: pluginColor(value.color,
                                                                      colors: configuration.colors),
                                                   symbolNames: value.symbolNames)
        case .workspaces, .application, .menus:
            return nil
        default:
            return builtinIndicatorPresentation(item, snapshot: snapshot,
                                                monitor: monitor,
                                                configuration: configuration)
        }
    }

    private func builtinIndicatorPresentation(_ item: NativeBarItem,
                                              snapshot: DesktopBarSnapshot,
                                              monitor: Monitor,
                                              configuration: NativeBarConfiguration)
        -> DesktopBarIndicatorPresentation? {
        let color = (item == .pause || item == .mode)
            ? configuration.colors.active.displayColor
            : configuration.colors.foreground.displayColor
        if item == .weather {
            guard let weather = snapshot.system.weather else { return nil }
            return DesktopBarIndicatorPresentation(item: item,
                                                   text: weather.text,
                                                   color: color,
                                                   symbolNames: weather.symbolNames)
        }
        if item == .volume {
            guard let volume = snapshot.system.volume else { return nil }
            return DesktopBarIndicatorPresentation(item: item,
                                                   text: volume.text,
                                                   color: color,
                                                   symbolNames: DesktopBarIndicatorPresentation
                                                       .volumeSymbolNames(volume))
        }
        guard let value = indicatorValue(item, snapshot: snapshot, monitor: monitor) else {
            return nil
        }
        return DesktopBarIndicatorPresentation(item: item, text: value, color: color)
    }

    private func pluginColor(_ color: BarPluginColor, colors: NativeBarColors) -> MLColor {
        switch color {
        case .foreground: return colors.foreground.displayColor
        case .inactive: return colors.inactive.displayColor
        case .active: return colors.active.displayColor
        case .custom(let custom): return custom
        }
    }

    private func indicatorValue(_ item: NativeBarItem, snapshot: DesktopBarSnapshot,
                                monitor: Monitor) -> String? {
        switch item {
        case .pause:
            return snapshot.paused ? "paused" : nil
        case .mode:
            return snapshot.submap.isEmpty ? nil : snapshot.submap
        case .layout:
            return snapshot.layout.rawValue
        case .windows:
            guard let active = snapshot.activeWorkspaces[monitor.id],
                  let ws = snapshot.workspaces.first(where: { $0.id == active }) else {
                return nil
            }
            return "\(ws.windows) win"
        case .date:
            return snapshot.system.date
        case .battery:
            return snapshot.system.battery
        case .network:
            return snapshot.system.network
        case .keyboard:
            return snapshot.system.keyboard
        case .volume:
            return snapshot.system.volume?.text
        case .weather:
            return snapshot.system.weather?.text
        case .workspaces, .application, .menus, .plugin:
            return nil
        }
    }
}

private final class DesktopBarAppView: NSStackView {
    private let iconView = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private var iconWidth: NSLayoutConstraint?
    private var iconHeight: NSLayoutConstraint?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    func render(title: NSAttributedString, icon: NSImage?, metrics: DesktopBarMetrics) {
        spacing = metrics.iconTextSpacing
        label.attributedStringValue = title
        iconWidth?.constant = metrics.appIconSize
        iconHeight?.constant = metrics.appIconSize
        iconView.image = icon
        iconView.isHidden = icon == nil
    }

    private func configure() {
        orientation = .horizontal
        alignment = .centerY
        spacing = 4
        translatesAutoresizingMaskIntoConstraints = false

        iconView.imageAlignment = .alignCenter
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconWidth = iconView.widthAnchor.constraint(equalToConstant: 16)
        iconHeight = iconView.heightAnchor.constraint(equalToConstant: 16)

        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        addArrangedSubview(iconView)
        addArrangedSubview(label)
        NSLayoutConstraint.activate([iconWidth, iconHeight].compactMap { $0 })
    }
}

struct DesktopBarMetrics {
    let height: Double

    var horizontalPadding: CGFloat {
        CGFloat(min(max(height * 0.38, 10), 18))
    }

    var spacing: CGFloat {
        CGFloat(min(max(height * 0.22, 5), 10))
    }

    var indicatorSpacing: CGFloat {
        CGFloat(min(max(height * 0.46, 10), 15))
    }

    var iconTextSpacing: CGFloat {
        CGFloat(min(max(height * 0.14, 3), 6))
    }

    var indicatorHeight: CGFloat {
        CGFloat(min(max(height * 0.62, 15), 18))
    }

    var appIconSize: CGFloat {
        indicatorHeight
    }

    var pillHeight: CGFloat {
        CGFloat(min(max(height - 8, 18), max(18, height - 4)))
    }

    var pillMinWidth: CGFloat {
        max(22, pillHeight)
    }

    var pillMaxWidth: CGFloat {
        CGFloat(max(80, height * 4))
    }

    var cornerRadius: CGFloat {
        min(6, pillHeight / 4)
    }

    var primaryFontSize: CGFloat {
        CGFloat(min(max(height * 0.42, 12), 15))
    }

    var secondaryFontSize: CGFloat {
        CGFloat(min(max(height * 0.38, 11), 14))
    }

    var iconPointSize: CGFloat {
        CGFloat(min(max(height * 0.54, 13), 16))
    }

    var iconBoxSize: CGFloat {
        iconPointSize + 1
    }

    var iconCenterOffset: CGFloat {
        -0.5
    }
}

final class WorkspaceButton: NSButton {
    let workspaceID: Int
    var onClick: ((Int) -> Void)?
    private let appIcon: NSImage?
    private let appIconStyle: NativeBarWorkspaceAppIcon?

    init(workspace: DesktopBarWorkspace, active: Bool, appIcon: NSImage?,
         appIconStyle: NativeBarWorkspaceAppIcon?, colors: NativeBarColors,
         metrics: DesktopBarMetrics) {
        self.workspaceID = workspace.id
        self.appIcon = appIcon
        self.appIconStyle = appIconStyle
        super.init(frame: .zero)

        let foreground = active
            ? NSColor.contrastingText(for: colors.active.displayColor)
            : NSColor(vinduColor: workspace.windows > 0
                ? colors.foreground.displayColor : colors.inactive.displayColor)
        attributedTitle = NSAttributedString(string: workspace.name, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: metrics.secondaryFontSize,
                                               weight: active ? .bold : .medium),
            .foregroundColor: foreground,
        ])
        cell?.lineBreakMode = .byTruncatingTail
        isBordered = false
        bezelStyle = .regularSquare
        setButtonType(.momentaryChange)
        target = self
        action = #selector(activateWorkspace)
        wantsLayer = true
        layer?.cornerRadius = metrics.cornerRadius
        layer?.backgroundColor = active
            ? NSColor(vinduColor: colors.active.displayColor).cgColor
            : NSColor.clear.cgColor
        contentTintColor = foreground
        setAccessibilityLabel("Workspace \(workspace.name)")
        let state = active ? "active" : "\(workspace.windows) windows"
        setAccessibilityValue(drawsAppIcon ? "\(state), \(workspace.appName)" : state)
        setAccessibilityHelp("Switch to workspace \(workspace.name)")
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: metrics.pillHeight).isActive = true
        widthAnchor.constraint(greaterThanOrEqualToConstant: metrics.pillMinWidth).isActive = true
        widthAnchor.constraint(lessThanOrEqualToConstant: metrics.pillMaxWidth).isActive = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var drawsAppIcon: Bool {
        appIcon != nil && appIconStyle != nil
    }

    // Overriding draw(_:) moves AppKit off its updateLayer path, which renders
    // the title lighter. Keyed on the style so every pill in a bar matches.
    override var wantsUpdateLayer: Bool {
        appIconStyle == nil
    }

    override func draw(_ dirtyRect: NSRect) {
        // Drawn before super so the title stays on top; a subview or sublayer
        // would cover it.
        if let appIcon, let appIconStyle {
            let side = bounds.height * CGFloat(appIconStyle.scale)
            let rect = NSRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2,
                              width: side, height: side)
            appIcon.draw(in: rect, from: .zero, operation: .sourceOver,
                         fraction: CGFloat(appIconStyle.opacity), respectFlipped: true, hints: nil)
        }
        super.draw(dirtyRect)
    }

    @objc private func activateWorkspace() {
        onClick?(workspaceID)
    }
}

extension ConfigurationColor {
    var displayColor: MLColor {
        MLColor(r: red, g: green, b: blue, a: alpha)
    }
}

extension NSColor {
    convenience init(vinduColor color: MLColor) {
        self.init(calibratedRed: color.r, green: color.g, blue: color.b, alpha: color.a)
    }

    static func contrastingText(for color: MLColor) -> NSColor {
        let luminance = 0.2126 * color.r + 0.7152 * color.g + 0.0722 * color.b
        return luminance > 0.55 ? .black : .white
    }
}
