import SwiftUI

extension EnvironmentValues {
    @Entry var interfaceMotion: InterfaceMotion = .off
    @Entry var introCoversMenu = false
}

extension InterfaceMotion {
    var feedback: Animation? {
        switch self {
        case .full: .spring(duration: 0.27, bounce: 0.22)
        case .subtle: .easeOut(duration: 0.14)
        case .off: nil
        }
    }
}

enum ReloadEntry {
    case command, heading, stamp, row, tile
}

extension View {
    func reloadEntry(_ kind: ReloadEntry, index: Int = 0) -> some View {
        modifier(Arrival(kind: kind, index: index))
    }

    func reloadDraw(vertical: Bool = false) -> some View {
        modifier(ChartReveal(vertical: vertical))
    }

    func reloadShelfMotion(classic: Bool = false) -> some View {
        modifier(ShelfMotion(classic: classic))
    }

    func reloadBounce<Value: Equatable>(_ value: Value) -> some View {
        modifier(IconBounce(value: value))
    }
}

private struct IconBounce<Value: Equatable>: ViewModifier {
    let value: Value
    @Environment(\.interfaceMotion) private var motion
    @ViewBuilder func body(content: Content) -> some View {
        if motion == .full {
            content.symbolEffect(.bounce, options: .nonRepeating, value: value)
        } else { content }
    }
}

/// Animate presentation only. No delay to the button action or the data
/// source, and no per-frame layout changes for the scroll observer.
private struct Arrival: ViewModifier {
    let kind: ReloadEntry
    let index: Int
    @Environment(\.menuInk) private var ink
    @Environment(\.interfaceMotion) private var motion
    @Environment(\.introCoversMenu) private var covered
    @State private var settled = false

    private var origin: CGSize {
        switch kind {
        case .command: CGSize(width: 74, height: -10)
        case .heading: CGSize(width: -30, height: 4)
        case .stamp: CGSize(width: 6, height: -16)
        case .row: CGSize(width: 15, height: 2)
        case .tile: CGSize(width: 0, height: 12)
        }
    }

    func body(content: Content) -> some View {
        let entering = !settled && motion == .full
        let tilt: Double = ink.terminal ? 0 : ink.comic ? (index.isMultiple(of: 2) ? -9 : 9) : kind == .stamp ? 14 : kind == .command ? -5 : 0
        let scale: CGFloat = ink.terminal ? 1 : ink.comic ? 1.13 : kind == .stamp ? 1.28 : kind == .tile ? 0.94 : 1
        let panel = kind == .tile || kind == .row
        let unfolding = entering && panel && ink.terminal
        let swinging = entering && panel && ink.comic
        content
            .overlay {
                if panel && motion == .full && ink.alternate && !covered {
                    PanelTrace(ink: ink).id(ink.theme)
                }
            }
            .scaleEffect(x: unfolding ? 0.78 : 1, y: unfolding ? 0.45 : 1, anchor: .topLeading)
            .rotation3DEffect(.degrees(swinging ? (index.isMultiple(of: 2) ? -38 : 38) : 0),
                              axis: (x: 0.3, y: 1, z: 0), anchor: .top, perspective: 0.36)
            .opacity(settled || motion == .off ? 1 : motion == .full ? 0.34 : 0.8)
            .scaleEffect(entering ? scale : 1)
            .rotationEffect(.degrees(entering ? tilt : 0))
            .offset(entering ? (ink.terminal ? CGSize(width: -20, height: 0) : origin) : .zero)
            .onAppear { if !covered { enter() } }
            .onChange(of: covered) { _, hidden in
                if hidden { settled = false } else { enter() }
            }
            .onDisappear {
                // Replay the menu on return. Recycled rows need no exit animation.
                if ink.alternate || kind == .command || kind == .heading || kind == .stamp { settled = false }
            }
    }

    private func enter() {
        guard !settled else { return }
        let duration = kind == .row || kind == .tile ? 0.23 : 0.37
        let animation = ink.terminal ? Animation.easeOut(duration: duration + 0.08)
            : Animation.spring(duration: ink.comic ? 0.42 : duration, bounce: ink.comic || kind == .stamp ? 0.32 : 0.15)
        withAnimation(motion == .full ? animation.delay(motion.delay(index)) : motion.feedback) {
            settled = true
        }
    }
}

struct ReloadPress: ButtonStyle {
    @Environment(\.menuInk) private var ink
    @Environment(\.interfaceMotion) private var motion
    func makeBody(configuration: Configuration) -> some View {
        let down = configuration.isPressed
        configuration.label
            .opacity(down && motion == .off ? 0.66 : 1)
            .scaleEffect(down && motion != .off ? (motion == .full ? 0.95 : 0.985) : 1)
            .rotationEffect(.degrees(down && ink.comic && motion == .full ? -3 : 0))
            .offset(x: down && ink.terminal && motion == .full ? 4 : 0)
            .brightness(down && motion == .full ? 0.1 : 0)
            .animation(down && motion != .off ? .easeOut(duration: 0.08) : motion.feedback, value: down)
    }
}

private struct ShelfMotion: ViewModifier {
    let classic: Bool
    @Environment(\.menuInk) private var ink
    @Environment(\.reloadStyle) private var reload
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.interfaceMotion) private var motion
    @ViewBuilder func body(content: Content) -> some View {
        if motion == .full {
            let angle = ink.comic ? 10.0 : ink.terminal ? 0.0 : 2.5
            content.scrollTransition(.interactive, axis: .horizontal) { view, phase in
                view.scaleEffect(phase.isIdentity ? 1 : 0.94)
                    .rotationEffect(.degrees(phase.value * angle))
                    .opacity(phase.isIdentity ? 1 : 0.75)
            }
        } else if classic && !reload && !reduceMotion {
            content.scrollTransition(axis: .horizontal) { view, phase in
                view.opacity(phase.isIdentity ? 1 : 0.7)
                    .scaleEffect(phase.isIdentity ? 1 : 0.94)
            }
        } else { content }
    }
}

/// Reveal the real plotted data. Never interpolate the underlying measurements.
private struct ChartReveal: ViewModifier {
    let vertical: Bool
    @Environment(\.interfaceMotion) private var motion
    @State private var open = false
    @ViewBuilder func body(content: Content) -> some View {
        if motion == .full {
            content.mask {
                Rectangle().scaleEffect(x: vertical || open ? 1 : 0, y: !vertical || open ? 1 : 0,
                                        anchor: vertical ? .bottom : .leading)
            }
            .onAppear { withAnimation(.easeOut(duration: 0.5)) { open = true } }
            .onDisappear { open = false }
        } else { content }
    }
}

/// A directional accent over the destination. Only this decoration gets
/// a fresh identity, preserving search focus and the navigation stacks.
struct TabStreak: View {
    @Environment(\.menuInk) private var ink
    let selection: RootView.MainTab
    @Environment(\.interfaceMotion) private var motion
    @State private var pass = 0
    @State private var reverse = false

    var body: some View {
        Color.clear
            .overlay {
                if motion == .full && pass > 0 {
                    if ink.alternate {
                        WorldPulse(ink: ink, reverse: reverse).id(pass)
                    } else { InkSweep(reverse: reverse).id(pass) }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: selection) { old, new in
                guard motion == .full else { return }
                let order = RootView.MainTab.allCases
                reverse = (order.firstIndex(of: old) ?? 0) > (order.firstIndex(of: new) ?? 0)
                pass &+= 1
            }
            .onChange(of: motion) { _, _ in pass = 0 }
    }
}

struct InkSweep: View {
    @Environment(\.menuInk) private var ink
    var reverse = false
    @State private var crossed = false
    var body: some View {
        GeometryReader { geo in
            let travel = geo.size.width / 2 + geo.size.height * 0.21 + 70
            HStack(spacing: 6) {
                Rectangle().fill(ink.signal.opacity(0.48)).frame(width: 3)
                Rectangle().fill(ink.accent.opacity(0.22)).frame(width: 42)
                Rectangle().fill(.white.opacity(0.55)).frame(width: 7)
            }
            .frame(height: geo.size.height * 1.45)
            .rotationEffect(.degrees(reverse ? -17 : 17))
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
            .offset(x: crossed == reverse ? -travel : travel)
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { withAnimation(.easeInOut(duration: 0.36)) { crossed = true } }
    }
}

/// Visual effects only. Scroll geometry, focus and the control hierarchy stay intact.
extension View {
    func panelTravel() -> some View { modifier(PanelTravel()) }
}

private struct PanelTravel: ViewModifier {
    @Environment(\.menuInk) private var ink
    @Environment(\.interfaceMotion) private var motion

    func body(content: Content) -> some View {
        let active = motion == .full && ink.alternate
        let tilt = active && ink.comic ? 3.8 : 0.0
        let drift: CGFloat = active && ink.terminal ? 10 : 0
        let edge: CGFloat = active ? 0.965 : 1
        content.scrollTransition(.interactive, axis: .vertical) { view, phase in
            view.scaleEffect(phase.isIdentity ? 1 : edge)
                .rotationEffect(.degrees(phase.value * tilt))
                .offset(x: CGFloat(phase.value) * drift)
        }
    }
}

/// A one-shot trace, independent of the panel's data and the scroll position.
private struct PanelTrace: View {
    let ink: MenuInk
    @State private var drawn = false
    @State private var faded = false
    var body: some View {
        ZStack {
            if !faded {
                if ink.terminal {
                    GeometryReader { geo in
                        Rectangle().fill(ink.paper.opacity(0.68))
                            .frame(height: 1)
                            .offset(y: drawn ? geo.size.height : 0)
                    }
                } else {
                    Rectangle().trim(from: 0, to: drawn ? 1 : 0)
                        .stroke(Color.cyan, lineWidth: 3)
                    Rectangle().trim(from: 0, to: drawn ? 1 : 0)
                        .stroke(ink.signal, lineWidth: 2).rotationEffect(.degrees(180))
                }
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
        .onAppear {
            drawn = false
            faded = false
            withAnimation(.easeOut(duration: 0.43)) { drawn = true }
        }
        .task {
            do { try await Task.sleep(for: .milliseconds(440)) } catch { return }
            withAnimation(.easeOut(duration: 0.14)) { faded = true }
        }
    }
}
