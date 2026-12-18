import SwiftUI

extension EnvironmentValues {
    @Entry var menuInk = MenuInk(theme: .reload)
    @Entry var selectMenuTheme: (@MainActor (MenuTheme) -> Void)? = nil
    // Both illustrated menus share navigation, gestures and layout.
    var reloadStyle: Bool { menuInk.theme.usesCustomMenu }
}

struct MenuInk: Equatable {
    let theme: MenuTheme
    var terminal: Bool { theme == .nier }
    var comic: Bool { theme == .spider }
    var alternate: Bool { terminal || comic }
    var paper: Color { Color(red: 0.87, green: 0.85, blue: 0.77) }
    var phantom: Bool { theme == .persona5 }
    var deep: Color { terminal ? Color(white: 0.115) : comic ? Color(red: 0.075, green: 0.018, blue: 0.18) : phantom ? .black : Color(red: 0.008, green: 0.035, blue: 0.19) }
    var shade: Color { terminal ? Color(white: 0.32) : comic ? .purple : phantom ? Color(red: 0.73, green: 0, blue: 0.07) : Color(red: 0.01, green: 0.18, blue: 0.78) }
    var accent: Color { terminal ? paper : comic ? .yellow : phantom ? .white : Color(red: 0.25, green: 0.99, blue: 1) }
    var signal: Color { terminal ? Color(white: 0.28) : comic ? Color(red: 0.87, green: 0.02, blue: 0.37) : phantom ? Color(red: 0.91, green: 0, blue: 0.12) : Color(red: 0.95, green: 0.015, blue: 0.09) }
    var panel: Color { terminal ? Color(red: 0.24, green: 0.235, blue: 0.21) : comic ? Color(red: 0.19, green: 0.06, blue: 0.38) : phantom ? Color(white: 0.09) : Color(red: 0.006, green: 0.07, blue: 0.32) }
    var edge: Color { phantom ? signal : accent }

    func type(_ size: CGFloat) -> Font {
        if terminal { return .system(size: size * 0.70, weight: .medium, design: .monospaced) }
        if comic { return .system(size: size * 0.9, weight: .black, design: .rounded).italic() }
        return .system(size: size, weight: .black).width(phantom ? .condensed : .compressed).italic()
    }
}

struct InkCut: Shape {
    var inset: CGFloat = 10
    func path(in rect: CGRect) -> Path {
        let d = min(inset, rect.width / 5)
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + d, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - d, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

/// A still, separate from the animated backdrop and theme switch.
struct MenuPortrait: View {
    @Environment(\.menuInk) private var ink
    var trailing = false
    @State private var loaded: URL?
    @State private var image: UIImage?

    var body: some View {
        GeometryReader { geo in
            if !ink.alternate, loaded == ink.theme.portrait, let image {
                let w = geo.size.width, h = geo.size.height
                if ink.phantom {
                    // The head sits just to the right of center in the source.
                    let height = min(w * 1.18, h * 1.28)
                    let center = w * (trailing ? 0.76 : 0.19) - height * 0.097
                    Image(uiImage: image)
                        .resizable().scaledToFit()
                        .frame(height: height)
                        .position(x: center, y: height * 0.5 + h * (trailing ? 0.035 : 0.15))
                } else {
                    let side = min(w * 1.82, h * 2.06)
                    Image(uiImage: image)
                        .resizable().scaledToFit()
                        .frame(width: side, height: side)
                        .position(x: w * (trailing ? 0.79 : 0.20), y: side * 0.405 + h * (trailing ? 0.025 : 0.15))
                }
            }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: ink.theme.portrait) {
            guard !ink.alternate, let url = ink.theme.portrait, loaded != url else { return }
            let result = await PosterCache.shared.image(for: url)
            guard !Task.isCancelled, let result else { return }
            image = result
            loaded = url
        }
    }
}

struct ReloadHeading: View {
    @Environment(\.menuInk) private var ink
    let text: String
    var size: CGFloat = 40
    var body: some View {
        Text(text.uppercased())
            .font(ink.type(size))
            .tracking(ink.terminal ? 2 : -0.7)
            .lineLimit(1).minimumScaleFactor(0.5)
            .foregroundStyle(.white)
            .shadow(color: ink.comic ? .cyan : .clear, radius: 0, x: -2, y: -1)
            .shadow(color: ink.terminal ? .clear : ink.comic ? ink.signal : ink.shade, radius: 0, x: 3, y: 3)
            .padding(.trailing, 6)
            .accessibilityAddTraits(.isHeader)
    }
}

struct CommandStyle: ButtonStyle {
    @Environment(\.menuInk) private var ink
    let primary: Bool
    let index: Int
    @Environment(\.interfaceMotion) private var motion
    func makeBody(configuration: Configuration) -> some View {
        let selected = configuration.isPressed || primary
        let rest = index.isMultiple(of: 2) ? ink.accent : Color(red: 0.29, green: 0.86, blue: 1)
        return Group {
            if ink.phantom {
                configuration.label
                    .foregroundStyle(selected ? Color.black : .white)
                    .padding(.horizontal, 17)
                    .background {
                        PaperStrip().fill(selected ? Color.white : .black)
                            .overlay { PaperStrip().stroke(selected ? Color.black : .white, lineWidth: 1.5) }
                            .shadow(color: selected ? ink.signal : .black, radius: 0, x: 4, y: 4)
                            .scaleEffect(x: 1.03, y: 0.88)
                    }
                    .overlay(alignment: .leading) {
                        if selected {
                            CutStar().fill(ink.signal)
                                .overlay { CutStar().stroke(.black, lineWidth: 2) }
                                .frame(width: 27, height: 27)
                                .rotationEffect(.degrees(12)).offset(x: -13)
                                .allowsHitTesting(false)
                        }
                    }
                    .rotationEffect(.degrees(index.isMultiple(of: 2) ? -2 : 2))
                    .offset(x: index.isMultiple(of: 2) ? 0 : 6)
            } else {
                configuration.label
                    .foregroundStyle(LinearGradient(stops: [
                        .init(color: selected ? .black : rest, location: 0.41),
                        .init(color: selected ? ink.signal : rest, location: 0.42)
                    ], startPoint: .top, endPoint: .bottom))
                    .shadow(color: selected ? .clear : ink.deep, radius: 0, x: 2, y: 2)
                    .padding(.horizontal, 13)
                    .background {
                        if selected {
                            InkCut(inset: 18).fill(.white)
                                .shadow(color: Color.pink, radius: 0, x: 4, y: 3)
                                .scaleEffect(x: 1.13, y: 0.64)
                                .rotationEffect(.degrees(-4))
                        }
                    }
            }
        }
            .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
            .contentShape(Rectangle())
            .offset(x: configuration.isPressed && motion == .full ? 9 : 0)
            .scaleEffect(configuration.isPressed && motion != .off ? 0.96 : 1, anchor: .leading)
            .animation(motion.feedback, value: configuration.isPressed)
    }
}

struct ReloadDock: View {
    @Environment(\.menuInk) private var ink
    private static let expandedButton: CGFloat = 48
    private static let compactButton: CGFloat = 44
    private static let expandedInset: CGFloat = 4
    private static let compactInset: CGFloat = 2
    static let expandedHeight = expandedButton + 2 * expandedInset
    static let compactHeight = compactButton + 2 * compactInset

    @Namespace private var highlight
    @Environment(\.interfaceMotion) private var motion
    let selected: RootView.MainTab
    let compact: Bool
    let resume: Bool
    let choose: (RootView.MainTab) -> Void
    var body: some View {
        HStack(spacing: 0) {
            item(.home, "Play", "play.fill")
            item(.library, "Library", "square.stack.fill")
            item(.search, "Discover", "magnifyingglass")
            item(.stats, "Insights", "chart.bar.fill")
            item(.settings, "System", "gearshape.fill")
            if compact && resume { ResumeAccessory(compact: true) }
        }
        .animation(motion.feedback, value: selected)
        .padding(.horizontal, compact ? 10 : 6)
        .padding(.vertical, compact ? Self.compactInset : Self.expandedInset)
        .frame(maxWidth: compact ? (resume ? 308 : 264) : .infinity)
        .background {
            if ink.alternate {
                RoundedRectangle(cornerRadius: ink.comic ? 26 : 0).fill(ink.deep)
                    .overlay { RoundedRectangle(cornerRadius: ink.comic ? 26 : 0).stroke(ink.accent, lineWidth: ink.comic ? 3 : 1) }
            } else if compact {
                InkCut(inset: 9).fill(ink.panel)
                    .overlay { InkCut(inset: 9).stroke(ink.edge, lineWidth: 1) }
                    .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
            } else {
                ink.deep.overlay(alignment: .top) { Rectangle().fill(ink.edge).frame(height: 2) }
            }
        }
    }

    private func item(_ tab: RootView.MainTab, _ title: String, _ icon: String) -> some View {
        Button { choose(tab) } label: {
            VStack(spacing: 2) {
                Image(systemName: icon).font(.system(size: 16, weight: .bold))
                    .scaleEffect(motion == .full && selected == tab ? 1.12 : 1)
                    .reloadBounce(selected == tab)
                if !compact {
                    Text(title.uppercased()).font(ink.alternate ? ink.type(14) : .system(size: 12, weight: .black).width(.condensed).italic())
                        .lineLimit(1).minimumScaleFactor(0.64)
                }
            }
            .frame(maxWidth: .infinity, minHeight: compact ? Self.compactButton : Self.expandedButton)
            .foregroundStyle(selected == tab ? Color.black : ink.accent)
            .background {
                if selected == tab {
                    Group {
                        if ink.terminal { Rectangle().fill(ink.paper) }
                        else if ink.comic { Capsule().fill(.yellow).rotationEffect(.degrees(-6)) }
                        else if ink.phantom { PaperStrip().fill(.white) }
                        else { InkCut(inset: compact ? 6 : 8).fill(.white) }
                    }
                        .overlay { LiveMenuArt(surface: .dock).padding(.horizontal, 12) }
                        .padding(.vertical, compact ? 5 : 0)
                        .matchedGeometryEffect(id: "selection", in: highlight)
                        .shadow(color: ink.signal, radius: 0, x: 3, y: 2)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(ReloadPress())
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected == tab ? .isSelected : [])
    }
}
