// Guard the iOS login boundary and the full native launch path.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const root = path.join(__dirname, '..', '..', 'GameStream');
const read = file => fs.readFileSync(path.join(root, file), 'utf8');
function visit(directory) {
    for (const entry of fs.readdirSync(path.join(root, directory), {withFileTypes: true})) {
        const name = path.join(directory, entry.name);
        if (entry.isDirectory()) visit(name);
        if (!name.endsWith('.swift')) continue;
        const code = read(name).replace(/^\s*\/\/.*$/gm, '');
        if (!['Core/XboxAuth.swift', 'Core/XboxWebView.swift'].includes(name)) {
            assert.doesNotMatch(code, /import WebKit|\bWKWebView\b|evaluateJavaScript\(|callAsyncJavaScript\(/, name);
        }
        if (name !== 'UI/SignInView.swift') assert.doesNotMatch(code, /XboxSignInWebView\(/, name);
        assert.doesNotMatch(code, /\bXboxWebView[.(]|\bStreamView\(|\bBrowserView\(/, name);
    }
}
visit('');
const coordinator = read('Core/StreamCoordinator.swift');
assert.doesNotMatch(coordinator, /usesSystemSignIn|usesNative|isConfigured|launchURL|BetterXCloud/);
assert.match(coordinator, /func launch\([\s\S]*?startNative\(game\)[\s\S]*?func retry\([\s\S]*?startNative\(game\)/);
assert.match(coordinator, /func startNative\([\s\S]*?NativeStreamSession\([\s\S]*?session\.start\(\)/);
assert.match(read('UI/RootView.swift'), /NativePlayerView\(\)/);
assert.match(read('Native/NativeStreamSession.swift'), /streamingLogin\(force: force\)[\s\S]*?NativePeer\(renderer: renderer\)[\s\S]*?peer\.negotiate\(/);
assert.match(read('Core/XboxWebView.swift'), /let route: XboxSignInRoute/);
assert.match(read('UI/SignInView.swift'), /XboxSignInWebView\(route: route/);
assert.match(read('Core/XboxAuth.swift'), /in: \.defaultClient/);
assert.doesNotMatch(read('Core/XboxWebView.swift'), /WKScriptMessageHandler|\.stream\b|WebScripts/);
console.log('ok   WebKit is limited to login');
console.log('ok   Native launch and reconnect are independent of sign-in method');
