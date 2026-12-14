const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const script = fs.readFileSync(process.argv[2], 'utf8');
const messages = [];
let scans = 0;
let visible = false, status = 'ready', tick;
const window = {
    __arcveilBx: { status: () => status, visible: () => visible },
    __arcveilBxGeneration: 42,
    webkit: { messageHandlers: { gamestream: { postMessage: m => messages.push(m) } } }
};
vm.runInNewContext(script, {window, location:{href:'https://www.xbox.com/en-US/play/launch/game/ID'},document:{querySelectorAll:()=>{scans++;return [];}},navigator:{},matchMedia:()=>({matches:false}),setInterval:f=>{tick=f;}});
assert.equal(messages.length,1);
assert.equal(messages[0].bxVisible,false);
assert.equal(messages[0].bxGeneration,42);
window.__gsGamePlaying = true;
const launchScans = scans;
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
assert.equal(scans, launchScans);
delete window.__arcveilBx;
for (let i=0; i<30; i++) tick();
assert.equal(scans, launchScans);
assert.equal(messages.length,4);
console.log('launch scans stop during play and Better xCloud remains responsive');
