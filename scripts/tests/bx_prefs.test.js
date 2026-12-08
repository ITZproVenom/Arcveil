const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const script = fs.readFileSync(process.argv[2], 'utf8');
const globalKey = 'BetterXcloud', streamKey = 'BetterXcloud.Stream';
function page(allowed, stored) {
    const data = new Map(Object.entries(stored || {}));
    const window = { __arcveilBxAllowed: allowed, __arcveilBxPreferences: {
        global: { 'touchController.autoOff': false, 'stream.video.maxBitrate': 0, 'server.region': 'default' },
        stream: { 'stats.showWhenPlaying': false, 'deviceVibration.mode': 'off' }
    }};
    const localStorage = { getItem: k => data.get(k) || null, setItem: (k,v) => data.set(k,v) };
    vm.runInNewContext(script, {window, localStorage});
    return data;
}
const data = page(true, {
    [globalKey]: JSON.stringify({'unmanaged': 3, 'stream.video.maxBitrate': 5000000}),
    [streamKey]: '["invalid"]'
});
const g = JSON.parse(data.get(globalKey)), s = JSON.parse(data.get(streamKey));
assert.equal(g['touchController.autoOff'], false);
assert.equal(g['stream.video.maxBitrate'], 0);
assert.equal(g['server.region'], 'default');
assert.equal(g.unmanaged, 3);
assert.equal(s['stats.showWhenPlaying'], false);
assert.equal(s['deviceVibration.mode'], 'off');
assert.equal(page(false).size, 0);
assert.equal(JSON.parse(page(true, {[globalKey]:'broken'}).get(globalKey))['stream.video.maxBitrate'], 0);
console.log('8 typed preference checks passed');
