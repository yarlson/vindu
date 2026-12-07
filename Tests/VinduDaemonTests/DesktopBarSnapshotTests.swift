import CoreGraphics
import Testing
import VinduCore
@testable import vindud

struct DesktopBarSnapshotTests {
    private static let main = Monitor(id: 1, index: 0, name: "Main",
                                      frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
                                      usable: CGRect(x: 0, y: 25, width: 1920, height: 1055),
                                      scale: 2, topObstruction: nil)

    @Test @MainActor func visibleWorkspaceReportsTheAppOfItsFocusedWindow() throws {
        let manager = try startedTestWindowManager(configuration: "schema = 1\n", monitors: [Self.main],
                                                   backend: GeometryBackendStub(frame: testWindowFrame))
        manager.windowAppeared(testWindowSnapshot(42, pid: 7, clazz: "Notes"))
        manager.windowAppeared(testWindowSnapshot(43, pid: 8, clazz: "Mail"))
        manager.focusWindow(43)

        let workspaces = manager.desktopBarSnapshot().workspaces
        let first = try #require(workspaces.first { $0.id == 1 })
        let second = try #require(workspaces.first { $0.id == 2 })

        #expect(first.appProcessIdentifier == 8)
        #expect(first.appName == "Mail")
        #expect(second.appProcessIdentifier == nil)
        #expect(second.appName == "")
    }

    @Test @MainActor func hiddenWorkspaceReportsTheAppMovedToIt() throws {
        let manager = try startedTestWindowManager(configuration: "schema = 1\n", monitors: [Self.main],
                                                   backend: GeometryBackendStub(frame: testWindowFrame))
        manager.windowAppeared(testWindowSnapshot(42, pid: 7, clazz: "Notes"))
        try #require(manager.dispatch(Dispatcher.movetoworkspacesilent(.id(3))) == "ok")

        let workspaces = manager.desktopBarSnapshot().workspaces
        let first = try #require(workspaces.first { $0.id == 1 })
        let third = try #require(workspaces.first { $0.id == 3 })

        #expect(third.appProcessIdentifier == 7)
        #expect(third.appName == "Notes")
        #expect(first.appProcessIdentifier == nil)
        #expect(first.appName == "")
    }

    @Test(arguments: [
        ("[ui.bar]\nleft = [\"workspaces\", \"application\"]\nright = []\n[ui.bar.workspaces]\napp_icon = true",
         Set<pid_t>([7, 8, 9])),
        ("[ui.bar]\nleft = [\"workspaces\", \"application\"]\nright = []", Set<pid_t>([9])),
        ("[ui.bar]\nleft = [\"workspaces\"]\nright = []\n[ui.bar.workspaces]\napp_icon = true", Set<pid_t>([7, 8])),
        ("[ui.bar]\nleft = [\"application\"]\nright = []\n[ui.bar.workspaces]\napp_icon = true", Set<pid_t>([9])),
    ])
    func barLoadsIconsOnlyForAppsItShows(bar: String, expected: Set<pid_t>) throws {
        let configuration = try compileConfiguration("schema = 1\n" + bar).ui.bar
        let snapshot = testDesktopBarSnapshot(
            workspaces: [
                DesktopBarWorkspace(id: 1, name: "1", windows: 1, appProcessIdentifier: 7, appName: "Notes"),
                DesktopBarWorkspace(id: 2, name: "2", windows: 1, appProcessIdentifier: 8, appName: "Mail"),
                DesktopBarWorkspace(id: 3, name: "3", windows: 0, appProcessIdentifier: nil, appName: ""),
            ],
            appProcessIdentifier: 9
        )

        #expect(DesktopBar.appIconProcessIdentifiers(configuration: configuration, snapshot: snapshot)
                == expected)
    }

    @Test func resolveActiveApplicationPrefersOwnWindowAndUnmanagedFrontmostOverStaleManagedWindow() {
        let ownPID: pid_t = 9001
        let managed = (pid: pid_t(1282), appName: "Rex", windowTitle: "Antigravity")

        // When Vindu Settings is frontmost, show Vindu + window title instead of stale Rex.
        let own = WindowManager.resolveActiveApplication(
            managedWindow: managed,
            systemFocusedSurface: nil,
            frontmost: (pid: ownPID, name: "Vindu"),
            ownPID: ownPID,
            ownKeyWindowTitle: "Vindu Settings"
        )
        #expect(own.pid == ownPID)
        #expect(own.appName == "Vindu")
        #expect(own.windowTitle == "Vindu Settings")

        // When another unmanaged app (e.g. Finder desktop) is frontmost with nil systemFocusedSurface.
        let unmanaged = WindowManager.resolveActiveApplication(
            managedWindow: managed,
            systemFocusedSurface: nil,
            frontmost: (pid: 500, name: "Finder"),
            ownPID: ownPID,
            ownKeyWindowTitle: ""
        )
        #expect(unmanaged.pid == 500)
        #expect(unmanaged.appName == "Finder")
        #expect(unmanaged.windowTitle == "")

        // When the managed window itself is focused, keep its app and title.
        let focused = WindowManager.resolveActiveApplication(
            managedWindow: managed,
            systemFocusedSurface: 0x13d,
            frontmost: (pid: 1282, name: "Rex"),
            ownPID: ownPID,
            ownKeyWindowTitle: ""
        )
        #expect(focused.pid == 1282)
        #expect(focused.appName == "Rex")
        #expect(focused.windowTitle == "Antigravity")
    }
}
