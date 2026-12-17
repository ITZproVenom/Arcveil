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
                        Image(systemName: theme == .persona5 ? "star.fill" :
                                theme == .reload ? "moon.stars.fill" : "circle.lefthalf.filled")
                            .font(.title2.bold())
                            .frame(width: 30)
                        Text(theme.title)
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
                wipe(size: geo.size)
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
