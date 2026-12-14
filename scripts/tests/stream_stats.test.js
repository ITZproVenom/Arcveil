const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const path = require('node:path');
const reports = [];
let sample;
class Peer {
    addEventListener(name, fn) { this[name] = fn; }
    setLocalDescription() {}
    setRemoteDescription() {}
}
const window = { RTCPeerConnection: Peer, __gsEnhanceConfig: {enabled:false},
    webkit:{messageHandlers:{gamestream:{postMessage: m => reports.push(m)}}}};
const listeners = {};
let cadence;
const doc = { window,
    document: { readyState:'loading', addEventListener: (name, fn) => listeners[name] = fn },
    setInterval(fn, ms) { sample = fn; cadence = ms; return ms; },
    clearInterval() { cadence = 0; }
};
vm.runInNewContext(fs.readFileSync(path.join(path.dirname(process.argv[2]), 'streamEnhancerCoreJS.js'), 'utf8'), doc);
function videoPeer() {
    const pc = new window.RTCPeerConnection();
    pc.track({ track: {kind:'video'}, streams: [{}] });
    return pc;
}
const first = videoPeer();
const ctor = window.RTCPeerConnection;
vm.runInNewContext(fs.readFileSync(process.argv[2], 'utf8'), doc);
assert.equal(window.RTCPeerConnection, ctor);
function stats(t) {
    return new Map([
        ['v',{type:'inbound-rtp',mediaType:'video',id:'v',timestamp:t*1000,framesDecoded:t*60,bytesReceived:t*1000000,codecId:'codec'}],
        ['codec',{type:'codec',id:'codec',mimeType:'video/H264'}],
        ['pair',{type:'candidate-pair',currentRoundTripTime:0.075}],
        ['transport',{type:'transport',selectedCandidatePairId:'pair'}]
    ]);
}
(async () => {
    assert.equal(cadence, 1000);
    first.getStats = async () => stats(1);
    await sample();
    first.getStats = async () => stats(2);
    await sample();
    assert.equal(reports.length, 2);
    assert.equal(reports[1].fps, 60);
    assert.equal(reports[1].bitrateKbps, 8000);
    assert.equal(reports[1].rttMs, 75);
    assert.equal(reports[1].codec, 'H264');
    assert.equal(reports[0].powerEfficientDecoder, null);
    assert.equal(reports[0].sampleSeconds, 0);
    assert.equal(cadence, 5000);
    const efficient = stats(7);
    efficient.get('v').powerEfficientDecoder = true;
    first.getStats = async () => efficient;
    await sample();
    assert.equal(reports.at(-1).powerEfficientDecoder, true);
    assert.equal(reports.at(-1).sampleSeconds, 5);
    assert.equal(reports.at(-1).fps, 60);
    assert.equal(reports.at(-1).bitrateKbps, 8000);

    const inefficient = stats(8);
    inefficient.get('v').powerEfficientDecoder = false;
    first.getStats = async () => inefficient;
    window.__gsStatsHUD(true);
    await new Promise(resolve => setImmediate(resolve));
    assert.equal(cadence, 1000);
    assert.equal(reports.at(-1).powerEfficientDecoder, false);
    window.__gsStatsHUD(false);
    assert.equal(cadence, 5000);
    doc.document.hidden = true;
    listeners.visibilitychange();
    assert.equal(cadence, 0);
    await sample();
    assert.equal(reports.length, 4);
    first.getStats = async () => stats(100);
    doc.document.hidden = false;
    listeners.visibilitychange();
    await new Promise(resolve => setImmediate(resolve));
    assert.equal(cadence, 1000);
    assert.equal(reports.at(-1).sampleSeconds, 0);
    console.log('HUD cadence, decoder reporting and background reset passed');
    let finish;
    first.getStats = () => new Promise(resolve => finish = resolve);
    const old = sample();
    const next = videoPeer();
    next.getStats = async () => stats(5);
    await sample();
    finish(stats(3));
    await old;
    assert.equal(reports.length, 6);
    assert.equal(reports.at(-1).bitrateKbps, 0);
    console.log('early peer, FPS fallback, selected pair and reconnect isolation passed');
})().catch(e => { console.error(e); process.exitCode = 1; });
