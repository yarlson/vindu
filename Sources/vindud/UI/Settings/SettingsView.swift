import AppKit
import SwiftUI
import VinduCore
import VinduDaemonSupport

struct SettingsView: View {
    @Bindable var model: SettingsModel

    var body: some View {
        NavigationSplitView {
            List(SettingsSection.allCases, selection: $model.selection) { section in
                Label(section.title, systemImage: section.symbolName)
                    .tag(section)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 180, ideal: 205, max: 230)
        } detail: {
            VStack(spacing: 0) {
                if model.isReadOnlyConfigurationOnly {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.octagon.fill")
                            Text("Configuration file could not be loaded — Settings edits are locked to protect vindu.toml.")
                                .font(.callout.weight(.semibold))
                            Spacer()
                            Button("Open Config File") { model.openConfigFile() }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            Button("Reset to Defaults", role: .destructive) { model.resetToDefaults() }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                        ForEach(Array(model.status.rejectedDiagnostics.prefix(3).enumerated()), id: \.offset) { _, diag in
                            Text(diag.message)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .foregroundStyle(.red)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color.red.opacity(0.12))
                } else if let error = model.errorMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                        Text(error).font(.callout)
                        Spacer()
                        Button("Dismiss") { model.errorMessage = nil }
                            .buttonStyle(.borderless)
                    }
                    .foregroundStyle(.red)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color.red.opacity(0.1))
                } else if let status = model.statusMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                        Text(status).font(.callout)
                        Spacer()
                        Button("Dismiss") { model.statusMessage = nil }
                            .buttonStyle(.borderless)
                    }
                    .foregroundStyle(.green)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color.green.opacity(0.1))
                }

                Group {
                    switch model.selection {
                    case .bar:
                        BarSettingsView(model: model)
                            .disabled(model.isReadOnlyConfigurationOnly)
                    case .layout:
                        LayoutSettingsView(model: model)
                            .disabled(model.isReadOnlyConfigurationOnly)
                    case .workspaces:
                        WorkspacesSettingsView(model: model)
                            .disabled(model.isReadOnlyConfigurationOnly)
                    case .rules:
                        RulesSettingsView(model: model)
                            .disabled(model.isReadOnlyConfigurationOnly)
                    case .shortcuts:
                        ShortcutsSettingsView(model: model)
                            .disabled(model.isReadOnlyConfigurationOnly)
                    case .general:
                        GeneralSettingsView(model: model)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 780, idealWidth: 880, minHeight: 560, idealHeight: 620)
    }
}

struct LayoutSettingsView: View {
    @Bindable var model: SettingsModel

    private var layout: LayoutConfiguration { model.snapshot.layout }
    private var border: FocusBorderConfiguration { model.snapshot.ui.focusBorder }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Layout & Focus Border")
                    .font(.title2.bold())

                TilingPreviewCanvas(
                    layout: layout.kind,
                    innerGap: layout.innerGap,
                    outerGap: layout.outerGap,
                    primaryFraction: layout.master.primaryFraction,
                    primaryPosition: layout.master.primaryPosition,
                    activeColors: border.activeColors.map(\.swiftUIColor),
                    borderWidth: border.width,
                    cornerRadius: border.fallbackCornerRadius
                )
                .frame(height: 180)
                .padding(12)
                .vinduSurfaceCard()

                VStack(alignment: .leading, spacing: 14) {
                    Label("Tiling Geometry", systemImage: "rectangle.split.2x1.fill")
                        .font(.headline)

                    Picker("Default Layout", selection: Binding(
                        get: { layout.kind },
                        set: { kind in
                            withAnimation(VinduMotion.snappy) {
                                model.updateLayout {
                                    LayoutConfiguration(kind: kind, innerGap: $0.innerGap, outerGap: $0.outerGap,
                                                        dwindle: $0.dwindle, master: $0.master)
                                }
                            }
                        }
                    )) {
                        Text("Dwindle").tag(LayoutKind.dwindle)
                        Text("Master").tag(LayoutKind.master)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 240)

                    HStack(spacing: 24) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Inner Gap (\(Int(layout.innerGap)) px)").font(.caption).foregroundStyle(.secondary)
                            Slider(value: Binding(
                                get: { layout.innerGap },
                                set: { gap in
                                    model.updateLayout {
                                        LayoutConfiguration(kind: $0.kind, innerGap: gap.rounded(), outerGap: $0.outerGap,
                                                            dwindle: $0.dwindle, master: $0.master)
                                    }
                                }
                            ), in: 0...48, step: 1)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Outer Gap (\(Int(layout.outerGap)) px)").font(.caption).foregroundStyle(.secondary)
                            Slider(value: Binding(
                                get: { layout.outerGap },
                                set: { gap in
                                    model.updateLayout {
                                        LayoutConfiguration(kind: $0.kind, innerGap: $0.innerGap, outerGap: gap.rounded(),
                                                            dwindle: $0.dwindle, master: $0.master)
                                    }
                                }
                            ), in: 0...64, step: 1)
                        }
                    }

                    if layout.kind == .master {
                        Divider()
                        HStack(spacing: 24) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Primary Width (\(Int(layout.master.primaryFraction * 100))%)")
                                    .font(.caption).foregroundStyle(.secondary)
                                Slider(value: Binding(
                                    get: { layout.master.primaryFraction },
                                    set: { frac in
                                        model.updateLayout {
                                            LayoutConfiguration(
                                                kind: $0.kind, innerGap: $0.innerGap, outerGap: $0.outerGap,
                                                dwindle: $0.dwindle,
                                                master: MasterConfiguration(primaryFraction: frac,
                                                                            primaryPosition: $0.master.primaryPosition,
                                                                            newWindowPosition: $0.master.newWindowPosition)
                                            )
                                        }
                                    }
                                ), in: 0.25...0.75, step: 0.05)
                            }
                            Picker("Primary Side", selection: Binding(
                                get: { layout.master.primaryPosition },
                                set: { pos in
                                    model.updateLayout {
                                        LayoutConfiguration(
                                            kind: $0.kind, innerGap: $0.innerGap, outerGap: $0.outerGap,
                                            dwindle: $0.dwindle,
                                            master: MasterConfiguration(primaryFraction: $0.master.primaryFraction,
                                                                        primaryPosition: pos,
                                                                        newWindowPosition: $0.master.newWindowPosition)
                                        )
                                    }
                                }
                            )) {
                                Text("Left").tag(MasterOrientation.left)
                                Text("Right").tag(MasterOrientation.right)
                                Text("Top").tag(MasterOrientation.top)
                                Text("Bottom").tag(MasterOrientation.bottom)
                                Text("Center").tag(MasterOrientation.center)
                            }
                            .frame(width: 180)
                        }
                    }
                }
                .padding(16)
                .vinduSurfaceCard()

                VStack(alignment: .leading, spacing: 14) {
                    Label("Focus Border", systemImage: "square.dashed")
                        .font(.headline)

                    HStack(spacing: 24) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Width (\(Int(border.width)) px)").font(.caption).foregroundStyle(.secondary)
                            Slider(value: Binding(
                                get: { border.width },
                                set: { width in
                                    model.updateFocusBorder {
                                        FocusBorderConfiguration(width: width.rounded(),
                                                                 fallbackCornerRadius: $0.fallbackCornerRadius,
                                                                 activeColors: $0.activeColors,
                                                                 activeAngle: $0.activeAngle,
                                                                 modeColors: $0.modeColors)
                                    }
                                }
                            ), in: 0...10, step: 1)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Gradient Angle (\(Int(border.activeAngle))°)").font(.caption).foregroundStyle(.secondary)
                            Slider(value: Binding(
                                get: { border.activeAngle },
                                set: { angle in
                                    model.updateFocusBorder {
                                        FocusBorderConfiguration(width: $0.width,
                                                                 fallbackCornerRadius: $0.fallbackCornerRadius,
                                                                 activeColors: $0.activeColors,
                                                                 activeAngle: min(angle.rounded(), 359),
                                                                 modeColors: $0.modeColors)
                                    }
                                }
                            ), in: 0...355, step: 5)
                        }
                    }

                    HStack(spacing: 18) {
                        if let first = border.activeColors.first {
                            ColorPicker("Active Start", selection: Binding(
                                get: { first.swiftUIColor },
                                set: { next in
                                    model.updateFocusBorder { current in
                                        var colors = current.activeColors
                                        colors[0] = ConfigurationColor(nsColor: NSColor(next))
                                        return FocusBorderConfiguration(width: current.width,
                                                                        fallbackCornerRadius: current.fallbackCornerRadius,
                                                                        activeColors: colors,
                                                                        activeAngle: current.activeAngle,
                                                                        modeColors: current.modeColors)
                                    }
                                }
                            ), supportsOpacity: true)
                        }
                        if border.activeColors.count > 1 {
                            ColorPicker("Active End", selection: Binding(
                                get: { border.activeColors[1].swiftUIColor },
                                set: { next in
                                    model.updateFocusBorder { current in
                                        var colors = current.activeColors
                                        guard colors.indices.contains(1) else { return current }
                                        colors[1] = ConfigurationColor(nsColor: NSColor(next))
                                        return FocusBorderConfiguration(width: current.width,
                                                                        fallbackCornerRadius: current.fallbackCornerRadius,
                                                                        activeColors: colors,
                                                                        activeAngle: current.activeAngle,
                                                                        modeColors: current.modeColors)
                                    }
                                }
                            ), supportsOpacity: true)
                        }
                        if let modeColor = border.modeColors.first {
                            ColorPicker("Mode Color", selection: Binding(
                                get: { modeColor.swiftUIColor },
                                set: { next in
                                    model.updateFocusBorder { current in
                                        var colors = current.modeColors
                                        if colors.isEmpty {
                                            colors = [ConfigurationColor(nsColor: NSColor(next))]
                                        } else {
                                            colors[0] = ConfigurationColor(nsColor: NSColor(next))
                                        }
                                        return FocusBorderConfiguration(width: current.width,
                                                                        fallbackCornerRadius: current.fallbackCornerRadius,
                                                                        activeColors: current.activeColors,
                                                                        activeAngle: current.activeAngle,
                                                                        modeColors: colors)
                                    }
                                }
                            ), supportsOpacity: true)
                        }
                    }
                }
                .padding(16)
                .vinduSurfaceCard()
            }
            .padding(22)
        }
    }
}

struct WorkspacesSettingsView: View {
    @Bindable var model: SettingsModel
    @State private var targetedMonitor: String?
    @State private var customMonitorName = ""
    @State private var customWorkspaceID = 1

    private var displayNames: [String] {
        var names = model.connectedMonitors
        for assignment in model.snapshot.workspaces.assignments where !names.contains(assignment.monitor) {
            names.append(assignment.monitor)
        }
        return names.isEmpty ? ["Built-in Retina Display"] : names
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Workspaces & Displays")
                    .font(.title2.bold())

                VStack(alignment: .leading, spacing: 10) {
                    VinduToggleRow(
                        title: "Back-and-Forth Switching",
                        subtitle: "Reselecting the active workspace returns to the previous workspace.",
                        isOn: Binding(
                            get: { model.snapshot.workspaces.backAndForth },
                            set: { model.setBackAndForth($0) }
                        )
                    )
                }
                .padding(16)
                .vinduSurfaceCard()

                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Label("Drag Workspaces onto Displays", systemImage: "display.2")
                            .font(.headline)
                        Spacer()
                        Text("Drag a workspace badge onto any display card")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 8) {
                        ForEach(1...9, id: \.self) { id in
                            let assigned = model.snapshot.workspaces.assignments.contains { $0.id == id }
                            Text("\(id)")
                                .font(.callout.weight(.semibold))
                                .frame(width: 34, height: 30)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(assigned ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.08))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(assigned ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: 1)
                                )
                                .draggable(DraggedWorkspace(workspaceID: id))
                        }
                    }

                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 12)], spacing: 12) {
                        ForEach(displayNames, id: \.self) { monitor in
                            displayCard(monitor)
                        }
                    }

                    Divider()

                    HStack(spacing: 10) {
                        Stepper("Workspace \(customWorkspaceID)", value: $customWorkspaceID, in: 1...20)
                            .fixedSize()
                        TextField("Display name or substring (e.g. Studio Display)", text: $customMonitorName)
                            .textFieldStyle(.roundedBorder)
                        Button("Assign") {
                            withAnimation(VinduMotion.snappy) {
                                model.assignWorkspace(customWorkspaceID, toMonitor: customMonitorName)
                                customMonitorName = ""
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(customMonitorName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding(16)
                .vinduSurfaceCard()
            }
            .padding(22)
        }
    }

    private func displayCard(_ monitor: String) -> some View {
        let assigned = model.snapshot.workspaces.assignments.filter { $0.monitor == monitor }
        let targeted = targetedMonitor == monitor
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "display")
                    .foregroundStyle(.tint)
                Text(monitor)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer()
            }

            if assigned.isEmpty {
                Text("Drop workspace here")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 34)
            } else {
                FlowWrap(spacing: 6) {
                    ForEach(assigned, id: \.id) { assignment in
                        HStack(spacing: 4) {
                            Text("\(assignment.id)")
                                .font(.caption.weight(.bold))
                            Button {
                                withAnimation(VinduMotion.snappy) {
                                    model.removeWorkspaceAssignment(assignment.id)
                                }
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 8, weight: .bold))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.accentColor.opacity(0.22), in: Capsule())
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(targeted ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(targeted ? Color.accentColor : Color.primary.opacity(0.1), lineWidth: targeted ? 2 : 1)
        )
        .dropDestination(for: DraggedWorkspace.self) { dropped, _ in
            withAnimation(VinduMotion.snappy) {
                for token in dropped {
                    model.assignWorkspace(token.workspaceID, toMonitor: monitor)
                }
            }
            return !dropped.isEmpty
        } isTargeted: { isTargeting in
            withAnimation(VinduMotion.smooth) {
                targetedMonitor = isTargeting ? monitor : (targetedMonitor == monitor ? nil : targetedMonitor)
            }
        }
    }
}

struct RulesSettingsView: View {
    @Bindable var model: SettingsModel
    @State private var showingAddSheet = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Window Rules")
                        .font(.title2.bold())
                    Text("Drag rows to reorder precedence. Later matching rules override earlier fields.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    showingAddSheet = true
                } label: {
                    Label("Add Rule", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 22)
            .padding(.top, 22)

            if model.snapshot.windows.rules.isEmpty {
                ContentUnavailableView(
                    "No Window Rules",
                    systemImage: "slider.horizontal.below.square.filled.and.square",
                    description: Text("Add rules to float System Settings, pin Picture-in-Picture, or assign apps to workspaces.")
                )
            } else {
                let rows = indexedRuleRows(model.snapshot.windows.rules)
                List {
                    ForEach(rows) { row in
                        HStack(spacing: 12) {
                            Image(systemName: "line.3.horizontal")
                                .foregroundStyle(.tertiary)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(ruleMatcherTitle(row.rule.match))
                                    .font(.headline)
                                HStack(spacing: 6) {
                                    if row.rule.floating == true { badge("Floating") }
                                    if row.rule.floating == false { badge("Tiled") }
                                    if row.rule.centered == true { badge("Centered") }
                                    if row.rule.pinned == true { badge("Pinned") }
                                    if row.rule.fullscreen == true { badge("Fullscreen") }
                                    if let ws = row.rule.workspace { badge("WS \(ws.text)") }
                                    if let mon = row.rule.monitor { badge("Display \(mon.configText)") }
                                }
                            }
                            Spacer()
                            Button(role: .destructive) {
                                withAnimation(VinduMotion.snappy) {
                                    model.removeWindowRule(at: row.index)
                                }
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                        .padding(.vertical, 4)
                    }
                    .onMove { source, destination in
                        model.moveWindowRules(from: source, to: destination)
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
            }
        }
        .sheet(isPresented: $showingAddSheet) {
            AddRuleSheet(runningApps: model.runningApps) { rule in
                model.addWindowRule(rule)
            }
        }
    }

    private struct RuleRow: Identifiable {
        let id: String
        let index: Int
        let rule: NativeWindowRule
    }

    private func indexedRuleRows(_ rules: [NativeWindowRule]) -> [RuleRow] {
        var counts: [String: Int] = [:]
        return rules.enumerated().map { index, rule in
            let key = "\(rule.match.bundleID ?? "")|\(rule.match.appName ?? "")|\(rule.match.title ?? "")"
            let occurrence = counts[key, default: 0]
            counts[key] = occurrence + 1
            return RuleRow(id: "\(key)#\(occurrence)", index: index, rule: rule)
        }
    }

    private func ruleMatcherTitle(_ match: NativeWindowMatcher) -> String {
        [
            match.bundleID.map { "Bundle: \($0)" },
            match.appName.map { "App: \($0)" },
            match.title.map { "Title: \($0)" },
        ].compactMap { $0 }.joined(separator: " · ")
    }

    private func badge(_ text: String) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Color.accentColor.opacity(0.16), in: Capsule())
    }
}

private struct AddRuleSheet: View {
    let runningApps: [RunningAppSummary]
    let onSave: (NativeWindowRule) -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var bundleID = ""
    @State private var appName = ""
    @State private var title = ""
    @State private var floating = true
    @State private var centered = false
    @State private var pinned = false
    @State private var validationError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("New Window Rule")
                .font(.title3.bold())

            if !runningApps.isEmpty {
                Menu("Fill from Running App…") {
                    ForEach(runningApps) { app in
                        Button("\(app.name) (\(app.bundleID))") {
                            bundleID = app.bundleID
                            appName = ""
                        }
                    }
                }
            }

            Form {
                TextField("Bundle ID (exact)", text: $bundleID)
                TextField("App Name (regex)", text: $appName)
                TextField("Title (regex)", text: $title)
                Toggle("Floating", isOn: $floating)
                Toggle("Centered", isOn: $centered)
                Toggle("Pinned", isOn: $pinned)
            }
            .formStyle(.grouped)

            if let validationError {
                Label(validationError, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Add Rule") {
                    validationError = nil
                    if !appName.isEmpty, (try? NSRegularExpression(pattern: appName)) == nil {
                        validationError = "App Name is not a valid regular expression."
                        return
                    }
                    if !title.isEmpty, (try? NSRegularExpression(pattern: title)) == nil {
                        validationError = "Title is not a valid regular expression."
                        return
                    }
                    let rule = NativeWindowRule(
                        match: NativeWindowMatcher(
                            bundleID: bundleID.isEmpty ? nil : bundleID,
                            appName: appName.isEmpty ? nil : appName,
                            title: title.isEmpty ? nil : title
                        ),
                        floating: floating || centered || pinned ? true : false,
                        centered: centered ? true : nil,
                        pinned: pinned ? true : nil
                    )
                    if onSave(rule) {
                        dismiss()
                    } else {
                        validationError = "Could not save window rule."
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(bundleID.isEmpty && appName.isEmpty && title.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}

struct ShortcutsSettingsView: View {
    @Bindable var model: SettingsModel
    @State private var query = ""

    private var filteredBindings: [KeyboardBinding] {
        let all = model.snapshot.keyboard.bindings
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return all }
        let needle = query.lowercased()
        return all.filter {
            $0.chord.text.lowercased().contains(needle)
                || $0.mode.lowercased().contains(needle)
                || String(describing: $0.action).lowercased().contains(needle)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Shortcuts & Focus")
                        .font(.title2.bold())
                    Text("Focus behavior and active keyboard chords from vindu.toml.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Edit in vindu.toml…") {
                    model.openConfigFile()
                }
                .buttonStyle(.bordered)
            }

            VStack(alignment: .leading, spacing: 10) {
                VinduToggleRow(
                    title: "Focus Follows Pointer",
                    subtitle: "Moves window focus under the pointer as you move the mouse.",
                    isOn: Binding(
                        get: { model.snapshot.focus.followsPointer },
                        set: { model.updateFocus(followsPointer: $0) }
                    )
                )
                Divider()
                VinduToggleRow(
                    title: "Allow Off-Workspace App Activation",
                    subtitle: "Lets activating an app on another workspace switch to that workspace.",
                    isOn: Binding(
                        get: { model.snapshot.focus.allowAppActivation },
                        set: { model.updateFocus(allowAppActivation: $0) }
                    )
                )
            }
            .padding(14)
            .vinduSurfaceCard()

            TextField("Filter bindings by chord, mode, or action…", text: $query)
                .textFieldStyle(.roundedBorder)

            List(Array(filteredBindings.enumerated()), id: \.offset) { _, binding in
                HStack {
                    if binding.mode != "default" {
                        Text(binding.mode)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(0.2), in: Capsule())
                    }
                    Text(binding.chord.text)
                        .font(.system(.callout, design: .monospaced).weight(.semibold))
                        .frame(width: 190, alignment: .leading)
                    Text(describeAction(binding.action))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .padding(22)
    }

    private func describeAction(_ action: ConfiguredAction) -> String {
        switch action {
        case .command(let spec):
            switch spec.execution {
            case .run(let argv): return "run " + argv.joined(separator: " ")
            case .shell(let script): return "shell " + script
            }
        case .window(let windowAction):
            return String(describing: windowAction)
        }
    }
}

struct GeneralSettingsView: View {
    @Bindable var model: SettingsModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("General & System")
                    .font(.title2.bold())

                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label("Accessibility Permission",
                              systemImage: model.accessibilityGranted ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                            .foregroundStyle(model.accessibilityGranted ? .green : .orange)
                            .font(.headline)
                        Spacer()
                        Button("Open Settings") { model.openAccessibilitySettings() }
                        Button("Setup Assistant…") { model.openOnboarding() }
                    }

                    Divider()

                    HStack(alignment: .center, spacing: 12) {
                        VinduToggleRow(
                            title: "Start Vindu at Login",
                            subtitle: "Uses native macOS Login Items (SMAppService).",
                            isOn: Binding(
                                get: { model.loginItemStatus == .enabled },
                                set: { model.setLoginItemEnabled($0) }
                            ),
                            disabled: model.loginItemStatus == .unavailable
                        )

                        if model.loginItemStatus == .requiresApproval {
                            Button("Approve in System Settings…") {
                                model.openLoginItemsSettings()
                            }
                        }
                    }

                    Divider()

                    VinduToggleRow(
                        title: "Show Menu Bar Icon",
                        subtitle: "Displays Vindu's status icon in the macOS menu bar.",
                        isOn: Binding(
                            get: { model.snapshot.ui.menuBar.enabled },
                            set: { model.setMenuBarEnabled($0) }
                        )
                    )

                    if !model.legacyAgents.isEmpty {
                        Divider()
                        HStack {
                            Label("Legacy LaunchAgents found: \(model.legacyAgents.map(\.label).joined(separator: ", "))",
                                  systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                            Spacer()
                            Button("Stop & Remove") {
                                model.removeLegacyAgents()
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                }
                .padding(16)
                .vinduSurfaceCard()

                VStack(alignment: .leading, spacing: 12) {
                    Label("macOS Menu Bar & Dock", systemImage: "menubar.dock.rectangle")
                        .font(.headline)

                    VinduToggleRow(
                        title: "Auto-Hide macOS Menu Bar",
                        subtitle: "Hides the system menu bar immediately across displays.",
                        isOn: Binding(
                            get: { model.systemMenuBarAutoHidden },
                            set: { model.setSystemMenuBarAutoHidden($0) }
                        )
                    )

                    Divider()

                    VinduToggleRow(
                        title: "Auto-Hide macOS Dock",
                        subtitle: "Automatically hides the Dock (restarts Dock to apply).",
                        isOn: Binding(
                            get: { model.dockAutoHidden },
                            set: { model.setDockAutoHidden($0) }
                        )
                    )
                }
                .padding(16)
                .vinduSurfaceCard()

                VStack(alignment: .leading, spacing: 12) {
                    Label("Command-Line Tool (`vinductl`)", systemImage: "terminal.fill")
                        .font(.headline)
                    HStack {
                        Text(cliDescription)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Spacer()
                        switch model.cliStatus {
                        case .installed:
                            Button("Remove Symlink") { model.uninstallCLISymlink() }
                        case .notInstalled, .pointsElsewhere:
                            Button("Install Symlink") { model.installCLISymlink() }
                                .buttonStyle(.borderedProminent)
                        case .occupiedByRegularFile, .bundledCLIUnavailable:
                            EmptyView()
                        }
                    }
                }
                .padding(16)
                .vinduSurfaceCard()

                VStack(alignment: .leading, spacing: 12) {
                    Label("Configuration File", systemImage: "doc.text.fill")
                        .font(.headline)
                    Text(model.configPath)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)

                    HStack(spacing: 10) {
                        Button("Open in Editor") { model.openConfigFile() }
                        Button("Reveal in Finder") { model.revealConfigFile() }
                        Spacer()
                        Button("Reset to Defaults", role: .destructive) { model.resetToDefaults() }
                    }

                    if !model.status.runtimeWarnings.isEmpty {
                        Divider()
                        ForEach(Array(model.status.runtimeWarnings.enumerated()), id: \.offset) { _, warning in
                            Label(warning.message, systemImage: "exclamationmark.triangle")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                }
                .padding(16)
                .vinduSurfaceCard()
            }
            .padding(22)
        }
    }

    private var cliDescription: String {
        switch model.cliStatus {
        case .installed(let linkPath, _):
            return "Linked at \(linkPath)"
        case .notInstalled(let linkPath):
            return "Not linked. Install a symlink at \(linkPath)."
        case .pointsElsewhere(let linkPath, let target):
            return "\(linkPath) currently points to \(target)."
        case .occupiedByRegularFile(let linkPath):
            return "\(linkPath) is managed externally (regular file)."
        case .bundledCLIUnavailable:
            return "Bundled vinductl is available inside Vindu.app."
        }
    }
}

@MainActor
final class SettingsWindowController {
    private let presentation: WindowPresentationController
    private var window: NSWindow?
    private weak var hostedModel: SettingsModel?

    init(presentation: WindowPresentationController) {
        self.presentation = presentation
    }

    func show(model: SettingsModel) {
        if let existing = window {
            if hostedModel !== model {
                existing.contentViewController = NSHostingController(rootView: SettingsView(model: model))
                hostedModel = model
            }
            presentation.present(existing)
            return
        }

        let host = NSHostingController(rootView: SettingsView(model: model))
        let window = NSWindow(contentViewController: host)
        window.title = "Vindu Settings"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.isReleasedWhenClosed = false
        window.center()
        self.window = window
        self.hostedModel = model
        presentation.present(window)
    }
}
