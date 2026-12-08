const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const script = fs.readFileSync(process.argv[2], 'utf8');
const data = new Map([['BetterXcloud.Patches.Cache','stale'],['BetterXcloud.Stream.12','old'],['XboxAuth','keep']]);
const messages = [];
let broken = false;
const localStorage = {
    get length() { return data.size; },
    key: i => [...data.keys()][i],
    getItem: k => data.get(k) || null,
    removeItem: k => { if (broken) throw Error('storage failure'); data.delete(k); },
    setItem: (k,v) => data.set(k,v)
};
function page(allowed, token) {
    const window = { __arcveilBxAllowed: allowed, __arcveilBxPurgeToken: token,
        webkit: { messageHandlers: { gamestream: { postMessage: msg => messages.push(msg) } } } };
    vm.runInNewContext(script, {window,localStorage});
}
page(false,'first');
assert.equal(messages.length,0);
assert.equal(data.get('BetterXcloud.Patches.Cache'),'stale');
page(true,'first');
assert.equal(data.has('BetterXcloud.Patches.Cache'),false);
assert.equal(data.has('BetterXcloud.Stream.12'),false);
assert.equal(data.get('XboxAuth'),'keep');
assert.equal(messages.length,1);
assert.equal(messages[0].token,'first');
data.set('BetterXcloud.Stream.12','new');
page(true,'first');
assert.equal(data.get('BetterXcloud.Stream.12'),'new');
assert.equal(messages.length,2);
broken = true;
page(true,'second');
assert.equal(messages.length,2);
assert.equal(data.get('Arcveil.BetterXCloud.PurgeToken'),'first');
broken = false;
page(true,'second');
assert.equal(data.has('BetterXcloud.Stream.12'),false);
assert.equal(messages[2].token,'second');
console.log('13 one-time purge checks passed');
