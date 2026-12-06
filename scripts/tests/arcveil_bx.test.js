const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const script = fs.readFileSync(process.argv[2], 'utf8');
function page(opts = {}) {
    let mounted = false;
    const dialog = {
        querySelector: () => ({}),
        style: { setProperty() {} },
        getBoundingClientRect: () => ({ width: 300, height: 200, right: 300, bottom: 200 })
    };
    const sandbox = {
        location: { hostname: opts.host || 'www.xbox.com', pathname: '/en-US/play/launch/test' },
        window: { __gsBxInstalled: !!opts.installed, getComputedStyle: () => ({ display: 'block', visibility: 'visible' }) },
        setTimeout: f => f(),
        document: { querySelector(selector) {
            if (selector === '.bx-reload-overlay') return opts.failed ? {} : null;
            if (selector === '.bx-header-settings-button' && opts.button) return { click() { mounted = true; } };
            if (selector.startsWith('.bx-navigation-dialog')) return mounted ? dialog : null;
            return null;
        }}
    };
    if (opts.api) sandbox.SettingsDialog = { getInstance() { return {
        show() { mounted = !opts.unmounted; }, hide() { mounted = false; }
    }; }};
    vm.runInNewContext(script, sandbox);
    return sandbox.window.__arcveilBx;
}
(async function() {
    assert.equal(await page({ host: 'play.xbox.com', api: true }).toggle(), 'unsupported-site');
    assert.equal(await page().toggle(), 'missing-script');
    assert.equal(await page({ installed: true, failed: true }).toggle(), 'startup-failed');
    assert.equal(await page({ installed: true }).toggle(), 'initializing');
    const p = page({ api: true });
    assert.equal(await p.toggle(), 'opened');
    assert.equal(await p.toggle(), 'closed');
    assert.equal(await page({ api: true, unmounted: true }).toggle(), 'menu-not-mounted');
    assert.equal(await page({ button: true }).toggle(), 'opened');
    console.log('8 legacy bridge checks passed');
})().catch(error => { console.error(error); process.exitCode = 1; });
