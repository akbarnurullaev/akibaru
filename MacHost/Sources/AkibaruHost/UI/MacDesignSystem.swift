import SwiftUI
import AppKit

// MARK: - Native NSVisualEffectView Backdrop

public struct VisualEffectBackground: NSViewRepresentable {
    public var material: NSVisualEffectView.Material
    public var blendingMode: NSVisualEffectView.BlendingMode
    public var state: NSVisualEffectView.State

    public init(
        material: NSVisualEffectView.Material = .popover,
        blendingMode: NSVisualEffectView.BlendingMode = .behindWindow,
        state: NSVisualEffectView.State = .active
    ) {
        self.material = material
        self.blendingMode = blendingMode
        self.state = state
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        return view
    }

    public func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = state
    }
}

// MARK: - Specular Hairline Glass Border

public struct SpecularCardModifier: ViewModifier {
    var cornerRadius: CGFloat
    var isHovered: Bool
    var accentTint: Color?

    public func body(content: Content) -> some View {
        content
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                (accentTint ?? Color.white).opacity(isHovered ? 0.55 : 0.30),
                                Color.white.opacity(isHovered ? 0.16 : 0.08),
                                Color.white.opacity(0.03)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.75
                    )
            )
            .shadow(color: Color.black.opacity(isHovered ? 0.22 : 0.12), radius: isHovered ? 8 : 4, x: 0, y: 2)
    }
}

public extension View {
    func specularCard(
        cornerRadius: CGFloat = 12,
        isHovered: Bool = false,
        accentTint: Color? = nil
    ) -> some View {
        modifier(SpecularCardModifier(cornerRadius: cornerRadius, isHovered: isHovered, accentTint: accentTint))
    }
}

// MARK: - Fluid Aurora Header Background (SwiftUI Canvas + TimelineView, Reduce-Motion Safe)

public struct AuroraHeaderBackground: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    public var isLive: Bool
    public var isRunning: Bool

    public init(isLive: Bool = false, isRunning: Bool = true) {
        self.isLive = isLive
        self.isRunning = isRunning
    }

    public var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { timeline in
            let t = reduceMotion ? 0.0 : timeline.date.timeIntervalSinceReferenceDate * 0.45
            Canvas { context, size in
                let w = size.width
                let h = size.height

                // Base dark glass wash
                context.fill(
                    Path(CGRect(origin: .zero, size: size)),
                    with: .linearGradient(
                        Gradient(colors: [
                            Color(nsColor: .windowBackgroundColor).opacity(0.35),
                            Color.black.opacity(0.18)
                        ]),
                        startPoint: .zero,
                        endPoint: CGPoint(x: w, y: h)
                    )
                )

                let primaryColor: Color = isLive
                    ? Color(red: 0.96, green: 0.28, blue: 0.36)
                    : (isRunning ? Color(red: 0.20, green: 0.62, blue: 1.0) : Color.gray)
                let secondaryColor: Color = isLive
                    ? Color(red: 0.98, green: 0.56, blue: 0.20)
                    : Color(red: 0.45, green: 0.32, blue: 0.96)
                let tertiaryColor: Color = isRunning
                    ? Color(red: 0.15, green: 0.82, blue: 0.68)
                    : Color.secondary

                let orb1Center = CGPoint(
                    x: w * (0.22 + 0.16 * sin(t)),
                    y: h * (0.35 + 0.22 * cos(t * 0.8))
                )
                let orb2Center = CGPoint(
                    x: w * (0.78 + 0.14 * cos(t * 0.7)),
                    y: h * (0.65 + 0.20 * sin(t * 1.1))
                )
                let orb3Center = CGPoint(
                    x: w * (0.52 + 0.18 * sin(t * 0.6 + 1.4)),
                    y: h * (0.25 + 0.18 * cos(t * 0.9 + 0.7))
                )

                drawOrb(in: &context, center: orb1Center, radius: max(w, h) * 0.52, color: primaryColor.opacity(0.30))
                drawOrb(in: &context, center: orb2Center, radius: max(w, h) * 0.48, color: secondaryColor.opacity(0.24))
                drawOrb(in: &context, center: orb3Center, radius: max(w, h) * 0.42, color: tertiaryColor.opacity(0.20))
            }
        }
    }

    private func drawOrb(in context: inout GraphicsContext, center: CGPoint, radius: CGFloat, color: Color) {
        let rect = CGRect(
            x: center.x - radius,
            y: center.y - radius,
            width: radius * 2,
            height: radius * 2
        )
        context.fill(
            Path(ellipseIn: rect),
            with: .radialGradient(
                Gradient(colors: [color, color.opacity(0.0)]),
                center: center,
                startRadius: 2,
                endRadius: radius
            )
        )
    }
}

// MARK: - Animated Specular Shimmer Border (QR Card)

public struct SpecularShimmerBorder: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    public var cornerRadius: CGFloat
    public var accent: Color

    public init(cornerRadius: CGFloat = 14, accent: Color = .blue) {
        self.cornerRadius = cornerRadius
        self.accent = accent
    }

    public var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { timeline in
            let angle = reduceMotion
                ? Angle.degrees(45)
                : Angle.degrees((timeline.date.timeIntervalSinceReferenceDate * 36).truncatingRemainder(dividingBy: 360))

            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(
                    AngularGradient(
                        gradient: Gradient(colors: [
                            Color.white.opacity(0.10),
                            accent.opacity(0.45),
                            Color.white.opacity(0.65),
                            accent.opacity(0.20),
                            Color.white.opacity(0.08),
                            Color.white.opacity(0.10)
                        ]),
                        center: .center,
                        angle: angle
                    ),
                    lineWidth: 1.0
                )
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Breathing Concentric Sonar Dot

public struct BreathingStatusDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    public var color: Color
    public var isPulsing: Bool
    public var size: CGFloat

    @State private var animatePulse = false

    public init(color: Color, isPulsing: Bool = true, size: CGFloat = 9) {
        self.color = color
        self.isPulsing = isPulsing
        self.size = size
    }

    public var body: some View {
        ZStack {
            if isPulsing && !reduceMotion {
                Circle()
                    .stroke(color.opacity(animatePulse ? 0.0 : 0.55), lineWidth: 1.5)
                    .frame(width: size, height: size)
                    .scaleEffect(animatePulse ? 2.3 : 1.0)
                    .animation(
                        .easeOut(duration: 1.6).repeatForever(autoreverses: false),
                        value: animatePulse
                    )
            } else if isPulsing {
                Circle()
                    .fill(color.opacity(0.22))
                    .frame(width: size * 1.8, height: size * 1.8)
            }

            Circle()
                .fill(color)
                .frame(width: size, height: size)
                .shadow(color: color.opacity(0.45), radius: 3)
        }
        .frame(width: size * 2.2, height: size * 2.2)
        .onAppear {
            animatePulse = true
        }
    }
}

// MARK: - Control Center Interactive Tile

public struct SpringTileButtonStyle: ButtonStyle {
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .animation(.spring(response: 0.25, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

public struct ControlCenterTile: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    public var title: String
    public var subtitle: String
    public var systemImage: String
    public var tint: Color
    public var isActive: Bool
    public var action: () -> Void

    @State private var isHovered = false
    @State private var bounceTrigger = 0

    public init(
        title: String,
        subtitle: String,
        systemImage: String,
        tint: Color = .accentColor,
        isActive: Bool,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.tint = tint
        self.isActive = isActive
        self.action = action
    }

    public var body: some View {
        Button {
            bounceTrigger += 1
            action()
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(isActive ? tint : Color.primary.opacity(0.10))
                        .frame(width: 28, height: 28)

                    Image(systemName: systemImage)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isActive ? Color.white : Color.primary.opacity(0.75))
                        .symbolEffect(.bounce, value: reduceMotion ? 0 : bounceTrigger)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(isActive ? tint : .secondary)
                        .lineLimit(1)
                        .contentTransition(.numericText())
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isActive ? tint.opacity(isHovered ? 0.18 : 0.13) : Color.primary.opacity(isHovered ? 0.09 : 0.055))
            )
            .specularCard(cornerRadius: 12, isHovered: isHovered, accentTint: isActive ? tint : nil)
        }
        .buttonStyle(SpringTileButtonStyle())
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.16)) {
                isHovered = hovering
            }
        }
    }
}

// MARK: - Copyable Morphing Pill Button

public struct CopyablePillButton: View {
    public var label: String
    public var copiedLabel: String
    public var valueToCopy: String
    public var systemImage: String

    @State private var copied = false
    @State private var isHovered = false

    public init(
        label: String = "Copy",
        copiedLabel: String = "Copied",
        valueToCopy: String,
        systemImage: String = "doc.on.doc"
    ) {
        self.label = label
        self.copiedLabel = copiedLabel
        self.valueToCopy = valueToCopy
        self.systemImage = systemImage
    }

    public var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(valueToCopy, forType: .string)
            withAnimation(.spring(response: 0.28, dampingFraction: 0.75)) {
                copied = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                    copied = false
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: copied ? "checkmark" : systemImage)
                    .font(.system(size: 10.5, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                Text(copied ? copiedLabel : label)
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(copied ? Color.green : Color.primary.opacity(0.88))
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                Capsule()
                    .fill(copied ? Color.green.opacity(0.16) : Color.primary.opacity(isHovered ? 0.12 : 0.08))
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        copied ? Color.green.opacity(0.4) : Color.white.opacity(isHovered ? 0.26 : 0.12),
                        lineWidth: 0.6
                    )
            )
        }
        .buttonStyle(SpringTileButtonStyle())
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) {
                isHovered = hovering
            }
        }
    }
}
