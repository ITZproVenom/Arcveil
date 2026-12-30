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
        if (!['Core/XboxAuth.swift', 'Core/XboxWebView.swift', 'Core/WebScripts.swift'].includes(name)) {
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
assert.match(read('Core/XboxAuth.swift'), /await WebScripts\.loginReport\(in: view, body: WebScripts\.loginBody\)/);
assert.match(read('Core/WebScripts.swift'), /callAsyncJavaScript\(body, arguments: \[:\], in: nil, in: \.defaultClient\) \{/);
assert.doesNotMatch(read('Core/WebScripts.swift'), /WKWebView\(|\.load\(/);
assert.doesNotMatch(read('Core/XboxWebView.swift'), /WKScriptMessageHandler|\.stream\b|WebScripts/);
console.log('ok   WebKit is limited to login');
console.log('ok   Native launch and reconnect are independent of sign-in method');

const auth = read('Core/XboxAuth.swift');
const signIn = read('Core/XboxWebView.swift');
assert.match(signIn, /attachLoginView\(view\)/);
assert.match(signIn, /detachLoginView\(view\)/);
assert.match(signIn, /loginNavigationStarted\(webView\)/);
assert.match(signIn, /loginDocumentLoaded\(webView\)/);
assert.match(auth, /if let view = loginView[\s\S]*?checkDocument\(view, visible: true[\s\S]*?guard watchTask == nil[\s\S]*?await ensureProbeLoaded/);
assert.match(auth, /verifyLogin\(in: view\)\s+guard isCurrent\(\)/);
assert.doesNotMatch(auth, /robots\.txt|Xbox session data was unavailable/);
console.log("ok   the presented login page supersedes background restoration");
assert.match(auth, /if loginView != nil && needsManualCheck[\s\S]*?reason == "manual check"/);
assert.match(signIn, /isPrivate: route == \.privatePairing/);
assert.match(auth, /isPrivate \? \.nonPersistent\(\) : \.default\(\)/);
assert.match(auth, /skipSavedLogin = privateSession/);
assert.match(auth, /guard watchTask == nil, !skipSavedLogin/);
assert.match(auth, /if privateSession \{[\s\S]*?return\s*\}[\s\S]*?let store = WKWebsiteDataStore.default/);

const loginUI = read("UI/SignInView.swift");
const welcome = loginUI.split("struct WelcomeView: View")[1].split("struct MicrosoftDeviceSignIn: View")[0];
assert.match(welcome, /else \{ method = \.microsoft \}[\s\S]*?Continue with Microsoft[\s\S]*?Email and password/);
assert.match(welcome, /Menu \{[\s\S]*?method = \.xbox/);
assert.match(loginUI, /onMicrosoftLanding: \{ if route == \.microsoft \{ route = \.xbox \} \}/);
assert.match(loginUI, /guard route != \.microsoft else \{ return \}\s*auth\.beginWatching\(\)/);
assert.match(signIn, /XboxSessionPolicy\.accountLanding\(url\).*onMicrosoftLanding/);
assert.doesNotMatch(loginUI, /SecureField\(|TextField\(/);
assert.match(welcome, /Menu \{[\s\S]*?Use a saved passkey[\s\S]*?method = \.code[\s\S]*?method = \.privatePairing[\s\S]*?More options/);
const approval = loginUI.split("class XboxPasskeyApproval:")[1].split("struct XboxVerification:")[0];
assert.match(approval, /ASWebAuthenticationSession\(url: XboxSessionPolicy\.passkeyVerification,\s*callbackURLScheme: nil\)/);
assert.match(approval, /prefersEphemeralWebBrowserSession = isPrivate/);
assert.match(approval, /self\.attempt == id/);
assert.doesNotMatch(approval, /signedIn|accept\(|evaluateJavaScript|UIPasteboard/);
assert.match(loginUI, /onChange\(of: verified\)[\s\S]*?approval\.cancel\(\)/);
console.log("ok   Microsoft hosts email and password sign-in, Xbox verifies access and passkey pairing remains optional");

const player = read("Native/NativePlayerView.swift");
assert.match(player, /auth\.privateSession \? \.privatePairing : \.microsoft, recovery: true/);
assert.match(player, /if let issue = session\.consoleIssue[\s\S]*?\.systemSignInRequired[\s\S]*?auth\.nativeSignIn\(forConsole: session\)[\s\S]*?else if stream\.needsSignIn/);
assert.match(auth, /let login = try await NativeXboxAuth\.shared\.signIn[\s\S]*?nativeSession === session[\s\S]*?switchLoginSource\(true\)[\s\S]*?resumeAfterSignIn\(forConsole: session\)/);
assert.match(coordinator, /guard current === confirmed, current\.consoleIssue == \.systemSignInRequired/);
assert.doesNotMatch(read("Native/Cloud/XboxStreamingAPI.swift"), /Check the subscription/);
console.log("ok   console authorization recovery requires the current system sign-in attempt");
