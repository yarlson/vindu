import Foundation

public struct ConfigurationSnapshot: Equatable {
    public let schema: Int
    public let layout: LayoutConfiguration
    public let focus: FocusConfiguration
    public let workspaces: WorkspacesConfiguration
    public let ui: UIConfiguration
    public let keyboard: KeyboardConfiguration
    public let startup: StartupConfiguration
    public let windows: WindowsConfiguration

    public init(schema: Int,
                layout: LayoutConfiguration,
                focus: FocusConfiguration,
                workspaces: WorkspacesConfiguration,
                ui: UIConfiguration,
                keyboard: KeyboardConfiguration,
                startup: StartupConfiguration,
                windows: WindowsConfiguration) {
        self.schema = schema
        self.layout = layout
        self.focus = focus
        self.workspaces = workspaces
        self.ui = ui
        self.keyboard = keyboard
        self.startup = startup
        self.windows = windows
    }

    public func updating(
        layout: LayoutConfiguration? = nil,
        focus: FocusConfiguration? = nil,
        workspaces: WorkspacesConfiguration? = nil,
        ui: UIConfiguration? = nil,
        keyboard: KeyboardConfiguration? = nil,
        startup: StartupConfiguration? = nil,
        windows: WindowsConfiguration? = nil
    ) -> ConfigurationSnapshot {
        ConfigurationSnapshot(
            schema: schema,
            layout: layout ?? self.layout,
            focus: focus ?? self.focus,
            workspaces: workspaces ?? self.workspaces,
            ui: ui ?? self.ui,
            keyboard: keyboard ?? self.keyboard,
            startup: startup ?? self.startup,
            windows: windows ?? self.windows
        )
    }
}

public struct LayoutConfiguration: Equatable {
    public let kind: LayoutKind
    public let innerGap: Double
    public let outerGap: Double
    public let dwindle: DwindleConfiguration
    public let master: MasterConfiguration

    public init(kind: LayoutKind,
                innerGap: Double,
                outerGap: Double,
                dwindle: DwindleConfiguration,
                master: MasterConfiguration) {
        self.kind = kind
        self.innerGap = innerGap
        self.outerGap = outerGap
        self.dwindle = dwindle
        self.master = master
    }

    public func updating(
        kind: LayoutKind? = nil,
        innerGap: Double? = nil,
        outerGap: Double? = nil,
        dwindle: DwindleConfiguration? = nil,
        master: MasterConfiguration? = nil
    ) -> LayoutConfiguration {
        LayoutConfiguration(
            kind: kind ?? self.kind,
            innerGap: innerGap ?? self.innerGap,
            outerGap: outerGap ?? self.outerGap,
            dwindle: dwindle ?? self.dwindle,
            master: master ?? self.master
        )
    }
}

public struct DwindleConfiguration: Equatable {
    public enum NewWindowPosition: String, CaseIterable, Equatable {
        case before, after
    }

    public let newWindowFraction: Double
    public let newWindowPosition: NewWindowPosition

    public init(newWindowFraction: Double, newWindowPosition: NewWindowPosition) {
        self.newWindowFraction = newWindowFraction
        self.newWindowPosition = newWindowPosition
    }
}

public struct MasterConfiguration: Equatable {
    public enum NewWindowPosition: String, CaseIterable, Equatable {
        case primary
        case stackStart = "stack-start"
        case stackEnd = "stack-end"
    }

    public let primaryFraction: Double
    public let primaryPosition: MasterOrientation
    public let newWindowPosition: NewWindowPosition

    public init(primaryFraction: Double,
                primaryPosition: MasterOrientation,
                newWindowPosition: NewWindowPosition) {
        self.primaryFraction = primaryFraction
        self.primaryPosition = primaryPosition
        self.newWindowPosition = newWindowPosition
    }

    public func updating(
        primaryFraction: Double? = nil,
        primaryPosition: MasterOrientation? = nil,
        newWindowPosition: NewWindowPosition? = nil
    ) -> MasterConfiguration {
        MasterConfiguration(
            primaryFraction: primaryFraction ?? self.primaryFraction,
            primaryPosition: primaryPosition ?? self.primaryPosition,
            newWindowPosition: newWindowPosition ?? self.newWindowPosition
        )
    }
}

public struct FocusConfiguration: Equatable {
    public let followsPointer: Bool
    public let allowAppActivation: Bool

    public init(followsPointer: Bool, allowAppActivation: Bool) {
        self.followsPointer = followsPointer
        self.allowAppActivation = allowAppActivation
    }
}

public struct WorkspacesConfiguration: Equatable {
    public let backAndForth: Bool
    public let assignments: [WorkspaceAssignment]

    public init(backAndForth: Bool, assignments: [WorkspaceAssignment]) {
        self.backAndForth = backAndForth
        self.assignments = assignments
    }

    public func updating(
        backAndForth: Bool? = nil,
        assignments: [WorkspaceAssignment]? = nil
    ) -> WorkspacesConfiguration {
        WorkspacesConfiguration(
            backAndForth: backAndForth ?? self.backAndForth,
            assignments: assignments ?? self.assignments
        )
    }
}

public struct WorkspaceAssignment: Equatable {
    public let id: Int
    public let monitor: String

    public init(id: Int, monitor: String) {
        self.id = id
        self.monitor = monitor
    }
}

public struct UIConfiguration: Equatable {
    public let menuBar: MenuBarConfiguration
    public let focusBorder: FocusBorderConfiguration
    public let bar: NativeBarConfiguration

    public init(menuBar: MenuBarConfiguration,
                focusBorder: FocusBorderConfiguration,
                bar: NativeBarConfiguration) {
        self.menuBar = menuBar
        self.focusBorder = focusBorder
        self.bar = bar
    }

    public func updating(
        menuBar: MenuBarConfiguration? = nil,
        focusBorder: FocusBorderConfiguration? = nil,
        bar: NativeBarConfiguration? = nil
    ) -> UIConfiguration {
        UIConfiguration(
            menuBar: menuBar ?? self.menuBar,
            focusBorder: focusBorder ?? self.focusBorder,
            bar: bar ?? self.bar
        )
    }
}

public struct MenuBarConfiguration: Equatable {
    public let enabled: Bool

    public init(enabled: Bool) {
        self.enabled = enabled
    }
}

public struct FocusBorderConfiguration: Equatable {
    public let width: Double
    public let fallbackCornerRadius: Double
    public let activeColors: [ConfigurationColor]
    public let activeAngle: Double
    public let modeColors: [ConfigurationColor]

    public init(width: Double,
                fallbackCornerRadius: Double,
                activeColors: [ConfigurationColor],
                activeAngle: Double,
                modeColors: [ConfigurationColor]) {
        self.width = width
        self.fallbackCornerRadius = fallbackCornerRadius
        self.activeColors = activeColors
        self.activeAngle = activeAngle
        self.modeColors = modeColors
    }

    public func updating(
        width: Double? = nil,
        fallbackCornerRadius: Double? = nil,
        activeColors: [ConfigurationColor]? = nil,
        activeAngle: Double? = nil,
        modeColors: [ConfigurationColor]? = nil
    ) -> FocusBorderConfiguration {
        FocusBorderConfiguration(
            width: width ?? self.width,
            fallbackCornerRadius: fallbackCornerRadius ?? self.fallbackCornerRadius,
            activeColors: activeColors ?? self.activeColors,
            activeAngle: activeAngle ?? self.activeAngle,
            modeColors: modeColors ?? self.modeColors
        )
    }
}

public struct ConfigurationColor: Equatable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public var hexRGBA: String {
        func byte(_ channel: Double) -> Int {
            let clamped = min(max(channel.isFinite ? channel : 0, 0), 1)
            return Int(lround(clamped * 255))
        }
        return String(format: "#%02x%02x%02x%02x",
                      byte(red), byte(green), byte(blue), byte(alpha))
    }
}

public struct NativeBarConfiguration: Equatable {
    public let enabled: Bool
    public let position: BarPosition
    public let height: BarHeight
    public let left: [NativeBarItem]
    public let center: [NativeBarItem]
    public let right: [NativeBarItem]
    public let colors: NativeBarColors
    public let workspaceAppIcon: NativeBarWorkspaceAppIcon?
    public let weather: NativeBarWeather?
    public let plugins: [String: NativeBarPlugin]

    public init(enabled: Bool,
                position: BarPosition,
                height: BarHeight,
                left: [NativeBarItem],
                center: [NativeBarItem],
                right: [NativeBarItem],
                colors: NativeBarColors,
                workspaceAppIcon: NativeBarWorkspaceAppIcon?,
                weather: NativeBarWeather?,
                plugins: [String: NativeBarPlugin]) {
        self.enabled = enabled
        self.position = position
        self.height = height
        self.left = left
        self.center = center
        self.right = right
        self.colors = colors
        self.workspaceAppIcon = workspaceAppIcon
        self.weather = weather
        self.plugins = plugins
    }

    public var allItems: [NativeBarItem] {
        left + center + right
    }

    public var pluginIDs: [String] {
        allItems.compactMap {
            guard case .plugin(let id) = $0 else { return nil }
            return id
        }
    }

    public func contains(_ item: NativeBarItem) -> Bool {
        allItems.contains(item)
    }

    public func updating(
        enabled: Bool? = nil,
        position: BarPosition? = nil,
        height: BarHeight? = nil,
        left: [NativeBarItem]? = nil,
        center: [NativeBarItem]? = nil,
        right: [NativeBarItem]? = nil,
        colors: NativeBarColors? = nil,
        workspaceAppIcon: NativeBarWorkspaceAppIcon?? = nil,
        weather: NativeBarWeather?? = nil,
        plugins: [String: NativeBarPlugin]? = nil
    ) -> NativeBarConfiguration {
        NativeBarConfiguration(
            enabled: enabled ?? self.enabled,
            position: position ?? self.position,
            height: height ?? self.height,
            left: left ?? self.left,
            center: center ?? self.center,
            right: right ?? self.right,
            colors: colors ?? self.colors,
            workspaceAppIcon: workspaceAppIcon ?? self.workspaceAppIcon,
            weather: weather ?? self.weather,
            plugins: plugins ?? self.plugins
        )
    }
}

public enum BarHeight: Equatable {
    case automatic
    case points(Int)
}

public enum NativeBarItem: Equatable, Hashable {
    case workspaces
    case application
    case menus
    case pause
    case mode
    case layout
    case windows
    case date
    case battery
    case network
    case keyboard
    case volume
    case weather
    case plugin(String)

    public static let allBuiltins: [NativeBarItem] = [
        .menus, .workspaces, .application, .layout, .windows, .pause, .mode,
        .network, .battery, .volume, .keyboard, .weather, .date,
    ]

    public var configName: String {
        switch self {
        case .workspaces: return "workspaces"
        case .application: return "application"
        case .menus: return "menus"
        case .pause: return "pause"
        case .mode: return "mode"
        case .layout: return "layout"
        case .windows: return "windows"
        case .date: return "date"
        case .battery: return "battery"
        case .network: return "network"
        case .keyboard: return "keyboard"
        case .volume: return "volume"
        case .weather: return "weather"
        case .plugin(let id): return "plugin:\(id)"
        }
    }

    public init?(configName: String) {
        switch configName {
        case "workspaces": self = .workspaces
        case "application": self = .application
        case "menus": self = .menus
        case "pause": self = .pause
        case "mode": self = .mode
        case "layout": self = .layout
        case "windows": self = .windows
        case "date": self = .date
        case "battery": self = .battery
        case "network": self = .network
        case "keyboard": self = .keyboard
        case "volume": self = .volume
        case "weather": self = .weather
        default:
            let prefix = "plugin:"
            guard configName.hasPrefix(prefix) else { return nil }
            let id = String(configName.dropFirst(prefix.count))
            guard !id.isEmpty else { return nil }
            self = .plugin(id)
        }
    }
}

public struct NativeBarColors: Equatable {
    public let background: ConfigurationColor
    public let foreground: ConfigurationColor
    public let inactive: ConfigurationColor
    public let active: ConfigurationColor

    public init(background: ConfigurationColor,
                foreground: ConfigurationColor,
                inactive: ConfigurationColor,
                active: ConfigurationColor) {
        self.background = background
        self.foreground = foreground
        self.inactive = inactive
        self.active = active
    }
}

public struct NativeBarWorkspaceAppIcon: Equatable {
    public let opacity: Double
    public let scale: Double

    public init(opacity: Double, scale: Double) {
        self.opacity = opacity
        self.scale = scale
    }
}

public struct NativeBarWeather: Equatable {
    public let latitude: Double
    public let longitude: Double
    public let refreshMinutes: Int

    public init(latitude: Double, longitude: Double, refreshMinutes: Int) {
        self.latitude = latitude
        self.longitude = longitude
        self.refreshMinutes = refreshMinutes
    }
}

public struct NativeBarPlugin: Equatable {
    public let command: CommandSpec
    public let refreshSeconds: Int
    public let events: [String]
    public let timeoutMs: Int

    public init(command: CommandSpec,
                refreshSeconds: Int,
                events: [String],
                timeoutMs: Int) {
        self.command = command
        self.refreshSeconds = refreshSeconds
        self.events = events
        self.timeoutMs = timeoutMs
    }
}

public struct KeyboardConfiguration: Equatable {
    public let bindings: [KeyboardBinding]
    public let pointerBindings: [PointerBinding]

    public init(bindings: [KeyboardBinding], pointerBindings: [PointerBinding]) {
        self.bindings = bindings
        self.pointerBindings = pointerBindings
    }

    public var modes: Set<String> {
        Set(bindings.map(\.mode)).union(["default"])
    }
}

public struct KeyboardBinding: Equatable {
    public let mode: String
    public let chord: KeyChord
    public let edge: BindingEdge
    public let repeats: Bool
    public let action: ConfiguredAction

    public init(mode: String,
                chord: KeyChord,
                edge: BindingEdge,
                repeats: Bool,
                action: ConfiguredAction) {
        self.mode = mode
        self.chord = chord
        self.edge = edge
        self.repeats = repeats
        self.action = action
    }
}

public struct KeyChord: Equatable, Hashable {
    public let modifiers: [KeyboardModifier]
    public let key: String

    public init(modifiers: [KeyboardModifier], key: String) {
        self.modifiers = modifiers
        self.key = key
    }

    public var text: String {
        (modifiers.map(\.rawValue) + [key]).joined(separator: "+")
    }
}

public enum KeyboardModifier: String, CaseIterable, Equatable, Hashable {
    case command, option, control, shift
}

public enum BindingEdge: String, Equatable, Hashable {
    case press, release
}

public struct PointerBinding: Equatable {
    public let modifiers: [KeyboardModifier]
    public let button: PointerButton
    public let drag: PointerDrag

    public init(modifiers: [KeyboardModifier], button: PointerButton, drag: PointerDrag) {
        self.modifiers = modifiers
        self.button = button
        self.drag = drag
    }
}

public enum PointerButton: String, Equatable, Hashable {
    case left, right, middle
}

public enum PointerDrag: String, Equatable {
    case move, resize
}

public enum ConfiguredAction: Equatable {
    case window(WindowAction)
    case command(CommandSpec)
}

public enum WindowAction: Equatable {
    case close
    case quit
    case focus(Direction)
    case move(Direction)
    case swap(Direction)
    case workspace(WorkspaceTarget)
    case moveToWorkspace(WorkspaceTarget)
    case moveToWorkspaceSilent(WorkspaceTarget)
    case toggleSpecialWorkspace(String)
    case toggleFloating
    case setFloating
    case setTiled
    case fullscreen(ActionState)
    case maximize(ActionState)
    case center
    case pin
    case resize(x: Double, y: Double)
    case moveFloating(x: Double, y: Double)
    case split(SplitAction)
    case primary(PrimaryAction)
    case monitor(MonitorTarget)
    case enterMode(String)
    case raise
    case refresh
    case pause(PauseAction)
}

public enum ActionState: String, Equatable {
    case toggle, on, off
}

public enum SplitAction: String, Equatable {
    case toggle
    case horizontal
    case vertical
    case swap
}

public enum PrimaryAction: String, Equatable {
    case focus
    case swap
    case add
    case remove
}

public struct CommandSpec: Equatable {
    public enum Execution: Equatable {
        case run([String])
        case shell(String)
    }

    public let execution: Execution
    public let environment: [String: String]

    public init(execution: Execution, environment: [String: String] = [:]) {
        self.execution = execution
        self.environment = environment
    }

    public var argv: [String]? {
        guard case .run(let argv) = execution else { return nil }
        return argv
    }

    public var shell: String? {
        guard case .shell(let script) = execution else { return nil }
        return script
    }
}

public struct StartupConfiguration: Equatable {
    public let commands: [CommandSpec]

    public init(commands: [CommandSpec]) {
        self.commands = commands
    }
}

public struct WindowsConfiguration: Equatable {
    public let rules: [NativeWindowRule]

    public init(rules: [NativeWindowRule]) {
        self.rules = rules
    }
}

public struct NativeWindowRule: Equatable {
    public let match: NativeWindowMatcher
    public let floating: Bool?
    public let centered: Bool?
    public let pinned: Bool?
    public let fullscreen: Bool?
    public let size: WindowVector?
    public let position: WindowVector?
    public let workspace: WorkspaceTarget?
    public let monitor: MonitorTarget?

    public init(match: NativeWindowMatcher,
                floating: Bool? = nil,
                centered: Bool? = nil,
                pinned: Bool? = nil,
                fullscreen: Bool? = nil,
                size: WindowVector? = nil,
                position: WindowVector? = nil,
                workspace: WorkspaceTarget? = nil,
                monitor: MonitorTarget? = nil) {
        self.match = match
        self.floating = floating
        self.centered = centered
        self.pinned = pinned
        self.fullscreen = fullscreen
        self.size = size
        self.position = position
        self.workspace = workspace
        self.monitor = monitor
    }
}

public struct NativeWindowMatcher: Equatable {
    public let bundleID: String?
    public let appName: String?
    public let title: String?

    public init(bundleID: String? = nil, appName: String? = nil, title: String? = nil) {
        self.bundleID = bundleID
        self.appName = appName
        self.title = title
    }
}

public struct WindowVector: Equatable {
    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

public struct ConfigurationDiagnostic: Equatable, CustomStringConvertible {
    public let line: Int?
    public let keyPath: String?
    public let message: String

    public init(line: Int? = nil, keyPath: String? = nil, message: String) {
        self.line = line
        self.keyPath = keyPath
        self.message = message
    }

    public var description: String {
        let location = [line.map { "line \($0)" }, keyPath].compactMap { $0 }.joined(separator: ", ")
        return location.isEmpty ? message : "\(location): \(message)"
    }
}

public struct ConfigurationFailure: Error, Equatable {
    public let diagnostics: [ConfigurationDiagnostic]

    public init(_ diagnostics: [ConfigurationDiagnostic]) {
        self.diagnostics = diagnostics
    }
}
