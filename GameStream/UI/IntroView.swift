import SwiftUI

/// A single skippable cold-start sequence. No video decoding or persistent timer.
struct IntroView: View {
    @Environment(\.menuInk) private var ink
    @Environment(\.interfaceMotion) private var motion
    @Environment(\.scenePhase) private var scene
    let accent: Color
    let onFinished: () -> Void
    @State private var finished = false
    @State private var open = false
    @State private var title = false
    @State private var resolve = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if motion == .full {
                GeometryReader { geo in
                    let side = min(geo.size.width, geo.size.height)
                    backdrop(side)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                }.ignoresSafeArea()
                signature
                    .frame(maxWidth: 540)
                    .padding(.horizontal, 20)
                    .scaleEffect(resolve ? 1.025 : 1)
            } else {
                Text("ARCVEIL").font(.largeTitle.bold()).tracking(5)
                    .foregroundStyle(accent).opacity(title ? 1 : 0)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { finish() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Arcveil")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Double tap to skip")
        .onDisappear { if !finished { MenuAudio.shared.stop() } }
        .task(id: scene) {
            guard scene == .active, !finished else { return }
            MenuAudio.shared.play(.opening, ink.theme)
            do {
                guard motion == .full else {
                    withAnimation(motion.feedback) { title = true }
                    try await Task.sleep(for: .milliseconds(860))
                    finish()
                    return
                }
                withAnimation(.easeOut(duration: 0.84)) { open = true }
                try await Task.sleep(for: .milliseconds(310))
                withAnimation(.spring(duration: 0.52, bounce: ink.comic ? 0.33 : 0.09)) { title = true }
                try await Task.sleep(for: .milliseconds(400))
                withAnimation(.easeInOut(duration: 0.87)) { resolve = true }
                try await Task.sleep(for: .milliseconds(1030))
                finish()
            } catch { return }
        }
    }

    @ViewBuilder private func backdrop(_ side: CGFloat) -> some View {
        switch ink.theme {
        case .nier:
            ZStack {
                WorldTexture(ink: ink)
                ForEach(0..<12, id: \.self) { i in
                    Rectangle().stroke(ink.paper.opacity(0.3), lineWidth: 1)
                        .frame(width: side * 0.7, height: side * 0.7)
                        .scaleEffect(open ? 0.55 + CGFloat(i) * 0.18 : 0.1)
                        .rotationEffect(.degrees(resolve ? 45 : Double(i) * 4))
                }
                Rectangle().fill(ink.paper).frame(height: 2)
                    .offset(y: open ? side * 0.42 : -side * 0.42)
            }
        case .spider:
            ZStack {
                WorldTexture(ink: ink)
                ForEach(0..<9, id: \.self) { i in
                    WorldHex().stroke([Color.cyan, ink.signal, Color.yellow][i % 3], lineWidth: 5)
                        .frame(width: side, height: side)
                        .rotationEffect(.degrees(open ? Double(i * 11) : -55))
                        .scaleEffect(open ? 0.34 + CGFloat(i) * 0.26 : 0.02)
                }
                .scaleEffect(resolve ? 2.4 : 1)
            }
        case .reload:
            ZStack {
                Tide(bright: true)
                ForEach(0..<5, id: \.self) { i in
                    Circle().stroke(.white.opacity(0.48), lineWidth: 1)
                        .frame(width: side, height: side)
                        .scaleEffect(open ? 0.5 + CGFloat(i) * 0.34 : 0.04)
                }
                ReloadDial(size: side * 0.85).rotationEffect(.degrees(open ? 0 : -150))
            }.scaleEffect(resolve ? 1.18 : 1)
        case .persona5:
            ZStack {
                PhantomBackdrop(bright: true)
                ForEach(0..<5, id: \.self) { i in
                    CutStar().fill(i.isMultiple(of: 2) ? Color.black : Color.white)
                        .frame(width: side, height: side)
                        .scaleEffect(open ? 1.55 - CGFloat(i) * 0.27 : 0.02)
                        .rotationEffect(.degrees(open ? Double(i * 9) : -96))
                }
            }.rotationEffect(.degrees(resolve ? -14 : 0))
        case .classic:
            ArcveilArt(name: "ArcveilPortal").opacity(open ? 0.7 : 0)
                .scaleEffect(resolve ? 1.12 : 1)
        }
    }

    @ViewBuilder private var signature: some View {
        switch ink.theme {
        case .nier:
            VStack(alignment: .leading, spacing: 7) {
                Text(resolve ? "■  SYSTEM ONLINE" : "□  INITIALIZING").font(.caption.monospaced())
                Text("A R C V E I L").font(.system(size: 34, weight: .medium, design: .monospaced))
                    .lineLimit(1).minimumScaleFactor(0.5)
                Rectangle().frame(height: 2).scaleEffect(x: resolve ? 1 : 0.12, anchor: .leading)
            }.foregroundStyle(ink.deep).padding(18).background(ink.paper)
                .mask { Rectangle().scaleEffect(x: title ? 1 : 0, anchor: .leading) }
        case .spider:
            HStack(spacing: 1) {
                ForEach(Array("ARCVEIL".enumerated()), id: \.offset) { i, letter in
                    Text(String(letter)).font(ink.type(48)).minimumScaleFactor(0.4).lineLimit(1)
                        .foregroundStyle(i.isMultiple(of: 2) ? Color.black : Color.white)
                        .padding(.horizontal, 3).background(i.isMultiple(of: 2) ? Color.yellow : ink.signal)
                        .rotationEffect(.degrees(i.isMultiple(of: 2) ? -5 : 6))
                        .offset(y: title ? 0 : i.isMultiple(of: 2) ? -180 : 180)
                        .opacity(title ? 1 : 0)
                        .animation(.spring(duration: 0.41, bounce: 0.32).delay(Double(i) * 0.038), value: title)
                }
            }.shadow(color: .cyan, radius: 0, x: resolve ? 3 : -5, y: 4).rotationEffect(.degrees(-8))
        case .persona5:
            Text("ARCVEIL").font(ink.type(70)).lineLimit(1).minimumScaleFactor(0.55)
                .foregroundStyle(.white).padding(.horizontal, 22).background(PaperStrip().fill(ink.signal))
                .rotationEffect(.degrees(title ? -9 : 18)).scaleEffect(title ? 1 : 2.4).opacity(title ? 1 : 0)
        case .reload, .classic:
            Text("ARCVEIL").font(ink.theme == .classic ? .largeTitle.bold() : ink.type(72))
                .tracking(ink.theme == .classic ? 6 : 1).foregroundStyle(.white)
                .lineLimit(1).minimumScaleFactor(0.6)
                .shadow(color: accent, radius: resolve ? 18 : 2)
                .mask { Rectangle().scaleEffect(x: title ? 1 : 0, anchor: .center) }
        }
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        MenuAudio.shared.stop()
        onFinished()
    }
}
