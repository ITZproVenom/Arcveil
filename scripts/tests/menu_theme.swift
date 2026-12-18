import Foundation

@main
struct MenuThemeChecks {
    static func main() {
        precondition(MenuTheme.saved("", legacyReload: true) == .reload)
        precondition(MenuTheme.saved("", legacyReload: false) == .classic)
        precondition(MenuTheme.saved("unknown", legacyReload: false) == .classic)
        precondition(MenuTheme.classic.portrait == nil)
        precondition(MenuTheme.reload.portrait?.host == "p3re.jp")
        precondition(MenuTheme.persona5.portrait?.host == "persona.atlus.com")
        precondition(MenuTheme.persona5.portrait?.pathExtension == "png")

        for theme in [MenuTheme.nier, .spider] {
            precondition(theme.portrait == nil && theme.artworkPage == nil)
        }
        precondition(MenuTheme.allCases.filter(\.usesCustomMenu).count == 4)
        var sounds = Set<Data>()
        var styles = Set<String>()
        for theme in MenuTheme.allCases {
            let css = theme.playerCSS(accentRGB: "70,170,240", animated: true)
            precondition(css.contains(".bx-settings-dialog") && css.contains(".bx-settings-tabs svg.bx-active"))
            precondition(!css.contains("video") && !css.contains("pointer-events") && !css.contains("infinite"))
            precondition(!theme.playerCSS(accentRGB: "1,2,3", animated: false).contains("@keyframes"))
            styles.insert(css)
            for cue in MenuCue.allCases {
                let data = cue.render(theme)
                precondition(data.prefix(4) == Data("RIFF".utf8) && data.suffix(2) == Data([0,0]))
                let samples = data.dropFirst(44)
                let peak = samples.withUnsafeBytes { buffer in
                    buffer.bindMemory(to: Int16.self).reduce(0) { max($0, abs(Int($1))) }
                }
                precondition((22999...23000).contains(peak))
                sounds.insert(data)
            }
        }
        precondition(styles.count == MenuTheme.allCases.count)
        precondition(sounds.count == MenuTheme.allCases.count * MenuCue.allCases.count)
        print("Verified \(styles.count) player styles and \(sounds.count) distinct, peak-matched menu sounds")
        for source in MenuTheme.allCases {
            precondition(MenuTheme.saved(source.rawValue, legacyReload: true) == source)
            precondition(MenuTheme.saved(source.rawValue, legacyReload: false) == source)
            for target in MenuTheme.allCases {
                for motion in InterfaceMotion.allCases {
                    let change = ThemeChange(from: source, to: target, motion: motion)
                    if target == source { precondition(change == nil); continue }
                    let back = ThemeChange(from: target, to: source, motion: motion)
                    precondition(change?.target == target && change?.motion == motion)
                    precondition(change?.reverse != back?.reverse)
                }
            }
        }

        let angle = ThemeWipeLayout.angle * .pi / 180
        let c = CGFloat(cos(angle)), s = CGFloat(sin(angle))
        for w: CGFloat in [320, 390, 430, 768, 1024] {
            for h: CGFloat in [568, 844, 932, 1194, 1366] {
                for size in [CGSize(width: w, height: h), CGSize(width: h, height: w)] {
                    let sheet = ThemeWipeLayout(size: size)
                    precondition(sheet.width >= size.width * c + size.height * s)
                    precondition(sheet.height >= size.height * c + size.width * s)
                    let extent = (sheet.width + 114) * c + sheet.height * s
                    precondition(sheet.travel >= (size.width + extent) / 2)
                }
            }
        }
        print("Menu themes passed migration, persistence, artwork, reverse transitions and 50 wipe layouts")
    }
}
