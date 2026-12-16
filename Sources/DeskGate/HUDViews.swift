import AppKit
import SwiftUI

// MARK: - Surface Style

enum HUDSurfaceStyle: Equatable {
    case hardwareNotch(notchWidth: CGFloat, notchHeight: CGFloat)
    case floatingIsland
    case cornerGlass

    var isBlackIsland: Bool {
        switch self {
        case .hardwareNotch, .floatingIsland: return true
        case .cornerGlass: return false
        }
    }

    var notchWidth: CGFloat {
        if case .hardwareNotch(let w, _) = self { return w }
        return 0
    }

    var notchHeight: CGFloat {
        if case .hardwareNotch(_, let h) = self { return h }
        return 0
    }

    var isHardwareNotch: Bool {
        if case .hardwareNotch = self { return true }
        return false
    }
}

// MARK: - Hardware-Fused Concave Notch Shape

/// Draws a pure-black hardware notch shape with concave outer shoulder fillets at top-left
/// and top-right so it fuses organically into the MacBook top bezel, plus smooth bottom corners.
struct ConcaveNotchShape: Shape {
    var filletRadius: CGFloat = 12
    var bottomRadius: CGFloat = 22

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(filletRadius, bottomRadius) }
        set {
            filletRadius = newValue.first
            bottomRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let f = min(filletRadius, rect.height / 2, rect.width / 6)
        let b = min(bottomRadius, rect.height - f, (rect.width - 2 * f) / 2)

        var p = Path()
        // Start at far top-left (outside shoulder tip)
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        // Top edge straight across to far top-right
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        // Concave right shoulder fillet curving down-left into right body edge
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX - f, y: rect.minY + f),
            control: CGPoint(x: rect.maxX - f, y: rect.minY)
        )
        // Right vertical edge down to bottom-right corner
        p.addLine(to: CGPoint(x: rect.maxX - f, y: rect.maxY - b))
        // Bottom-right rounded corner
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX - f - b, y: rect.maxY),
            control: CGPoint(x: rect.maxX - f, y: rect.maxY)
        )
        // Bottom edge across to bottom-left corner
        p.addLine(to: CGPoint(x: rect.minX + f + b, y: rect.maxY))
        // Bottom-left rounded corner
        p.addQuadCurve(
            to: CGPoint(x: rect.minX + f, y: rect.maxY - b),
            control: CGPoint(x: rect.minX + f, y: rect.maxY)
        )
        // Left vertical edge up to left shoulder fillet
        p.addLine(to: CGPoint(x: rect.minX + f, y: rect.minY + f))
        // Concave left shoulder fillet curving up-left back to top bezel
        p.addQuadCurve(
            to: CGPoint(x: rect.minX, y: rect.minY),
            control: CGPoint(x: rect.minX + f, y: rect.minY)
        )
        p.closeSubpath()
        return p
    }
}

// MARK: - Native macOS Vibrancy Backdrop

struct VisualEffectBackdrop: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

// MARK: - Shared Apple-Native Components

struct AgentGlyphView: View {
    let agentName: String
    let isDarkSurface: Bool

    private var isGemini: Bool {
        agentName.lowercased().contains("gemini")
    }

    private var isClaude: Bool {
        agentName.lowercased().contains("claude")
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(backgroundGradient)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.white.opacity(isDarkSurface ? 0.16 : 0.28), lineWidth: 0.5)
                )
                .shadow(color: Color.black.opacity(isDarkSurface ? 0.25 : 0.14), radius: 4, y: 2)

            Image(systemName: "cursorarrow")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: 36, height: 36)
    }

    private var backgroundGradient: LinearGradient {
        if isGemini {
            return LinearGradient(
                colors: [Color(red: 0.10, green: 0.55, blue: 1.0), Color(red: 0.0, green: 0.42, blue: 0.88)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        if isClaude {
            return LinearGradient(
                colors: [Color(red: 0.90, green: 0.49, blue: 0.30), Color(red: 0.78, green: 0.36, blue: 0.19)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        if isDarkSurface {
            return LinearGradient(
                colors: [Color.white.opacity(0.18), Color.white.opacity(0.09)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        return LinearGradient(
            colors: [Color(red: 0.18, green: 0.18, blue: 0.20), Color(red: 0.11, green: 0.11, blue: 0.12)],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

struct CountdownRingView: View {
    let remainingSeconds: Int
    let fraction: Double
    let isManualMode: Bool
    let isDarkSurface: Bool

    var body: some View {
        ZStack {
            Circle()
                .stroke(
                    isDarkSurface ? Color.white.opacity(0.14) : Color.primary.opacity(0.10),
                    lineWidth: 2.2
                )

            Circle()
                .trim(from: 0, to: max(0.02, min(1, fraction)))
                .stroke(
                    isManualMode ? Color.orange : Color.accentColor,
                    style: StrokeStyle(lineWidth: 2.2, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.1), value: fraction)

            Text("\(remainingSeconds)")
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundStyle(isDarkSurface ? Color(white: 0.96) : Color.primary)
        }
        .frame(width: 28, height: 28)
    }
}

struct CapsuleActionButton: View {
    enum Tone {
        case islandPrimary
        case islandQuiet
        case islandDestructive
        case glassPrimary
        case glassQuiet
        case glassDestructive
    }

    let title: String
    let tone: Tone
    var compact: Bool = false
    let action: () -> Void

    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: compact ? 11.5 : 12.5, weight: isPrimary ? .semibold : .medium))
                .foregroundStyle(foreground)
                .padding(.horizontal, compact ? 11 : 14)
                .frame(height: compact ? 24 : 28)
                .background(
                    Capsule(style: .continuous)
                        .fill(background)
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(borderColor, lineWidth: 0.5)
                )
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }

    private var isPrimary: Bool {
        tone == .islandPrimary || tone == .glassPrimary
    }

    private var foreground: Color {
        switch tone {
        case .islandPrimary: return Color(red: 0.11, green: 0.11, blue: 0.12)
        case .islandQuiet: return Color(white: 0.96)
        case .islandDestructive: return Color(red: 1.0, green: 0.41, blue: 0.38)
        case .glassPrimary: return .white
        case .glassQuiet: return .primary
        case .glassDestructive: return Color(red: 0.84, green: 0.0, blue: 0.08)
        }
    }

    private var background: Color {
        switch tone {
        case .islandPrimary:
            return hovered ? Color.white.opacity(0.90) : .white
        case .islandQuiet:
            return Color.white.opacity(hovered ? 0.22 : 0.14)
        case .islandDestructive:
            return Color.red.opacity(hovered ? 0.30 : 0.20)
        case .glassPrimary:
            return hovered ? Color.accentColor.opacity(0.90) : Color.accentColor
        case .glassQuiet:
            return Color.primary.opacity(hovered ? 0.11 : 0.06)
        case .glassDestructive:
            return Color.red.opacity(hovered ? 0.16 : 0.09)
        }
    }

    private var borderColor: Color {
        switch tone {
        case .islandQuiet: return Color.white.opacity(0.10)
        case .glassQuiet: return Color.primary.opacity(0.06)
        default: return .clear
        }
    }
}

struct UnifiedSnoozeBar: View {
    let presets: [Int]
    let isBlackIsland: Bool
    let compact: Bool
    let onSelect: (Int) -> Void

    @State private var hoveredPreset: Int?

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(presets.prefix(4).enumerated()), id: \.offset) { idx, secs in
                if idx > 0 {
                    Rectangle()
                        .fill(isBlackIsland ? Color.white.opacity(0.16) : Color.primary.opacity(0.12))
                        .frame(width: 0.5, height: 11)
                }
                Button {
                    onSelect(secs)
                } label: {
                    Text("+\(formatDurationShort(secs))")
                        .font(.system(size: compact ? 11 : 11.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(
                            isBlackIsland
                                ? Color.white.opacity(hoveredPreset == secs ? 1.0 : 0.76)
                                : Color.primary.opacity(hoveredPreset == secs ? 1.0 : 0.68)
                        )
                        .padding(.horizontal, compact ? 8 : 9)
                        .frame(height: compact ? 24 : 28)
                        .background(
                            Capsule(style: .continuous)
                                .fill(
                                    hoveredPreset == secs
                                        ? (isBlackIsland ? Color.white.opacity(0.12) : Color.primary.opacity(0.06))
                                        : Color.clear
                                )
                        )
                }
                .buttonStyle(.plain)
                .onHover { isOver in
                    hoveredPreset = isOver ? secs : (hoveredPreset == secs ? nil : hoveredPreset)
                }
            }
        }
        .padding(.horizontal, 2)
        .background(
            Capsule(style: .continuous)
                .fill(isBlackIsland ? Color.white.opacity(0.14) : Color.primary.opacity(0.06))
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(
                    isBlackIsland ? Color.white.opacity(0.10) : Color.primary.opacity(0.06),
                    lineWidth: 0.5
                )
        )
    }
}

// MARK: - Symmetric Hardware Notch Wing Layout

/// Places left and right ear views at equal fixed widths around a centered dead-zone spacer
/// sized to the physical MacBook camera notch (+ 16pt safety margin), guaranteeing zero text
/// or controls ever fall behind the non-display notch cutout.
private struct SymmetricNotchWings<Left: View, Right: View>: View {
    let notchWidth: CGFloat
    let earWidth: CGFloat
    @ViewBuilder let left: () -> Left
    @ViewBuilder let right: () -> Right

    static func totalWidth(notchWidth: CGFloat, earWidth: CGFloat) -> CGFloat {
        notchWidth + 16 + (earWidth * 2) + 24
    }

    var body: some View {
        HStack(spacing: 0) {
            left()
                .padding(.leading, 14)
                .padding(.trailing, 4)
                .frame(width: earWidth, alignment: .trailing)

            Color.clear
                .frame(width: notchWidth + 16)

            right()
                .padding(.leading, 4)
                .padding(.trailing, 10)
                .frame(width: earWidth, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ConcaveNotchShape(filletRadius: 12, bottomRadius: 16).fill(Color.black))
        .shadow(color: Color.black.opacity(0.28), radius: 12, y: 5)
    }
}

enum NotchWingMetrics {
    static let snoozeEarWidth: CGFloat = 198
    static let activeEarWidth: CGFloat = 128
    static let toastEarWidth: CGFloat = 148
}

// MARK: - 1. Request & Snooze HUD ViewModel + View

final class RequestHUDModel: ObservableObject {
    enum Phase: Equatable {
        case queued(activeAgent: String)
        case prompt
        case snoozed
    }

    @Published var phase: Phase = .prompt
    @Published var remainingSeconds: Double
    @Published var totalSeconds: Double

    let agentName: String
    let subtitle: String
    let conflictNote: String?
    let config: DeskGateConfig
    let surfaceStyle: HUDSurfaceStyle

    let onAllow: () -> Void
    let onDeny: () -> Void
    let onSnooze: (Int) -> Void
    let onAddSnooze: (Int) -> Void
    let onStopActiveAgent: () -> Void

    init(
        agentName: String,
        subtitle: String,
        conflictNote: String?,
        config: DeskGateConfig,
        surfaceStyle: HUDSurfaceStyle,
        initialSeconds: Double,
        onAllow: @escaping () -> Void,
        onDeny: @escaping () -> Void,
        onSnooze: @escaping (Int) -> Void,
        onAddSnooze: @escaping (Int) -> Void,
        onStopActiveAgent: @escaping () -> Void = {}
    ) {
        self.agentName = agentName
        self.subtitle = subtitle
        self.conflictNote = conflictNote
        self.config = config
        self.surfaceStyle = surfaceStyle
        self.remainingSeconds = initialSeconds
        self.totalSeconds = initialSeconds
        self.onAllow = onAllow
        self.onDeny = onDeny
        self.onSnooze = onSnooze
        self.onAddSnooze = onAddSnooze
        self.onStopActiveAgent = onStopActiveAgent
    }

    var displaySeconds: Int {
        max(1, Int(ceil(remainingSeconds)))
    }

    var fraction: Double {
        max(0, min(1, remainingSeconds / max(0.1, totalSeconds)))
    }
}

struct RequestHUDView: View {
    @ObservedObject var model: RequestHUDModel
    let surfaceStyle: HUDSurfaceStyle

    init(model: RequestHUDModel, surfaceStyle: HUDSurfaceStyle? = nil) {
        self.model = model
        self.surfaceStyle = surfaceStyle ?? model.surfaceStyle
    }

    var body: some View {
        Group {
            switch model.phase {
            case .queued(let activeAgent):
                queuedContainer(activeAgent: activeAgent)
            case .prompt:
                promptContainer
            case .snoozed:
                snoozedContainer
            }
        }
    }

    @ViewBuilder
    private func queuedContainer(activeAgent: String) -> some View {
        let isBlack = surfaceStyle.isBlackIsland

        let activeLeft = HStack(spacing: 7) {
            Image(systemName: "cursorarrow.click")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color(red: 0.04, green: 0.52, blue: 1.0))
            Text("\(activeAgent) active")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isBlack ? Color(white: 0.96) : Color.primary)
                .fixedSize()
        }

        let activeStop = CapsuleActionButton(
            title: "Stop",
            tone: isBlack ? .islandDestructive : .glassDestructive,
            compact: true,
            action: model.onStopActiveAgent
        )

        let nextInLineRow = HStack(spacing: 11) {
            AgentGlyphView(agentName: model.agentName, isDarkSurface: isBlack)
                .scaleEffect(0.84)
                .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 2) {
                Text("\(model.agentName) is next in line")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isBlack ? Color(white: 0.96) : Color.primary)
                    .lineLimit(1)

                Text("Waiting for \(activeAgent) · \(model.subtitle)")
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(isBlack ? Color.white.opacity(0.60) : Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 8)

            CapsuleActionButton(
                title: "Cancel",
                tone: isBlack ? .islandQuiet : .glassQuiet,
                compact: true,
                action: model.onDeny
            )
        }

        switch surfaceStyle {
        case .hardwareNotch(let notchW, let notchH):
            VStack(spacing: 0) {
                // Top ear band flanking the physical MacBook camera notch: keeps active agent + Stop visible!
                HStack(spacing: 0) {
                    activeLeft
                        .padding(.leading, 14)
                        .padding(.trailing, 4)
                        .frame(width: NotchWingMetrics.activeEarWidth, alignment: .trailing)

                    Color.clear
                        .frame(width: notchW + 16)

                    activeStop
                        .padding(.leading, 4)
                        .padding(.trailing, 10)
                        .frame(width: NotchWingMetrics.activeEarWidth, alignment: .leading)
                }
                .frame(height: max(36, notchH + 2))

                Rectangle()
                    .fill(Color.white.opacity(0.10))
                    .frame(height: 0.5)
                    .padding(.horizontal, 16)

                // Below the physical notch: clean "Next in line" row with Cancel only (no Allow or snooze clutter)
                nextInLineRow
                    .padding(.horizontal, 16)
                    .padding(.top, 11)
                    .padding(.bottom, 13)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(ConcaveNotchShape(filletRadius: 12, bottomRadius: 20).fill(Color.black))
            .shadow(color: Color.black.opacity(0.36), radius: 18, y: 8)

        case .floatingIsland, .cornerGlass:
            VStack(spacing: 0) {
                HStack {
                    activeLeft
                    Spacer()
                    activeStop
                }
                .padding(.horizontal, 15)
                .padding(.top, 11)
                .padding(.bottom, 9)

                Rectangle()
                    .fill(isBlack ? Color.white.opacity(0.11) : Color.primary.opacity(0.08))
                    .frame(height: 0.5)
                    .padding(.horizontal, 15)

                nextInLineRow
                    .padding(.horizontal, 15)
                    .padding(.top, 10)
                    .padding(.bottom, 12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                Group {
                    if isBlack {
                        RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.black)
                    } else {
                        VisualEffectBackdrop(material: .hudWindow)
                            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    }
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(isBlack ? Color.white.opacity(0.13) : Color.primary.opacity(0.12), lineWidth: 0.5)
            )
            .shadow(color: Color.black.opacity(isBlack ? 0.34 : 0.18), radius: 18, y: 8)
        }
    }

    @ViewBuilder
    private var promptContainer: some View {
        let isBlack = surfaceStyle.isBlackIsland
        // Clear the ENTIRE physical camera notch height + 8pt breathing room so zero content sits behind the notch.
        let topPadding: CGFloat = surfaceStyle.isHardwareNotch ? (surfaceStyle.notchHeight + 8) : 14

        let content = VStack(alignment: .leading, spacing: model.conflictNote == nil ? 13 : 10) {
            // Top Row: Agent Glyph + Calm Copy + Circular Countdown Ring
            HStack(spacing: 11) {
                AgentGlyphView(agentName: model.agentName, isDarkSurface: isBlack)

                VStack(alignment: .leading, spacing: 2) {
                    Text("\(model.agentName) wants control")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(isBlack ? Color(white: 0.96) : Color.primary)
                        .lineLimit(1)

                    Text(model.subtitle)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(isBlack ? Color.white.opacity(0.62) : Color.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Spacer(minLength: 6)

                CountdownRingView(
                    remainingSeconds: model.displaySeconds,
                    fraction: model.fraction,
                    isManualMode: model.config.mode == .manual,
                    isDarkSurface: isBlack
                )
            }

            // Optional soft amber conflict strip
            if let conflict = model.conflictNote {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11, weight: .semibold))
                    Text(conflict)
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Color(red: 1.0, green: 0.70, blue: 0.25))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.orange.opacity(isBlack ? 0.15 : 0.12))
                )
            }

            // Single Calm Action Strip: Deny | +30s · +1m · +2m | Allow
            HStack(spacing: 8) {
                CapsuleActionButton(
                    title: "Deny",
                    tone: isBlack ? .islandQuiet : .glassQuiet,
                    compact: isBlack,
                    action: model.onDeny
                )

                Spacer(minLength: 4)

                UnifiedSnoozeBar(
                    presets: model.config.snoozePresets,
                    isBlackIsland: isBlack,
                    compact: isBlack,
                    onSelect: model.onSnooze
                )

                Spacer(minLength: 4)

                CapsuleActionButton(
                    title: "Allow",
                    tone: isBlack ? .islandPrimary : .glassPrimary,
                    compact: isBlack,
                    action: model.onAllow
                )
            }
        }
        .padding(.top, topPadding)
        .padding(.bottom, 14)
        .padding(.horizontal, 16)

        switch surfaceStyle {
        case .hardwareNotch:
            content
                .padding(.horizontal, 12) // Space for left & right concave fillets
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .background(ConcaveNotchShape(filletRadius: 12, bottomRadius: 22).fill(Color.black))
                .shadow(color: Color.black.opacity(0.36), radius: 18, y: 8)

        case .floatingIsland:
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(Color.black)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.13), lineWidth: 0.5)
                )
                .shadow(color: Color.black.opacity(0.34), radius: 18, y: 8)

        case .cornerGlass:
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    VisualEffectBackdrop(material: .hudWindow)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
                )
                .shadow(color: Color.black.opacity(0.18), radius: 18, y: 8)
        }
    }

    @ViewBuilder
    private var snoozedContainer: some View {
        let isBlack = surfaceStyle.isBlackIsland
        let defaultBump = model.config.snoozePresets.min() ?? 30

        let leftWing = HStack(spacing: 7) {
            Image(systemName: "timer")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.orange)
            Text("\(model.agentName) waiting · \(formatDurationShort(model.displaySeconds))")
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(isBlack ? Color(white: 0.96) : Color.primary)
                .fixedSize()
        }

        let rightWing = HStack(spacing: 6) {
            CapsuleActionButton(
                title: "+\(formatDurationShort(defaultBump))",
                tone: isBlack ? .islandQuiet : .glassQuiet,
                compact: true,
                action: { model.onAddSnooze(defaultBump) }
            )
            CapsuleActionButton(
                title: "Allow",
                tone: isBlack ? .islandPrimary : .glassPrimary,
                compact: true,
                action: model.onAllow
            )
            Button(action: model.onDeny) {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(isBlack ? Color.white.opacity(0.75) : Color.secondary)
                    .frame(width: 22, height: 22)
                    .background(
                        Circle()
                            .fill(isBlack ? Color.white.opacity(0.14) : Color.primary.opacity(0.06))
                    )
            }
            .buttonStyle(.plain)
        }

        switch surfaceStyle {
        case .hardwareNotch(let notchW, _):
            SymmetricNotchWings(notchWidth: notchW, earWidth: NotchWingMetrics.snoozeEarWidth) {
                leftWing
            } right: {
                rightWing
            }

        case .floatingIsland:
            HStack(spacing: 12) {
                leftWing
                rightWing
            }
            .padding(.leading, 14)
            .padding(.trailing, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Capsule(style: .continuous).fill(Color.black))
            .overlay(Capsule(style: .continuous).strokeBorder(Color.white.opacity(0.13), lineWidth: 0.5))
            .shadow(color: Color.black.opacity(0.28), radius: 12, y: 5)

        case .cornerGlass:
            HStack(spacing: 12) {
                leftWing
                rightWing
            }
            .padding(.leading, 14)
            .padding(.trailing, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(VisualEffectBackdrop(material: .hudWindow).clipShape(Capsule(style: .continuous)))
            .overlay(Capsule(style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
            .shadow(color: Color.black.opacity(0.16), radius: 12, y: 5)
        }
    }
}

// MARK: - 2. Active Control Live Ear / Pill View

struct ActivePillView: View {
    let agentName: String
    let surfaceStyle: HUDSurfaceStyle
    let onStop: () -> Void

    var body: some View {
        let isBlack = surfaceStyle.isBlackIsland

        let leftEar = HStack(spacing: 7) {
            if isBlack {
                Image(systemName: "cursorarrow.click")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color(red: 0.04, green: 0.52, blue: 1.0))
            } else {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(0.14))
                        .frame(width: 20, height: 20)
                    Image(systemName: "cursorarrow.click")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }
            }
            Text("\(agentName) active")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isBlack ? Color(white: 0.96) : Color.primary)
                .fixedSize()
        }

        let rightEar = CapsuleActionButton(
            title: "Stop",
            tone: isBlack ? .islandDestructive : .glassDestructive,
            compact: true,
            action: onStop
        )

        switch surfaceStyle {
        case .hardwareNotch(let notchW, _):
            SymmetricNotchWings(notchWidth: notchW, earWidth: NotchWingMetrics.activeEarWidth) {
                leftEar
            } right: {
                rightEar
            }

        case .floatingIsland:
            HStack(spacing: 12) {
                leftEar
                rightEar
            }
            .padding(.leading, 13)
            .padding(.trailing, 7)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Capsule(style: .continuous).fill(Color.black))
            .overlay(Capsule(style: .continuous).strokeBorder(Color.white.opacity(0.13), lineWidth: 0.5))
            .shadow(color: Color.black.opacity(0.28), radius: 12, y: 4)

        case .cornerGlass:
            HStack(spacing: 12) {
                leftEar
                rightEar
            }
            .padding(.leading, 12)
            .padding(.trailing, 7)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(VisualEffectBackdrop(material: .hudWindow).clipShape(Capsule(style: .continuous)))
            .overlay(Capsule(style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
            .shadow(color: Color.black.opacity(0.16), radius: 12, y: 4)
        }
    }
}

// MARK: - 3. Handback & Stopped Confirmation View

struct ToastHUDView: View {
    let agentName: String
    let message: String
    let kind: ToastKind
    let surfaceStyle: HUDSurfaceStyle

    private var leftHeadline: String {
        switch kind {
        case .done: return "\(agentName) finished"
        case .stopped: return "Stopped \(agentName)"
        }
    }

    private var rightSubline: String {
        switch kind {
        case .done: return "Desktop is yours"
        case .stopped: return "Control returned"
        }
    }

    private var symbolName: String {
        switch kind {
        case .done: return "checkmark.circle.fill"
        case .stopped: return "hand.raised.fill"
        }
    }

    private var symbolColor: Color {
        switch kind {
        case .done: return Color(red: 0.16, green: 0.80, blue: 0.25)
        case .stopped: return Color.orange
        }
    }

    var body: some View {
        let isBlack = surfaceStyle.isBlackIsland

        switch surfaceStyle {
        case .hardwareNotch(let notchW, _):
            SymmetricNotchWings(notchWidth: notchW, earWidth: NotchWingMetrics.toastEarWidth) {
                HStack(spacing: 7) {
                    Image(systemName: symbolName)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(symbolColor)
                    Text(leftHeadline)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color(white: 0.96))
                        .fixedSize()
                }
            } right: {
                Text(rightSubline)
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.68))
                    .fixedSize()
            }

        case .floatingIsland, .cornerGlass:
            HStack(spacing: 9) {
                Image(systemName: symbolName)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(symbolColor)
                Text("\(leftHeadline) · \(rightSubline)")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(isBlack ? Color(white: 0.96) : Color.primary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                Group {
                    if isBlack {
                        Capsule(style: .continuous).fill(Color.black)
                    } else {
                        VisualEffectBackdrop(material: .hudWindow).clipShape(Capsule(style: .continuous))
                    }
                }
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(isBlack ? Color.white.opacity(0.13) : Color.primary.opacity(0.12), lineWidth: 0.5)
            )
            .shadow(color: Color.black.opacity(isBlack ? 0.28 : 0.16), radius: 12, y: 5)
        }
    }
}
