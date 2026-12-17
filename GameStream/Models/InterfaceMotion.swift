import Foundation

/// Independent of the water speed and the optional cold-start intro.
enum InterfaceMotion: String, CaseIterable, Identifiable, Sendable {
    case full, subtle, off
    var id: String { rawValue }
    var title: String {
        switch self {
        case .full: "Full"
        case .subtle: "Subtle"
        case .off: "Off"
        }
    }

    func resolved(reload: Bool, active: Bool, lowPower: Bool, reduced: Bool, playing: Bool) -> Self {
        guard reload, active, !lowPower, !reduced, !playing else { return .off }
        return self
    }

    /// Even a long shelf finishes entering in the same short interval.
    func delay(_ index: Int) -> Double {
        self == .full ? Double(min(max(index, 0), 4)) * 0.035 : 0
    }
}

/// The launch buttons sit outside this area. Large text always gets the
/// whole width, with vertical scrolling when the content doesn't fit.
struct LaunchLayout {
    let wide: Bool
    let diameter: CGFloat

    init(size: CGSize, accessibilityText: Bool) {
        wide = size.width > 570 && size.height < 480 && !accessibilityText
        let scaled = size.height * (wide ? 0.68 : 0.32)
        diameter = min(224, max(110, scaled), size.width * 0.61)
    }
}
