import SwiftUI

struct ThemePicker: View {
    @Environment(\.menuInk) private var current
    @Environment(\.selectMenuTheme) private var choose

    var body: some View {
        VStack(spacing: 10) {
            ForEach(MenuTheme.allCases) { theme in
                let active = current.theme == theme
                Button { choose?(theme) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: theme == .nier ? "terminal" : theme == .spider ? "hexagon.fill" : theme == .persona5 ? "star.fill" :
                                theme == .reload ? "moon.stars.fill" : "circle.lefthalf.filled")
                            .font(.title2.bold())
                            .frame(width: 30)
                        Text(theme.title).lineLimit(1).minimumScaleFactor(0.65)
                            .font(.headline.bold())
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Image(systemName: active ? "checkmark.circle.fill" : "circle")
                            .font(.headline)
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 15)
                    .frame(maxWidth: .infinity, minHeight: 62)
                    .background { swatch(theme) }
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay {
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(active ? Color.white : .white.opacity(0.25), lineWidth: active ? 2 : 1)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(ReloadPress())
                .reloadEntry(.tile, index: MenuTheme.allCases.firstIndex(of: theme) ?? 0)
                .accessibilityLabel(theme.title)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
    }

    @ViewBuilder private func swatch(_ theme: MenuTheme) -> some View {
        switch theme {
        case .reload:
            LinearGradient(colors: [Color(red: 0, green: 0.37, blue: 0.85), MenuInk(theme: theme).deep],
                           startPoint: .leading, endPoint: .trailing)
                .overlay(alignment: .trailing) {
                    Circle().stroke(MenuInk(theme: theme).accent.opacity(0.33), lineWidth: 13)
                        .frame(width: 96, height: 96).offset(x: -10, y: 18)
                }
        case .persona5:
            PhantomBackdrop(bright: true).overlay(.black.opacity(0.26))
                .overlay(alignment: .trailing) {
                    CutStar().stroke(.white.opacity(0.36), lineWidth: 5)
                        .frame(width: 83, height: 83).rotationEffect(.degrees(16)).offset(x: -18, y: 4)
                }
        case .nier, .spider:
            WorldTexture(ink: MenuInk(theme: theme))
        case .classic:
            LinearGradient(colors: [Color(white: 0.12), Color(white: 0.32)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
}

/// The wipe belongs to the persistent root, so switching between native
/// and custom tabs can't remove it halfway through a selection.
struct ThemeCurtain: View {
    let change: ThemeChange
    let commit: () -> Void
    let finish: () -> Void
    @State private var phase: CGFloat = -1
    @State private var stamped = false
    private var ink: MenuInk { MenuInk(theme: change.target) }
    private var color: Color { change.target == .classic ? Color(white: 0.23) : ink.shade }

    var body: some View {
        GeometryReader { geo in
            if change.motion == .full {
                if ink.alternate {
                    WorldTransition(ink: ink, phase: phase, stamped: stamped)
                } else { wipe(size: geo.size) }
            } else {
                color.opacity(phase == 0 ? 1 : 0)
            }
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .accessibilityHidden(true)
        .task(id: change.id) { await play() }
    }

    private func wipe(size: CGSize) -> some View {
        let w = size.width, h = size.height
        let layout = ThemeWipeLayout(size: size)
        let width = layout.width, height = layout.height
        let direction: CGFloat = change.reverse ? -1 : 1
        let distance = layout.travel
        let side = min(370, min(w, h) * 0.84)
        return ZStack {
            ZStack {
                Rectangle().fill(.white).frame(width: width + 114)
                Rectangle().fill(ink.edge).frame(width: width + 92)
                Rectangle().fill(.black).frame(width: width + 26)
                Rectangle().fill(color).frame(width: width)
                Rectangle().fill(.black).frame(height: height * 0.28)
                    .rotationEffect(.degrees(10))
                Rectangle().fill(.white).frame(height: 5)
                    .offset(y: height * 0.18)
            }
            .frame(width: width + 114, height: height)
            .rotationEffect(.degrees(change.reverse ? ThemeWipeLayout.angle : -ThemeWipeLayout.angle))
            .offset(x: direction * phase * distance)
            ZStack {
                emblem(side)
                    .rotationEffect(.degrees(stamped ? -8 : 39))
                Text(change.target.title.uppercased())
                    .font(.system(size: side * 0.2, weight: .black).width(.compressed).italic())
                    .lineLimit(1).minimumScaleFactor(0.4)
                    .foregroundStyle(.black)
                    .padding(.horizontal, side * 0.09)
                    .padding(.vertical, 5)
                    .background {
                        PaperStrip().fill(.white)
                            .shadow(color: ink.signal, radius: 0, x: 6, y: 7)
                    }
                    .frame(maxWidth: w * 0.93)
                    .rotationEffect(.degrees(-9))
            }
            .scaleEffect(stamped ? 1 : 0.48)
            .opacity(stamped ? 1 : 0)
            .offset(x: direction * phase * w * 0.54)
        }
        .frame(width: w, height: h)
        .clipped()
    }

    @ViewBuilder private func emblem(_ side: CGFloat) -> some View {
        switch change.target {
        case .persona5:
            ZStack {
                CutStar().fill(.black).scaleEffect(1.14)
                CutStar().fill(ink.signal).overlay { CutStar().stroke(.white, lineWidth: 8) }
                CutStar().fill(.black).scaleEffect(0.64)
            }.frame(width: side, height: side)
        case .reload:
            ZStack {
                Circle().stroke(ink.accent, lineWidth: 12)
                Circle().trim(from: 0.18, to: 0.93)
                    .stroke(.white, style: StrokeStyle(lineWidth: 9, dash: [3, 8])).padding(15)
                Circle().fill(ink.deep).padding(32)
            }.frame(width: side, height: side)
        case .nier, .spider: EmptyView()
        case .classic:
            RoundedRectangle(cornerRadius: side * 0.24)
                .stroke(.white, lineWidth: 8)
                .frame(width: side * 0.68, height: side * 0.68)
        }
    }

    @MainActor private func play() async {
        do {
            if change.motion == .full {
                withAnimation(.easeInOut(duration: 0.26)) { phase = 0 }
                try await Task.sleep(for: .milliseconds(135))
                withAnimation(.spring(duration: 0.31, bounce: 0.29)) { stamped = true }
                try await Task.sleep(for: .milliseconds(165))
                commit()
                try await Task.sleep(for: .milliseconds(220))
                withAnimation(.easeIn(duration: 0.17)) { stamped = false }
                withAnimation(.easeInOut(duration: 0.29)) { phase = 1 }
                try await Task.sleep(for: .milliseconds(305))
            } else {
                withAnimation(.easeOut(duration: 0.12)) { phase = 0 }
                try await Task.sleep(for: .milliseconds(135))
                commit()
                withAnimation(.easeIn(duration: 0.13)) { phase = 1 }
                try await Task.sleep(for: .milliseconds(140))
            }
            finish()
        } catch {
            // Always release the interaction shield on interruption.
            finish()
        }
    }
}

struct WorldTexture: View {
    let ink: MenuInk
    var body: some View {
        LinearGradient(colors: [ink.panel, ink.deep, ink.comic ? Color.indigo.opacity(0.7) : ink.deep],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
            .background(ink.deep)
            .overlay {
                Canvas { context, size in
                    var marks = Path()
                    if ink.terminal {
                        for x in stride(from: CGFloat.zero, to: size.width, by: 24) {
                            marks.addRect(CGRect(x: x, y: 0, width: 0.5, height: size.height))
                        }
                        for y in stride(from: CGFloat.zero, to: size.height, by: 24) {
                            marks.addRect(CGRect(x: 0, y: y, width: size.width, height: 0.5))
                        }
                    } else {
                        for y in stride(from: CGFloat.zero, to: size.height, by: 12) {
                            let d = 1 + 4 * y / max(size.height, 1)
                            for x in stride(from: CGFloat(Int(y / 12) % 2 * 6), to: size.width, by: 12) {
                                marks.addEllipse(in: CGRect(x: x, y: y, width: d, height: d))
                            }
                        }
                    }
                    context.fill(marks, with: .color(.white.opacity(ink.terminal ? 0.12 : 0.14)))
                }
            }
    }
}

struct WorldDrift: View {
    @Environment(\.interfaceMotion) private var motion
    let ink: MenuInk
    let duration: Double
    @State private var end = false
    var body: some View {
        if duration > 0 && motion == .full {
            GeometryReader { geo in
                LinearGradient(colors: [.clear, (ink.terminal ? ink.paper : Color.cyan).opacity(0.12), .clear],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 90)
                    .rotationEffect(.degrees(ink.comic ? -26 : 0))
                    .offset(y: end ? geo.size.height + 180 : -260)
                    .onAppear {
                        end = false
                        withAnimation(.linear(duration: max(5, duration / 2)).repeatForever(autoreverses: false)) { end = true }
                    }
            }
        }
    }
}

struct WorldTransition: View {
    let ink: MenuInk
    let phase: CGFloat
    let stamped: Bool

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                if ink.terminal {
                    ForEach(0..<10, id: \.self) { i in
                        ink.paper
                            .frame(width: w, height: h / 10 + 2)
                            .overlay(alignment: .bottom) { Divider().background(ink.deep.opacity(0.25)) }
                            .offset(x: phase * w * (i.isMultiple(of: 2) ? 1.05 : -1.24),
                                    y: h * (CGFloat(i) - 4.5) / 10)
                    }
                    VStack(spacing: 14) {
                        Text("■  SYSTEM   /   ONLINE").font(.system(.headline, design: .monospaced))
                        HStack(spacing: 3) {
                            ForEach(0..<16, id: \.self) { i in
                                Rectangle().frame(width: 11, height: 7).scaleEffect(y: stamped ? 1 : 0)
                                    .animation(.easeOut(duration: 0.08).delay(Double(i) * 0.012), value: stamped)
                            }
                        }
                    }
                    .foregroundStyle(ink.deep).opacity(stamped ? 1 : 0)
                } else {
                    ForEach(0..<3, id: \.self) { i in
                        Rectangle().fill([Color.cyan, ink.signal, ink.deep][i])
                            .frame(width: w + 4, height: h + 4)
                            .rotation3DEffect(.degrees(Double(phase) * (95 + Double(i) * 11)),
                                              axis: (x: 0, y: 1, z: 0), anchor: .leading, perspective: 0.35)
                            .opacity(phase == 0 ? 1 : 0)
                    }
                    ZStack {
                        ForEach(0..<6, id: \.self) { i in
                            WorldHex().stroke(i.isMultiple(of: 2) ? Color.cyan : ink.signal, lineWidth: 6)
                                .scaleEffect(stamped ? 0.5 + CGFloat(i) * 0.36 : 0.01)
                                .rotationEffect(.degrees(stamped ? Double(i * 7) : -55))
                        }
                        Text("THWIP!").font(ink.type(72)).foregroundStyle(.yellow)
                            .shadow(color: ink.signal, radius: 0, x: 5, y: 5)
                            .rotationEffect(.degrees(-12))
                    }
                    .frame(width: min(w,h), height: min(w,h))
                    .scaleEffect(stamped ? 1 : 0.05).opacity(stamped ? 1 : 0)
                }
            }
            .frame(width: w, height: h).clipped()
        }
    }
}

struct WorldHex: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        for i in 0..<6 {
            let a = CGFloat(i) * .pi / 3
            let point = CGPoint(x: rect.midX + cos(a) * rect.width / 2, y: rect.midY + sin(a) * rect.height / 2)
            if i == 0 { p.move(to: point) } else { p.addLine(to: point) }
        }
        p.closeSubpath()
        return p
    }
}
