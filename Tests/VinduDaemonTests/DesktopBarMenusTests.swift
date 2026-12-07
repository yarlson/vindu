import AppKit
import Testing
import VinduCore
@testable import vindud

@MainActor
struct DesktopBarMenusTests {
    private let main = Monitor(id: 1, index: 0, name: "Main",
                               frame: CGRect(x: 0, y: 0, width: 800, height: 600),
                               usable: CGRect(x: 0, y: 33, width: 800, height: 567),
                               scale: 2, topObstruction: nil)
    private let side = Monitor(id: 2, index: 1, name: "Side",
                               frame: CGRect(x: 800, y: 0, width: 800, height: 600),
                               usable: CGRect(x: 800, y: 33, width: 800, height: 567),
                               scale: 2, topObstruction: nil)
    // Frames the system menu bar reports for Finder on the main display.
    private let titles = [
        DesktopBarMenuTitle(title: "Apple", frame: CGRect(x: 10, y: 0, width: 34, height: 33)),
        DesktopBarMenuTitle(title: "Finder", frame: CGRect(x: 43, y: 0, width: 62, height: 33)),
        DesktopBarMenuTitle(title: "File", frame: CGRect(x: 104, y: 0, width: 42, height: 33)),
    ]

    @Test func titlesSitOverTheFramesOfTheSystemMenuBar() throws {
        let view = try render(DesktopBarMenus(titles: titles), on: main)
        let buttons = menuButtons(in: view)

        #expect(buttons.map { $0.convert($0.bounds, to: view).minX } == [10, 43, 104])
        #expect(buttons.map(\.frame.width) == [34, 62, 42])
    }

    @Test func titlesStayOnTheDisplayThatOwnsTheMenuBar() throws {
        let view = try render(DesktopBarMenus(titles: titles), on: side)

        #expect(menuButtons(in: view).isEmpty)
    }

    @Test func firstTitleIsTheAppleLogo() throws {
        let apple = try #require(menuButtons(in: render(DesktopBarMenus(titles: titles), on: main)).first)

        #expect(apple.image != nil)
        #expect(apple.title.isEmpty)
        #expect(apple.accessibilityLabel() == "Apple")
    }

    @Test func onlyTheOpenTitleIsHighlighted() throws {
        let view = try render(DesktopBarMenus(titles: titles, openIndex: 2), on: main)
        let highlighted = menuButtons(in: view).map { ($0.layer?.backgroundColor?.alpha ?? 0) > 0 }

        #expect(highlighted == [false, false, true])
    }

    @Test func clickingATitleReportsItsIndex() throws {
        let view = try render(DesktopBarMenus(titles: titles), on: main)
        var selected: [Int] = []
        view.onMenuSelected = { index, _ in selected.append(index) }

        menuButtons(in: view)[1].performClick(nil)

        #expect(selected == [1])
    }

    @Test(arguments: [
        (CGPoint(x: 50, y: 10), 1 as Int?),
        (CGPoint(x: 120, y: 32), 2),
        (CGPoint(x: 120, y: 40), nil),
        (CGPoint(x: 5, y: 10), nil),
    ])
    func pointerSwitchesOnlyToTheTitleUnderIt(point: CGPoint, expected: Int?) {
        #expect(DesktopBarMenus(titles: titles).titleIndex(at: point) == expected)
    }

    @Test func inProcessMainMenuTitlesRenderBoldAppNameWithoutAppleLogoAndRespectMonitor() throws {
        let localMenus = DesktopBarMenus(
            titles: [
                DesktopBarMenuTitle(title: "Vindu", frame: .zero, kind: .application),
                DesktopBarMenuTitle(title: "Edit", frame: .zero, kind: .regular),
                DesktopBarMenuTitle(title: "Window", frame: .zero, kind: .regular),
            ],
            targetMonitorID: main.id
        )

        let mainView = try render(localMenus, on: main)
        let buttons = menuButtons(in: mainView)
        #expect(buttons.count == 3)
        #expect(buttons[0].image == nil)
        #expect(buttons[0].attributedTitle.string == "Vindu")
        #expect(buttons[1].attributedTitle.string == "Edit")
        #expect(buttons[2].attributedTitle.string == "Window")
        #expect(buttons.allSatisfy { $0.frame.width > 0 })

        let sideView = try render(localMenus, on: side)
        #expect(menuButtons(in: sideView).isEmpty)
    }

    private func render(_ menus: DesktopBarMenus, on monitor: Monitor) throws -> DesktopBarView {
        let configuration = try compileConfiguration("""
        schema = 1
        [ui.bar]
        left = ["menus"]
        center = []
        right = []
        """).ui.bar
        let snapshot = testDesktopBarSnapshot(monitors: [monitor], workspaces: [],
                                              appProcessIdentifier: nil)
        let view = DesktopBarView(frame: NSRect(x: 0, y: 0, width: 800, height: 33))
        view.render(configuration: configuration, snapshot: snapshot, monitor: monitor,
                    appIcons: [:], menus: menus)
        return view
    }

    private func menuButtons(in view: NSView) -> [DesktopBarMenuButton] {
        view.subviews.flatMap { [$0 as? DesktopBarMenuButton].compactMap { $0 } + menuButtons(in: $0) }
    }
}
