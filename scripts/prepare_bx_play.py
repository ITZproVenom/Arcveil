"""Rebuild the offline play.xbox.com userscript from the reviewed release.

Pass the downloaded JS file as argv[1]. No updates run from the app.
https://github.com/hoangvu12/better-xcloud-new/releases/tag/v6.7.6-pxc.1
Derived from redphx Better xCloud (MIT, see BetterXCloud-LICENSE.txt).
"""
from hashlib import sha256
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_bytes()
if sha256(source).hexdigest() != "e27787864c46a062bc583f8a94221da01b07e8d56f7aa32b4c1fc627dcdd8ce0":
    raise ValueError("Unexpected Better xCloud port release")
js = source.decode("utf-8")

def replace(old, new):
    global js
    if js.count(old) != 1:
        raise ValueError(f"Review anchor {old[:60]}")
    js = js.replace(old, new)

# Arcveil provides the origin guard and keeps the official legacy implementation separate.
js = js[:js.index('if (window.location.hostname === "play.xbox.com") window.top === window && startPlayXbox();')]
# No request recorder, URL-supplied settings import or console traces of a signed-in session.
replace('hooks.register("recorder", ["debug-export"], installRecorder), ', '')
replace(js[js.index('function installRecorder()'):js.index('function reportTerritory(')], '')
replace(js[js.index('let handoff = readHandoff(window.location.href);'):js.index('window.BX_EXPOSED = BxExposed;', js.index('function startPlayXbox()'))], '')
replace('static notice = (tag, ...args) => BxLogger.log(', 'static notice = (tag, ...args) => BX_FLAGS.Debug && BxLogger.log(')
# Direct stream links have no title-bar button to initialize the in-game tabs.
replace('this.renderFullSettings = STATES.supportedRegion && STATES.isSignedIn',
        'this.renderFullSettings = STATES.supportedRegion && (STATES.isSignedIn || STATES.isPlaying || window.__gsGamePlaying)')
replace('function addCss() {', 'function addCss() {if (arcveilStyled) return; arcveilStyled = true;')
# The native controller is exposed on navigator in the page, never in a worker.
# Support both service representations and leave malformed responses untouched.
replace('configuration: (body) => JSON.parse(body.clientStreamingConfigOverrides)',
        'configuration: (body) => body.clientStreamingConfigOverrides')
replace('let configuration = JSON.parse(text), overrides = JSON.parse(configuration.clientStreamingConfigOverrides || "{}") || {};',
        '''let configuration, overrides, encoded;
try {
    configuration = JSON.parse(text);
    const raw = configuration.clientStreamingConfigOverrides;
    encoded = typeof raw === "string";
    overrides = encoded ? JSON.parse(raw) : raw;
    const record = v => v && typeof v === "object" && !Array.isArray(v);
    if (!record(overrides) || ["inputConfiguration", "audioConfiguration"].some(k => k in overrides && !record(overrides[k]))) return response;
    if (window.__gsPreferHEVC && record(overrides.videoConfiguration))
        Object.assign(overrides.videoConfiguration, {enableHevc:true, useSoftwareRendering:false, decoderType:4});
} catch (_) { return response; }
''')
replace('configuration.clientStreamingConfigOverrides = JSON.stringify(overrides)',
        'configuration.clientStreamingConfigOverrides = encoded ? JSON.stringify(overrides) : overrides')
# iOS may lack the GamepadHapticActuator constructor even with the native rumble bridge.
replace('function installHaptics() {', 'function installHaptics() {if (typeof GamepadHapticActuator === "undefined") return;')
# The wait-time observer also sees relative site requests. Optional catalog
# refreshes should fall back to packaged data when offline.
replace('function isCloudWaitTime(url) {let { host, pathname } = new URL(url);',
        'function isCloudWaitTime(url) {let { host, pathname } = new URL(url, document.baseURI);')
for name in ("native-mkb", "touch-layouts", "local-co-op"):
    start = js.index(f'NATIVE_FETCH(GhPagesUtils.getUrl("{name}/ids.json"))')
    end = js.index("});let ", start) + 2
    call = js[start:end]
    replace(call, call + ".catch(() => {})")
# Retain Arcveil's 1–50 Mbps range. The upper sentinel denotes automatic.
replace('min: 102400,max: 15360000,transformValue:', 'min: 100000,max: 50100000,transformValue:')
replace('steps: 102400,exactTicks: 5120000,', 'steps: 100000,exactTicks: 5000000,')
replace('(value / 1024000).toFixed(1)', '(value / 1000000).toFixed(1)')
out = Path(__file__).resolve().parents[1] / "GameStream/Resources/BetterXCloud-Play.txt"
out.write_bytes(js.encode("utf-8"))
print(sha256(out.read_bytes()).hexdigest())
