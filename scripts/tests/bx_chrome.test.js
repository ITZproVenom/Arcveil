const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const script = fs.readFileSync(process.argv[2], 'utf8');
function page(hostname, pathname, legacy) {
    let style = null, tick;
    const parent = { appendChild(node) { style = node; node.parentNode = parent; }, removeChild() { style = null; } };
    const document = { getElementById: () => style, createElement: () => ({}), head: parent };
    const location = { hostname, pathname };
    const window = { __gsBxInstalled: legacy };
    vm.runInNewContext(script, {window, document, location, setInterval: f => { tick = f; }});
    return { window, location, get style() { return style; }, tick, removeStyle() { style = null; } };
}
const standard = page('play.xbox.com','/stream/ID/game',false);
assert.match(standard.style.textContent, /#StreamHud/);
assert.equal(standard.style.textContent.includes('#bx-game-bar'),false);
standard.removeStyle();
standard.tick();
assert.ok(standard.style);
standard.location.pathname = '/search';
standard.tick();
assert.equal(standard.style,null);
const legacy = page('www.xbox.com','/en-US/play/launch/game/ID',true);
assert.equal(legacy.style,null);
assert.equal(page('example.com','/stream/ID/game',false).style,null);
assert.equal(page('play.xbox.com','/streaming/ID',false).style,null);
console.log('7 legacy chrome checks passed');
