import SwiftUI

private struct GameStreamSessionActiveKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var gameStreamSessionActive: Bool {
        get { self[GameStreamSessionActiveKey.self] }
        set { self[GameStreamSessionActiveKey.self] = newValue }
    }
}

/// The shared look of GameStream 2.0.
///
/// Everything visual lives here so a change of mind is one edit rather than
/// twenty. The app targets iOS 26, so Liquid Glass is used directly: glass is
/// applied to floating controls and cards that sit *over* content, and never
/// to a full-screen background, which is the fastest way to make a Liquid
/// Glass interface look muddy.
enum Theme {
    /// Smoky glass for floating chrome, rather than full-page content.
    static let smokeTint = Color(red: 0.045, green: 0.055, blue: 0.085)

    static let cardRadius: CGFloat = 18
    static let tileRadius: CGFloat = 14
    static let heroRadius: CGFloat = 22

    static func canvas(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.035, green: 0.045, blue: 0.065)
            : Color(red: 0.95, green: 0.96, blue: 0.98)
    }

    static func panel(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.075, green: 0.088, blue: 0.12) : .white
    }

    static let cardShape = RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
    static let tileShape = RoundedRectangle(cornerRadius: tileRadius, style: .continuous)
    static let heroShape = RoundedRectangle(cornerRadius: heroRadius, style: .continuous)

    /// The one spacing scale the app uses: 4, 8, 12, 16, 20, 24, 32, 40.
    static let space4: CGFloat = 4
    static let space8: CGFloat = 8
    static let space12: CGFloat = 12
    static let space16: CGFloat = 16
    static let space20: CGFloat = 20
    static let space24: CGFloat = 24
    static let space32: CGFloat = 32
    static let space40: CGFloat = 40

    /// The inset every page leaves around its content.
    static let pageInset: CGFloat = space20

    /// The widest a column of readable text is allowed to become.
    static let readingWidth: CGFloat = 760

    /// The same scale under its older names, kept so existing callers still compile.
    enum Spacing {
        static let xxxSmall: CGFloat = Theme.space4
        static let xxSmall: CGFloat = Theme.space8
        static let xSmall: CGFloat = Theme.space12
        static let small: CGFloat = Theme.space16
        static let medium: CGFloat = Theme.space20
        static let large: CGFloat = Theme.space24
        static let xLarge: CGFloat = Theme.space32
        static let xxLarge: CGFloat = Theme.space40
    }

    /// The shared spacing and surface guides used by scrolling screens.
    static let sectionSpacing = space32
    static let headerSpacing = space12
    static let playerControlInset = space16
    static let cardContentInset = space8
    static let groupedSurfaceInset = space20
    static let shelfGutter = space12
    static let pageBottomClearance = space40
    static let iconSlotWidth = space24
    static let iconLabelSpacing = space12
    static let badgeInset = space8
    static let readableContentMaxWidth: CGFloat = readingWidth
    static let homeContentMaxWidth = readingWidth

    /// Concentric artwork corners inside an inset tile surface.
    static func nestedRadius(outer: CGFloat, inset: CGFloat) -> CGFloat {
        max(space4, outer - inset)
    }

    static var posterRadius: CGFloat { tileRadius }
}

/// The animated backdrop every screen sits on.
///
/// A mesh gradient in the accent colour, slowly drifting. It gives the glass
/// something worth refracting — glass over a flat grey reads as grey.
struct AuroraBackground: View {
    @Environment(\.reloadStyle) private var reload
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.gameStreamSessionActive) private var gameStreamSessionActive
    @EnvironmentObject private var settings: AppSettings

    @State private var drift: CGFloat = 0

    var body: some View {
        ZStack {
            Theme.canvas(scheme)

            if reload && !gameStreamSessionActive {
                Tide(moving: true)
            } else if !gameStreamSessionActive {
                MeshGradient(
                    width: 3,
                    height: 3,
                    points: [
                        .init(0, 0), .init(0.5 + 0.1 * Float(drift), 0), .init(1, 0),
                        .init(0, 0.5), .init(0.5, 0.5 + 0.08 * Float(drift)), .init(1, 0.5),
                        .init(0, 1), .init(0.5 - 0.1 * Float(drift), 1), .init(1, 1)
                    ],
                    colors: mesh
                )
                .ignoresSafeArea()
                .blur(radius: settings.glowIntensity.blur)
                .opacity(min(0.65, (scheme == .dark ? 0.34 : 0.16)
                             * settings.glowIntensity.opacity / AppSettings.GlowIntensity.balanced.opacity))
            }
        }
        .ignoresSafeArea()
        .onAppear { startDrift() }
        .onChange(of: settings.backgroundMotion) { _, _ in startDrift() }
        .onChange(of: reduceMotion) { _, _ in startDrift() }
        .onChange(of: gameStreamSessionActive) { _, _ in startDrift() }
    }

    private func startDrift() {
        guard !reload, !gameStreamSessionActive, !reduceMotion,
              settings.backgroundMotion.duration > 0 else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { drift = 0.5 }
            return
        }
        drift = 0.5
        withAnimation(.easeInOut(duration: settings.backgroundMotion.duration).repeatForever(autoreverses: true)) {
            drift = 1
        }
    }

    private var mesh: [Color] {
        let base = Theme.canvas(scheme)
        let palette = settings.backdrop.previewColors(accent: settings.accent.color)
        let glow = palette[0]
        let secondary = palette[1]
        let deep = palette[2]
        return [
            deep, secondary.opacity(0.72), base,
            glow.opacity(0.38), base, deep.opacity(0.82),
            base, secondary.opacity(0.56), base
        ]
    }
}

/// Applies the user's card treatment consistently to reusable content surfaces.
struct CardSurfaceModifier<S: Shape>: ViewModifier {
    @Environment(\.menuInk) private var ink
    @Environment(\.reloadStyle) private var reload
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.colorScheme) private var scheme
    let shape: S

    @ViewBuilder
    func body(content: Content) -> some View {
        if reload {
            content
                .background(ink.panel, in: InkCut(inset: ink.alternate ? 0 : 7))
                .panelTravel()
                .overlay { LiveMenuArt(surface: .panel) }
                .overlay(alignment: .leading) {
                    Rectangle().fill(ink.edge).frame(width: 3).padding(.vertical, 7)
                        .allowsHitTesting(false)
                }
        } else {
            classic(content)
        }
    }

    @ViewBuilder private func classic(_ content: Content) -> some View {
        switch settings.cardSurface {
        case .glass:
            content.background(.thinMaterial, in: shape)
                .overlay(shape.stroke(Color.primary.opacity(0.10), lineWidth: 1).allowsHitTesting(false))
        case .tinted:
            content.background(settings.accent.color.opacity(0.12), in: shape)
                .background(Theme.panel(scheme), in: shape)
                .overlay(shape.stroke(settings.accent.color.opacity(0.35), lineWidth: 1).allowsHitTesting(false))
        case .solid:
            content.background(Theme.panel(scheme), in: shape)
                .overlay(shape.stroke(Color.primary.opacity(0.08), lineWidth: 1).allowsHitTesting(false))
        }
    }
}

/// A raised surface for content that sits above the backdrop.
struct GlassCard<Content: View>: View {
    var padding: CGFloat = Theme.groupedSurfaceInset
    var tinted = false
    @ViewBuilder var content: Content

    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        content
            .padding(padding)
            .modifier(CardSurfaceModifier(shape: Theme.cardShape))
    }
}

/// A circular glass control, used for every floating icon button.
struct GlassIconButton: View {
    let systemImage: String
    var label: String
    var prominent = false
    let action: () -> Void

    var body: some View {
        // The two styles are spelled out rather than erased into one value:
        // button styles are not interchangeable values, and wrapping them
        // costs more than the duplication saves.
        Group {
            if prominent {
                Button(action: action) { icon }.buttonStyle(.glassProminent)
            } else {
                Button(action: action) { icon }.buttonStyle(.glass)
            }
        }
        .buttonBorderShape(.circle)
        .accessibilityLabel(label)
    }

    private var icon: some View {
        Image(systemName: systemImage)
            .reloadBounce(systemImage)
            .font(.system(size: 15, weight: .semibold))
            // The glyph is small, but the target is not: these are pressed
            // one-handed, so the whole button is given Apple's minimum.
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }
}

/// A small piece of labelled data: playtime, session count, resolution.
struct StatChip: View {
    @Environment(\.interfaceMotion) private var motion
    let value: String
    let caption: String
    var systemImage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space8) {
            Image(systemName: systemImage ?? "square")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tint)
                .opacity(systemImage == nil ? 0 : 1)
                .frame(width: Theme.iconSlotWidth, height: Theme.iconSlotWidth)
                .accessibilityHidden(true)
            Text(value)
                .font(.title3.weight(.bold))
                .monospacedDigit()
                .contentTransition(.numericText())
                .animation(motion.feedback, value: value)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(caption)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(Theme.groupedSurfaceInset)
        .modifier(CardSurfaceModifier(shape: Theme.cardShape))
    }
}

/// A selectable capsule, used for genres and library filters.
struct FilterChip: View {
    @Environment(\.interfaceMotion) private var motion
    @Environment(\.menuInk) private var ink
    @Environment(\.reloadStyle) private var reload
    let title: String
    let isSelected: Bool
    let action: () -> Void

    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Button(action: action) {
            Text(reload ? title.uppercased() : title)
                .font(reload ? ink.type(19) : .subheadline.weight(.semibold))
                .padding(.horizontal, Theme.space12)
                .padding(.vertical, Theme.space8)
                .foregroundStyle(reload ? (isSelected ? Color.black : ink.accent) : (isSelected ? settings.accent.color : Color.primary))
                // The chip was thirty-eight points tall, which is under
                // Apple's minimum: a filter is tapped one-handed, so the
                // target is given the height a finger can find.
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background {
            if reload {
                InkCut().fill(isSelected ? Color.white : ink.panel)
                    .shadow(color: isSelected ? ink.signal : .clear, radius: 0, x: 3, y: 2)
            } else {
                Capsule().fill(isSelected ? settings.accent.color.opacity(0.16) : Color.primary.opacity(0.045))
                    .overlay(Capsule().stroke(isSelected ? settings.accent.color.opacity(0.7) : Color.primary.opacity(0.08)))
            }
        }
        .scaleEffect(isSelected && motion == .full ? 1.035 : 1)
        .animation(motion.feedback, value: isSelected)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

/// The title above every section, with an optional trailing action.
struct SectionHeader: View {
    @Environment(\.menuInk) private var ink
    @Environment(\.reloadStyle) private var reload
    let title: String
    var subtitle: String?
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: Theme.space4) {
                if reload {
                    HStack(spacing: 6) {
                        InkCut(inset: 4).fill(ink.signal).frame(width: 10, height: 22)
                        ReloadHeading(text: title, size: 27)
                    }
                    .reloadEntry(.heading)
                } else {
                    Text(title).font(.title2.weight(.bold))
                }
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: Theme.space8)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(.tint)
            }
        }
    }
}

/// Editorial page heading shared by the main destinations.
struct ArcveilPageHeader: View {
    @Environment(\.menuInk) private var ink
    @Environment(\.reloadStyle) private var reload
    let eyebrow: String
    let title: String
    let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if ink.alternate {
                Text(eyebrow.uppercased()).font(.caption.bold().monospaced()).tracking(3).foregroundStyle(ink.accent)
                ReloadHeading(text: title, size: 42).reloadEntry(.heading)
                Rectangle().fill(ink.edge).frame(height: ink.comic ? 4 : 1).reloadDraw()
            } else if reload {
                Text(eyebrow.uppercased()).font(.caption2.bold().italic()).tracking(1.4)
                    .foregroundStyle(.black).padding(.horizontal, 14).padding(.vertical, 4)
                    .background(ink.accent, in: InkCut())
                    .accessibilityHidden(true)
                    .reloadEntry(.heading)
                ReloadHeading(text: title, size: 44)
                    .padding(.horizontal, 12)
                    .background(ink.shade, in: InkCut())
                    .overlay(alignment: .leading) {
                        InkCut().fill(ink.signal).frame(width: 10).offset(x: -3)
                    }
                    .rotationEffect(.degrees(-2), anchor: .leading)
                    .padding(.top, 5)
                    .reloadEntry(.heading, index: 1)
            } else {
                Text(eyebrow.uppercased()).font(.caption2.weight(.heavy).monospaced())
                    .tracking(2).foregroundStyle(.tint).accessibilityHidden(true)
                Text(title).font(.system(.largeTitle, design: .default).weight(.heavy))
                    .accessibilityAddTraits(.isHeader).fixedSize(horizontal: false, vertical: true)
            }
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Native Liquid Glass with a restrained smoky tint. Reduce Transparency
/// retains a solid, legible surface instead of a translucent one.
struct SmokeGlass<S: Shape>: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let shape: S
    var dark = false

    @ViewBuilder
    func body(content: Content) -> some View {
        let smoky = dark || scheme == .dark
        let tint = smoky ? Theme.smokeTint : Color.white
        if reduceTransparency {
            content.background(smoky ? Theme.smokeTint : Theme.panel(scheme), in: shape)
        } else {
            content.glassEffect(.regular.tint(tint.opacity(smoky ? 0.68 : 0.18)), in: shape)
        }
    }
}
