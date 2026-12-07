import AppKit
import CoreGraphics
import Testing
import VinduCore
@testable import vindud

struct DesktopBarLevelPolicyTests {
    private let ownPID: pid_t = 4242
    private let menuBarPID: pid_t = 1084
    private let mainMenuLayer = DesktopBarLevelPolicy.mainMenuLayer
    private let statusLayer = Int(CGWindowLevelForKey(.statusWindow))
    private let primaryBarRect = CGRect(x: 0, y: 0, width: 1728, height: 32)
    private let secondaryBarRect = CGRect(x: 1728, y: 0, width: 1920, height: 28)

    @Test func topBarRisesAboveStatusLevelWhenOnlyStripTapWindowIsOnScreen() {
        let stripTap = OnScreenMenuBarWindow(
            layer: statusLayer,
            bounds: CGRect(x: 0, y: 0, width: 1728, height: 33),
            alpha: 1.0,
            ownerPID: menuBarPID
        )

        let level = DesktopBarLevelPolicy.panelLevel(
            position: .top,
            barRect: primaryBarRect,
            onScreenWindows: [stripTap],
            ownPID: ownPID
        )

        #expect(level == DesktopBarLevelPolicy.aboveHiddenMenuBarLevel)
        #expect(level.rawValue > statusLayer)
    }

    @Test func topBarYieldsToFloatingWhenSystemMenuBarIsRevealed() {
        let revealedMenuBar = OnScreenMenuBarWindow(
            layer: mainMenuLayer,
            bounds: CGRect(x: 0, y: 0, width: 1728, height: 33),
            alpha: 1.0,
            ownerPID: menuBarPID
        )

        let level = DesktopBarLevelPolicy.panelLevel(
            position: .top,
            barRect: primaryBarRect,
            onScreenWindows: [revealedMenuBar],
            ownPID: ownPID
        )

        #expect(level == .floating)
    }

    @Test func revealedMenuBarOnlyAffectsItsOwnDisplay() {
        let revealedOnPrimary = OnScreenMenuBarWindow(
            layer: mainMenuLayer,
            bounds: CGRect(x: 0, y: 0, width: 1728, height: 33),
            alpha: 1.0,
            ownerPID: menuBarPID
        )

        #expect(
            DesktopBarLevelPolicy.panelLevel(
                position: .top,
                barRect: primaryBarRect,
                onScreenWindows: [revealedOnPrimary],
                ownPID: ownPID
            ) == .floating
        )
        #expect(
            DesktopBarLevelPolicy.panelLevel(
                position: .top,
                barRect: secondaryBarRect,
                onScreenWindows: [revealedOnPrimary],
                ownPID: ownPID
            ) == DesktopBarLevelPolicy.aboveHiddenMenuBarLevel
        )
    }

    @Test func slidOffscreenTransparentOrSelfOwnedWindowsDoNotDemoteTopBar() {
        let windows = [
            // macOS 15-26 hidden Menubar slid above the display top
            OnScreenMenuBarWindow(
                layer: mainMenuLayer,
                bounds: CGRect(x: 0, y: -32, width: 1728, height: 33),
                alpha: 1.0,
                ownerPID: menuBarPID
            ),
            // Invisible alpha
            OnScreenMenuBarWindow(
                layer: mainMenuLayer,
                bounds: CGRect(x: 0, y: 0, width: 1728, height: 33),
                alpha: 0.0,
                ownerPID: menuBarPID
            ),
            // Own process window
            OnScreenMenuBarWindow(
                layer: mainMenuLayer,
                bounds: CGRect(x: 0, y: 0, width: 1728, height: 32),
                alpha: 1.0,
                ownerPID: ownPID
            ),
        ]

        let level = DesktopBarLevelPolicy.panelLevel(
            position: .top,
            barRect: primaryBarRect,
            onScreenWindows: windows,
            ownPID: ownPID
        )

        #expect(level == DesktopBarLevelPolicy.aboveHiddenMenuBarLevel)
    }

    @Test func bottomBarAlwaysStaysAtFloatingLevel() {
        let level = DesktopBarLevelPolicy.panelLevel(
            position: .bottom,
            barRect: CGRect(x: 0, y: 1089, width: 1728, height: 28),
            onScreenWindows: [],
            ownPID: ownPID
        )

        #expect(level == .floating)
    }
}
