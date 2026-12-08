const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const script = fs.readFileSync(process.argv[2], 'utf8');
const messages = [];
let visible = false, status = 'ready', tick;
const window = {
    __arcveilBx: { status: () => status, visible: () => visible },
    __arcveilBxGeneration: 42,
    webkit: { messageHandlers: { gamestream: { postMessage: m => messages.push(m) } } }
};
vm.runInNewContext(script, {window, location:{href:'https://www.xbox.com/en-US/play/launch/game/ID'},document:{querySelectorAll:()=>[]},navigator:{},matchMedia:()=>({matches:false}),setInterval:f=>{tick=f;}});
assert.equal(messages.length,1);
assert.equal(messages[0].bxVisible,false);
assert.equal(messages[0].bxGeneration,42);
visible = true;
tick();
assert.equal(messages.length,2);
assert.equal(messages[1].bxVisible,true);
tick();
assert.equal(messages.length,2);
visible = false;
tick();
assert.equal(messages.length,3);
assert.equal(messages[2].bxVisible,false);
status = 'startup-failed';
tick();
assert.equal(messages.length,4);
assert.equal(messages[3].bx,'startup-failed');
console.log('10 page status checks passed');
