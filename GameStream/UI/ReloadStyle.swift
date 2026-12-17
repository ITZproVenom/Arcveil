import SwiftUI

extension EnvironmentValues {
    @Entry var reloadStyle = true
}

enum ReloadInk {
    static let deep = Color(red: 0.008, green: 0.035, blue: 0.19)
    static let blue = Color(red: 0.01, green: 0.18, blue: 0.78)
    static let aqua = Color(red: 0.25, green: 0.99, blue: 1)
    static let sky = Color(red: 0.03, green: 0.76, blue: 1)
    static let red = Color(red: 0.95, green: 0.015, blue: 0.09)
    static let panel = Color(red: 0.006, green: 0.07, blue: 0.32)
    static func type(_ size: CGFloat) -> Font {
        .system(size: size, weight: .black).width(.compressed).italic()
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

/// Static promotional portrait from ATLUS's Persona 3 Reload site.
/// The transparent square has a centered figure with wide empty margins.
struct ReloadPortrait: View {
    static let source = URL(string: "https://p3re.jp/en/")!
    private static let url = source.appendingPathComponent(
        "resources/img/top/character_modal/img_character1_f234d553552dd807c323dfecb0663805.webp"
    )
    var trailing = false
    @State private var image: UIImage?

    var body: some View {
        GeometryReader { geo in
            if let image {
                let w = geo.size.width, h = geo.size.height
                let side = min(w * 1.82, h * 2.06)
                Image(uiImage: image)
                    .resizable().scaledToFit()
                    .frame(width: side, height: side)
                    .position(x: w * (trailing ? 0.79 : 0.20), y: side * 0.405 + h * (trailing ? 0.025 : 0.15))
            }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task {
            guard image == nil else { return }
            let loaded = await PosterCache.shared.image(for: Self.url)
            if !Task.isCancelled { image = loaded }
        }
    }
}

struct ReloadHeading: View {
    let text: String
    var size: CGFloat = 40
    var body: some View {
        Text(text.uppercased())
            .font(ReloadInk.type(size))
            .tracking(-0.7)
            .lineLimit(1).minimumScaleFactor(0.5)
            .foregroundStyle(.white)
            .shadow(color: ReloadInk.blue, radius: 0, x: 3, y: 3)
            .padding(.trailing, 6)
            .accessibilityAddTraits(.isHeader)
    }
}

struct CommandStyle: ButtonStyle {
    let primary: Bool
    let index: Int
    @Environment(\.interfaceMotion) private var motion
    func makeBody(configuration: Configuration) -> some View {
        let selected = configuration.isPressed || primary
        let rest = index.isMultiple(of: 2) ? ReloadInk.aqua : Color(red: 0.29, green: 0.86, blue: 1)
        return configuration.label
            .foregroundStyle(LinearGradient(stops: [
                .init(color: selected ? .black : rest, location: 0.41),
                .init(color: selected ? ReloadInk.red : rest, location: 0.42)
            ], startPoint: .top, endPoint: .bottom))
            .shadow(color: selected ? .clear : ReloadInk.deep, radius: 0, x: 2, y: 2)
            .padding(.horizontal, 13)
            .background {
                if selected {
                    InkCut(inset: 18).fill(.white)
                        .shadow(color: Color.pink, radius: 0, x: 4, y: 3)
                        .scaleEffect(x: 1.13, y: 0.64)
                        .rotationEffect(.degrees(-4))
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
            if compact {
                InkCut(inset: 9).fill(ReloadInk.panel)
                    .overlay { InkCut(inset: 9).stroke(ReloadInk.aqua, lineWidth: 1) }
                    .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
            } else {
                ReloadInk.deep.overlay(alignment: .top) { Rectangle().fill(ReloadInk.aqua).frame(height: 2) }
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
                    Text(title.uppercased()).font(.system(size: 12, weight: .black).width(.condensed).italic())
                        .lineLimit(1).minimumScaleFactor(0.64)
                }
            }
            .frame(maxWidth: .infinity, minHeight: compact ? Self.compactButton : Self.expandedButton)
            .foregroundStyle(selected == tab ? Color.black : ReloadInk.aqua)
            .background {
                if selected == tab {
                    InkCut(inset: compact ? 6 : 8).fill(.white)
                        .padding(.vertical, compact ? 5 : 0)
                        .matchedGeometryEffect(id: "selection", in: highlight)
                        .shadow(color: ReloadInk.red, radius: 0, x: 3, y: 2)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(ReloadPress())
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected == tab ? .isSelected : [])
    }
}
