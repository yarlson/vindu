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
        view.onMenuSelected = { selected.append($0) }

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
