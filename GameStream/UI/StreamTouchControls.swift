import SwiftUI
import UIKit

/// Independent touch targets let both thumbs, triggers and face buttons work at
/// once. Only the controls consume touches outside layout editing.
@MainActor
struct StreamTouchControls: View {
    typealias Group = TouchPadLayout.Group
    let bridge: GamepadBridge
    @Binding var editing: Bool
    var style = "Classic"
    var editedStyle = "Classic"
    @AppStorage("pad.size") private var zoom = 1.0
    @AppStorage("pad.opacity") private var opacity = 0.75
    @AppStorage("pad.landscape") private var landscape = Data()
    @AppStorage("pad.portrait") private var portrait = Data()
    @GestureState private var drag: (group: Group, delta: CGSize)? = nil

    var body: some View {
        GeometryReader { area in
            let size = CGSize(width: area.size.width, height: max(1, area.size.height - 52))
            let wide = size.width >= size.height && size.width >= 480
            let saved = (try? JSONDecoder().decode(TouchPadLayout.Positions.self, from: wide ? landscape : portrait)) ?? [:]
            let pad = TouchPadLayout(size: size, zoom: zoom, positions: saved)
            let appearance = saved.isEmpty ? style : editedStyle
            ZStack(alignment: .topLeading) {
                if editing {
                    Color.black.opacity(0.38).contentShape(Rectangle()).onTapGesture {}
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                        Slider(value: $zoom, in: 0.8...1.3, step: 0.05).accessibilityLabel("Control size")
                        Image(systemName: "circle.lefthalf.filled")
                        Slider(value: $opacity, in: 0.25...1, step: 0.05).accessibilityLabel("Control opacity")
                        Button("Reset") {
                            zoom = 1
                            opacity = 0.75
                            save([:], wide: wide)
                        }
                        Button("Done") { editing = false }.fontWeight(.bold)
                    }
                    .font(.caption)
                    .buttonStyle(.plain)
                    .tint(.mint)
                    .padding(.horizontal, 10)
                    .frame(maxWidth: 540, minHeight: 46)
                    .background(.black.opacity(0.84), in: Capsule())
                    .frame(maxWidth: .infinity)
                }
                ForEach(Group.allCases, id: \.self) { group in
                    if let rect = pad.frames[group] {
                        let delta = drag?.group == group ? drag?.delta ?? .zero : .zero
                        controls(group, appearance: appearance)
                            .saturation(appearance == "Muted" ? 0.3 : 1)
                            .contrast(appearance == "High contrast" ? 1.5 : 1)
                            .frame(width: group.size.width, height: group.size.height)
                            .scaleEffect(pad.scale)
                            .frame(width: rect.width, height: rect.height)
                            .opacity(opacity)
                            .allowsHitTesting(!editing)
                            .overlay {
                                if editing {
                                    RoundedRectangle(cornerRadius: 16)
                                        .strokeBorder(drag?.group == group && pad.moved(group, by: delta) == nil
                                                      ? Color.orange : Color.mint, lineWidth: 2)
                                        .contentShape(Rectangle())
                                        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                                            .updating($drag) { event, value, _ in value = (group, event.translation) }
                                            .onEnded { event in
                                                guard let next = pad.moved(group, by: event.translation) else { return }
                                                var positions = saved
                                                positions[group.rawValue] = next
                                                save(positions, wide: wide)
                                            })
                                }
                            }
                            .position(x: rect.midX + delta.width, y: rect.midY + 52 + delta.height)
                    }
                }
            }
            .frame(width: area.size.width, height: area.size.height, alignment: .topLeading)
            .foregroundStyle(.white)
            .onChange(of: area.size) { _, _ in bridge.clearTouchInput() }
        }
        .onChange(of: editing) { _, _ in bridge.clearTouchInput() }
    }

    private func save(_ positions: TouchPadLayout.Positions, wide: Bool) {
        guard let data = try? JSONEncoder().encode(positions) else { return }
        if wide { landscape = data } else { portrait = data }
    }

    @ViewBuilder private func controls(_ group: Group, appearance: String) -> some View {
        switch group {
        case .leftShoulder:
            HStack(spacing: 6) { key("LT", 6, width: 56); key("LB", 4, width: 56) }
        case .rightShoulder:
            HStack(spacing: 6) { key("RB", 5, width: 56); key("RT", 7, width: 56) }
        case .leftClick: key("L3", 10)
        case .rightClick: key("R3", 11)
        case .move: PadStick(label: "Move") { bridge.setTouchStick(0, x: $0.x, y: $0.y) }
        case .aim: PadStick(label: "Aim") { bridge.setTouchStick(2, x: $0.x, y: $0.y) }
        case .directions: PadCross { bridge.setDirections(x: $0.x, y: $0.y) }
        case .actions:
            ZStack {
                key("Y", 3, color: appearance == "White" ? .white : .yellow).position(x: 68, y: 23)
                key("X", 2, color: appearance == "White" ? .white : .cyan).position(x: 23, y: 68)
                key("B", 1, color: appearance == "White" ? .white : .red).position(x: 113, y: 68)
                key("A", 0, color: appearance == "White" ? .white : .green).position(x: 68, y: 113)
            }
        case .menu:
            HStack(spacing: 12) { key("View", 8); key("Menu", 9) }
        }
    }

    private func key(_ text: String, _ index: Int, width: CGFloat = 46, color: Color = .white) -> some View {
        PadKey(text: text, width: width, color: color) { bridge.setTouchButton(index, pressed: $0) }
    }
}

private struct PadKey: View {
    let text: String
    let width: CGFloat
    let color: Color
    let send: (Bool) -> Void
    @State private var down = false

    var body: some View {
        Capsule()
            .fill(down ? color.opacity(0.9) : Color.black.opacity(0.58))
            .overlay(Capsule().strokeBorder(color.opacity(0.72), lineWidth: 1.5))
            .overlay {
                Group {
                    if text == "View" { Image(systemName: "rectangle.on.rectangle") }
                    else if text == "Menu" { Image(systemName: "line.3.horizontal") }
                    else { Text(text) }
                }
                .font(.system(size: text.count == 1 ? 19 : 14, weight: .bold, design: .rounded))
                .foregroundStyle(down ? Color.black : color)
            }
            .frame(width: width, height: 46)
            .contentShape(Capsule())
            .overlay {
                PadContact(rounded: true) { point in
                    let pressed = point != nil
                    // The bridge filters repeated values during movement.
                    down = pressed
                    send(pressed)
                }
            }
            .accessibilityLabel(text)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                send(true)
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(85))
                    send(false)
                }
            }
    }
}

private struct PadStick: View {
    let label: String
    let send: (CGPoint) -> Void
    @State private var vector = CGPoint.zero

    var body: some View {
        Circle().fill(.black.opacity(0.36))
            .overlay(Circle().strokeBorder(.white.opacity(0.55), lineWidth: 1.5))
            .overlay {
                Circle().fill(.white.opacity(vector == .zero ? 0.40 : 0.78))
                    .frame(width: 44, height: 44)
                    .offset(x: vector.x * 40, y: vector.y * 40)
            }
            .contentShape(Circle())
            .overlay {
                PadContact(rounded: true) { point in
                    let next = point.map(TouchPadLayout.stick) ?? .zero
                    guard next != vector else { return }
                    vector = next
                    send(next)
                }
            }
            .accessibilityLabel(label)
    }
}

private struct PadCross: View {
    let send: (CGPoint) -> Void
    @State private var vector = CGPoint.zero

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12).frame(width: 44, height: 124)
            RoundedRectangle(cornerRadius: 12).frame(width: 124, height: 44)
        }
        .foregroundStyle(.black)
        .opacity(0.58)
        .overlay {
            ZStack {
                arrow("up", vector.y < 0).offset(y: -41)
                arrow("down", vector.y > 0).offset(y: 41)
                arrow("left", vector.x < 0).offset(x: -41)
                arrow("right", vector.x > 0).offset(x: 41)
            }
        }
        .contentShape(Rectangle())
        .overlay {
            PadContact(rounded: false) { point in
                let next = point.map(TouchPadLayout.direction) ?? .zero
                guard next != vector else { return }
                vector = next
                send(next)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Directional pad")
        .accessibilityAction(named: "Up") { press(0, -1) }
        .accessibilityAction(named: "Down") { press(0, 1) }
        .accessibilityAction(named: "Left") { press(-1, 0) }
        .accessibilityAction(named: "Right") { press(1, 0) }
    }

    private func arrow(_ name: String, _ pressed: Bool) -> some View {
        Image(systemName: "chevron." + name)
            .font(.system(size: 18, weight: .bold))
            .foregroundStyle(pressed ? Color.mint : Color.white)
    }

    private func press(_ x: CGFloat, _ y: CGFloat) {
        send(CGPoint(x: x, y: y))
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(85))
            send(.zero)
        }
    }
}

/// Each control owns its first contact until lift or cancellation. Deliver
/// changes directly, even when SwiftUI hasn't drawn a frame between events.
private struct PadContact: UIViewRepresentable {
    let rounded: Bool
    let report: (CGPoint?) -> Void

    func makeUIView(context: Context) -> Target {
        let view = Target()
        view.isMultipleTouchEnabled = true
        view.isExclusiveTouch = false
        return view
    }

    func updateUIView(_ view: Target, context: Context) {
        view.rounded = rounded
        view.report = report
    }

    final class Target: UIView {
        var rounded = false
        var report: ((CGPoint?) -> Void)?
        private var owner: UITouch?

        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            guard rounded else { return super.point(inside: point, with: event) }
            return UIBezierPath(roundedRect: bounds, cornerRadius: bounds.height / 2).contains(point)
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard owner == nil, let touch = touches.first else { return }
            owner = touch
            report?(touch.location(in: self))
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let owner, touches.contains(owner) else { return }
            report?(owner.location(in: self))
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let owner, touches.contains(owner) else { return }
            self.owner = nil
            report?(nil)
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            touchesEnded(touches, with: event)
        }
    }
}
