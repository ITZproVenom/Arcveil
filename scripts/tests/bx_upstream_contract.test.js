const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const crypto = require('node:crypto');
const { execFileSync } = require('node:child_process');
const [root, outdir] = process.argv.slice(2);
const pinSource = fs.readFileSync(path.join(root, 'GameStream', 'Services', 'BetterXCloud.swift'), 'utf8');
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
// Parse as a global script, not an IIFE: upstream's patcher expects its
// global lexical declarations to survive across separate WKUserScripts.
new vm.Script(prefix + '\n' + script + '\n' + suffix);
const unsupported = {window: {__arcveilBxAllowed: false}};
assert.throws(() => new vm.Script(prefix + '\nwindow.executed = true;\n' + suffix).runInNewContext(unsupported));
assert.equal(unsupported.window.executed, undefined);
assert.equal(unsupported.window.__gsBxBootCompleted, undefined);
const supported = {window: {__arcveilBxAllowed: true}};
new vm.Script(prefix + '\nwindow.executed = true;\n' + suffix).runInNewContext(supported);
assert.equal(supported.window.__gsBxInstalled, true);
assert.equal(supported.window.__gsBxBootCompleted, true);
assert.equal(supported.window.executed, true);
console.log('Better xCloud ' + version + ': verified upstream asset, runtime contract and bootstrap syntax');
