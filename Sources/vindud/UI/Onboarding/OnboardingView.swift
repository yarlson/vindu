import AppKit
import SwiftUI
import VinduCore
import VinduDaemonSupport

struct OnboardingView: View {
    @Bindable var model: OnboardingModel
    @Namespace private var stepNamespace

    var body: some View {
        ZStack {
            ambientBackdrop

            VStack(spacing: 20) {
                stepHeader
                Divider().opacity(0.35)

                Group {
                    switch model.step {
                    case .welcome:
                        welcomeStep
                            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                                    removal: .move(edge: .leading).combined(with: .opacity)))
                    case .permissions:
                        permissionsStep
                            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                                    removal: .move(edge: .leading).combined(with: .opacity)))
                    case .setup:
                        setupStep
                            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                                    removal: .move(edge: .leading).combined(with: .opacity)))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .animation(VinduMotion.snappy, value: model.step)

                if let error = model.errorMessage {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                } else if let status = model.statusMessage {
                    Label(status, systemImage: "checkmark.circle.fill")
                        .font(.callout)
                        .foregroundStyle(.green)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.green.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                }

                footerBar
            }
            .padding(24)
        }
        .frame(width: 650, height: 550)
        .onAppear {
            model.refreshEnvironment()
            if model.step == .permissions {
                model.startAccessibilityPolling()
            }
        }
        .onDisappear {
            model.stopAccessibilityPolling()
        }
    }

    private var ambientBackdrop: some View {
        MeshGradient(
            width: 3,
            height: 3,
            points: [
                [0.0, 0.0], [0.5, 0.0], [1.0, 0.0],
                [0.0, 0.5], [0.55, 0.45], [1.0, 0.5],
                [0.0, 1.0], [0.5, 1.0], [1.0, 1.0],
            ],
            colors: [
                Color.accentColor.opacity(0.16), Color.cyan.opacity(0.10), Color.clear,
                Color.indigo.opacity(0.10), Color.mint.opacity(0.08), Color.accentColor.opacity(0.08),
                Color.clear, Color.cyan.opacity(0.08), Color.indigo.opacity(0.14),
            ]
        )
        .ignoresSafeArea()
    }

    private var stepHeader: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "rectangle.split.2x1.fill")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.tint)
                    .symbolEffect(.bounce, value: model.step)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Vindu")
                        .font(.headline)
                    Text("v\(VinduVersion.string)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            HStack(spacing: 6) {
                ForEach(OnboardingModel.Step.allCases) { item in
                    let active = item == model.step
                    let locked = item != .welcome && !model.canAdvanceFromWelcome
                    Button {
                        withAnimation(VinduMotion.snappy) {
                            model.selectStep(item)
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: item.symbolName)
                                .font(.caption.weight(.semibold))
                            Text(item.title)
                                .font(.caption.weight(active ? .semibold : .medium))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .foregroundStyle(active ? .primary : .secondary)
                        .opacity(locked ? 0.45 : 1)
                        .background {
                            if active {
                                Capsule()
                                    .fill(Color.accentColor.opacity(0.2))
                                    .matchedGeometryEffect(id: "stepPill", in: stepNamespace)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(locked)
                }
            }
            .padding(4)
            .vinduSurfaceCard(cornerRadius: 999)
        }
    }

    private var welcomeStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Dynamic tiling for macOS")
                    .font(.title.bold())
                Text("Let’s check your installation and clear out any older background service before Vindu starts managing windows.")
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 12) {
                if model.bundleLocation.needsInstallRelocation {
                    HStack(spacing: 12) {
                        Image(systemName: "arrow.down.app.fill")
                            .font(.title2)
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Move Vindu to Applications")
                                .font(.headline)
                            Text("Vindu is running from a disk image or temporary path. Move it to /Applications so permissions and Launch at Login stay reliable.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Move & Relaunch") {
                            model.moveToApplications()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(14)
                    .vinduSurfaceCard()
                } else {
                    HStack(spacing: 12) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.title2)
                            .foregroundStyle(.green)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Installation path looks good")
                                .font(.headline)
                            Text("Vindu is ready to register permissions and start at login.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(14)
                    .vinduSurfaceCard()
                }

                if !model.legacyAgents.isEmpty {
                    HStack(spacing: 12) {
                        Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                            .font(.title2)
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Older Vindu background service detected")
                                .font(.headline)
                            Text("Found \(model.legacyAgents.map(\.label).joined(separator: ", ")). Stop and remove it so it does not compete with Vindu.app.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Stop & Remove") {
                            withAnimation(VinduMotion.snappy) {
                                model.removeLegacyServices()
                            }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(14)
                    .vinduSurfaceCard()
                } else {
                    HStack(spacing: 12) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.title2)
                            .foregroundStyle(.green)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("No conflicting LaunchAgents")
                                .font(.headline)
                            Text("Vindu.app owns the session cleanly with zero duplicate daemons.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(14)
                    .vinduSurfaceCard()
                }
            }

            Spacer()
        }
    }

    private var permissionsStep: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Grant Accessibility Access")
                    .font(.title.bold())
                Text("macOS requires Accessibility permission so Vindu can move, resize, and focus windows and listen for keyboard chords. Signed builds keep this grant across upgrades.")
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 16) {
                ZStack {
                    Circle()
                        .fill((model.accessibilityGranted ? Color.green : Color.accentColor).opacity(0.16))
                        .frame(width: 56, height: 56)
                    Image(systemName: model.accessibilityGranted ? "checkmark.shield.fill" : "lock.shield.fill")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(model.accessibilityGranted ? .green : .accentColor)
                        .symbolEffect(.bounce, value: model.accessibilityGranted)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(model.accessibilityGranted ? "Accessibility Granted" : "Waiting for Accessibility Permission")
                        .font(.headline)
                    Text(model.accessibilityGranted
                         ? "Vindu can now manage your windows. Continue to pick your layout and bar."
                         : "Open Privacy & Security → Accessibility and enable Vindu. This screen updates automatically.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                Spacer()
            }
            .padding(16)
            .vinduSurfaceCard()

            HStack(spacing: 12) {
                Button {
                    model.requestAccessibilityAccess()
                } label: {
                    Label("Open Accessibility Settings", systemImage: "gearshape.fill")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button("Check Now") {
                    withAnimation(VinduMotion.bouncy) {
                        _ = model.refreshAccessibilityStatus()
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }

            Spacer()
        }
    }

    private var setupStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Make Vindu Yours")
                    .font(.title.bold())
                Text("Pick a starting layout and launch preferences. You can customize everything later in Settings.")
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                layoutChoiceCard(.dwindle,
                                 title: "Dwindle",
                                 subtitle: "Binary splits that adapt to aspect ratio")
                layoutChoiceCard(.master,
                                 title: "Master",
                                 subtitle: "One primary pane alongside a vertical stack")
            }

            VStack(spacing: 10) {
                Toggle(isOn: $model.enableDesktopBar) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Enable Desktop Bar")
                            .font(.subheadline.weight(.semibold))
                        Text("Show app menus, layout, workspaces, and system indicators at the top edge.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.switch)

                Divider()

                HStack {
                    Toggle(isOn: Binding(
                        get: { model.isLoginItemEnabled },
                        set: { model.setLoginItemEnabled($0) }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Start Vindu at Login")
                                .font(.subheadline.weight(.semibold))
                            Text(loginItemSubtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .toggleStyle(.switch)
                    .disabled(model.loginItemStatus == .unavailable)

                    if model.loginItemStatus == .requiresApproval {
                        Button("Approve…") {
                            model.openLoginItemsSettings()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }

                if case .notInstalled(let path) = model.cliStatus {
                    Divider()
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Install `vinductl` CLI")
                                .font(.subheadline.weight(.semibold))
                            Text("Link `vinductl` at \(path) for scripting and terminal control.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Install CLI") {
                            model.installCLISymlink()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
            .padding(14)
            .vinduSurfaceCard()

            Spacer(minLength: 0)
        }
    }

    private func layoutChoiceCard(_ kind: LayoutKind, title: String, subtitle: String) -> some View {
        let selected = model.selectedLayout == kind
        return Button {
            withAnimation(VinduMotion.snappy) {
                model.selectedLayout = kind
            }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                TilingPreviewCanvas(layout: kind, innerGap: 6, outerGap: 8)
                    .frame(height: 82)
                HStack {
                    Text(title)
                        .font(.headline)
                    Spacer()
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                        .symbolEffect(.bounce, value: selected)
                }
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .vinduSurfaceCard(cornerRadius: 14)
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 2)
            )
        }
        .buttonStyle(.plain)
    }

    private var loginItemSubtitle: String {
        switch model.loginItemStatus {
        case .enabled:
            return "Registered with macOS Login Items."
        case .requiresApproval:
            return "Needs approval in System Settings → Login Items."
        case .notRegistered:
            return "Uses native macOS Login Items (SMAppService)."
        case .unavailable:
            return "Available when running from Vindu.app."
        }
    }

    private var footerBar: some View {
        HStack {
            if model.step != .welcome {
                Button("Back") {
                    withAnimation(VinduMotion.snappy) {
                        model.previousStep()
                    }
                }
                .buttonStyle(.bordered)
            }

            Spacer()

            switch model.step {
            case .welcome:
                Button("Continue") {
                    withAnimation(VinduMotion.snappy) {
                        model.advanceStep()
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!model.canAdvanceFromWelcome)
            case .permissions:
                Button(model.accessibilityGranted ? "Continue" : "Skip for Now") {
                    withAnimation(VinduMotion.snappy) {
                        model.advanceStep()
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            case .setup:
                Button("Start Tiling") {
                    model.finish()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
        }
    }
}

@MainActor
final class OnboardingWindowController {
    private let presentation: WindowPresentationController
    private var window: NSWindow?
    private var model: OnboardingModel?

    init(presentation: WindowPresentationController) {
        self.presentation = presentation
    }

    func show(model: OnboardingModel, onClose: @escaping () -> Void = {}) {
        self.model?.stopAccessibilityPolling()
        self.model = model
        let handleClose: () -> Void = { [weak self] in
            self?.model?.stopAccessibilityPolling()
            self?.model = nil
            onClose()
        }
        if let existing = window {
            existing.contentViewController = NSHostingController(rootView: OnboardingView(model: model))
            presentation.present(existing, onClose: handleClose)
            return
        }

        let host = NSHostingController(rootView: OnboardingView(model: model))
        let window = NSWindow(contentViewController: host)
        window.title = "Welcome to Vindu"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.isReleasedWhenClosed = false
        window.center()
        self.window = window
        presentation.present(window, onClose: handleClose)
    }

    func close() {
        model?.stopAccessibilityPolling()
        if let window {
            presentation.dismiss(window)
        }
    }
}
