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

/// A static surface and rising bubbles. No display link, blur or per-frame drawing.
struct Tide: View {
    var bright = false
    var body: some View {
        LinearGradient(colors: bright
            ? [ReloadInk.aqua, Color(red: 0, green: 0.46, blue: 0.95), ReloadInk.blue, Color(red: 0.01, green: 0.05, blue: 0.64)]
            : [Color(red: 0.01, green: 0.27, blue: 0.62), ReloadInk.panel, ReloadInk.deep, Color(red: 0, green: 0.02, blue: 0.12)],
            startPoint: .top, endPoint: .bottom)
        .overlay {
            Canvas { context, size in
                let w = size.width, h = size.height
                for i in 0..<32 {
                    let x = w * CGFloat((i * 47) % 101) / 100
                    let y = h * CGFloat((i * i + i * 13) % 53) / 420
                    let width = w * CGFloat(5 + i % 10) / 100
                    var ripple = Path()
                    ripple.move(to: CGPoint(x: x - width, y: y))
                    ripple.addLine(to: CGPoint(x: x, y: y - 6))
                    ripple.addLine(to: CGPoint(x: x + width, y: y + 1))
                    ripple.addLine(to: CGPoint(x: x + width / 4, y: y + 4))
                    ripple.closeSubpath()
                    context.fill(ripple, with: .color(.white.opacity(bright ? 0.23 : 0.055)))
                }
                for i in 1...23 {
                    let diameter = CGFloat(4 + (i * i * 7) % 52)
                    let x = w * CGFloat((i * 67) % 103) / 100
                    let y = h * CGFloat((i * 39) % 97) / 100
                    let orb = Path(ellipseIn: CGRect(x: x, y: y, width: diameter, height: diameter))
                    let tint = ReloadInk.aqua.opacity(bright ? 0.18 : 0.06)
                    if i % 3 == 0 { context.stroke(orb, with: .color(tint), lineWidth: 2) }
                    else { context.fill(orb, with: .color(tint)) }
                }
            }
        }
        .clipped().accessibilityHidden(true).allowsHitTesting(false)
    }
}

struct UndertowArt: View {
    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let w = min(geo.size.width * 0.47, h * 0.57)
            Image("Undertow")
                .resizable().scaledToFill()
                .frame(width: w, height: h, alignment: .trailing)
                .clipped()
                .shadow(color: ReloadInk.deep.opacity(0.28), radius: 0, x: 6, y: 0)
        }
        .allowsHitTesting(false).accessibilityHidden(true)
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

private struct CommandStyle: ButtonStyle {
    let primary: Bool
    let index: Int
    @Environment(\.accessibilityReduceMotion) private var reduced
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
            .offset(x: configuration.isPressed && !reduced ? 6 : 0)
            .animation(reduced ? nil : .easeOut(duration: 0.13), value: configuration.isPressed)
    }
}

/// Real actions in a diagonal stack. Only the entire stack is tilted so the
/// touch targets remain adjacent, even in the smallest landscape window.
struct ReloadMenu: View {
    let game: Game?
    let resume: Bool
    let play: (Game) -> Void
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.verticalSizeClass) private var vertical
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var ready = false
    private var compact: Bool { vertical == .compact }
    private var rows: CGFloat { textSize.isAccessibilitySize ? 58 : compact ? 46 : 51 }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let menuWidth = min(w * 0.53, 345)
            let pointSize = min(rows * 0.94, menuWidth * 0.237)
            ZStack(alignment: .topTrailing) {
                Tide(bright: true)
                UndertowArt()
                VStack(alignment: .trailing, spacing: 0) {
                    Text(Date.now, format: .dateTime.month(.twoDigits).day(.twoDigits).weekday(.abbreviated))
                        .textCase(.uppercase)
                        .font(.system(size: 18, weight: .black).width(.condensed).italic())
                        .foregroundStyle(.black)
                        .padding(.horizontal, 10).padding(.vertical, 3)
                        .background(.white).border(.black, width: 2)
                    Text("ARCVEIL").tracking(2).font(.system(size: 10, weight: .black))
                        .foregroundStyle(.white).padding(.horizontal, 10).padding(.vertical, 2).background(.black)
                }.padding(.trailing, 14).padding(.top, 8)
                VStack(alignment: .leading, spacing: 0) {
                    entry(game == nil ? "Browse" : resume ? "Resume" : "Play", 0, pointSize) {
                        if let game { play(game) } else { RootView.Navigator.shared.tab = .search }
                    }
                    entry("Library", 1, pointSize) { RootView.Navigator.shared.showLibrary() }
                    entry("Discover", 2, pointSize) { RootView.Navigator.shared.tab = .search }
                    entry("Insights", 3, pointSize) { RootView.Navigator.shared.tab = .stats }
                    entry("System", 4, pointSize) { RootView.Navigator.shared.tab = .settings }
                }
                .frame(width: menuWidth)
                .rotationEffect(.degrees(textSize.isAccessibilitySize ? 0 : -10))
                .position(x: w * 0.69, y: geo.size.height * 0.52)
                .offset(x: ready || reduced ? 0 : 28)
                .opacity(ready || reduced ? 1 : 0)
                VStack(spacing: 0) {
                    Spacer()
                    HStack(spacing: 7) {
                        Image(systemName: game == nil ? "magnifyingglass" : "play.fill")
                            .font(.caption).foregroundStyle(ReloadInk.aqua)
                        Text(game?.title ?? "Browse games")
                            .font(.subheadline.bold().italic()).lineLimit(1)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.down")
                    }
                    .foregroundStyle(.white).padding(.horizontal, 13).frame(minHeight: 40)
                    .background(ReloadInk.deep.opacity(0.93))
                }
                .allowsHitTesting(false)
            }
            .clipped()
        }
        .frame(height: rows * 5 + (compact ? 132 : 154))
        .onAppear { withAnimation(reduced ? nil : .easeOut(duration: 0.28)) { ready = true } }
    }

    private func entry(_ title: String, _ index: Int, _ size: CGFloat,
                       action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title.uppercased())
                .font(ReloadInk.type(size))
                .tracking(-1)
                .lineLimit(1).minimumScaleFactor(0.62)
                .frame(height: rows)
        }
        .buttonStyle(CommandStyle(primary: index == 0, index: index))
        .accessibilityLabel(index == 0 && game != nil ? title + " " + (game?.title ?? "") : title)
    }
}

struct ReloadDock: View {
    let selected: RootView.MainTab
    let choose: (RootView.MainTab) -> Void
    var body: some View {
        HStack(spacing: 0) {
            item(.home, "Play", "play.fill")
            item(.library, "Library", "square.stack.fill")
            item(.search, "Discover", "magnifyingglass")
            item(.stats, "Insights", "chart.bar.fill")
            item(.settings, "System", "gearshape.fill")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(ReloadInk.deep)
        .overlay(alignment: .top) { Rectangle().fill(ReloadInk.aqua).frame(height: 2) }
    }

    private func item(_ tab: RootView.MainTab, _ title: String, _ icon: String) -> some View {
        Button { choose(tab) } label: {
            VStack(spacing: 2) {
                Image(systemName: icon).font(.system(size: 16, weight: .bold))
                Text(title.uppercased()).font(.system(size: 12, weight: .black).width(.condensed).italic())
                    .lineLimit(1).minimumScaleFactor(0.64)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(selected == tab ? Color.black : ReloadInk.aqua)
            .background {
                if selected == tab {
                    InkCut(inset: 8).fill(.white)
                        .shadow(color: ReloadInk.red, radius: 0, x: 3, y: 2)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected == tab ? .isSelected : [])
    }
}
