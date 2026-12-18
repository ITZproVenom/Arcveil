import Foundation

extension MenuTheme {
    /// Resolve the same saved choice as RootView when WebKit builds a new page.
    static func selected(in defaults: UserDefaults = .standard) -> MenuTheme {
        saved(defaults.string(forKey: "appearance.menuTheme") ?? "",
              legacyReload: defaults.object(forKey: "appearance.reload") as? Bool ?? true)
    }

    /// Shared by the full Play/legacy dialogs and the isolated quick-controls shadow root.
    /// No selectors target the page, video, touch controller or stream statistics.
    func playerCSS(accentRGB: String, animated: Bool) -> String {
        let base: String, surface: String, tint: String, edge: String, radius: String
        let texture: String, heading: String, font: String, start: String
        switch self {
        case .spider:
            base = "#13052e"; surface = "#321066"; tint = "#ffda00"; edge = "#ff186b"; radius = "4px"
            texture = "radial-gradient(#a979ff36 1px,transparent 1.5px) 0 0/9px 9px,linear-gradient(142deg,#421574,#100429)"
            heading = "font-weight:900;font-style:italic;text-transform:uppercase;text-shadow:-1px 0 #00efff,2px 2px #f40064"
            font = "ui-rounded,system-ui,sans-serif"
            start = "translateX(14px) rotate(1deg)"
        case .nier:
            base = "#24241f"; surface = "#414037"; tint = "#e1dcc6"; edge = "#b6ae98"; radius = "0"
            texture = "repeating-linear-gradient(0deg,#fff1 0 1px,transparent 1px 20px),linear-gradient(#36352f,#1d1d19)"
            heading = "font-weight:500;letter-spacing:1.6px;text-transform:uppercase"
            font = "ui-monospace,Menlo,monospace"
            start = "translateY(-7px)"
        case .reload:
            base = "#040c36"; surface = "#082870"; tint = "#50ffff"; edge = "#31cbff"; radius = "2px"
            texture = "radial-gradient(ellipse at 0 0,#066aca,transparent 60%),linear-gradient(#031855,#030322)"
            heading = "font-weight:900;font-style:italic;text-transform:uppercase;text-shadow:2px 2px #0833da"
            font = "system-ui,sans-serif"
            start = "translateY(12px)"
        case .persona5:
            base = "#100a0c"; surface = "#27191d"; tint = "#fff"; edge = "#f30834"; radius = "0"
            texture = "repeating-linear-gradient(152deg,#ff0b321b 0 7px,transparent 7px 28px),linear-gradient(#730019,#090708 66%)"
            heading = "font-style:italic;font-weight:900;text-transform:uppercase;text-shadow:2px 2px #e60027"
            font = "system-ui,sans-serif"
            start = "translateX(-14px)"
        case .classic:
            base = "#15151a"; surface = "#2c2c31"; tint = "rgb(\(accentRGB))"; edge = tint; radius = "13px"
            texture = "linear-gradient(#24242a,#111115)"
            heading = "font-weight:700"
            font = "-apple-system,system-ui,sans-serif"
            start = "translateY(5px)"
        }
        let selectedText = self == .classic ? "#fff" : base
        let accent = self == .classic ? "#fff" : tint
        let motion = animated ? """
        @media (prefers-reduced-motion:no-preference) {
            @keyframes arcveilBxOpen { from { opacity:.6; transform:\(start) } to { opacity:1; transform:none } }
            .bx-settings-dialog .bx-settings-tab-contents > [data-tab-group]:not(.bx-gone) {
                animation:arcveilBxOpen .19s ease-out;
            }
        }
        """ : ""
        return """
        :is(.bx-settings-dialog,.bx-navigation-dialog,.bx-centered-dialog,.bx-key-binding-dialog,
            .bx-stream-settings-selection,.bx-game-bar-container) {
            --bx-title-font:\(font);--bx-title-font-semibold:\(font);--bx-normal-font:\(font);
            color:white!important;color-scheme:dark;background:\(texture)!important;
            box-shadow:inset 3px 0 \(edge)!important;
        }
        .bx-settings-dialog .bx-settings-tab-contents { background:\(texture)!important; color:#fff!important; }
        .bx-settings-dialog :is(.bx-settings-tabs-container,.bx-settings-tabs,.bx-settings-tabs svg) {
            background:\(base)!important;border-radius:\(radius)!important;
        }
        .bx-settings-dialog .bx-settings-tabs svg.bx-active:not([data-need-refresh=true]) {
            background:\(tint)!important; color:\(selectedText)!important; border-color:\(edge)!important;
            box-shadow:inset 3px 0 \(edge)!important;
        }
        .bx-settings-dialog .bx-settings-tabs svg.bx-active:not([data-need-refresh=true]) path:not([fill=none]) {
            fill:\(selectedText)!important;
        }
        :is(.bx-settings-dialog,.bx-centered-dialog) :is(h2,h2 span,.title,.bx-dialog-title) {
            color:\(accent)!important;font-family:\(font)!important;\(heading);
        }
        .bx-settings-dialog .bx-settings-row {
            background:\(surface)!important; border-bottom-color:\(base)!important;
            border-radius:\(radius)!important;box-shadow:inset 2px 0 \(edge)!important;
        }
        .bx-settings-dialog :is(label,.bx-settings-label,.bx-settings-row span) {font-family:\(font)!important}
        .bx-settings-dialog :is(input,select) {accent-color:\(tint)!important}
        .bx-settings-dialog :is(.bx-number-stepper,.bx-select,.bx-binding-button,button) {border-radius:\(radius)!important}
        .bx-settings-dialog :is(.bx-number-stepper button,.reset) {background:\(base)!important;color:\(accent)!important}
        .bx-settings-dialog :focus-visible {outline:2px solid \(tint)!important;outline-offset:-2px}
        \(motion)
        """
    }
}
