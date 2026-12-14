const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const source = fs.readFileSync(process.argv[2], 'utf8');
function run(pathname, hostname = 'play.xbox.com', playing = false) {
    let clicked = [], tick;
    function button(text, width = 100, dialog = '') {
        return {innerText: text, getAttribute() { return null; },
            closest: s => s.includes('dialog') && dialog ? {innerText:dialog} : null,
            getBoundingClientRect: () => ({width, height:30}), click() { clicked.push(text); }};
    }
    const buttons = [button('Skip'), button('Play now', 0), button('Play'), button('Play with cloud gaming')];
    const document = {querySelectorAll: selector => selector === 'video' ? [{readyState:4,paused:false}]
        : selector.startsWith('button') ? buttons : []};
    const window = {__gsGamePlaying: playing};
    vm.runInNewContext(source,{window,document,location:{hostname,pathname,href:'https://'+hostname+pathname},
        getComputedStyle: () => ({}),setInterval: f => tick=f, clearInterval(){}});
    tick(); tick();
    return clicked;
}
assert.deepEqual(run('/products/ID/game'), ['Play with cloud gaming']);
assert.deepEqual(run('/en-US/play/launch/game/ID','www.xbox.com'),['Play']);
assert.deepEqual(run('/search'), []);
assert.deepEqual(run('/stream/ID/game','play.xbox.com',true), []);
assert.deepEqual(run('/stream/ID/game','login.live.com'), []);
console.log('autostart respects trailers, hidden buttons, unrelated dialogs and active sessions');
