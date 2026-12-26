import Foundation

/// The current Xbox site has no legacy bundle for 6.x to patch. Use only
/// Better xCloud's settings components in a separate WKContentWorld. The
/// actual player, transport, controller and video stay with Arcveil.
/// The caller must pass the digest-verified 6.7.13 asset. CI exercises the
/// same extraction with the distributed pin. See BetterXCloud-LICENSE.txt.
enum BetterXCloudPlayer {
    static func makeScript(verified source: String) -> String? {
        let lines = source.split(separator: "\n")
        func line(_ prefix: String) -> String? {
            lines.first(where: { $0.hasPrefix(prefix) }).map(String.init)
        }
        func section(_ text: String, from start: String, before end: String) -> String? {
            guard let a = text.range(of: start),
                  let b = text.range(of: end, range: a.upperBound..<text.endIndex) else { return nil }
            return String(text[a.lowerBound..<b.lowerBound])
        }
        var components: [String] = []
        for prefix in ["class NavigationUtils ", "var setNearby =", "var ButtonStyleClass =",
                       "function createElement(", "var domParser =", "function createSvgIcon(",
                       "var ButtonStyleIndices =", "function createButton(", "function createSettingRow(",
                       "function calculateSelectBoxes(", "function escapeCssSelector(", "var CE =",
                       "class BxNumberStepper ", "class SettingElement "] {
            guard let component = line(prefix) else { return nil }
            components.append(component)
        }
        guard let icons = line("var BxIcon ="),
              let dialog = line("class SettingsDialog extends NavigationDialog "),
              let tabs = section(dialog, from: "onTabClicked = ", before: "onGlobalSettingChanged = "),
              let layout = section(dialog, from: "setupDialog() {", before: "focusIfNeeded() {")
        else { return nil }
        var symbols = [String]()
        for key in ["DISPLAY", "CONTROLLER", "STREAM_STATS", "REFRESH", "CLOSE"] {
            guard let svg = section(icons, from: key + ": \"<svg", before: "</svg>\"") else { return nil }
            symbols.append(svg + "</svg>\"")
        }
        components.append("const BxIcon = {" + symbols.joined(separator: ",") + "};")
        return components.joined(separator: "\n") + "\n" + adapter
            .replacingOccurrences(of: "/* UPSTREAM_DIALOG */", with: tabs + "\n" + layout)
    }

    // Only live, implemented controls are offered. No network, login or
    // storage hooks, controller polling, second video renderer or page reload.
    private static let adapter = #"""
    if (location.protocol !== "https:" || location.hostname !== "play.xbox.com") return "unsupported-site";
    if (window.__arcveilClosePlayerSettings) {
        window.__arcveilClosePlayerSettings();
        return "closed";
    }
    const host = document.createElement("div");
    const root = host.attachShadow({mode: "closed"});
    const bridge = window.webkit.messageHandlers.arcveilSettings;
    let observer, closed = false;
    function send(key, value) {
        bridge.postMessage({type:"bxPlayer", session:config.session, key, value});
    }
    function hide() {
        if (closed) return;
        closed = true;
        if (observer) observer.disconnect();
        document.removeEventListener("keydown", escape, true);
        host.remove();
        delete window.__arcveilClosePlayerSettings;
        send("closed", true);
    }
    function escape(event) {
        if (event.key === "Escape") { event.preventDefault(); event.stopPropagation(); hide(); }
    }
    const SettingsManager = { getInstance: () => ({
        getStreamSettingsSelection: () => CE("strong", {class:"title"}, "Better xCloud · Player")
    }) };
    class SettingsDialog {
        /* UPSTREAM_DIALOG */
        constructor() {
            this.dialogManager = {hide};
            this.renderFullSettings = true;
            this.SETTINGS_UI = {
                stream: {group:"stream", icon:BxIcon.DISPLAY, items:[
                    ["enabled","Picture adjustments"],
                    ["video.processing.sharpness","Sharpness",0,5],
                    ["video.saturation","Saturation",50,150,"%"],
                    ["video.contrast","Contrast",50,150,"%"],
                    ["video.brightness","Brightness",50,150,"%"]
                ]},
                controller: {group:"controller", icon:BxIcon.CONTROLLER, items:[
                    ["touch","On-screen gamepad"], ["rumble","Rumble"],
                    ["intensity","Rumble strength",50,250,"%"],
                    ["left","Invert left stick"], ["right","Invert right stick"]
                ]},
                stats: {group:"stats", icon:BxIcon.STREAM_STATS, items:[
                    ["stats","Show stream statistics"]
                ]}
            };
            this.setupDialog();
            this.$btnReload.remove();
            this.$container.querySelector("button.bx-button").setAttribute("aria-label", "Close Better xCloud");
            for (const tab of this.$tabs.children) {
                const label = {stream:"Picture",controller:"Controls",stats:"Statistics"}[tab.dataset.group];
                tab.setAttribute("aria-label",label);
                tab.setAttribute("role","button");
                tab.addEventListener("keydown", event => {
                    if (event.key === "Enter" || event.key === " ") tab.dispatchEvent(new Event("click"));
                });
            }
        }
        isSupportedVariant() { return true; }
        hide() { hide(); }
        renderSettingsSection(tab, rows) {
            const panel = CE("div", {class:"bx-gone", _dataset:{tabGroup:tab.group}});
            panel.append(CE("h2", false, {stream:"Picture",controller:"Controls",stats:"Statistics"}[tab.group]));
            for (const [key,label,min,max,suffix] of rows) {
                const number = min !== undefined;
                const control = SettingElement.render(number ? "number-stepper" : "checkbox",
                    key, {min,max}, config[key], (_,value) => {
                        if (key.startsWith("video.")) {
                            const enabled = panel.querySelector("#bx_setting_enabled");
                            if (!enabled.checked) { enabled.checked = true; send("enabled", true); }
                        }
                        send(key,value);
                    },
                    {suffix,steps:key === "intensity" ? 10 : 1});
                if (number) {
                    // The upstream press-and-hold handler cancels WebKit's
                    // short tap. Use its click and range handlers directly.
                    control.removeEventListener("pointerdown", control.onPointerDown);
                    control.$range.setAttribute("aria-label",label);
                    control.$btnInc.setAttribute("aria-label","Increase " + label);
                    control.$btnDec.setAttribute("aria-label","Decrease " + label);
                }
                const row = createSettingRow(label,control,{pref:key});
                if (number) row.htmlFor = control.$range.id;
                panel.append(row);
            }
            if (tab.group === "stream") {
                const reset = CE("button",{type:"button",class:"reset"},"Reset picture");
                reset.onclick = () => {
                    for (const [key,,min] of rows) {
                        if (min === undefined) continue;
                        const value = key.endsWith("sharpness") ? 0 : 100;
                        const el = panel.querySelector("#bx_setting_" + escapeCssSelector(key));
                        el.value = value;
                        send(key,value);
                    }
                };
                panel.append(reset);
            }
            if (tab.group === "stats") {
                panel.append(CE("p",false,"At menu open"), CE("p",false,config.metrics),
                    CE("p",false,"The live statistics bar appears when you close this panel."));
            }
            return panel;
        }
    }
    const dialog = new SettingsDialog();
    const style = CE("style",false,
        ":host {all:initial;position:fixed!important;inset:0!important;z-index:2147483647!important;pointer-events:auto!important;display:flex!important;justify-content:flex-end;}" +
        "*{box-sizing:border-box;color:white;font:500 15px -apple-system,system-ui,sans-serif;-webkit-user-select:none;user-select:none;touch-action:manipulation}" +
        ".dismiss{flex:1;background:#0004;border:0;padding:0}.bx-gone{display:none!important}" +
        ".bx-settings-dialog{display:flex;width:min(100%,460px);height:100%;background:#12141afa;border-left:1px solid #ffffff22;padding:env(safe-area-inset-top) env(safe-area-inset-right) env(safe-area-inset-bottom) env(safe-area-inset-left)}" +
        ".bx-settings-tabs-container{display:flex;flex-direction:column;justify-content:space-between;background:#090b10;padding:6px 3px;overflow:auto}" +
        ".bx-settings-tabs svg,.bx-button{display:block;width:46px;height:46px;padding:11px;border-radius:12px;margin:3px 0}" +
        ".bx-active{background:#176740}.bx-button svg{width:24px;height:24px}" +
        ".bx-settings-tab-contents{min-width:0;flex:1;overflow-y:auto;overscroll-behavior:contain;padding:14px 16px 40px;color-scheme:dark;touch-action:pan-y}" +
        ".title{font-weight:700;font-size:17px}h2{font-weight:600;font-size:13px;color:#84e4ac;margin:16px 0 4px}" +
        ".bx-settings-row{display:flex;gap:8px;align-items:center;justify-content:space-between;min-height:53px;border-bottom:1px solid #ffffff1c;padding:6px 0;flex-wrap:wrap}" +
        "button{border:0;border-radius:10px;background:#ffffff15;min-height:40px}button:active{background:#206b4b}.reset{margin-top:15px;padding:0 14px}" +
        ".bx-number-stepper{width:min(100%,190px)}.bx-number-stepper>div{display:flex;align-items:center;justify-content:space-between}.bx-number-stepper button{font-size:21px;min-width:44px}.bx-inactive{opacity:.4}" +
        "input{accent-color:#78e5a8}input[type=range]{width:100%;margin:0;height:30px;touch-action:none}input[type=checkbox]{width:24px;height:24px}p{color:#c7cedb;line-height:1.5}");
    if (config.menuCSS) style.textContent += config.menuCSS;
    const dismiss = CE("button",{class:"dismiss",type:"button","aria-label":"Dismiss settings"});
    dismiss.addEventListener("click", hide);
    dialog.$container.setAttribute("role","dialog");
    dialog.$container.setAttribute("aria-label","Better xCloud");
    root.append(style, dismiss, dialog.$container);
    document.documentElement.appendChild(host);
    const rect = dialog.$container.getBoundingClientRect();
    if (rect.width < 8 || rect.height < 8 || rect.left >= innerWidth || rect.top >= innerHeight) {
        host.remove();
        return "menu-not-mounted";
    }
    window.__arcveilClosePlayerSettings = hide;
    observer = new MutationObserver(() => { if (!host.isConnected) hide(); });
    observer.observe(host.parentNode,{childList:true});
    document.addEventListener("keydown",escape,true);
    return "opened";
    """#
}
