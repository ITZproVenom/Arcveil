const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const crypto = require('node:crypto');
const { execFileSync } = require('node:child_process');
const [root, outdir] = process.argv.slice(2);
const pinSource = fs.readFileSync(path.join(root, 'scripts', 'tests', 'legacy', 'BetterXCloud.swift'), 'utf8');
const version = pinSource.match(/pinnedVersion\s*=\s*"([^"]+)"/)?.[1];
const digest = pinSource.match(/pinnedScriptSHA256\s*=\s*"([a-f0-9]{64})"/)?.[1];
assert.ok(version && digest, 'missing upstream version or SHA-256 pin');
const sourceURL = 'https://github.com/redphx/better-xcloud/releases/download/v' + version + '/better-xcloud.user.js';
assert.ok(pinSource.includes(sourceURL), 'download URL differs from pinned official release');
const file = process.env.ARCVEIL_BX_UPSTREAM_FILE || path.join(outdir, 'upstream-better-xcloud.user.js');
if (!process.env.ARCVEIL_BX_UPSTREAM_FILE) {
    execFileSync('curl', ['--fail', '--silent', '--show-error', '--location',
        '--retry', '3', '--connect-timeout', '10', '--max-time', '60',
        '--output', file, sourceURL], {stdio: ['ignore', 'inherit', 'inherit']});
}
const bytes = fs.readFileSync(file);
assert.equal(crypto.createHash('sha256').update(bytes).digest('hex'), digest, 'upstream asset digest changed');
const script = bytes.toString('utf8');
assert.equal(script.match(/^\/\/\s*@version\s+(\S+)/m)?.[1], version);
for (const symbol of [
    'class SettingsDialog', 'focusTab(', 'bx-header-settings-button',
    'bx-navigation-dialog', 'bx-settings-tabs', 'BabylonCanvasContainer-main',
    'backButtonPressed', 'window.BX_EXPOSED = BxExposed', 'window.RTCPeerConnection'
]) {
    assert.ok(script.includes(symbol), 'review changed upstream contract: ' + symbol);
}
const prefix = fs.readFileSync(path.join(outdir, 'betterXCloudBootstrapPrefixJS.js'), 'utf8');
const suffix = fs.readFileSync(path.join(outdir, 'betterXCloudBootstrapSuffixJS.js'), 'utf8');
const bundled = path.join(root, 'GameStream', 'Resources', 'BetterXCloud-' + version + '.txt');
assert.ok(bytes.equals(fs.readFileSync(bundled)), 'bundled copy differs from the official release');
const binary = path.join(outdir, 'bx-components');
execFileSync('swiftc', [path.join(root, 'scripts', 'tests', 'legacy', 'WebScripts.swift'),
    path.join(root, 'scripts', 'tests', 'legacy', 'BetterXCloudPlayer.swift'),
    path.join(root, 'scripts', 'tests', 'bx_components.swift'), '-o', binary]);
const play = path.join(root, 'GameStream', 'Resources', 'BetterXCloud-Play.txt');
const playDigest = pinSource.match(/playDigest = "([a-f0-9]{64})"/)[1];
assert.equal(crypto.createHash('sha256').update(fs.readFileSync(play)).digest('hex'), playDigest);
execFileSync(binary, [bundled, outdir, play]);
const playJS = fs.readFileSync(path.join(outdir, 'play.js'), 'utf8');
assert.ok(playJS.includes('startPlayXbox();') && !playJS.includes('window.BxRecordings ='));
const modern = new vm.Script(playJS);
for (const origin of ['https://www.xbox.com', 'https://play.xbox.com.invalid', 'http://play.xbox.com']) {
    const window = {};
    window.top = window;
    modern.runInNewContext({window,location:{origin}});
    assert.equal(window.__arcveilModern, undefined);
}
const legacy = fs.readFileSync(path.join(outdir, 'legacy.js'), 'utf8');
const player = fs.readFileSync(path.join(outdir, 'player.js'), 'utf8');
assert.equal(legacy, prefix.replace(/^    /gm, '') + '\n' + script.trimEnd().slice(0,-7) + '\n' + suffix.replace(/^    /gm, ''));
new vm.Script(legacy);
new vm.Script('(async function(config){' + player + '\n})');
for (const name of ['class BxNumberStepper', 'class SettingElement', 'setupDialog()', 'bx-settings-tabs']) {
    assert.ok(player.includes(name), 'missing upstream component: ' + name);
}
for (const name of ['patchRtcPeerConnection', 'Patcher.init', 'fetch(', 'localStorage', 'setRemoteDescription']) {
    assert.ok(!player.includes(name), 'legacy hook in the modern player: ' + name);
}

const bootstrap = new vm.Script(prefix + '\nfunction main(){window.starts++;} class SettingsDialog {static getInstance(){return 42;}}\n' + suffix);
const unsupported = {window: {__arcveilBxAllowed: false}};
assert.throws(() => bootstrap.runInNewContext(unsupported));
assert.equal(unsupported.window.__gsBxInstalled, undefined);
for (const early of [true, false]) {
    let rootAdded, ready;
    const environment = {
        window: {__arcveilBxAllowed: true, starts: 0},
        document: {documentElement: early ? null : {}, addEventListener: (name, fn) => ready = fn},
        MutationObserver: class { constructor(fn){ rootAdded = fn; } observe(){} disconnect(){} }
    };
    bootstrap.runInNewContext(environment);
    if (early) {
        assert.equal(environment.window.starts, 0);
        environment.document.documentElement = {};
        rootAdded();
        ready();
    }
    assert.equal(environment.window.starts, 1);
    assert.equal(environment.window.__gsBxBootCompleted, true);
    assert.equal(environment.window.__arcveilBxDialog(), 42);
}
console.log('Better xCloud ' + version + ': bundle digest, document-start timing, dialog and isolated controls passed');

if (process.env.ARCVEIL_WEBKIT_TEST === '1') {
    execFileSync(process.execPath, [path.join(root,'scripts','tests','bx_webkit.test.js'), outdir], {stdio:'inherit'});
}
