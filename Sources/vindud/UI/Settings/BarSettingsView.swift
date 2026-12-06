import SwiftUI
import VinduCore

struct BarSettingsView: View {
    @Bindable var model: SettingsModel
    @State private var targetedZone: BarZone?
    @State private var targetedDock = false

    private var bar: NativeBarConfiguration { model.snapshot.ui.bar }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerSection
                dragDropDesignerCard
                appearanceCard
                workspaceIconCard
                if let weather = bar.weather {
                    weatherCard(weather)
                }
            }
            .padding(22)
        }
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
                    model.updateBar { current in
                        NativeBarConfiguration(
                            enabled: enabled,
                            position: current.position,
                            height: current.height,
                            left: current.left,
                            center: current.center,
                            right: current.right,
                            colors: current.colors,
                            workspaceAppIcon: current.workspaceAppIcon,
                            weather: current.weather,
                            plugins: current.plugins
                        )
                    }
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

            // Live 3-zone bar canvas
            HStack(spacing: 10) {
                zoneContainer(.left, alignment: .leading)
                zoneContainer(.center, alignment: .center)
                zoneContainer(.right, alignment: .trailing)
            }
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
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 98), spacing: 8)], spacing: 8) {
                        ForEach(model.availableBarItems, id: \.self) { item in
                            barPill(item, placed: false)
                        }
                    }
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(targetedDock ? Color.red.opacity(0.12) : Color.primary.opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(targetedDock ? Color.red.opacity(0.6) : Color.primary.opacity(0.08),
                                  style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            )
            .dropDestination(for: DraggedBarItem.self) { dropped, _ in
                var handled = false
                withAnimation(VinduMotion.snappy) {
                    for token in dropped {
                        if let item = token.item {
                            model.removeBarItem(item)
                            handled = true
                        }
                    }
                }
                return handled
            } isTargeted: { targeting in
                withAnimation(VinduMotion.smooth) {
                    targetedDock = targeting
                }
            }
        }
        .padding(16)
        .vinduSurfaceCard()
    }

    private func zoneContainer(_ zone: BarZone, alignment: Alignment) -> some View {
        let items = model.barItems(in: zone)
        let isTargeted = targetedZone == zone
        return VStack(alignment: .leading, spacing: 6) {
            Text(zone.title.uppercased())
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundStyle(bar.colors.inactive.swiftUIColor)

            FlowWrap(spacing: 6) {
                if items.isEmpty {
                    Text("Drop items")
                        .font(.caption2)
                        .foregroundStyle(bar.colors.inactive.swiftUIColor.opacity(0.8))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                } else {
                    ForEach(items, id: \.self) { item in
                        barPill(item, placed: true)
                            .dropDestination(for: DraggedBarItem.self) { dropped, _ in
                                var handled = false
                                withAnimation(VinduMotion.snappy) {
                                    for token in dropped {
                                        if let dragged = token.item, dragged != item {
                                            model.moveBarItem(dragged, to: zone, before: item)
                                            handled = true
                                        }
                                    }
                                }
                                return handled
                            }
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 34, alignment: alignment)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isTargeted ? bar.colors.active.swiftUIColor.opacity(0.22) : Color.white.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isTargeted ? bar.colors.active.swiftUIColor : Color.white.opacity(0.1), lineWidth: isTargeted ? 1.5 : 1)
        )
        .dropDestination(for: DraggedBarItem.self) { dropped, _ in
            var handled = false
            withAnimation(VinduMotion.snappy) {
                for token in dropped {
                    if let dragged = token.item {
                        model.moveBarItem(dragged, to: zone)
                        handled = true
                    }
                }
            }
            return handled
        } isTargeted: { targeting in
            withAnimation(VinduMotion.smooth) {
                targetedZone = targeting ? zone : (targetedZone == zone ? nil : targetedZone)
            }
        }
    }

    private func barPill(_ item: NativeBarItem, placed: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: item.symbolName)
                .font(.caption2.weight(.semibold))
            Text(item.displayTitle)
                .font(.caption.weight(.medium))
                .lineLimit(1)
            if placed {
                Button {
                    withAnimation(VinduMotion.snappy) {
                        model.removeBarItem(item)
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                        .opacity(0.7)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .foregroundStyle(placed ? bar.colors.foreground.swiftUIColor : Color.primary)
        .background(
            Capsule()
                .fill(placed ? bar.colors.active.swiftUIColor.opacity(0.26) : Color.primary.opacity(0.08))
        )
        .overlay(
            Capsule()
                .strokeBorder(placed ? bar.colors.active.swiftUIColor.opacity(0.45) : Color.primary.opacity(0.12), lineWidth: 1)
        )
        .draggable(DraggedBarItem(item))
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
                            model.updateBar { current in
                                NativeBarConfiguration(
                                    enabled: current.enabled, position: position, height: current.height,
                                    left: current.left, center: current.center, right: current.right,
                                    colors: current.colors, workspaceAppIcon: current.workspaceAppIcon,
                                    weather: current.weather, plugins: current.plugins
                                )
                            }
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
                                model.updateBar { current in
                                    NativeBarConfiguration(
                                        enabled: current.enabled, position: current.position,
                                        height: isAuto ? .automatic : .points(30),
                                        left: current.left, center: current.center, right: current.right,
                                        colors: current.colors, workspaceAppIcon: current.workspaceAppIcon,
                                        weather: current.weather, plugins: current.plugins
                                    )
                                }
                            }
                        ))
                        if case .points(let pts) = bar.height {
                            Stepper("\(pts) pt", value: Binding(
                                get: { pts },
                                set: { next in
                                    model.updateBar { current in
                                        NativeBarConfiguration(
                                            enabled: current.enabled, position: current.position,
                                            height: .points(min(max(next, 16), 96)),
                                            left: current.left, center: current.center, right: current.right,
                                            colors: current.colors, workspaceAppIcon: current.workspaceAppIcon,
                                            weather: current.weather, plugins: current.plugins
                                        )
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
            NativeBarConfiguration(
                enabled: current.enabled, position: current.position, height: current.height,
                left: current.left, center: current.center, right: current.right,
                colors: NativeBarColors(
                    background: background ?? current.colors.background,
                    foreground: foreground ?? current.colors.foreground,
                    inactive: inactive ?? current.colors.inactive,
                    active: active ?? current.colors.active
                ),
                workspaceAppIcon: current.workspaceAppIcon,
                weather: current.weather,
                plugins: current.plugins
            )
        }
    }

    private var workspaceIconCard: some View {
        let icon = bar.workspaceAppIcon
        return VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: Binding(
                get: { icon != nil },
                set: { enabled in
                    model.updateBar { current in
                        NativeBarConfiguration(
                            enabled: current.enabled, position: current.position, height: current.height,
                            left: current.left, center: current.center, right: current.right,
                            colors: current.colors,
                            workspaceAppIcon: enabled ? NativeBarWorkspaceAppIcon(opacity: 0.35, scale: 1.0) : nil,
                            weather: current.weather,
                            plugins: current.plugins
                        )
                    }
                }
            )) {
                Label("Workspace Pill App Icons", systemImage: "app.badge.fill")
                    .font(.headline)
            }
            .toggleStyle(.switch)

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
        model.updateBar { current in
            NativeBarConfiguration(
                enabled: current.enabled, position: current.position, height: current.height,
                left: current.left, center: current.center, right: current.right,
                colors: current.colors,
                workspaceAppIcon: NativeBarWorkspaceAppIcon(opacity: opacity, scale: scale),
                weather: current.weather,
                plugins: current.plugins
            )
        }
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
        model.updateBar { current in
            NativeBarConfiguration(
                enabled: current.enabled, position: current.position, height: current.height,
                left: current.left, center: current.center, right: current.right,
                colors: current.colors,
                workspaceAppIcon: current.workspaceAppIcon,
                weather: NativeBarWeather(latitude: min(max(lat, -90), 90),
                                          longitude: min(max(lon, -180), 180),
                                          refreshMinutes: min(max(refresh, 5), 180)),
                plugins: current.plugins
            )
        }
    }
}

/// Simple wrapping horizontal layout for bar pills so narrow widths wrap
/// cleanly instead of clipping pills inside a drop zone.
private struct FlowWrap: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .greatestFiniteMagnitude
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: proposal.width ?? x, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
