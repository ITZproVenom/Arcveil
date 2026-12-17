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

        precondition(MenuTheme.nier.portrait?.host == "www.jp.square-enix.com")
        precondition(MenuTheme.spider.portrait?.host == "www.sonypictures.com")
        precondition(MenuTheme.allCases.filter(\.usesCustomMenu).count == 4)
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
