import Foundation

/// Each action has its own performance. The WAVs are rendered offline by
/// scripts/render_menu_audio.py, including room tails and final gain.
enum MenuCue: String, CaseIterable, Sendable {
    case opening, change, connecting, panel, back
    case home, library, search, stats, settings

    var title: String {
        switch self {
        case .opening: "App intro"
        case .change: "Theme switch"
        case .connecting: "Game launch"
        case .panel: "Open panel"
        case .back: "Back"
        case .home: "Play"
        case .library: "Library"
        case .search: "Discover"
        case .stats: "Insights"
        case .settings: "System"
        }
    }

    func assetName(_ theme: MenuTheme) -> String {
        "av-\(theme.rawValue)-\(rawValue)"
    }

    func url(_ theme: MenuTheme, bundle: Bundle = .main) -> URL? {
        let name = assetName(theme)
        return bundle.url(forResource: name, withExtension: "wav")
            ?? bundle.url(forResource: name, withExtension: "wav", subdirectory: "MenuAudio")
    }
}
