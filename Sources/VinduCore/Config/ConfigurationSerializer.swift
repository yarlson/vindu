import Foundation

/// Deterministic canonical TOML 1.1 serializer for `ConfigurationSnapshot`.
/// Output is always validated through `ConfigurationCompiler` before writing
/// to disk so GUI edits obey the exact same schema contract as hand-edited files.
public enum ConfigurationSerializer {
    public static func serialize(_ snapshot: ConfigurationSnapshot) -> String {
        var sections: [String] = []
        sections.append("schema = \(snapshot.schema)")
        sections.append(renderLayout(snapshot.layout))
        sections.append(renderFocus(snapshot.focus))
        sections.append(renderWorkspaces(snapshot.workspaces))
        sections.append(renderUI(snapshot.ui))
        sections.append(renderKeyboard(snapshot.keyboard))
        sections.append(renderStartup(snapshot.startup))
        sections.append(renderWindows(snapshot.windows))
        return sections.joined(separator: "\n\n") + "\n"
    }

    private static func renderLayout(_ layout: LayoutConfiguration) -> String {
        [
            "[layout]",
            "kind = \(tomlString(layout.kind.rawValue))",
            "inner_gap = \(tomlNumber(layout.innerGap))",
            "outer_gap = \(tomlNumber(layout.outerGap))",
            "",
            "[layout.dwindle]",
            "new_window_fraction = \(tomlFloat(layout.dwindle.newWindowFraction))",
            "new_window_position = \(tomlString(layout.dwindle.newWindowPosition.rawValue))",
            "",
            "[layout.master]",
            "primary_fraction = \(tomlFloat(layout.master.primaryFraction))",
            "primary_position = \(tomlString(layout.master.primaryPosition.rawValue))",
            "new_window_position = \(tomlString(layout.master.newWindowPosition.rawValue))",
        ].joined(separator: "\n")
    }

    private static func renderFocus(_ focus: FocusConfiguration) -> String {
        [
            "[focus]",
            "follows_pointer = \(tomlBool(focus.followsPointer))",
            "allow_app_activation = \(tomlBool(focus.allowAppActivation))",
        ].joined(separator: "\n")
    }

    private static func renderWorkspaces(_ workspaces: WorkspacesConfiguration) -> String {
        var lines = [
            "[workspaces]",
            "back_and_forth = \(tomlBool(workspaces.backAndForth))",
        ]
        for assignment in workspaces.assignments {
            lines.append("")
            lines.append("[[workspaces.assignments]]")
            lines.append("id = \(assignment.id)")
            lines.append("monitor = \(tomlString(assignment.monitor))")
        }
        return lines.joined(separator: "\n")
    }

    private static func renderUI(_ ui: UIConfiguration) -> String {
        var blocks: [String] = []
        blocks.append([
            "[ui.menu_bar]",
            "enabled = \(tomlBool(ui.menuBar.enabled))",
        ].joined(separator: "\n"))

        let border = ui.focusBorder
        blocks.append([
            "[ui.focus_border]",
            "width = \(tomlNumber(border.width))",
            "fallback_corner_radius = \(tomlNumber(border.fallbackCornerRadius))",
            "active_colors = \(tomlStringArray(border.activeColors.map(\.hexRGBA)))",
            "active_angle = \(tomlFloat(border.activeAngle))",
            "mode_colors = \(tomlStringArray(border.modeColors.map(\.hexRGBA)))",
        ].joined(separator: "\n"))

        let bar = ui.bar
        let heightValue: String
        switch bar.height {
        case .automatic:
            heightValue = tomlString("auto")
        case .points(let points):
            heightValue = "\(points)"
        }
        blocks.append([
            "[ui.bar]",
            "enabled = \(tomlBool(bar.enabled))",
            "position = \(tomlString(bar.position.rawValue))",
            "height = \(heightValue)",
            "left = \(tomlStringArray(bar.left.map(\.configName)))",
            "center = \(tomlStringArray(bar.center.map(\.configName)))",
            "right = \(tomlStringArray(bar.right.map(\.configName)))",
        ].joined(separator: "\n"))

        blocks.append([
            "[ui.bar.colors]",
            "background = \(tomlString(bar.colors.background.hexRGBA))",
            "foreground = \(tomlString(bar.colors.foreground.hexRGBA))",
            "inactive = \(tomlString(bar.colors.inactive.hexRGBA))",
            "active = \(tomlString(bar.colors.active.hexRGBA))",
        ].joined(separator: "\n"))

        if let icon = bar.workspaceAppIcon {
            blocks.append([
                "[ui.bar.workspaces]",
                "app_icon = true",
                "app_icon_opacity = \(tomlFloat(icon.opacity))",
                "app_icon_scale = \(tomlFloat(icon.scale))",
            ].joined(separator: "\n"))
        } else {
            blocks.append([
                "[ui.bar.workspaces]",
                "app_icon = false",
                "app_icon_opacity = 0.35",
                "app_icon_scale = 1.0",
            ].joined(separator: "\n"))
        }

        if let weather = bar.weather {
            blocks.append([
                "[ui.bar.weather]",
                "latitude = \(tomlFloat(weather.latitude))",
                "longitude = \(tomlFloat(weather.longitude))",
                "refresh_minutes = \(weather.refreshMinutes)",
            ].joined(separator: "\n"))
        }

        for id in bar.plugins.keys.sorted() {
            guard let plugin = bar.plugins[id] else { continue }
            var lines = ["[ui.bar.plugins.\(tomlKey(id))]"]
            lines.append(contentsOf: renderCommandLines(plugin.command))
            lines.append("refresh_seconds = \(plugin.refreshSeconds)")
            if !plugin.events.isEmpty {
                lines.append("events = \(tomlStringArray(plugin.events))")
            }
            lines.append("timeout_ms = \(plugin.timeoutMs)")
            blocks.append(lines.joined(separator: "\n"))
        }

        return blocks.joined(separator: "\n\n")
    }

    private static func renderKeyboard(_ keyboard: KeyboardConfiguration) -> String {
        var lines = ["[keyboard]"]
        if keyboard.bindings.isEmpty {
            lines.append("bindings = []")
        } else {
            lines.append("bindings = [")
            for binding in keyboard.bindings {
                lines.append("  \(renderBinding(binding)),")
            }
            lines.append("]")
        }
        if keyboard.pointerBindings.isEmpty {
            lines.append("pointer_bindings = []")
        } else {
            lines.append("pointer_bindings = [")
            for pointer in keyboard.pointerBindings {
                let mods = tomlStringArray(pointer.modifiers.map(\.rawValue))
                lines.append("  { modifiers = \(mods), button = \(tomlString(pointer.button.rawValue)), drag = \(tomlString(pointer.drag.rawValue)) },")
            }
            lines.append("]")
        }
        return lines.joined(separator: "\n")
    }

    private static func renderBinding(_ binding: KeyboardBinding) -> String {
        var fields: [String] = []
        if binding.mode != "default" {
            fields.append("mode = \(tomlString(binding.mode))")
        }
        fields.append("chord = \(tomlString(binding.chord.text))")
        if binding.edge != .press {
            fields.append("on = \(tomlString(binding.edge.rawValue))")
        }
        if binding.repeats {
            fields.append("repeat = true")
        }
        fields.append(contentsOf: renderActionFields(binding.action))
        return "{ \(fields.joined(separator: ", ")) }"
    }

    private static func renderActionFields(_ action: ConfiguredAction) -> [String] {
        switch action {
        case .command(let command):
            return renderCommandInlineFields(command)
        case .window(let windowAction):
            return [renderWindowActionField(windowAction)]
        }
    }

    private static func renderWindowActionField(_ action: WindowAction) -> String {
        switch action {
        case .close: return "close = true"
        case .quit: return "quit = true"
        case .focus(let dir): return "focus = \(tomlString(dir.configName))"
        case .move(let dir): return "move = \(tomlString(dir.configName))"
        case .swap(let dir): return "swap = \(tomlString(dir.configName))"
        case .workspace(let target): return "workspace = \(tomlWorkspaceTarget(target))"
        case .moveToWorkspace(let target): return "move_to_workspace = \(tomlWorkspaceTarget(target))"
        case .moveToWorkspaceSilent(let target): return "move_to_workspace_silent = \(tomlWorkspaceTarget(target))"
        case .toggleSpecialWorkspace(let name): return "toggle_special_workspace = \(tomlString(name))"
        case .toggleFloating: return "toggle_floating = true"
        case .setFloating: return "set_floating = true"
        case .setTiled: return "set_tiled = true"
        case .fullscreen(let state): return "fullscreen = \(tomlString(state.rawValue))"
        case .maximize(let state): return "maximize = \(tomlString(state.rawValue))"
        case .center: return "center = true"
        case .pin: return "pin = true"
        case .resize(let x, let y): return "resize = [\(tomlNumber(x)), \(tomlNumber(y))]"
        case .moveFloating(let x, let y): return "move_floating = [\(tomlNumber(x)), \(tomlNumber(y))]"
        case .split(let split): return "split = \(tomlString(split.rawValue))"
        case .primary(let primary): return "primary = \(tomlString(primary.rawValue))"
        case .monitor(let target): return "monitor = \(tomlMonitorTarget(target))"
        case .enterMode(let mode): return "enter_mode = \(tomlString(mode))"
        case .raise: return "raise = true"
        case .refresh: return "refresh = true"
        case .pause(let pause): return "pause = \(tomlString(pause.rawValue))"
        }
    }

    private static func renderStartup(_ startup: StartupConfiguration) -> String {
        var lines = ["[startup]"]
        if startup.commands.isEmpty {
            lines.append("commands = []")
        } else {
            lines.append("commands = [")
            for command in startup.commands {
                lines.append("  { \(renderCommandInlineFields(command).joined(separator: ", ")) },")
            }
            lines.append("]")
        }
        return lines.joined(separator: "\n")
    }

    private static func renderWindows(_ windows: WindowsConfiguration) -> String {
        var lines = ["[windows]"]
        if windows.rules.isEmpty {
            lines.append("rules = []")
        } else {
            lines.append("rules = [")
            for rule in windows.rules {
                lines.append("  \(renderWindowRule(rule)),")
            }
            lines.append("]")
        }
        return lines.joined(separator: "\n")
    }

    private static func renderWindowRule(_ rule: NativeWindowRule) -> String {
        var matchFields: [String] = []
        if let bundleID = rule.match.bundleID {
            matchFields.append("bundle_id = \(tomlString(bundleID))")
        }
        if let appName = rule.match.appName {
            matchFields.append("app_name = \(tomlString(appName))")
        }
        if let title = rule.match.title {
            matchFields.append("title = \(tomlString(title))")
        }
        var fields = ["match = { \(matchFields.joined(separator: ", ")) }"]
        if let floating = rule.floating {
            fields.append("floating = \(tomlBool(floating))")
        }
        if let centered = rule.centered {
            fields.append("centered = \(tomlBool(centered))")
        }
        if let pinned = rule.pinned {
            fields.append("pinned = \(tomlBool(pinned))")
        }
        if let fullscreen = rule.fullscreen {
            fields.append("fullscreen = \(tomlBool(fullscreen))")
        }
        if let size = rule.size {
            fields.append("size = [\(tomlNumber(size.x)), \(tomlNumber(size.y))]")
        }
        if let position = rule.position {
            fields.append("position = [\(tomlNumber(position.x)), \(tomlNumber(position.y))]")
        }
        if let workspace = rule.workspace {
            fields.append("workspace = \(tomlWorkspaceTarget(workspace))")
        }
        if let monitor = rule.monitor {
            fields.append("monitor = \(tomlMonitorTarget(monitor))")
        }
        return "{ \(fields.joined(separator: ", ")) }"
    }

    private static func renderCommandLines(_ command: CommandSpec) -> [String] {
        var lines: [String] = []
        switch command.execution {
        case .run(let argv):
            lines.append("run = \(tomlStringArray(argv))")
        case .shell(let script):
            lines.append("shell = \(tomlString(script))")
        }
        if !command.environment.isEmpty {
            lines.append("env = \(tomlInlineMap(command.environment))")
        }
        return lines
    }

    private static func renderCommandInlineFields(_ command: CommandSpec) -> [String] {
        var fields: [String] = []
        switch command.execution {
        case .run(let argv):
            fields.append("run = \(tomlStringArray(argv))")
        case .shell(let script):
            fields.append("shell = \(tomlString(script))")
        }
        if !command.environment.isEmpty {
            fields.append("env = \(tomlInlineMap(command.environment))")
        }
        return fields
    }

    private static func tomlWorkspaceTarget(_ target: WorkspaceTarget) -> String {
        if case .id(let id) = target {
            return "\(id)"
        }
        return tomlString(target.text)
    }

    private static func tomlMonitorTarget(_ target: MonitorTarget) -> String {
        if case .id(let id) = target {
            return "\(id)"
        }
        return tomlString(target.configText)
    }

    private static func tomlBool(_ value: Bool) -> String {
        value ? "true" : "false"
    }

    private static func tomlNumber(_ value: Double) -> String {
        if value.isNaN { return "nan" }
        if value.isInfinite { return value.sign == .minus ? "-inf" : "inf" }
        if value == value.rounded() && abs(value) < 1e15 {
            return String(Int64(value))
        }
        return String(value)
    }

    private static func tomlFloat(_ value: Double) -> String {
        if value.isNaN { return "nan" }
        if value.isInfinite { return value.sign == .minus ? "-inf" : "inf" }
        let formatted = String(value)
        if !formatted.contains(".") && !formatted.contains("e") && !formatted.contains("E") {
            return formatted + ".0"
        }
        return formatted
    }

    private static func tomlStringArray(_ values: [String]) -> String {
        "[\(values.map(tomlString).joined(separator: ", "))]"
    }

    private static func tomlInlineMap(_ map: [String: String]) -> String {
        let entries = map.keys.sorted().map { key in
            "\(tomlKey(key)) = \(tomlString(map[key] ?? ""))"
        }
        return "{ \(entries.joined(separator: ", ")) }"
    }

    private static func tomlKey(_ key: String) -> String {
        let isBare = !key.isEmpty && key.utf8.allSatisfy { byte in
            (65...90).contains(byte) || (97...122).contains(byte)
                || (48...57).contains(byte) || byte == 45 || byte == 95
        }
        return isBare ? key : tomlString(key)
    }

    static func tomlString(_ raw: String) -> String {
        var out = "\""
        for scalar in raw.unicodeScalars {
            switch scalar.value {
            case 0x08: out += "\\b"
            case 0x09: out += "\\t"
            case 0x0A: out += "\\n"
            case 0x0C: out += "\\f"
            case 0x0D: out += "\\r"
            case 0x22: out += "\\\""
            case 0x5C: out += "\\\\"
            case 0x00...0x1F, 0x7F:
                out += String(format: "\\u%04X", scalar.value)
            default:
                out.unicodeScalars.append(scalar)
            }
        }
        out += "\""
        return out
    }
}
