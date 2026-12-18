const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const source = fs.readFileSync(process.argv[2], 'utf8');
let now = 1000;
const timers = {}, log = [], videos = [], dialogs = [];
const window = {webkit:{messageHandlers:{gamestream:{postMessage: m => log.push(m)}}}};
const document = {
    querySelectorAll: s => s === 'video' ? videos : dialogs,
    querySelector: () => dialogs[0]
};
function video(tracks) {
    const listeners = {};
    const v = { readyState: 4, paused: false, videoWidth: 1280, videoHeight: 720,
        srcObject: tracks && {getVideoTracks: () => tracks},
        addEventListener(name, fn) { listeners[name] = fn; },
        emit(name) { listeners[name](); } };
    videos.push(v);
    return v;
}
const trailer = video(null);
const stale = video([{readyState: 'ended'}]);
const count = type => log.filter(m => m.type === type).length;
vm.runInNewContext(source, {window, document, Date: {now: () => now}, setInterval: (f, ms) => timers[ms] = f,
    clearInterval() {}, getComputedStyle: n => n.style});
trailer.emit('playing');
trailer.emit('error');
stale.emit('playing');
assert.equal(count('streamPlaying'), 0, 'store trailer or ended track reported a launch');
assert.equal(count('streamError'), 0, 'trailer failure must not interrupt a session');
dialogs.push({innerText:'Connect a controller', style:{display:'block'}, getClientRects:()=>[{}], matches:()=>false});
timers[1500]();
assert.equal(count('streamError'), 0);
dialogs[0].innerText = 'Sign in required\nYour session has expired. Please sign in again to continue streaming.';
timers[1500](); timers[1500]();
assert.equal(count('streamError'), 1);
assert.equal(log.pop().type, 'streamError');
dialogs.pop();
timers[1500]();
const live = video([{readyState: 'live'}]);
live.paused = true;
timers[700]();
assert.equal(count('streamPlaying'), 0);
live.paused = false;
live.emit('playing');
timers[700]();
assert.equal(count('streamPlaying'), 1);
assert.equal(log.find(m => m.type === 'streamPlaying').width, 1280);
dialogs.push({innerText:'hidden error', style:{display:'none'}, getClientRects: () => []});
timers[1500]();
assert.equal(count('streamError'), 0);
dialogs.push({innerText:'actual error', style:{display:'block'}, getClientRects: () => [{}]});
timers[1500](); timers[1500]();
assert.equal(count('streamError'), 1);
assert.equal(log.at(-1).message, 'actual error');
dialogs.pop(); timers[1500]();
live.emit('error');
assert.equal(count('streamError'), 2);
console.log('stream start, media errors and dialog visibility passed');

const peer = window.__gsVideoPeer = {connectionState: 'disconnected'};
timers[1500]();
now += 5000;
peer.connectionState = 'connected';
timers[1500]();
peer.connectionState = 'failed';
timers[1500]();
now += 5000;
timers[1500]();
assert.equal(count('streamError'), 2);
now += 5000;
timers[1500](); timers[1500]();
assert.equal(count('streamError'), 3);
console.log('short handoff ignored, persistent loss reported once');
