const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const path = require('node:path');
const source = fs.readFileSync(process.argv[2], 'utf8');
const stream = fs.readFileSync(path.join(path.dirname(process.argv[2]), 'streamStateJS.js'), 'utf8');
const modern = 'https://play.xbox.com';
const legacy = 'https://www.xbox.com';
function fixture(origin = modern, pathname = '/en-US/stream/123/test') {
    const listeners = new Map();
    const window = {
        addEventListener(name, cb) { listeners.set(name, cb); },
        removeEventListener(name) { listeners.delete(name); }
    };
    const location = {origin, pathname};
    const context = {window, document: window, location};
    vm.runInNewContext(source, context);
    const fire = (target, type = 'play') => listeners.get(type)?.({type, target});
    return {context, listeners, fire};
}
const clip = (tagName = 'VIDEO') => ({tagName, muted:false, volume:0.42, paused:false});
const rtc = {getTracks:()=>[{}], getVideoTracks:()=>[{readyState:'live'}]};
for (const [origin, path] of [[modern, '/stream/x'], [modern, '/en-IN/play/launch/x'], [legacy, '/en-US/play/launch/x']]) {
    const {fire, context} = fixture(origin, path);
    const ad = clip(), track = clip('AUDIO'), silent = {...clip(), muted:true};
    fire(ad); fire(ad, 'playing'); fire(track); fire(silent);
    assert.ok(ad.muted && track.muted && silent.muted);
    assert.equal(ad.volume, 0.42);
    assert.equal(ad.paused, false);
    fire(ad, 'ended'); fire(silent,'ended');
    assert.ok(!ad.muted && silent.muted);
    track.srcObject = rtc;
    fire(track, 'loadedmetadata');
    assert.equal(track.muted, false, 'unmute a reused RTC element');
    const voice = {...clip('AUDIO'), srcObject:rtc};
    fire(voice);
    assert.equal(voice.muted, false);
    fire(ad); fire(null, 'pagehide');
    assert.equal(ad.muted, false);
}
for (const [origin, path] of [[modern, '/auth/device-code'], [legacy, '/play/games/x'], ['https://login.live.com','/stream/x']]) {
    const ad = clip();
    fixture(origin, path).fire(ad);
    assert.equal(ad.muted, false);
}
const {fire, context, listeners} = fixture();
const video = clip(), overlapping = clip();
fire(video); fire(overlapping);
Object.assign(video, {srcObject:rtc, videoWidth:1920, videoHeight:1080, readyState:4, addEventListener() {}});
context.document.querySelectorAll = () => [video];
context.setInterval = () => 1;
context.clearInterval = () => {};
vm.runInNewContext(stream, context);
assert.equal(context.window.__gsGamePlaying, true);
assert.equal(video.muted, false);
assert.equal(overlapping.muted, true);
const inGame = clip();
fire(inGame);
assert.equal(inGame.muted, false);
fire(overlapping, 'ended');
assert.equal(listeners.size, 0);
console.log('Launch audio, overlapping ads, preserved mute and WebRTC handoff passed');
