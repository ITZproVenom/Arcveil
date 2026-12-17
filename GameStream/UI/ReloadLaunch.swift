import SwiftUI

/// Lightweight clockwork shared by the intro and the two connection views.
/// Only the two small rings rotate. The poster, clock and page remain still.
struct ReloadDial: View {
    @Environment(\.menuInk) private var ink
    let size: CGFloat
    @Environment(\.interfaceMotion) private var motion

    var body: some View {
        ZStack {
            if ink.phantom {
                PhantomDial(size: size).id(motion)
            } else {
                Circle().stroke(ink.accent.opacity(0.3), lineWidth: 1)
                if motion == .full {
                    TurningRings(size: size)
                } else {
                    Circle().trim(from: 0.07, to: 0.77)
                        .stroke(ink.accent, lineWidth: size > 80 ? 4 : 2)
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private struct TurningRings: View {
        @Environment(\.menuInk) private var ink
        let size: CGFloat
        @State private var turn = false

        var body: some View {
            let small = size < 80
            ZStack {
                ZStack {
                    Circle().trim(from: 0.02, to: 0.28)
                        .stroke(.white, lineWidth: small ? 2 : 4)
                    Circle().trim(from: 0.31, to: 0.68)
                        .stroke(ink.accent, lineWidth: small ? 2 : 6)
                    Circle().trim(from: 0.75, to: 0.81)
                        .stroke(ink.signal, lineWidth: small ? 3 : 8)
                }
                .rotationEffect(.degrees(turn ? 360 : 0))
                .animation(.linear(duration: small ? 2.1 : 6).repeatForever(autoreverses: false), value: turn)

                Circle().trim(from: 0, to: 0.88)
                    .stroke(ink.accent.opacity(0.82),
                            style: StrokeStyle(lineWidth: small ? 1 : 4, dash: small ? [2, 3] : [2, 7]))
                    .padding(size * 0.055)
                    .rotationEffect(.degrees(turn ? -360 : 0))
                    .animation(.linear(duration: small ? 4 : 12).repeatForever(autoreverses: false), value: turn)
            }
            .onAppear { turn = true }
        }
    }
}

/// Mirrors the coordinator's three stages. Deliberately not a time estimate.
private struct LaunchTrack: View {
    @Environment(\.menuInk) private var ink
    let stage: Int
    @Environment(\.interfaceMotion) private var motion

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { index in
                InkCut(inset: 4)
                    .fill(index < stage ? ink.edge : index == stage ? .white : .white.opacity(0.22))
                    .overlay {
                        if index == stage && motion == .full { Scanner() }
                    }
                    .clipShape(InkCut(inset: 4))
            }
        }
        .frame(height: 5)
        .animation(motion.feedback, value: stage)
        .accessibilityHidden(true)
    }

    private struct Scanner: View {
        @Environment(\.menuInk) private var ink
        @State private var end = false
        var body: some View {
            GeometryReader { geo in
                InkCut(inset: 4).fill(ink.signal)
                    .frame(width: geo.size.width * 0.35)
                    .offset(x: geo.size.width * (end ? 1 : -0.36))
            }
            .onAppear {
                withAnimation(.linear(duration: 1.35).repeatForever(autoreverses: false)) { end = true }
            }
        }
    }
}

/// The Xbox page needs to remain visible and interactive for sign-in,
/// controller prompts, manual Play and Better xCloud.
struct ReloadLaunchBanner: View {
    @Environment(\.menuInk) private var ink
    let stage: Int
    let message: String
    @Environment(\.interfaceMotion) private var motion

    var body: some View {
        HStack(spacing: 12) {
            ReloadDial(size: 34)
                .overlay {
                    Text("0\(stage + 1)").font(ink.type(15)).foregroundStyle(.white)
                        .contentTransition(.numericText())
                        .animation(motion.feedback, value: stage)
                        .accessibilityHidden(true)
                }
            VStack(alignment: .leading, spacing: 5) {
                Text(message).font(.caption.bold()).foregroundStyle(.white)
                    .lineLimit(2).minimumScaleFactor(0.85)
                    .contentTransition(.opacity)
                    .animation(motion.feedback, value: stage)
                LaunchTrack(stage: stage)
            }
        }
        .padding(.horizontal, 22).padding(.vertical, 8)
        .frame(maxWidth: 350)
        .background {
            InkCut(inset: 12).fill(ink.deep.opacity(0.94))
                .overlay { InkCut(inset: 12).stroke(ink.edge, lineWidth: 1) }
        }
        .padding(.horizontal, 14)
        .reloadEntry(.heading)
        .allowsHitTesting(false)
    }
}

struct ReloadLaunchPanel: View {
    @Environment(\.menuInk) private var ink
    let game: Game?
    let detail: String
    let stage: Int
    let message: String
    @Environment(\.interfaceMotion) private var motion
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        ZStack {
            Tide()
                .overlay {
                    InkCut(inset: 80).fill(ink.shade.opacity(0.23))
                        .frame(height: 155).rotationEffect(.degrees(-12))
                }
                .ignoresSafeArea()
            GeometryReader { geo in
                let layout = LaunchLayout(size: geo.size, accessibilityText: textSize.isAccessibilitySize)
                let stack = layout.wide ? AnyLayout(HStackLayout(spacing: 28)) : AnyLayout(VStackLayout(spacing: 26))
                ScrollView {
                    stack {
                        emblem(layout.diameter)
                        summary
                    }
                    .padding(22)
                    .frame(maxWidth: layout.wide ? 750 : 470)
                    .frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: .center)
                }
            }
        }
    }

    private func emblem(_ diameter: CGFloat) -> some View {
        ZStack {
            ReloadDial(size: diameter)
            if let game {
                GameCover(game: game, cornerRadius: 3)
                    .frame(width: diameter * 0.46, height: diameter * 0.63)
                    .overlay { Rectangle().stroke(.white, lineWidth: 2) }
                    .rotationEffect(.degrees(-5))
                    .accessibilityHidden(true)
            } else {
                Image(systemName: "cloud.fill").font(.largeTitle).foregroundStyle(.white)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            Text("0\(stage + 1) / 03")
                .font(ink.type(20)).monospacedDigit().foregroundStyle(.black)
                .padding(.horizontal, 12).padding(.vertical, 3)
                .background { InkCut(inset: 6).fill(.white).shadow(color: ink.signal, radius: 0, x: 3, y: 3) }
                .rotationEffect(.degrees(-6))
                .contentTransition(.numericText())
                .animation(motion.feedback, value: stage)
                .accessibilityHidden(true)
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(detail.uppercased())
                .font(textSize.isAccessibilitySize ? .title2.bold() : ink.type(32))
                .foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
                .reloadEntry(.heading)
            LaunchTrack(stage: stage)
            Text(message).font(.subheadline.weight(.semibold))
                .foregroundStyle(ink.accent).fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
                .animation(motion.feedback, value: stage)
            VStack(spacing: 5) {
                step(0, "Prepare")
                step(1, "Connect to Xbox")
                step(2, "Start game")
            }
        }
    }

    private func step(_ index: Int, _ name: String) -> some View {
        let current = index == stage
        return HStack(spacing: 9) {
            Image(systemName: index < stage ? "checkmark.circle.fill" : current ? "arrow.right" : "circle")
                .font(.subheadline.bold()).frame(width: 20)
                .accessibilityHidden(true)
            Text(name).font(.subheadline.weight(.bold))
            Spacer(minLength: 0)
        }
        .foregroundStyle(current ? ink.deep : index < stage ? ink.accent : Color.white.opacity(0.65))
        .padding(.horizontal, 15).padding(.vertical, 7)
        .background {
            InkCut(inset: 7).fill(current ? Color.white : ink.deep.opacity(0.65))
        }
        .offset(x: current && motion == .full ? 6 : 0)
        .animation(motion.feedback, value: stage)
        .accessibilityElement(children: .combine)
        .accessibilityValue(index < stage ? "Complete" : current ? "Current" : "Waiting")
        .reloadEntry(.row, index: index + 1)
    }
}
