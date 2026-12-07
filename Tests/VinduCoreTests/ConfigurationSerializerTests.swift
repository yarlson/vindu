import Foundation
import Testing
@testable import VinduCore

struct ConfigurationSerializerTests {
    private let compiler = ConfigurationCompiler()

    private func compile(_ text: String) throws -> ConfigurationSnapshot {
        switch compiler.compile(Data(text.utf8)) {
        case .success(let snapshot):
            return snapshot
        case .failure(let failure):
            Issue.record("unexpected compilation failure: \(failure.diagnostics)")
            throw failure
        }
    }

    @Test func roundTripsMinimalDefaults() throws {
        let original = try compile("schema = 1\n")
        let serialized = ConfigurationSerializer.serialize(original)
        let reparsed = try compile(serialized)

        #expect(reparsed == original)
    }

    @Test func roundTripsFullRichConfiguration() throws {
        let rich = """
        schema = 1

        [layout]
        kind = "master"
        inner_gap = 8
        outer_gap = 16

        [layout.dwindle]
        new_window_fraction = 0.45
        new_window_position = "before"

        [layout.master]
        primary_fraction = 0.62
        primary_position = "center"
        new_window_position = "primary"

        [focus]
        follows_pointer = true
        allow_app_activation = true

        [workspaces]
        back_and_forth = false

        [[workspaces.assignments]]
        id = 1
        monitor = "Built-in Retina Display"

        [[workspaces.assignments]]
        id = 2
        monitor = "Studio Display"

        [ui.menu_bar]
        enabled = false

        [ui.focus_border]
        width = 3
        fallback_corner_radius = 12
        active_colors = ["#11223344", "#aabbccdd"]
        active_angle = 135
        mode_colors = ["#ff0055cc"]

        [ui.bar]
        enabled = true
        position = "bottom"
        height = 32
        left = ["menus", "application"]
        center = ["layout", "weather"]
        right = ["workspaces", "pause", "mode", "windows", "network", "battery", "volume", "keyboard", "date", "plugin:clock"]

        [ui.bar.colors]
        background = "#101014ee"
        foreground = "#f4f4f6ff"
        inactive = "#666677cc"
        active = "#44bbffff"

        [ui.bar.workspaces]
        app_icon = true
        app_icon_opacity = 0.5
        app_icon_scale = 0.85

        [ui.bar.weather]
        latitude = 50.45
        longitude = 30.52
        refresh_minutes = 30

        [ui.bar.plugins.clock]
        shell = "date +\\"%H:%M\\""
        env = { TZ = "UTC" }
        refresh_seconds = 15
        events = ["workspace", "pause"]
        timeout_ms = 750

        [keyboard]
        bindings = [
          { chord = "option+return", run = ["/usr/bin/open", "-a", "Terminal"], env = { FOO = "bar\\nbaz" } },
          { chord = "option+shift+q", close = true },
          { chord = "option+shift+m", quit = true },
          { chord = "option+h", focus = "left" },
          { chord = "option+shift+l", move = "right" },
          { chord = "option+control+k", swap = "up" },
          { chord = "option+1", workspace = 1 },
          { chord = "option+2", workspace = "name:web" },
          { chord = "option+3", workspace = "e+1" },
          { chord = "option+4", workspace = "previous" },
          { chord = "option+5", workspace = "empty" },
          { chord = "option+shift+1", move_to_workspace = 2 },
          { chord = "option+shift+s", move_to_workspace_silent = "special:scratch" },
          { chord = "option+s", toggle_special_workspace = "scratch" },
          { chord = "option+v", toggle_floating = true },
          { chord = "option+control+v", set_floating = true },
          { chord = "option+shift+v", set_tiled = true },
          { chord = "option+f", fullscreen = "on" },
          { chord = "option+m", maximize = "off" },
          { chord = "option+c", center = true },
          { chord = "option+p", pin = true },
          { chord = "option+t", split = "horizontal" },
          { chord = "option+a", primary = "add" },
          { chord = "option+left", monitor = "left" },
          { chord = "option+right", monitor = 1 },
          { chord = "option+up", monitor = "+1" },
          { chord = "option+down", monitor = "Studio" },
          { chord = "option+o", raise = true },
          { chord = "option+y", refresh = true },
          { chord = "option+shift+p", pause = "toggle" },
          { chord = "option+r", on = "release", enter_mode = "resize" },
          { mode = "resize", chord = "l", repeat = true, resize = [25, -10] },
          { mode = "resize", chord = "h", move_floating = [-15, 20] },
          { mode = "resize", chord = "escape", enter_mode = "default" },
        ]
        pointer_bindings = [
          { modifiers = ["option"], button = "left", drag = "move" },
          { modifiers = ["command", "shift"], button = "right", drag = "resize" },
        ]

        [startup]
        commands = [
          { run = ["/usr/bin/true"] },
          { shell = "echo \\"hi\\"", env = { A = "1" } },
        ]

        [windows]
        rules = [
          { match = { bundle_id = "com.apple.systempreferences", app_name = "^System.*", title = "Settings\\\\?" }, floating = true, centered = true, pinned = false, fullscreen = false, size = [900, 620], position = [100, 80], workspace = 2 },
          { match = { app_name = "Music" }, monitor = "Studio" },
        ]
        """

        let original = try compile(rich)
        let serialized = ConfigurationSerializer.serialize(original)
        let reparsed = try compile(serialized)

        #expect(reparsed == original)
    }

    @Test func escapesSpecialCharactersInTOMLStrings() {
        let escaped = ConfigurationSerializer.tomlString("a\"b\\c\nd\te\u{07}")
        #expect(escaped == "\"a\\\"b\\\\c\\nd\\te\\u0007\"")
    }

    @Test func nonFiniteValuesSerializeAsTOMLTokensAndFailValidation() throws {
        let base = try compile("schema = 1\n")
        let broken = ConfigurationSnapshot(
            schema: 1,
            layout: LayoutConfiguration(kind: .dwindle,
                                        innerGap: .nan,
                                        outerGap: .infinity,
                                        dwindle: base.layout.dwindle,
                                        master: base.layout.master),
            focus: base.focus,
            workspaces: base.workspaces,
            ui: base.ui,
            keyboard: base.keyboard,
            startup: base.startup,
            windows: base.windows
        )

        let toml = ConfigurationSerializer.serialize(broken)
        #expect(toml.contains("inner_gap = nan"))
        #expect(toml.contains("outer_gap = inf"))
        if case .success = compiler.compile(Data(toml.utf8)) {
            Issue.record("expected non-finite serialized config to fail compilation")
        }
    }
}
