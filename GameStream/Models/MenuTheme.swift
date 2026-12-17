import Foundation

enum MenuTheme: String, CaseIterable, Identifiable, Sendable {
    case reload, persona5, nier, spider, classic
    var id: String { rawValue }

    var title: String {
        switch self {
        case .reload: "Persona 3 Reload"
        case .persona5: "Persona 5"
        case .nier: "NieR:Automata"
        case .spider: "Spider-Verse"
        case .classic: "Classic"
        }
    }

    fileprivate var order: Int {
        switch self {
        case .reload: 0
        case .classic: 1
        case .persona5: 2
        case .nier: 3
        case .spider: 4
        }
    }

    var usesCustomMenu: Bool { self != .classic }

    static func saved(_ value: String, legacyReload: Bool) -> Self {
        Self(rawValue: value) ?? (legacyReload ? .reload : .classic)
    }

    var artworkPage: URL? {
        switch self {
        case .reload: URL(string: "https://p3re.jp/en/")
        case .persona5: URL(string: "https://persona.atlus.com/p5r/")
        case .nier: URL(string: "https://www.jp.square-enix.com/nierautomata/")
        case .spider: URL(string: "https://www.sonypictures.com/movies/spidermanacrossthespiderverse")
        case .classic: nil
        }
    }

    /// These are publisher-hosted static promotional stills, loaded via PosterCache.
    var portrait: URL? {
        switch self {
        case .nier: artworkPage?.appendingPathComponent("assets/img/home/intro_image_sp.jpg")
        case .spider: URL(string: "https://www.sonypictures.com/sites/default/files/title-key-art/spidermanacrossthespiderverse_onesheet_1400x2100_2026.jpg")
        case .reload:
            artworkPage?.appendingPathComponent(
                "resources/img/top/character_modal/img_character1_f234d553552dd807c323dfecb0663805.webp")
        case .persona5:
            artworkPage?.appendingPathComponent(
                "resources/img/p5r/chara1_costume2_f44dcfe012ae7b8b2241c093a5df2ef8.png")
        case .classic: nil
        }
    }
}

/// Keep the direction and timing stable even when the theme changes midway.
struct ThemeChange: Identifiable, Equatable {
    let id = UUID()
    let target: MenuTheme
    let reverse: Bool
    let motion: InterfaceMotion

    init?(from: MenuTheme, to: MenuTheme, motion: InterfaceMotion) {
        guard from != to else { return nil }
        target = to
        reverse = from.order > to.order
        self.motion = motion
    }
}

/// Overscan the rotated paper so even the four corners are covered when
/// the underlying screens change. The second distance clears every layer.
struct ThemeWipeLayout {
    static let angle: Double = 16
    let width: CGFloat
    let height: CGFloat
    let travel: CGFloat

    init(size: CGSize) {
        let sine = CGFloat(sin(Self.angle * .pi / 180))
        width = size.width + size.height * sine + 72
        height = size.height + size.width * sine + 120
        travel = (size.width + width + 114 + height * sine) / 2 + 32
    }
}
