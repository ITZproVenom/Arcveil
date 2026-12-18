import Foundation

@main
struct MenuThemeChecks {
    static func checkAudio(_ data: Data, cue: MenuCue) {
        precondition(data.prefix(4) == Data("RIFF".utf8) && data[8..<16] == Data("WAVEfmt ".utf8))
        precondition(data[20..<24] == Data([1, 0, 2, 0]) && data[24..<28] == Data([128, 187, 0, 0]))
        precondition(data[34..<36] == Data([16, 0]) && data[36..<40] == Data("data".utf8))
        let samples = data.dropFirst(44)
        precondition(samples.count % 4 == 0 && samples.prefix(4) == Data(count: 4) && samples.suffix(4) == Data(count: 4))
        let duration = Double(samples.count) / (48000 * 4)
        switch cue {
        case .opening: precondition((1.5...1.74).contains(duration))
        case .change: precondition((0.52...0.825).contains(duration))
        case .connecting: precondition((0.3...0.8).contains(duration))
        default: precondition((0.1...0.4).contains(duration))
        }
        samples.withUnsafeBytes { raw in
            let pcm = raw.bindMemory(to: Int16.self)
            var peak = 0, energy = 0, mono = 0, side = 0
            for i in stride(from: 0, to: pcm.count, by: 2) {
                let left = Int(pcm[i]), right = Int(pcm[i + 1])
                peak = max(peak, abs(left), abs(right))
                energy += left * left + right * right
                mono += (left + right) * (left + right)
                side += (left - right) * (left - right)
            }
            precondition((7000...25560).contains(peak))
            precondition(energy / pcm.count > 1200 * 1200)
            precondition(mono > energy && side > energy / 100)
        }
    }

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
        let audio = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("GameStream/Resources/MenuAudio")
        var sounds = Set<Data>()
        var styles = Set<String>()
        for theme in MenuTheme.allCases {
            let css = theme.playerCSS(accentRGB: "70,170,240", animated: true)
            precondition(css.contains(".bx-settings-dialog") && css.contains(".bx-settings-tabs svg.bx-active"))
            precondition(!css.contains("video") && !css.contains("pointer-events") && !css.contains("infinite"))
            precondition(!theme.playerCSS(accentRGB: "1,2,3", animated: false).contains("@keyframes"))
            styles.insert(css)
            for cue in MenuCue.allCases {
                let file = audio.appendingPathComponent(cue.assetName(theme) + ".wav")
                let data = try! Data(contentsOf: file)
                checkAudio(data, cue: cue)
                sounds.insert(data)
            }
        }
        precondition(styles.count == MenuTheme.allCases.count)
        precondition(sounds.count == MenuTheme.allCases.count * MenuCue.allCases.count)
        print("Verified \(styles.count) player styles and \(sounds.count) stereo sounds with headroom and mono compatibility")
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
