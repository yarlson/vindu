import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VinduCore

struct BarSettingsView: View {
    @Bindable var model: SettingsModel
    @State private var draggedItem: NativeBarItem?
    @State private var dropHighlight: BarDropHighlight?
    @State private var lastReorderAt: Date = .distantPast
    @State private var dragEndMonitor: Any?

    private var bar: NativeBarConfiguration { model.snapshot.ui.bar }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerSection
                dragDropDesignerCard
                appearanceCard
                workspaceIconCard
                systemChromeCard
                if let weather = bar.weather {
                    weatherCard(weather)
                }
            }
            .padding(22)
        }
        .onChange(of: draggedItem) { _, active in
            if active != nil {
                installDragEndMonitorIfNeeded()
            } else {
                removeDragEndMonitor()
            }
        }
        .onDisappear {
            finishDragSession()
            removeDragEndMonitor()
        }
    }

    private func installDragEndMonitorIfNeeded() {
        guard dragEndMonitor == nil else { return }
        dragEndMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .keyDown]) { event in
            if draggedItem != nil {
                finishDragSession()
            }
            return event
        }
    }

    private func removeDragEndMonitor() {
        if let monitor = dragEndMonitor {
            NSEvent.removeMonitor(monitor)
            dragEndMonitor = nil
        }
    }

    private func finishDragSession() {
        draggedItem = nil
        dropHighlight = nil
        model.commitPendingBarReorder()
    }

    private var headerSection: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("Desktop Bar")
                    .font(.title2.bold())
                Text("Drag items between Left, Center, and Right zones to arrange your bar live.")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("Enabled", isOn: Binding(
                get: { bar.enabled },
                set: { enabled in
                    model.updateBar { $0.updating(enabled: enabled) }
                }
            ))
            .toggleStyle(.switch)
        }
    }

    private var dragDropDesignerCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Zone Layout", systemImage: "hand.draw.fill")
                    .font(.headline)
                Spacer()
                Text("Drag pills to reorder or move between zones")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            // Live 3-zone bar canvas (equal-height columns aligned to top)
            HStack(alignment: .top, spacing: 10) {
                zoneContainer(.left)
                zoneContainer(.center)
                zoneContainer(.right)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(10)
            .background(bar.colors.background.swiftUIColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
            )

            // Available items dock (also drop target to remove from bar)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Available Items")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("Drop here to remove from bar")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if model.availableBarItems.isEmpty {
                    Text("All built-in items are placed on your bar.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 10)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 108), spacing: 8)], spacing: 8) {
                        ForEach(model.availableBarItems, id: \.self) { item in
                            barPill(item, placed: false)
                        }
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(dropHighlight == .dock ? Color.red.opacity(0.12) : Color.primary.opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(dropHighlight == .dock ? Color.red.opacity(0.6) : Color.primary.opacity(0.08),
                                  style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            )
            .onDrop(
                of: [.plainText],
                delegate: BarItemDropDelegate(
                    target: .dock,
                    model: model,
                    draggedItem: $draggedItem,
                    dropHighlight: $dropHighlight,
                    lastReorderAt: $lastReorderAt
                )
            )
        }
        .padding(16)
        .vinduSurfaceCard()
    }

    private func zoneContainer(_ zone: BarZone) -> some View {
        let items = model.barItems(in: zone)
        let isTargeted = dropHighlight == .zone(zone)
        return VStack(alignment: .leading, spacing: 6) {
            Text(zone.title.uppercased())
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundStyle(bar.colors.inactive.swiftUIColor)

            if items.isEmpty {
                Text("Drop items here")
                    .font(.caption2)
                    .foregroundStyle(bar.colors.inactive.swiftUIColor.opacity(0.8))
                    .frame(maxWidth: .infinity, minHeight: 34, alignment: .center)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(items, id: \.self) { item in
                        barPill(item, placed: true)
                            .onDrop(
                                of: [.plainText],
                                delegate: BarItemDropDelegate(
                                    target: .pill(zone: zone, item: item),
                                    model: model,
                                    draggedItem: $draggedItem,
                                    dropHighlight: $dropHighlight,
                                    lastReorderAt: $lastReorderAt
                                )
                            )
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(8)
        .frame(maxWidth: .infinity, minHeight: 84, maxHeight: .infinity, alignment: .topLeading)
        .contentShape(Rectangle())
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isTargeted ? bar.colors.active.swiftUIColor.opacity(0.22) : Color.white.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isTargeted ? bar.colors.active.swiftUIColor : Color.white.opacity(0.1), lineWidth: isTargeted ? 1.5 : 1)
        )
        .onDrop(
            of: [.plainText],
            delegate: BarItemDropDelegate(
                target: .zone(zone),
                model: model,
                draggedItem: $draggedItem,
                dropHighlight: $dropHighlight,
                lastReorderAt: $lastReorderAt
            )
        )
    }

    private func barPill(_ item: NativeBarItem, placed: Bool) -> some View {
        let isDragged = draggedItem == item
        return HStack(spacing: 6) {
            if placed {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(bar.colors.foreground.swiftUIColor.opacity(0.45))
            }
            Image(systemName: item.symbolName)
                .font(.caption2.weight(.semibold))
            Text(item.displayTitle)
                .font(.caption.weight(.medium))
                .lineLimit(1)
            if placed {
                Spacer(minLength: 4)
                Button {
                    withAnimation(VinduMotion.snappy) {
                        model.removeBarItem(item)
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                        .padding(3)
                        .opacity(0.7)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .frame(maxWidth: placed ? .infinity : nil, alignment: .leading)
        .foregroundStyle(placed ? bar.colors.foreground.swiftUIColor : Color.primary)
        .background(
            Capsule()
                .fill(placed ? bar.colors.active.swiftUIColor.opacity(0.26) : Color.primary.opacity(0.08))
        )
        .overlay(
            Capsule()
                .strokeBorder(
                    isDragged
                        ? bar.colors.active.swiftUIColor
                        : (placed ? bar.colors.active.swiftUIColor.opacity(0.45) : Color.primary.opacity(0.12)),
                    style: isDragged ? StrokeStyle(lineWidth: 1.5, dash: [4, 3]) : StrokeStyle(lineWidth: 1)
                )
        )
        .opacity(isDragged ? 0.35 : 1.0)
        .contentShape(Capsule())
        .onDrag {
            draggedItem = item
            return NSItemProvider(object: item.configName as NSString)
        } preview: {
            HStack(spacing: 6) {
                Image(systemName: item.symbolName)
                    .font(.caption2.weight(.semibold))
                Text(item.displayTitle)
                    .font(.caption.weight(.semibold))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .foregroundStyle(bar.colors.foreground.swiftUIColor)
            .background(bar.colors.active.swiftUIColor.opacity(0.85), in: Capsule())
        }
    }

    private var appearanceCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Placement & Colors", systemImage: "paintbrush.fill")
                .font(.headline)

            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
                GridRow {
                    Text("Position")
                        .foregroundStyle(.secondary)
                    Picker("", selection: Binding(
                        get: { bar.position },
                        set: { position in
                            model.updateBar { $0.updating(position: position) }
                        }
                    )) {
                        Text("Top").tag(BarPosition.top)
                        Text("Bottom").tag(BarPosition.bottom)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 180)
                }

                GridRow {
                    Text("Height")
                        .foregroundStyle(.secondary)
                    HStack(spacing: 12) {
                        Toggle("Auto", isOn: Binding(
                            get: { bar.height == .automatic },
                            set: { isAuto in
                                model.updateBar {
                                    $0.updating(height: isAuto ? .automatic : .points(30))
                                }
                            }
                        ))
                        if case .points(let pts) = bar.height {
                            Stepper("\(pts) pt", value: Binding(
                                get: { pts },
                                set: { next in
                                    model.updateBar {
                                        $0.updating(height: .points(min(max(next, 16), 96)))
                                    }
                                }
                            ), in: 16...96)
                        }
                    }
                }
            }

            Divider()

            HStack(spacing: 18) {
                barColorPicker("Background", color: bar.colors.background) { next in
                    updateBarColors(background: next)
                }
                barColorPicker("Foreground", color: bar.colors.foreground) { next in
                    updateBarColors(foreground: next)
                }
                barColorPicker("Inactive", color: bar.colors.inactive) { next in
                    updateBarColors(inactive: next)
                }
                barColorPicker("Active", color: bar.colors.active) { next in
                    updateBarColors(active: next)
                }
            }
        }
        .padding(16)
        .vinduSurfaceCard()
    }

    private func barColorPicker(_ title: String,
                                color: ConfigurationColor,
                                onChange: @escaping (ConfigurationColor) -> Void) -> some View {
        ColorPicker(title, selection: Binding(
            get: { color.swiftUIColor },
            set: { next in
                onChange(ConfigurationColor(nsColor: NSColor(next)))
            }
        ), supportsOpacity: true)
    }

    private func updateBarColors(background: ConfigurationColor? = nil,
                                 foreground: ConfigurationColor? = nil,
                                 inactive: ConfigurationColor? = nil,
                                 active: ConfigurationColor? = nil) {
        model.updateBar { current in
            current.updating(colors: NativeBarColors(
                background: background ?? current.colors.background,
                foreground: foreground ?? current.colors.foreground,
                inactive: inactive ?? current.colors.inactive,
                active: active ?? current.colors.active
            ))
        }
    }

    private var workspaceIconCard: some View {
        let icon = bar.workspaceAppIcon
        return VStack(alignment: .leading, spacing: 12) {
            VinduToggleRow(
                title: "Workspace Pill App Icons",
                subtitle: "Draw each workspace's representative app icon behind its pill label.",
                isOn: Binding(
                    get: { icon != nil },
                    set: { enabled in
                        let next = enabled ? NativeBarWorkspaceAppIcon(opacity: 0.35, scale: 1.0) : nil
                        model.updateBar { $0.updating(workspaceAppIcon: .some(next)) }
                    }
                )
            )

            if let icon {
                HStack(spacing: 20) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Opacity (\(Int(icon.opacity * 100))%)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Slider(value: Binding(
                            get: { icon.opacity },
                            set: { next in
                                updateWorkspaceIcon(opacity: next, scale: icon.scale)
                            }
                        ), in: 0.05...1.0, step: 0.05)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Scale (\(Int(icon.scale * 100))%)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Slider(value: Binding(
                            get: { icon.scale },
                            set: { next in
                                updateWorkspaceIcon(opacity: icon.opacity, scale: next)
                            }
                        ), in: 0.5...1.0, step: 0.05)
                    }
                }
            }
        }
        .padding(16)
        .vinduSurfaceCard()
    }

    private func updateWorkspaceIcon(opacity: Double, scale: Double) {
        let next = NativeBarWorkspaceAppIcon(opacity: opacity, scale: scale)
        model.updateBar { $0.updating(workspaceAppIcon: .some(next)) }
    }

    private var systemChromeCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("macOS Menu Bar & Dock", systemImage: "menubar.dock.rectangle")
                .font(.headline)

            VinduToggleRow(
                title: "Auto-Hide macOS Menu Bar",
                subtitle: "Hides the system menu bar so Vindu's top desktop bar sits cleanly at the display edge.",
                isOn: Binding(
                    get: { model.systemMenuBarAutoHidden },
                    set: { model.setSystemMenuBarAutoHidden($0) }
                )
            )

            Divider()

            VinduToggleRow(
                title: "Auto-Hide macOS Dock",
                subtitle: "Automatically hides the Dock for full-height tiling (restarts Dock to apply).",
                isOn: Binding(
                    get: { model.dockAutoHidden },
                    set: { model.setDockAutoHidden($0) }
                )
            )
        }
        .padding(16)
        .vinduSurfaceCard()
    }

    private func weatherCard(_ weather: NativeBarWeather) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Weather Coordinates (Open-Meteo)", systemImage: "cloud.sun.fill")
                .font(.headline)
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Latitude").font(.caption).foregroundStyle(.secondary)
                    TextField("37.7749", value: Binding(
                        get: { weather.latitude },
                        set: { updateWeather(lat: $0, lon: weather.longitude, refresh: weather.refreshMinutes) }
                    ), format: .number)
                    .textFieldStyle(.roundedBorder)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Longitude").font(.caption).foregroundStyle(.secondary)
                    TextField("-122.4194", value: Binding(
                        get: { weather.longitude },
                        set: { updateWeather(lat: weather.latitude, lon: $0, refresh: weather.refreshMinutes) }
                    ), format: .number)
                    .textFieldStyle(.roundedBorder)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Refresh").font(.caption).foregroundStyle(.secondary)
                    Stepper("\(weather.refreshMinutes)m", value: Binding(
                        get: { weather.refreshMinutes },
                        set: { updateWeather(lat: weather.latitude, lon: weather.longitude, refresh: $0) }
                    ), in: 5...180, step: 5)
                }
            }
        }
        .padding(16)
        .vinduSurfaceCard()
    }

    private func updateWeather(lat: Double, lon: Double, refresh: Int) {
        let next = NativeBarWeather(latitude: min(max(lat, -90), 90),
                                    longitude: min(max(lon, -180), 180),
                                    refreshMinutes: min(max(refresh, 5), 180))
        model.updateBar { $0.updating(weather: .some(next)) }
    }
}

private enum BarDropHighlight: Equatable {
    case zone(BarZone)
    case dock
}

private struct BarItemDropDelegate: DropDelegate {
    enum Target {
        case pill(zone: BarZone, item: NativeBarItem)
        case zone(BarZone)
        case dock

        var highlight: BarDropHighlight {
            switch self {
            case .pill(let zone, _), .zone(let zone): return .zone(zone)
            case .dock: return .dock
            }
        }
    }

    let target: Target
    let model: SettingsModel
    @Binding var draggedItem: NativeBarItem?
    @Binding var dropHighlight: BarDropHighlight?
    @Binding var lastReorderAt: Date

    private static let swapCooldown: TimeInterval = 0.06

    func validateDrop(info: DropInfo) -> Bool {
        draggedItem != nil || info.hasItemsConforming(to: [.plainText])
    }

    func dropEntered(info: DropInfo) {
        switch target {
        case .pill:
            dropHighlight = target.highlight
            applyHoverReorderIfReady()
        case .zone(let zone):
            dropHighlight = .zone(zone)
            if let dragged = draggedItem, !model.barItems(in: zone).contains(dragged) {
                lastReorderAt = Date()
                withAnimation(VinduMotion.snappy) {
                    model.reorderBarItem(dragged, to: zone, over: nil, persist: false)
                }
            }
        case .dock:
            withAnimation(VinduMotion.smooth) {
                dropHighlight = .dock
            }
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        switch target {
        case .pill:
            dropHighlight = target.highlight
            applyHoverReorderIfReady()
        case .zone(let zone):
            dropHighlight = .zone(zone)
        case .dock:
            break
        }
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        switch target {
        case .pill:
            break
        case .zone(let zone):
            if dropHighlight == .zone(zone) {
                dropHighlight = nil
            }
        case .dock:
            withAnimation(VinduMotion.smooth) {
                if dropHighlight == .dock {
                    dropHighlight = nil
                }
            }
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        if let dragged = draggedItem {
            applyFinalDrop(dragged, fromActiveDrag: true)
            draggedItem = nil
            dropHighlight = nil
            return true
        }
        return loadDroppedBarItem(from: info) { item in
            applyFinalDrop(item, fromActiveDrag: false)
            dropHighlight = nil
        }
    }

    private func applyFinalDrop(_ item: NativeBarItem, fromActiveDrag: Bool) {
        switch target {
        case .pill(let zone, let targetItem):
            if !fromActiveDrag || item != targetItem {
                withAnimation(VinduMotion.snappy) {
                    model.reorderBarItem(item, to: zone, over: targetItem, persist: true)
                }
            } else {
                model.commitPendingBarReorder()
            }
        case .zone(let zone):
            if !fromActiveDrag || !model.barItems(in: zone).contains(item) {
                withAnimation(VinduMotion.snappy) {
                    model.reorderBarItem(item, to: zone, over: nil, persist: true)
                }
            } else {
                model.commitPendingBarReorder()
            }
        case .dock:
            withAnimation(VinduMotion.snappy) {
                model.removeBarItem(item)
            }
        }
    }

    private func applyHoverReorderIfReady() {
        guard case .pill(let zone, let targetItem) = target,
              let dragged = draggedItem,
              dragged != targetItem,
              Date().timeIntervalSince(lastReorderAt) >= Self.swapCooldown else {
            return
        }
        lastReorderAt = Date()
        withAnimation(VinduMotion.snappy) {
            model.reorderBarItem(dragged, to: zone, over: targetItem, persist: false)
        }
    }
}

@MainActor
private func loadDroppedBarItem(from info: DropInfo, perform: @escaping @MainActor (NativeBarItem) -> Void) -> Bool {
    guard let provider = info.itemProviders(for: [.plainText]).first else { return false }
    _ = provider.loadObject(ofClass: NSString.self) { object, _ in
        guard let raw = object as? String,
              let item = NativeBarItem(configName: raw) else { return }
        DispatchQueue.main.async {
            perform(item)
        }
    }
    return true
}
