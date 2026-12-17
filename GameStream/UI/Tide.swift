import SwiftUI
import UIKit

struct Tide: View {
    @Environment(\.menuInk) private var ink
    var bright = false
    var moving = false

    var body: some View {
        Group {
            if ink.alternate { WorldTexture(ink: ink) } else if ink.phantom {
                PhantomBackdrop(bright: bright)
            } else {
                LinearGradient(colors: bright
                    ? [ink.accent, Color(red: 0, green: 0.46, blue: 0.95), ink.shade, Color(red: 0.01, green: 0.05, blue: 0.64)]
                    : [Color(red: 0.01, green: 0.27, blue: 0.62), ink.panel, ink.deep, Color(red: 0, green: 0.02, blue: 0.12)],
                    startPoint: .top, endPoint: .bottom)
            }
        }
            .overlay {
                if moving { WaterSurface(bright: bright) }
            }
            .clipped()
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}

private struct WaterSurface: View {
    @Environment(\.menuInk) private var ink
    let bright: Bool
    @AppStorage("appearance.reloadMotion") private var motion = AppSettings.BackgroundMotion.gentle
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @Environment(\.gameStreamSessionActive) private var playing
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var visible = false

    var body: some View {
        let animate = visible && phase == .active && !playing && !reduceMotion && !lowPower
        let duration = animate ? motion.duration : 0
        Group {
            if ink.alternate {
                WorldDrift(ink: ink, duration: duration).id(duration)
            } else if ink.phantom {
                PhantomDrift(duration: duration, bright: bright).id(duration)
            } else {
                WaterLayers(bright: bright, duration: duration)
            }
        }
            .onAppear {
                lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
                visible = true
            }
            .onDisappear { visible = false }
            .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
                lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
    }
}

private struct WaterLayers: UIViewRepresentable {
    let bright: Bool
    let duration: Double

    func makeUIView(context: Context) -> SurfaceView {
        let surface = SurfaceView()
        surface.isOpaque = false
        surface.isUserInteractionEnabled = false
        surface.clipsToBounds = true
        return surface
    }

    func updateUIView(_ view: SurfaceView, context: Context) {
        view.configure(bright: bright, duration: duration)
    }
}

/// Only Core Animation moves the light and bubbles. No screen timer or
/// frame-by-frame updates to the view containing the game shelves.
private final class SurfaceView: UIView {
    private var bright = false
    private var duration = 0.0
    private var lastSize = CGSize.zero
    private var parts = [CALayer]()
    private let started = CACurrentMediaTime()

    func configure(bright: Bool, duration: Double) {
        guard bright != self.bright || duration != self.duration else { return }
        self.bright = bright
        self.duration = duration
        lastSize = .zero
        setNeedsLayout()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { clear() }
        else { setNeedsLayout() }
    }

    private func clear() {
        for part in parts {
            part.removeAllAnimations()
            part.removeFromSuperlayer()
        }
        parts.removeAll(keepingCapacity: true)
        lastSize = .zero
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard window != nil, bounds.size != lastSize, !bounds.isEmpty else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        clear()
        lastSize = bounds.size
        let w = bounds.width, h = bounds.height
        let cyan = UIColor(red: 0.28, green: 0.98, blue: 1, alpha: 1)

        // Two bands sliding past one another just below the surface.
        for band in 0..<2 {
            let path = CGMutablePath()
            for i in 0..<23 {
                let x = w * (CGFloat((i * 47 + band * 13) % 113) / 78 - 0.22)
                let y = h * CGFloat((i * i + 11 * i + 7 * band) % 47) / 320
                let span = w * CGFloat(4 + (i * 5) % 12) / 100
                path.move(to: CGPoint(x: x - span, y: y))
                path.addLine(to: CGPoint(x: x + span * 0.22, y: y - 5))
                path.addLine(to: CGPoint(x: x + span, y: y + 1))
                path.addLine(to: CGPoint(x: x + span * 0.4, y: y + 4))
                path.closeSubpath()
            }
            let shimmer = CAShapeLayer()
            shimmer.frame = bounds
            shimmer.path = path
            shimmer.fillColor = (band == 0 ? UIColor.white : cyan).withAlphaComponent(bright ? 0.29 : 0.11).cgColor
            add(shimmer)
            guard duration > 0 else { continue }
            let slide = CABasicAnimation(keyPath: "transform.translation.x")
            let distance = w * (band == 0 ? 0.15 : -0.13)
            slide.fromValue = -distance
            slide.toValue = distance
            slide.autoreverses = true
            slide.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            loop(slide, on: shimmer, seconds: duration * (band == 0 ? 0.24 : 0.38))
        }

        // A staggered loop avoids synchronized resets. The still version
        // uses the same positions with no animations attached.
        for i in 1...14 {
            let size = CGFloat(4 + (i * 17) % 27)
            let x = w * CGFloat((i * 67) % 103) / 100
            let progress = Double((i * 39) % 97) / 100
            let ring = CALayer()
            ring.bounds = CGRect(x: 0, y: 0, width: size, height: size)
            ring.cornerRadius = size / 2
            ring.position = CGPoint(x: x, y: h * (1 - CGFloat(progress)))
            ring.opacity = bright ? 0.30 : 0.13
            if i.isMultiple(of: 3) {
                ring.borderWidth = 1.5
                ring.borderColor = cyan.cgColor
            } else {
                ring.backgroundColor = cyan.withAlphaComponent(0.55).cgColor
            }
            add(ring)
            guard duration > 0 else { continue }
            let rise = CABasicAnimation(keyPath: "position")
            rise.fromValue = CGPoint(x: x, y: h + size)
            rise.toValue = CGPoint(x: x + (i.isMultiple(of: 2) ? 32 : -24), y: -size)
            let seconds = duration * (0.56 + Double(i % 6) / 8)
            rise.timeOffset = progress * seconds
            loop(rise, on: ring, seconds: seconds)
        }
    }

    private func add(_ part: CALayer) {
        layer.addSublayer(part)
        parts.append(part)
    }

    private func loop(_ animation: CABasicAnimation, on part: CALayer, seconds: Double) {
        animation.beginTime = part.convertTime(started, from: nil)
        animation.duration = seconds
        animation.repeatCount = .infinity
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 24)
        part.add(animation, forKey: "tide")
    }
}
