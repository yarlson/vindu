import SwiftUI
import VinduCore

enum VinduMotion {
    static let snappy = Animation.spring(response: 0.28, dampingFraction: 0.82)
    static let bouncy = Animation.spring(response: 0.36, dampingFraction: 0.72)
    static let smooth = Animation.easeInOut(duration: 0.22)
}

struct VinduSurfaceCardModifier: ViewModifier {
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            content
                .glassEffect(.regular, in: shape)
        } else {
            fallbackSurface(content, shape: shape)
        }
        #else
        fallbackSurface(content, shape: shape)
        #endif
    }

    private func fallbackSurface(_ content: Content, shape: RoundedRectangle) -> some View {
        content
            .background(.regularMaterial, in: shape)
            .overlay(
                shape.strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
    }
}

extension View {
    func vinduSurfaceCard(cornerRadius: CGFloat = 14) -> some View {
        modifier(VinduSurfaceCardModifier(cornerRadius: cornerRadius))
    }
}

extension ConfigurationColor {
    var swiftUIColor: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }

    init(nsColor: NSColor) {
        if let srgb = nsColor.usingColorSpace(.sRGB) {
            self.init(
                red: Double(srgb.redComponent),
                green: Double(srgb.greenComponent),
                blue: Double(srgb.blueComponent),
                alpha: Double(srgb.alphaComponent)
            )
            return
        }
        if let srgbSpace = CGColorSpace(name: CGColorSpace.sRGB),
           let converted = nsColor.cgColor.converted(to: srgbSpace, intent: .defaultIntent, options: nil),
           let components = converted.components,
           components.count >= 3 {
            let alpha = components.count >= 4 ? components[3] : converted.alpha
            self.init(
                red: Double(components[0]),
                green: Double(components[1]),
                blue: Double(components[2]),
                alpha: Double(alpha)
            )
            return
        }
        self.init(red: 0, green: 0, blue: 0, alpha: 1)
    }
}

/// Wrapping horizontal layout shared by Bar Settings and Workspaces Settings.
struct FlowWrap: Layout {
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

/// Interactive animated miniature tiling canvas shared by Onboarding and
/// Layout Settings so users see Dwindle, Master, gaps, and focus borders live.
struct TilingPreviewCanvas: View {
    let layout: LayoutKind
    var innerGap: Double = 6
    var outerGap: Double = 10
    var primaryFraction: Double = 0.55
    var primaryPosition: MasterOrientation = .left
    var activeColors: [Color] = [Color(red: 0.2, green: 0.8, blue: 1.0), Color(red: 0.0, green: 1.0, blue: 0.6)]
    var borderWidth: Double = 2
    var cornerRadius: Double = 8

    var body: some View {
        GeometryReader { proxy in
            let outer = CGFloat(min(max(outerGap, 0), 32)) * 0.65
            let inner = CGFloat(min(max(innerGap, 0), 28)) * 0.65
            let bounds = CGRect(
                x: outer,
                y: outer,
                width: max(40, proxy.size.width - outer * 2),
                height: max(40, proxy.size.height - outer * 2)
            )
            let rects = computedRects(in: bounds, inner: inner)
            let titles = ["Terminal", "Editor", "Browser", "Notes"]

            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.accentColor.opacity(0.14),
                                Color.cyan.opacity(0.08),
                                Color.indigo.opacity(0.12),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )

                ForEach(0..<rects.count, id: \.self) { index in
                    let rect = rects[index]
                    let isFocused = index == 0
                    RoundedRectangle(cornerRadius: CGFloat(min(max(cornerRadius, 4), 14)), style: .continuous)
                        .fill(isFocused ? Color(nsColor: .windowBackgroundColor).opacity(0.92)
                                        : Color(nsColor: .controlBackgroundColor).opacity(0.75))
                        .overlay(alignment: .topLeading) {
                            HStack(spacing: 4) {
                                Circle().fill(isFocused ? Color.accentColor : Color.secondary.opacity(0.4))
                                    .frame(width: 5, height: 5)
                                Text(titles[index])
                                    .font(.system(size: 9, weight: isFocused ? .semibold : .medium, design: .rounded))
                                    .foregroundStyle(isFocused ? .primary : .secondary)
                                    .lineLimit(1)
                            }
                            .padding(6)
                        }
                        .overlay {
                            if isFocused && borderWidth > 0 {
                                RoundedRectangle(cornerRadius: CGFloat(min(max(cornerRadius, 4), 14)), style: .continuous)
                                    .strokeBorder(
                                        LinearGradient(
                                            colors: activeColors.isEmpty ? [.accentColor] : activeColors,
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        ),
                                        lineWidth: CGFloat(min(max(borderWidth, 1), 4))
                                    )
                            } else {
                                RoundedRectangle(cornerRadius: CGFloat(min(max(cornerRadius, 4), 14)), style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
                            }
                        }
                        .frame(width: max(12, rect.width), height: max(12, rect.height))
                        .offset(x: rect.minX, y: rect.minY)
                        .animation(VinduMotion.snappy, value: rect)
                }
            }
        }
    }

    private func computedRects(in bounds: CGRect, inner: CGFloat) -> [CGRect] {
        switch layout {
        case .dwindle:
            let leftW = (bounds.width - inner) * 0.52
            let rightX = bounds.minX + leftW + inner
            let rightW = bounds.width - leftW - inner
            let topH = (bounds.height - inner) * 0.52
            let bottomY = bounds.minY + topH + inner
            let bottomH = bounds.height - topH - inner
            let bottomLeftW = (rightW - inner) * 0.5
            return [
                CGRect(x: bounds.minX, y: bounds.minY, width: leftW, height: bounds.height),
                CGRect(x: rightX, y: bounds.minY, width: rightW, height: topH),
                CGRect(x: rightX, y: bottomY, width: bottomLeftW, height: bottomH),
                CGRect(x: rightX + bottomLeftW + inner, y: bottomY,
                       width: rightW - bottomLeftW - inner, height: bottomH),
            ]
        case .master:
            let frac = CGFloat(min(max(primaryFraction, 0.25), 0.75))
            switch primaryPosition {
            case .left:
                let primaryW = (bounds.width - inner) * frac
                let stackX = bounds.minX + primaryW + inner
                let stackW = bounds.width - primaryW - inner
                let tileH = (bounds.height - inner * 2) / 3
                return [
                    CGRect(x: bounds.minX, y: bounds.minY, width: primaryW, height: bounds.height),
                    CGRect(x: stackX, y: bounds.minY, width: stackW, height: tileH),
                    CGRect(x: stackX, y: bounds.minY + tileH + inner, width: stackW, height: tileH),
                    CGRect(x: stackX, y: bounds.minY + (tileH + inner) * 2, width: stackW, height: tileH),
                ]
            case .right:
                let primaryW = (bounds.width - inner) * frac
                let stackW = bounds.width - primaryW - inner
                let primaryX = bounds.minX + stackW + inner
                let tileH = (bounds.height - inner * 2) / 3
                return [
                    CGRect(x: primaryX, y: bounds.minY, width: primaryW, height: bounds.height),
                    CGRect(x: bounds.minX, y: bounds.minY, width: stackW, height: tileH),
                    CGRect(x: bounds.minX, y: bounds.minY + tileH + inner, width: stackW, height: tileH),
                    CGRect(x: bounds.minX, y: bounds.minY + (tileH + inner) * 2, width: stackW, height: tileH),
                ]
            case .top:
                let primaryH = (bounds.height - inner) * frac
                let stackY = bounds.minY + primaryH + inner
                let stackH = bounds.height - primaryH - inner
                let tileW = (bounds.width - inner * 2) / 3
                return [
                    CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: primaryH),
                    CGRect(x: bounds.minX, y: stackY, width: tileW, height: stackH),
                    CGRect(x: bounds.minX + tileW + inner, y: stackY, width: tileW, height: stackH),
                    CGRect(x: bounds.minX + (tileW + inner) * 2, y: stackY, width: tileW, height: stackH),
                ]
            case .bottom:
                let primaryH = (bounds.height - inner) * frac
                let stackH = bounds.height - primaryH - inner
                let primaryY = bounds.minY + stackH + inner
                let tileW = (bounds.width - inner * 2) / 3
                return [
                    CGRect(x: bounds.minX, y: primaryY, width: bounds.width, height: primaryH),
                    CGRect(x: bounds.minX, y: bounds.minY, width: tileW, height: stackH),
                    CGRect(x: bounds.minX + tileW + inner, y: bounds.minY, width: tileW, height: stackH),
                    CGRect(x: bounds.minX + (tileW + inner) * 2, y: bounds.minY, width: tileW, height: stackH),
                ]
            case .center:
                let centerW = (bounds.width - inner * 2) * frac
                let sideW = (bounds.width - inner * 2 - centerW) / 2
                let rightX = bounds.minX + sideW + inner + centerW + inner
                let halfH = (bounds.height - inner) / 2
                return [
                    CGRect(x: bounds.minX + sideW + inner, y: bounds.minY, width: centerW, height: bounds.height),
                    CGRect(x: bounds.minX, y: bounds.minY, width: sideW, height: bounds.height),
                    CGRect(x: rightX, y: bounds.minY, width: sideW, height: halfH),
                    CGRect(x: rightX, y: bounds.minY + halfH + inner, width: sideW, height: halfH),
                ]
            }
        }
    }
}
