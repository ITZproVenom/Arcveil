// Optional local WebKit integration check. Install Playwright and its WebKit
// build, then run ARCVEIL_WEBKIT_TEST=1 node scripts/tests/run.js.
// Both pages are local fixtures. No Xbox requests or credentials are used.
const { webkit } = require('playwright');
const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert/strict');
const read = name => fs.readFileSync(path.join(process.argv[2], name + '.js'), 'utf8');

async function fixture(browser) {
    const page = await browser.newPage({ viewport: {width:844, height:390}, hasTouch:true, isMobile:true,
        userAgent:'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36' });
    await page.route('**/*', route => route.request().resourceType() === 'document'
        ? route.fulfill({contentType:'text/html', body:'<!DOCTYPE html><html><head><meta name="viewport" content="width=device-width,initial-scale=1"></head><body><div id="gamepass-root"><video playsinline></video></div></body></html>'})
        : route.abort());
    return page;
}

async function test(browser) {
    const legacy = await fixture(browser);
    await legacy.addInitScript({content: [
        'window.webkit={messageHandlers:{gamestream:{postMessage(){}}}};',
        read('gamepadBridgeJS'), read('streamEnhancerCoreJS'), read('betterXCloudScopeJS'),
        read('betterXCloudPreferenceWriterJS'), read('legacy')
    ].join('\n')});
    await legacy.goto('https://www.xbox.com/en-US/play/launch/game/ID');
    await legacy.evaluate(read('arcveilBxBridgeJS'));
    assert.equal(await legacy.evaluate(() => window.__arcveilBx.status()), 'ready');
    for (const expected of ['opened','closed','opened']) {
        assert.equal(await legacy.evaluate(() => window.__arcveilBx.toggle()), expected);
        assert.equal(await legacy.evaluate(() => window.__arcveilBx.visible()), expected === 'opened');
    }
    assert.ok(await legacy.locator('.bx-settings-dialog').isVisible());
    await legacy.close();

    const modern = await fixture(browser);
    const errors = [];
    modern.on('pageerror', e => errors.push(e.message));
    await modern.route('**/sessions/cloud/test/configuration*', route => {
        const format = new URL(route.request().url()).searchParams.get('format');
        const config = {inputConfiguration: {keep:true}, videoConfiguration: {}};
        return route.fulfill({json: {clientStreamingConfigOverrides:
            format === 'object' ? config : format === 'bad' ? 'invalid' : JSON.stringify(config)}});
    });
    await modern.addInitScript({content:[
        'window.events = [];window.webkit={messageHandlers:{gamestream:{postMessage:m=>events.push(m)}}};window.__gsPreferHEVC=true;',
        read('gamepadBridgeJS'),read('streamEnhancerCoreJS'),read('play'),read('touchInputJS')
    ].join('\n')});
    await modern.goto('https://play.xbox.com/stream/ID/game');
    await modern.evaluate(read('arcveilBxBridgeJS'));
    assert.equal(await modern.evaluate(()=>__arcveilBx.status()),'ready');
    assert.equal(await modern.evaluate(()=>window.__gsTouchInput),undefined);
    assert.equal(await modern.evaluate(()=>window.BxRecordings),undefined);
    for (const format of ['string','object','bad']) {
        let result = await modern.evaluate(async format=>(await (await fetch('/sessions/cloud/test/configuration?format='+format)).json()).clientStreamingConfigOverrides,format);
        if (format === 'bad') { assert.equal(result, 'invalid'); continue; }
        assert.equal(typeof result,format);
        if (format === 'string') result = JSON.parse(result);
        assert.equal(result.inputConfiguration.offloadGamepadInputToWorker, false);
        assert.equal(result.inputConfiguration.keep, true);
        assert.equal(result.videoConfiguration.enableHevc,true);
    }
    assert.equal(await modern.evaluate(()=>{
        window.__gsGamePlaying=true;
        window.__gsGamepad({connected:true,axes:[0,0,0,0],buttons:[1]});
        return navigator.getGamepads()[1].buttons[0].pressed;
    }),true);
    for (const viewport of [{width:844,height:390},{width:390,height:844}]) {
        await modern.setViewportSize(viewport);
        assert.equal(await modern.evaluate(()=>__arcveilBx.toggle()),'opened');
        assert.deepEqual(await modern.locator('.bx-settings-tabs [data-group]').evaluateAll(t=>t.map(n=>n.dataset.group)),
            ['global','stream','controller','mkb','stats']);
        assert.ok(await modern.locator('.bx-settings-dialog input,.bx-settings-dialog select').count()>50);
        for(const tab of ['global','controller','mkb','stats','stream']) {
            await modern.locator('.bx-settings-tabs [data-group="'+tab+'"]').tap({timeout:3000});
        }
        assert.equal(await modern.evaluate(()=>__arcveilBx.toggle()),'closed');
        await modern.waitForFunction(()=>events.filter(e=>e.type==='bxVisibility').at(-1)?.bxVisible===false,null,{timeout:2000});
    }
    await modern.evaluate(()=>window.__gsEnhanceApply({enabled:true,sharpness:1,saturation:100,brightness:112,contrast:100}));
    const picture = () => modern.evaluate(()=>JSON.parse(localStorage.getItem('BetterXcloud.Stream'))['video.brightness']);
    assert.equal(await picture(),112);
    await modern.reload();
    assert.equal(await picture(),112);
    assert.deepEqual(errors,[]);
    await modern.close();
    console.log('Modern WebKit: all five tabs, session formats, controller, live picture and preference retention passed');

    const page = await fixture(browser);
    await page.goto('https://play.xbox.com/stream/ID/game');
    await page.evaluate(() => {
        const attach = Element.prototype.attachShadow;
        // Observe the real panel without changing its closed shadow mode.
        Element.prototype.attachShadow = function (options) {
            window.testPanel = attach.call(this, options);
            return window.testPanel;
        };
        window.changes = [];
        window.webkit = {messageHandlers:{arcveilSettings:{postMessage:m=>window.changes.push(m)}}};
    });
    const config = {session:12, enabled:true, 'video.processing.sharpness':2, 'video.saturation':100,
        'video.contrast':100, 'video.brightness':100, touch:true, rumble:false, intensity:160,
        stats:false, metrics:'1080p'};
    const open = () => page.evaluate('(async function(config){' + read('player') + '\n})(' + JSON.stringify(config) + ')');
    const tap = async selector => {
        const point = await page.evaluate(selector => {
            const el = window.testPanel.querySelector(selector);
            el.scrollIntoView({block:'nearest'});
            const r = el.getBoundingClientRect();
            return [r.x+r.width/2, r.y+r.height/2];
        }, selector);
        await page.touchscreen.tap(...point);
    };
    for (const size of [{width:844, height:390}, {width:390, height:844}]) {
        await page.setViewportSize(size);
        assert.equal(await open(), 'opened');
        await tap('[aria-label="Increase Sharpness"]');
        await tap('[aria-label="Controls"]');
        await tap('#bx_setting_touch');
        await tap('#bx_setting_rumble');
        await tap('[aria-label="Statistics"]');
        await tap('#bx_setting_stats');
        await tap('[aria-label="Close Better xCloud"]');
        assert.deepEqual(await page.evaluate(() => changes.splice(0).map(m => [m.key, m.value])), [
            ['video.processing.sharpness',3],['touch',false],['rumble',true],['stats',true],['closed',true]
        ]);
        assert.equal(await open(), 'opened');
        await tap('.reset');
        assert.deepEqual(await page.evaluate(() => changes.splice(0).map(m => m.value)), [0,100,100,100]);
        assert.equal(await open(), 'closed');
        await page.evaluate(() => changes.splice(0));
    }
    await page.close();
    console.log('WebKit passed legacy open/close/reopen and standard portrait and landscape touch controls');
}

(async () => {
    const browser = await webkit.launch({headless:true, executablePath:webkit.executablePath()});
    try { await test(browser); } finally { await browser.close(); }
})().catch(e => {console.error(e); process.exitCode = 1;});
