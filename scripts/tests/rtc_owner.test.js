const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const script = fs.readFileSync(process.argv[2], 'utf8');
function load(enabled) {
    class Peer {
        constructor(config) { this.config = config; this.events = {}; }
        addEventListener(name, f) { this.events[name] = f; }
        setLocalDescription(...args) { this.local = args; return 'local'; }
        setRemoteDescription(...args) { this.remote = args; return 'remote'; }
    }
    const window = {
        RTCPeerConnection: Peer,
        __gsEnhanceConfig: { enabled, preferHEVC: true, bitrateKbps: 5000 }
    };
    const document = { readyState: 'loading', addEventListener() {} };
    vm.runInNewContext(script, { window, document });
    const config = { iceServers: [] };
    const pc = new window.RTCPeerConnection(config);
    assert.equal(pc.config, config);
    assert.equal(pc instanceof Peer, true);
    return { window, pc };
}
const original = { type: 'offer', sdp: 'v=0\r\nm=video 9 UDP/TLS/RTP/SAVPF 96 98\r\na=rtpmap:96 H264/90000\r\na=rtpmap:98 H265/90000\r\n' };
const callback = () => {};
const legacy = load(false);
assert.equal(legacy.pc.setLocalDescription(original, callback), 'local');
assert.equal(legacy.pc.local[0], original);
assert.equal(legacy.pc.local[1], callback);
legacy.pc.setLocalDescription();
assert.equal(legacy.pc.local.length, 0);
legacy.pc.setRemoteDescription(original);
assert.equal(legacy.pc.remote[0], original);
legacy.pc.setRemoteDescription();
assert.equal(legacy.pc.remote.length, 0);
const media = {};
legacy.pc.events.track({ streams: [media] });
assert.equal(legacy.window.__gsMediaStream, media);
const standard = load(true);
standard.pc.setLocalDescription(original, callback);
assert.notEqual(standard.pc.local[0], original);
assert.match(standard.pc.local[0].sdp, /m=video 9 UDP\/TLS\/RTP\/SAVPF 98 96/);
assert.match(standard.pc.local[0].sdp, /b=AS:5000/);
assert.equal(standard.pc.local[1], callback);
assert.match(original.sdp, /96 98/);
console.log('RTC ownership regression checks passed');
