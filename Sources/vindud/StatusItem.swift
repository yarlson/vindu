import AppKit
import VinduCore

/// Menu bar presence: lets someone who knows no chords see that vindu is
/// running, pause/resume tiling, open the keybinding cheat sheet or config
/// file, and quit. Hidden via `ui.menu_bar.enabled = false`.
final class StatusItem: NSObject {
    var onPauseToggle: (() -> Void)?
    var onShowKeybindings: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onOpenOnboarding: (() -> Void)?
    var onOpenConfig: (() -> Void)?
    var onQuit: (() -> Void)?

    private var item: NSStatusItem?
    private var pauseMenuItem: NSMenuItem?
    private var paused = false

    func setVisible(_ visible: Bool) {
        if visible {
            guard item == nil else { return }
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            if let button = item.button {
                button.image = Self.makeStatusIcon()
                if button.image == nil { button.title = "⊞" }
            }
            item.menu = buildMenu()
            self.item = item
            refresh()
        } else if let item {
            NSStatusBar.system.removeStatusItem(item)
            self.item = nil
            pauseMenuItem = nil
        }
    }

    func update(paused: Bool) {
        self.paused = paused
        refresh()
    }

    /// The icon dims while tiling is paused, so the state is visible at a glance.
    private func refresh() {
        item?.button?.appearsDisabled = paused
        pauseMenuItem?.title = paused ? "Resume Tiling" : "Pause Tiling"
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let header = NSMenuItem(title: "vindu \(VinduVersion.string)", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        let pause = addItem(to: menu, title: "Pause Tiling", action: #selector(pauseClicked))
        pauseMenuItem = pause
        addItem(to: menu, title: "Settings…", action: #selector(settingsClicked), keyEquivalent: ",")
        addItem(to: menu, title: "Setup Assistant…", action: #selector(onboardingClicked))
        menu.addItem(.separator())
        addItem(to: menu, title: "Keybindings…", action: #selector(keybindingsClicked))
        addItem(to: menu, title: "Open Config File", action: #selector(configClicked))
        menu.addItem(.separator())
        addItem(to: menu, title: "Quit Vindu", action: #selector(quitClicked), keyEquivalent: "q")
        return menu
    }

    @discardableResult
    private func addItem(to menu: NSMenu,
                         title: String,
                         action: Selector,
                         keyEquivalent: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.target = self
        menu.addItem(item)
        return item
    }

    @objc private func pauseClicked() { onPauseToggle?() }
    @objc private func settingsClicked() { onOpenSettings?() }
    @objc private func onboardingClicked() { onOpenOnboarding?() }
    @objc private func keybindingsClicked() { onShowKeybindings?() }
    @objc private func configClicked() { onOpenConfig?() }
    @objc private func quitClicked() { onQuit?() }

    /// Monochrome template glyph matching Vindu's 3-pane dwindle AppIcon
    /// (solid primary left pane + two stacked outlined right panes).
    static func makeStatusIcon() -> NSImage {
        let size = NSSize(width: 18, height: 15)
        let image = NSImage(size: size, flipped: false) { rect in
            let bounds = rect.insetBy(dx: 1.0, dy: 1.0)
            let gap: CGFloat = 1.6
            let leftWidth = (bounds.width - gap) * 0.52
            let rightWidth = bounds.width - leftWidth - gap
            let rightX = bounds.minX + leftWidth + gap
            let rightHeight = (bounds.height - gap) * 0.5
            let radius: CGFloat = 2.0

            NSColor.black.setFill()
            NSColor.black.setStroke()

            // Primary left pane (filled, matching the cyan-mint hero tile)
            let leftRect = NSRect(x: bounds.minX, y: bounds.minY,
                                  width: leftWidth, height: bounds.height)
            NSBezierPath(roundedRect: leftRect, xRadius: radius, yRadius: radius).fill()

            // Top-right and bottom-right stacked panes (crisp strokes)
            let strokeWidth: CGFloat = 1.35
            let inset = strokeWidth / 2
            let topRight = NSRect(x: rightX, y: bounds.minY + rightHeight + gap,
                                  width: rightWidth, height: rightHeight)
                .insetBy(dx: inset, dy: inset)
            let bottomRight = NSRect(x: rightX, y: bounds.minY,
                                     width: rightWidth, height: rightHeight)
                .insetBy(dx: inset, dy: inset)

            for pane in [topRight, bottomRight] {
                let path = NSBezierPath(roundedRect: pane, xRadius: 1.4, yRadius: 1.4)
                path.lineWidth = strokeWidth
                path.stroke()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Vindu"
        return image
    }
}
