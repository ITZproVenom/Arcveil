import SwiftUI
import UIKit

/// The artwork is procedural. Only the decorative layers move, never a hit target.
struct LiveMenuArt: View {
    enum Surface { case cover, field, panel, dock }
    let surface: Surface
    @Environment(\.menuInk) private var ink
    @Environment(\.interfaceMotion) private var motion
    @Environment(\.gameStreamSessionActive) private var streaming
    @Environment(\.scenePhase) private var scene
    @Environment(\.accessibilityReduceMotion) private var reduce
    @AppStorage("appearance.reloadMotion") private var speed = AppSettings.BackgroundMotion.gentle
    @State private var visible = false

    var body: some View {
        let active = visible && scene == .active && motion == .full && speed != .still && !streaming && !reduce
        Color.clear
            .overlay {
                if surface == .cover || (active && ink.theme.usesCustomMenu) {
                    MenuLayers(surface: surface, theme: ink.theme, rate: active ? (speed == .flowing ? 1.5 : 1) : 0)
                }
            }
            .clipped()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear { visible = true }
            .onDisappear { visible = false }
    }
}

private struct MenuLayers: UIViewRepresentable {
    let surface: LiveMenuArt.Surface
    let theme: MenuTheme
    let rate: Double
    func makeUIView(context: Context) -> MenuStage {
        let view = MenuStage()
        view.isOpaque = false
        view.isUserInteractionEnabled = false
        view.clipsToBounds = true
        return view
    }
    func updateUIView(_ view: MenuStage, context: Context) {
        view.configure(surface, theme, rate)
    }
}

/// Geometry is constructed once per size. Core Animation composites transforms
/// and opacity without polling a clock or invalidating the surrounding SwiftUI tree.
private final class MenuStage: UIView {
    private var surface = LiveMenuArt.Surface.cover
    private var theme = MenuTheme.classic
    private var rate = 0.0
    private var rendered = CGSize.zero
    private let sky = UIColor(red: 0.06, green: 0.02, blue: 0.2, alpha: 1)
    private let punch = UIColor(red: 1, green: 0, blue: 0.36, alpha: 1)
    private let ice = UIColor(red: 0, green: 0.97, blue: 1, alpha: 1)
    private let paper = UIColor(red: 0.88, green: 0.85, blue: 0.76, alpha: 1)
    private let gold = UIColor(red: 1, green: 0.86, blue: 0, alpha: 1)

    func configure(_ surface: LiveMenuArt.Surface, _ theme: MenuTheme, _ rate: Double) {
        guard self.surface != surface || self.theme != theme || self.rate != rate else { return }
        self.surface = surface
        self.theme = theme
        self.rate = rate
        rendered = .zero
        setNeedsLayout()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            layer.sublayers?.forEach { $0.removeFromSuperlayer() }
            rendered = .zero
        } else { setNeedsLayout() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard window != nil, bounds.width > 1, bounds.height > 1, rendered != bounds.size else { return }
        rendered = bounds.size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.sublayers?.forEach { $0.removeFromSuperlayer() }
        switch surface {
        case .field: atmosphere()
        case .cover: theme == .nier ? scanner() : city()
        case .panel, .dock: glint()
        }
        CATransaction.commit()
    }

    private func loop(_ target: CALayer, _ key: String, _ from: Double, _ to: Double,
                      _ seconds: Double, bounce: Bool = false, offset: Double = 0) {
        guard rate > 0 else { return }
        let a = CABasicAnimation(keyPath: key)
        a.fromValue = from
        a.toValue = to
        a.duration = seconds / rate
        a.timeOffset = offset * a.duration
        a.repeatCount = .infinity
        a.autoreverses = bounce
        a.timingFunction = CAMediaTimingFunction(name: bounce ? .easeInEaseOut : .linear)
        target.add(a, forKey: key)
    }

    @discardableResult
    private func draw(_ path: UIBezierPath, _ color: UIColor, _ width: CGFloat = 0,
                      center: CGPoint? = nil, dash: [NSNumber]? = nil) -> CAShapeLayer {
        let s = CAShapeLayer()
        s.path = path.cgPath
        s.position = center ?? .zero
        s.contentsScale = traitCollection.displayScale
        s.fillColor = width == 0 ? color.cgColor : nil
        s.strokeColor = width > 0 ? color.cgColor : nil
        s.lineWidth = width
        s.lineDashPattern = dash
        layer.addSublayer(s)
        return s
    }

    private func polygon(_ n: Int, _ r: CGFloat, start: CGFloat = 0) -> UIBezierPath {
        let path = UIBezierPath()
        for i in 0..<n {
            let a = CGFloat(i) * 2 * .pi / CGFloat(n) + start
            let p = CGPoint(x: r * cos(a), y: r * sin(a))
            if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        path.close()
        return path
    }

    private func atmosphere() {
        let w = bounds.width, h = bounds.height
        let comic = theme == .spider
        let r = min(w, h) * 0.61
        for i in 0..<2 {
            let center = CGPoint(x: w * (i == 0 ? 0.92 : 0.03), y: h * (i == 0 ? 0.19 : 0.8))
            let shape = polygon(comic ? 6 : 64, r * (i == 0 ? 1 : 0.81))
            let tint = comic ? (i == 0 ? ice : punch) : paper
            let ring = draw(shape, tint.withAlphaComponent(comic ? 0.32 : 0.16),
                            comic ? 5 : 2, center: center, dash: comic ? [86, 14, 3, 6] : [2, 8])
            loop(ring, "transform.rotation.z", 0, i == 0 ? 2 * .pi : -2 * .pi, comic ? 19 : 32)
            loop(ring, "transform.scale", 0.68, 1.2, 4.8, bounce: true, offset: Double(i) * 0.55)
        }
        let streaks = UIBezierPath()
        for i in 0..<14 {
            let x = CGFloat((i * 79) % 100) * w / 100
            let y = CGFloat(i) * h / 14
            let length = min(w * 0.38, CGFloat(40 + i * 9))
            streaks.move(to: CGPoint(x: x, y: y))
            streaks.addLine(to: CGPoint(x: x + length, y: comic ? y - length * 0.46 : y))
        }
        let lines = draw(streaks, (comic ? ice : paper).withAlphaComponent(0.21), comic ? 2 : 1)
        loop(lines, "transform.translation.y", -Double(h) * 0.18, Double(h) * 0.18, 3.6, bounce: true)
        sweep(comic ? punch : paper, duration: 4.3, opacity: 0.14)
    }

    private func city() {
        let w = bounds.width, h = bounds.height, r = min(w, h) * 0.48
        let c = CGPoint(x: w * 0.48, y: h * 0.43)
        draw(UIBezierPath(rect: bounds), sky)
        let rays = UIBezierPath()
        for i in 0..<30 {
            let a = CGFloat(i) * .pi / 15
            let d = r * (0.55 + CGFloat(i % 3) * 0.1)
            rays.move(to: CGPoint(x: d * cos(a), y: d * sin(a)))
            rays.addLine(to: CGPoint(x: h * cos(a), y: h * sin(a)))
            rays.addLine(to: CGPoint(x: h * cos(a + 0.055), y: h * sin(a + 0.055)))
            rays.close()
        }
        loop(draw(rays, punch.withAlphaComponent(0.45), center: c), "transform.rotation.z", 0, 2 * .pi, 27)
        for i in 0..<5 {
            let color = [punch, ice, gold, punch, ice][i]
            let p = polygon(6, r * (1.27 - CGFloat(i) * 0.19), start: CGFloat(i) * 0.18)
            let ring = draw(p, color, i.isMultiple(of: 2) ? 3 : 1.6, center: c)
            loop(ring, "transform.rotation.z", 0, i.isMultiple(of: 2) ? 2 * .pi : -2 * .pi, 8 + Double(i))
            loop(ring, "transform.scale", 0.85, 1.09, 1.5, bounce: true, offset: Double(i) / 4)
        }

        // Staggered rooftops, window banks and tiny parallax shifts.
        for band in 0..<2 {
            let blocks = UIBezierPath(), lights = UIBezierPath()
            let step = w / 10
            for i in -2...12 {
                let x = CGFloat(i) * step
                let top = h * (0.63 + 0.12 * CGFloat(band) + CGFloat(((i + 3) * 7) % 9) * 0.018)
                blocks.append(UIBezierPath(rect: CGRect(x: x, y: top, width: step * 0.96, height: h - top)))
                for j in 1...3 {
                    lights.append(UIBezierPath(rect: CGRect(x: x + step * 0.2, y: top + CGFloat(j) * 5, width: step * 0.33, height: 1.3)))
                }
            }
            let tint = band == 0 ? punch : ice
            let wall = draw(blocks, band == 0 ? UIColor(red: 0.31, green: 0.05, blue: 0.47, alpha: 1) : .black)
            let windows = draw(lights, tint)
            for shape in [wall, windows] {
                loop(shape, "transform.translation.x", -9, 9, band == 0 ? 5 : 2.8, bounce: true)
            }
        }
        let flash = UIBezierPath()
        let points: [(CGFloat, CGFloat)] = [(0.25,-0.48),(-0.29,0.06),(-0.04,0.06),(-0.19,0.46),(0.34,-0.11),(0.08,-0.11)]
        for (i, pair) in points.enumerated() {
            let p = CGPoint(x: pair.0 * r, y: pair.1 * r)
            if i == 0 { flash.move(to: p) } else { flash.addLine(to: p) }
        }
        flash.close()
        for (i, color) in [punch, gold].enumerated() {
            let bolt = draw(flash, color, center: CGPoint(x: c.x + (i == 0 ? 4 : 0), y: c.y + (i == 0 ? 2 : 0)))
            loop(bolt, "transform.scale", 0.91, 1.13, 0.82, bounce: true)
        }
    }

    private func scanner() {
        let c = CGPoint(x: bounds.midX, y: bounds.midY)
        let r = min(bounds.width, bounds.height) * 0.44
        draw(UIBezierPath(rect: bounds), UIColor(white: 0.14, alpha: 1))
        let cross = UIBezierPath()
        cross.move(to: CGPoint(x: c.x, y: 0))
        cross.addLine(to: CGPoint(x: c.x, y: bounds.height))
        cross.move(to: CGPoint(x: 0, y: c.y))
        cross.addLine(to: CGPoint(x: bounds.width, y: c.y))
        draw(cross, paper.withAlphaComponent(0.3), 1, dash: [4, 3])
        for i in 0..<4 {
            let p = polygon(i < 2 ? 96 : 4, r * (1 - CGFloat(i) * 0.18))
            let dial = draw(p, paper, i == 0 ? 4 : 1, center: c,
                            dash: i == 0 ? [1, 4] : i == 1 ? [24, 10] : nil)
            loop(dial, "transform.rotation.z", 0, i.isMultiple(of: 2) ? 2 * .pi : -2 * .pi, 16 - Double(i * 3))
        }
        loop(draw(polygon(4, r * 0.22), paper, center: c), "transform.scale", 0.58, 1.1, 1.1, bounce: true)
        sweep(paper, duration: 2.7, opacity: 0.28)
    }

    private func sweep(_ color: UIColor, duration: Double, opacity: CGFloat) {
        let band = CAGradientLayer()
        let height = min(92, bounds.height * 0.36)
        band.frame = CGRect(x: 0, y: -height, width: bounds.width, height: height)
        band.colors = [color.withAlphaComponent(0).cgColor, color.withAlphaComponent(opacity).cgColor]
        layer.addSublayer(band)
        loop(band, "transform.translation.y", 0, Double(bounds.height + height), duration)
    }

    private func glint() {
        let c = theme == .nier ? paper : theme == .persona5 ? punch : ice
        let bar = UIBezierPath()
        let length = min(bounds.width * 0.32, 88)
        let y = surface == .dock ? bounds.height - 7 : bounds.height - 2
        bar.move(to: CGPoint(x: 0, y: y))
        bar.addLine(to: CGPoint(x: length, y: y))
        let trace = draw(bar, surface == .dock ? UIColor.black.withAlphaComponent(0.7) : c, 3)
        loop(trace, "transform.translation.x", 0, Double(bounds.width - length), 1.7, bounce: true)
    }
}
