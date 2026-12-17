import SwiftUI

/// An irregular paper strip. The corners are scaled to the label's size
/// so the cut stays inside the button at accessibility text sizes.
struct PaperStrip: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let w = rect.width, h = rect.height, cut = min(w * 0.11, h * 0.43)
        path.move(to: CGPoint(x: cut, y: h * 0.07))
        path.addLine(to: CGPoint(x: w, y: 0))
        path.addLine(to: CGPoint(x: w - cut * 0.42, y: h * 0.55))
        path.addLine(to: CGPoint(x: w - cut * 0.24, y: h * 0.52))
        path.addLine(to: CGPoint(x: w - cut, y: h))
        path.addLine(to: CGPoint(x: 0, y: h * 0.94))
        path.addLine(to: CGPoint(x: cut * 0.47, y: h * 0.52))
        path.addLine(to: CGPoint(x: cut * 0.15, y: h * 0.56))
        path.closeSubpath()
        return path
    }
}

struct CutStar: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let radius = min(rect.width, rect.height) / 2
        for i in 0..<10 {
            let angle = Double(i) * Double.pi / 5 - Double.pi / 2
            let r = i.isMultiple(of: 2) ? radius : radius * 0.41
            let p = CGPoint(x: rect.midX + CGFloat(cos(angle)) * r,
                            y: rect.midY + CGFloat(sin(angle)) * r)
            if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        path.closeSubpath()
        return path
    }
}

/// One static vector pass for the ink, rays and halftone pattern.
/// Moving accents live in their own layer, separate from the portrait.
struct PhantomBackdrop: View {
    let bright: Bool
    private let ink = MenuInk(theme: .persona5)

    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            guard w > 0, h > 0 else { return }
            let bounds = CGRect(origin: .zero, size: size)
            context.fill(Path(bounds), with: .color(bright ? ink.signal : .black))
            func triangle(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> Path {
                var p = Path()
                p.move(to: a)
                p.addLine(to: b)
                p.addLine(to: c)
                p.closeSubpath()
                return p
            }

            if bright {
                let pivot = CGPoint(x: w * 0.2, y: h * 0.39)
                let radius = max(w, h) * 1.6
                for i in 0..<16 {
                    let angle = Double(i) * Double.pi / 8
                    let span = i.isMultiple(of: 3) ? 0.18 : 0.064
                    let a = CGPoint(x: pivot.x + radius * CGFloat(cos(angle)),
                                    y: pivot.y + radius * CGFloat(sin(angle)))
                    let b = CGPoint(x: pivot.x + radius * CGFloat(cos(angle + span)),
                                    y: pivot.y + radius * CGFloat(sin(angle + span)))
                    context.fill(triangle(pivot, a, b), with: .color(.black.opacity(0.2)))
                }
                context.fill(triangle(CGPoint(x: 0, y: h), CGPoint(x: w, y: h * 0.54),
                                      CGPoint(x: w, y: h)), with: .color(.black))
                context.fill(triangle(CGPoint(x: 0, y: h), CGPoint(x: w, y: h * 0.57),
                                      CGPoint(x: w, y: h * 0.6)), with: .color(.white))
            } else {
                let band = min(h * 0.29, w * 0.62)
                context.fill(triangle(.zero, CGPoint(x: w * 1.32, y: 0), CGPoint(x: 0, y: band)),
                             with: .color(ink.shade))
                context.fill(triangle(.zero, CGPoint(x: w * 1.08, y: 0), CGPoint(x: 0, y: band * 0.83)),
                             with: .color(ink.signal))
                context.fill(triangle(CGPoint(x: 0, y: band * 0.88), CGPoint(x: w * 0.92, y: 0),
                                      CGPoint(x: 0, y: band * 0.93)), with: .color(.black))
                context.fill(triangle(CGPoint(x: 0, y: h), CGPoint(x: w, y: h * 0.68),
                                      CGPoint(x: w, y: h)), with: .color(ink.panel))
                context.fill(triangle(CGPoint(x: w * 0.34, y: h), CGPoint(x: w, y: h * 0.86),
                                      CGPoint(x: w, y: h * 0.87)), with: .color(ink.shade.opacity(0.6)))
            }

            var dots = Path()
            let spacing = max(6, w / 55)
            for j in 0..<20 {
                for i in 0..<(36 - j) {
                    let r = spacing * CGFloat(39 - i - j) / 120
                    let x = w - CGFloat(i) * spacing - (j.isMultiple(of: 2) ? 0 : spacing * 0.5)
                    dots.addEllipse(in: CGRect(x: x, y: CGFloat(j) * spacing, width: r * 2, height: r * 2))
                }
            }
            context.fill(dots, with: .color(.black.opacity(0.46)))
        }
    }
}

/// Only these outlined stars drift. Their paths are never redrawn by a timer.
struct PhantomDrift: View {
    let duration: Double
    let bright: Bool
    @State private var shifted = false

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width, h = proxy.size.height
            let side = min(192, min(w, h) * 0.48)
            CutStar().stroke(.white.opacity(bright ? 0.58 : 0.12), lineWidth: side * 0.045)
                .frame(width: side, height: side)
                .rotationEffect(.degrees(shifted ? -18 : 8))
                .position(x: w * (bright ? 0.21 : 0.94), y: h * (shifted ? 0.27 : 0.34))
            CutStar().stroke(.white.opacity(0.15), lineWidth: 2)
                .frame(width: side * 0.42, height: side * 0.42)
                .rotationEffect(.degrees(shifted ? 28 : -12))
                .position(x: w * (shifted ? 0.07 : 0.15), y: h * 0.83)
        }
        .onAppear {
            guard duration > 0 else { return }
            withAnimation(.easeInOut(duration: duration / 3).repeatForever(autoreverses: true)) {
                shifted = true
            }
        }
    }
}

/// Vary the baseline and angle without changing the control's hit area.
/// Long labels fall back to one line of condensed type on narrow phones.
struct PhantomCommandTitle: View {
    let title: String
    let size: CGFloat

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: -0.8) {
                ForEach(Array(title.enumerated()), id: \.offset) { item in
                    let large = item.offset.isMultiple(of: 3)
                    Text(String(item.element))
                        .font(.system(size: size * (large ? 1 : 0.84), weight: .black).width(.condensed))
                        .rotationEffect(.degrees(large ? -6 : item.offset.isMultiple(of: 2) ? 3 : -1))
                        .offset(y: large ? -1 : 1)
                }
            }
            .fixedSize()
            Text(title)
                .font(.system(size: size, weight: .black).width(.compressed).italic())
                .lineLimit(1).minimumScaleFactor(0.6)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }
}

struct PhantomDial: View {
    let size: CGFloat
    @Environment(\.interfaceMotion) private var motion
    @State private var rotating = false

    var body: some View {
        ZStack {
            CutStar().stroke(.white, lineWidth: max(1, size * 0.018))
                .rotationEffect(.degrees(rotating ? 353 : -7))
            CutStar().stroke(MenuInk(theme: .persona5).signal, lineWidth: max(1, size * 0.032))
                .scaleEffect(0.82)
                .rotationEffect(.degrees(rotating ? -331 : 29))
        }
        .frame(width: size, height: size)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            guard motion == .full else { return }
            withAnimation(.linear(duration: size < 80 ? 6 : 16).repeatForever(autoreverses: false)) {
                rotating = true
            }
        }
    }
}
