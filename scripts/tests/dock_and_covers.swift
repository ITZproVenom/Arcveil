import Foundation

@main
struct DockAndCoverChecks {
    static func main() {
        func sample(_ y: CGFloat, height: CGFloat = 710, content: CGFloat = 1300) -> DockScroll.Sample {
            .init(offset: y, content: content, viewport: height)
        }
        let dock = DockScroll()
        dock.visible = true
        // Programmatic jumps and a horizontal swipe leave the dock alone.
        precondition(!dock.update(from: sample(0), to: sample(140), compact: false))
        dock.phase = .drag
        precondition(!dock.update(from: sample(0), to: sample(3), compact: false))
        precondition(!dock.update(from: sample(3), to: sample(15), compact: false))
        precondition(dock.update(from: sample(15), to: sample(26), compact: false))
        // Resizing the window must not flip it back at the bottom.
        precondition(dock.update(from: sample(590), to: sample(536, height: 764), compact: true))
        precondition(dock.update(from: sample(650, height: 764), to: sample(536, height: 764), compact: true))
        precondition(dock.update(from: sample(536, height: 764), to: sample(530, height: 764), compact: true))
        precondition(!dock.update(from: sample(530, height: 764), to: sample(516, height: 764), compact: true))
        // Small gestures do not accumulate between independent scrolls.
        precondition(!dock.update(from: sample(0), to: sample(16), compact: false))
        dock.phase = .idle
        dock.phase = .drag
        precondition(!dock.update(from: sample(16), to: sample(28), compact: false))
        precondition(!dock.update(from: sample(6), to: sample(-40), compact: true))
        // Resizing to fit all content restores access to the full dock.
        precondition(!dock.update(from: sample(32, content: 742), to: sample(0, height: 764, content: 742), compact: true))

        // A lazy grid may update its estimated extent on every sample.
        dock.phase = .drag
        var compact = false
        for i in 1...6 {
            let y = CGFloat(i * 4)
            compact = dock.update(from: sample(y - 4, content: 1100 + y - 4),
                                  to: sample(y, content: 1100 + y), compact: compact)
            precondition(compact == (i == 6))
        }
        dock.phase = .coast
        precondition(dock.update(from: sample(24), to: sample(560), compact: true))
        precondition(dock.update(from: sample(560), to: sample(532), compact: true))
        // Fresh reverse input expands promptly even if the list shrinks.
        dock.phase = .drag
        precondition(!dock.update(from: sample(532), to: sample(514, content: 1290), compact: true))
        // Removing rows can clamp the old bottom position without a drag.
        precondition(dock.update(from: sample(580), to: sample(390, content: 1100), compact: true))
        dock.phase = .idle
        precondition(!dock.update(from: sample(100), to: sample(0), compact: true))
        // A background tab finishing a scroll must not move the active dock.
        dock.visible = false
        dock.phase = .coast
        precondition(dock.update(from: sample(120), to: sample(0), compact: true))
        precondition(!dock.update(from: sample(120), to: sample(240), compact: false))

        let poster = URL(string: "https://example.com/cover")!
        let hero = URL(string: "https://example.com/banner")!
        let saved = Game(id: "test", title: "Saved")
        let live = Game(id: "TEST", title: "New", posterURL: poster, heroURL: hero)
        let other = Game(id: "other", title: "Wrong game", posterURL: poster)
        precondition(saved.coverURL(using: live) == poster)
        precondition(saved.coverURL(using: live, wide: true) == hero)
        precondition(saved.coverURL(using: other) == nil)
        precondition(live.coverURL(using: nil) == poster)
        precondition(live.coverURL(using: other, wide: true) == hero)
        precondition(saved.posterURL == nil && saved.title == "Saved")
        print("ok   dock travel, overscroll, viewport changes and saved game covers")
    }
}
