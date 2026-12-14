const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const script = fs.readFileSync(process.argv[2], 'utf8');
function page(opts = {}) {
    let mounted = false;
    let calls = { show: 0, hide: 0, button: 0, back: 0, focus: 0 };
    const dialog = {
        querySelector: s => s === ".bx-settings-dialog" ? dialog : {},
        getAttribute: () => opts.ariaHidden ? 'true' : null,
        style: { setProperty() {} },
        getBoundingClientRect: () => opts.offscreen
            ? { width: 300, height: 200, right: 1300, bottom: 200, left: 1000, top: 0 }
            : { width: 300, height: 200, right: 300, bottom: 200, left: 0, top: 0 }
    };
    const sandbox = {
        location: { hostname: opts.host || 'www.xbox.com', pathname: '/en-US/play/launch/test' },
        window: {
            __gsBxInstalled: opts.installed ?? !!(opts.api || opts.button),
            __gsBxBootCompleted: opts.bootCompleted ?? true,
            innerWidth: 390, innerHeight: 700,
            getComputedStyle: () => ({ display: 'block', visibility: 'visible', opacity: opts.transparent ? '0' : '1' }),
            BX_EXPOSED: { backButtonPressed() { calls.back++; if (!opts.backFails) mounted = false; } }
        },
        setTimeout: f => f(),
        document: { readyState: opts.loading ? 'loading' : 'complete', querySelector(selector) {
            if (selector === '.bx-reload-overlay') return opts.failed ? {} : null;
            if (selector === '.bx-header-settings-button' && opts.button) return {
                disabled: !!opts.disabled,
                click() { calls.button++; mounted = !opts.buttonFails; }
            };
            if (selector.startsWith('.bx-navigation-dialog')) return mounted ? {
                getAttribute: () => null,
                getBoundingClientRect: () => ({width:0, height:0}),
                querySelector: s => s === '.bx-settings-dialog' ? dialog : null
            } : null;
            return null;
        }}
    };
    if (opts.api) sandbox.SettingsDialog = { getInstance() { return {
        focusTab(tab) { assert.equal(tab, 'stream'); calls.focus++; if (opts.focusFails) throw Error('focus'); },
        show() { calls.show++; if (opts.throws) throw Error('show'); mounted = !opts.unmounted; },
        hide() { calls.hide++; if (!opts.hideFails) mounted = false; }
    }; }};
    vm.runInNewContext(script, sandbox);
    return { ...sandbox.window.__arcveilBx, calls };
}
(async function() {
    assert.equal(await page({ host: 'play.xbox.com', api: true }).toggle(), 'unsupported-site');
    assert.equal(await page().toggle(), 'missing-script');
    assert.equal(await page({ installed: true, failed: true }).toggle(), 'startup-failed');
    assert.equal(await page({ installed: true }).toggle(), 'initializing');
    assert.equal(await page({ api: true, bootCompleted: false }).toggle(), 'startup-failed');
    assert.equal(await page({ api: true, bootCompleted: false, loading: true }).toggle(), 'initializing');
    const p = page({ api: true });
    assert.equal(await p.toggle(), 'opened');
    assert.equal(p.calls.focus, 1);
    assert.equal(await p.toggle(), 'closed');
    assert.equal(await page({ api: true, unmounted: true }).toggle(), 'menu-not-mounted');
    assert.equal(await page({ button: true }).toggle(), 'opened');
    const focusFailure = page({ api: true, focusFails: true });
    assert.equal(await focusFailure.toggle(), 'opened');
    assert.equal(focusFailure.calls.show, 1);
    const fallback = page({ api: true, unmounted: true, button: true });
    assert.equal(await fallback.toggle(), 'opened');
    assert.equal(fallback.calls.button, 1);
    assert.equal(await page({ api: true, throws: true, button: true }).toggle(), 'opened');
    const close = page({ api: true, hideFails: true });
    assert.equal(await close.toggle(), 'opened');
    assert.equal(await close.toggle(), 'closed');
    assert.equal(close.calls.back, 1);
    const stuck = page({ api: true, hideFails: true, backFails: true });
    assert.equal(await stuck.toggle(), 'opened');
    assert.equal(await stuck.toggle(), 'still-open');
    assert.equal(await page({ api: true, transparent: true, button: true }).toggle(), 'menu-not-mounted');
    assert.equal(await page({ api: true, offscreen: true }).toggle(), 'menu-not-mounted');
    assert.equal(await page({ api: true, ariaHidden: true }).toggle(), 'menu-not-mounted');
    assert.equal(await page({ installed: false, api: true }).toggle(), 'missing-script');
    assert.equal(await page({ installed: true, button: true, disabled: true }).toggle(), 'initializing');
    console.log('Legacy bridge regression checks passed');
})().catch(error => { console.error(error); process.exitCode = 1; });
