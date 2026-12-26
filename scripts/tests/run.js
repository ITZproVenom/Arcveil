// Runs the checks on the scripts the app runs in the web page.
//
// The scripts are taken out of the Swift source, so what is checked is
// what the app actually runs. Each script is checked for being valid
// JavaScript, and the three that decide what the page is told are run
// against a fake answer: the session request, the sign-in answer and a
// pad.
//
//   node scripts/tests/run.js

const { execFileSync } = require('child_process');
const fs = require('fs');
const os = require('os');
const path = require('path');

const root = path.dirname(__dirname) + '/..';
const outdir = fs.mkdtempSync(path.join(os.tmpdir(), 'gs-scripts-'));

function run(command, args) {
    return execFileSync(command, args, { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] });
}

let failed = 0;

// 1. Take the scripts out of the Swift source.
run('python3', [path.join(root, 'scripts', 'extract_scripts.py'), outdir]);
console.log('scripts extracted\n');

// 2. Every script must be valid JavaScript.
const scripts = fs.readdirSync(outdir).filter((f) => f.endsWith('.js'));
for (const file of scripts) {
    try {
        run('node', ['--check', path.join(outdir, file)]);
        console.log('ok   ' + file + ' parses');
    } catch (e) {
        failed++;
        console.log('FAIL ' + file + ' does not parse');
        console.log(String(e.stderr || '').split('\n').slice(0, 4).join('\n'));
    }
}
console.log('');

// 3. The three that decide what the page is told.
const suites = [
    ['autostart.test.js', 'autoStartJS.js'],
    ['clip.test.js', 'clipJS.js'],
    ['auth_probe.test.js', 'authProbeJS.js'],
    ['navigation.test.js', 'navigationBridgeJS.js'],
    ['launch_audio.test.js', 'launchAudioJS.js'],
    ['stream_lifecycle.test.js', 'streamStateJS.js'],
    ['stream_stats.test.js', 'streamStatsJS.js'],
    ['session.test.js', 'touchInputJS.js'],
    ['cloud_servers.test.js', 'cloudServersJS.js'],
    ['gamepad.test.js', 'gamepadBridgeJS.js'],
    ['stream_commands.test.js', 'streamCommandsJS.js'],
    ['arcveil_bx.test.js', 'arcveilBxBridgeJS.js'],
    ['bx_scope.test.js', 'betterXCloudScopeJS.js'],
    ['rtc_owner.test.js', 'streamEnhancerCoreJS.js'],
    ['bx_prefs.test.js', 'betterXCloudPreferenceWriterJS.js'],
    ['bx_purge.test.js', 'betterXCloudPurgeOnceJS.js'],
    ['bx_chrome.test.js', 'streamChromeJS.js'],
    ['bx_touch_surface.test.js', 'streamEnhancerCoreJS.js'],
    ['bx_page_signals.test.js', 'pageSignalsJS.js'],
    ['search.test.js', 'xboxSearchResultsJS.js'],
    ['cloud_catalogue.test.js', 'cloudCatalogueJS.js']
];
for (const [test, script] of suites) {
    const testPath = path.join(root, 'scripts', 'tests', test);
    const scriptPath = path.join(outdir, script);
    if (!fs.existsSync(testPath) || !fs.existsSync(scriptPath)) {
        failed++;
        console.log('FAIL ' + test + ' could not be run');
        continue;
    }
    try {
        const output = run('node', [testPath, scriptPath]);
        const lines = output.trim().split('\n');
        const bad = lines.filter((l) => l.startsWith('FAIL'));
        if (bad.length) {
            failed++;
            console.log('FAIL ' + test);
            bad.forEach((l) => console.log('     ' + l));
        } else {
            console.log('ok   ' + test + ' (' + lines.length + ' checks)');
        }
    } catch (e) {
        failed++;
        console.log('FAIL ' + test);
        console.log(String(e.stdout || '') + String(e.stderr || ''));
    }
}

// 4. WebKit stays inside sign-in, including on retry.
try {
    const output = run('node', [path.join(root, 'scripts', 'tests', 'native_route.test.js')]);
    const lines = output.trim().split('\n');
    const bad = lines.filter((l) => l.startsWith('FAIL'));
    if (bad.length) {
        failed++;
        console.log('FAIL native_route.test.js');
        bad.forEach((l) => console.log('     ' + l));
    } else {
        console.log('ok   native_route.test.js (' + lines.length + ' checks)');
    }
} catch (e) {
    failed++;
    console.log('FAIL native_route.test.js');
    console.log(String(e.stdout || '') + String(e.stderr || ''));
}

// Verify the actual pinned upstream release, not just synthetic DOM mocks.
try {
    const output = run('node', [path.join(root, 'scripts', 'tests', 'bx_upstream_contract.test.js'), root, outdir]);
    console.log(output.trim());
} catch (e) {
    failed++;
    console.log('FAIL Better xCloud pinned upstream contract');
    console.log(String(e.stdout || '') + String(e.stderr || ''));
}

try {
    const padTests = path.join(outdir, 'touch-layout');
    run('swiftc', [path.join(root, 'GameStream', 'Core', 'TouchPadLayout.swift'),
                   path.join(root, 'scripts', 'tests', 'touch_layout.swift'), '-o', padTests]);
    console.log(run(padTests, []).trim());
} catch (e) {
    failed++;
    console.error('FAIL touch controls', String(e.stderr || e).slice(0, 700));
}

// Compile and exercise the same Swift route state machine used by WKWebView.
try {
    const binary = path.join(outdir, 'legacy-route-checks');
    run('swiftc', [path.join(root, 'GameStream', 'Core', 'LegacyXboxRoute.swift'),
                   path.join(root, 'scripts', 'tests', 'legacy_route.swift'), '-o', binary]);
    console.log(run(binary, []).trim());
} catch (e) {
    failed++;
    console.log('FAIL legacy route checks');
    console.log(String(e.stdout || '') + String(e.stderr || ''));
}

try {
    const binary = path.join(outdir, 'direct-launch-checks');
    run('swiftc', [path.join(root, 'GameStream', 'Models', 'Game.swift'),
                   path.join(root, 'GameStream', 'Services', 'DirectLaunch.swift'),
                   path.join(root, 'scripts', 'tests', 'direct_launch.swift'), '-o', binary]);
    console.log(run(binary, []).trim());
} catch (e) {
    failed++;
    console.log('FAIL direct launch checks');
    console.log(String(e.stdout || '') + String(e.stderr || ''));
}
try {
    const session = path.join(outdir, 'xbox-session');
    run('swiftc', [path.join(root, 'GameStream', 'Models', 'XboxSessionPolicy.swift'),
                   path.join(root, 'scripts', 'tests', 'xbox_session.swift'), '-o', session]);
    console.log(run(session, []).trim());
    const theme = path.join(outdir, 'theme-checks');
    run('swiftc', [path.join(root, 'GameStream', 'Models', 'MenuTheme.swift'),
                   path.join(root, 'GameStream', 'Models', 'MenuScore.swift'),
                   path.join(root, 'GameStream', 'Models', 'PlayerMenuTheme.swift'),
                   path.join(root, 'GameStream', 'Models', 'InterfaceMotion.swift'),
                   path.join(root, 'scripts', 'tests', 'menu_theme.swift'), '-o', theme]);
    console.log(run(theme, []).trim());
    const motion = path.join(outdir, 'motion-checks');
    run('swiftc', [path.join(root, 'GameStream', 'Models', 'InterfaceMotion.swift'),
                   path.join(root, 'scripts', 'tests', 'interface_motion.swift'), '-o', motion]);
    console.log(run(motion, []).trim());
    const dock = path.join(outdir, 'dock-checks');
    run('swiftc', [path.join(root, 'GameStream', 'Models', 'Game.swift'),
                   path.join(root, 'GameStream', 'Models', 'DockScroll.swift'),
                   path.join(root, 'scripts', 'tests', 'dock_and_covers.swift'), '-o', dock]);
    console.log(run(dock, []).trim());
    const discovery = path.join(outdir, 'discovery-checks');
    run('swiftc', ['-O', path.join(root, 'GameStream', 'Models', 'Game.swift'),
                   path.join(root, 'GameStream', 'Services', 'Discovery.swift'),
                   path.join(root, 'GameStream', 'Services', 'XboxSearch.swift'),
                   path.join(root, 'scripts', 'tests', 'discovery_checks.swift'), '-o', discovery]);
    console.log(run(discovery, []).trim());
    const catalog = path.join(outdir, 'market-checks');
    run('swiftc', [path.join(root, 'GameStream', 'Models', 'Game.swift'),
                   path.join(root, 'GameStream', 'Services', 'CatalogRegion.swift'),
                   path.join(root, 'scripts', 'tests', 'catalog_market.swift'), '-o', catalog]);
    console.log(run(catalog, []).trim());
    const binary = path.join(outdir, 'search-matcher-checks');
    run('swiftc', [path.join(root, 'GameStream', 'Models', 'Game.swift'),
                   path.join(root, 'scripts', 'tests', 'search_matcher.swift'), '-o', binary]);
    console.log(run(binary, []).trim());
} catch (e) {
    failed++;
    console.log('FAIL catalog or search matcher checks');
    console.log(String(e.stdout || '') + String(e.stderr || ''));
}
try {
    const source = fs.readFileSync(path.join(root, 'GameStream', 'Core', 'AppLog.swift'), 'utf8');
    const begin = source.indexOf('enum Redaction {');
    const end = source.indexOf('\nenum AppInfo {', begin);
    if (begin < 0 || end < 0) throw new Error('Redaction source not found');
    // Swift object basenames must differ on case-insensitive macOS runners.
    const extracted = path.join(outdir, 'AppLogRedactionImplementation.swift');
    fs.writeFileSync(extracted, 'import Foundation\n' + source.slice(begin, end));
    const binary = path.join(outdir, 'redaction-checks');
    run('swiftc', [extracted, path.join(root, 'scripts', 'tests', 'redaction.swift'), '-o', binary]);
    console.log(run(binary, []).trim());
    run('bash', ['-n', path.join(root, 'scripts', 'replace-beta-asset.sh')]);
    console.log(run('bash', [path.join(root, 'scripts', 'tests', 'release_swap.test.sh'), path.join(root, 'scripts', 'replace-beta-asset.sh')]).trim());
} catch (e) {
    failed++;
    console.log('FAIL redaction or release swap checks');
    console.log(String(e.stdout || '') + String(e.stderr || '') + String(e.message || ''));
}
try {
    console.log(run('node', [path.join(root,'scripts','tests','native_controls.test.js')]).trim());
    const native = path.join(outdir, 'native-player');
    const files = ['Auth/NativeAuthProtocol', 'Cloud/XboxStreamingAPI', 'Input/NativePadState',
                   'RTC/NativeRTCProtocol', 'Video/NativeVideoPolicy', 'Menu/NativePreferences'];
    run('swiftc', [...files.map(f => path.join(root, 'GameStream', 'Native', f + '.swift')),
                   path.join(root, 'scripts', 'tests', 'native.swift'), '-o', native]);
    console.log(run(native, []).trim());
} catch (e) {
    failed++;
    console.log('FAIL native player checks');
    console.log(String(e.stdout || '') + String(e.stderr || '') + String(e.message || ''));
}
fs.rmSync(outdir, { recursive: true, force: true });
console.log('\n' + (failed ? failed + ' failed' : 'everything passed'));
process.exit(failed ? 1 : 0);
