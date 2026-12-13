const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const source = fs.readFileSync(process.argv[2], 'utf8');
const messages = [], reads = [];
const ended = {getVideoTracks: () => [{readyState:'ended'}]};
const live = {getVideoTracks: () => [{readyState:'live'}]};
let fail = true, current;
class MediaRecorder {
    static isTypeSupported() { return true; }
    constructor(media) { this.media = media; current = this; }
    start() { if (fail) throw new Error('unsupported'); }
    stop() { this.onstop(); }
}
class FileReader { readAsDataURL() { reads.push(this); } }
const window = {MediaRecorder,webkit:{messageHandlers:{gamestream:{postMessage:m=>messages.push(m)}}}};
const document = {querySelectorAll:()=>[{srcObject:ended}, {srcObject:live}]};
vm.runInNewContext(source, {window,MediaRecorder,FileReader,document});
assert.equal(window.__gsClipStart(0,1),false);
fail = false;
assert.equal(window.__gsClipStart(0,2),true);
assert.equal(current.media,live);
const old = current;
current.ondataavailable({data:{size:10}});
window.__gsClipStop();
assert.equal(messages[0].count,1);
assert.equal(window.__gsClipStart(0,3),true);
reads[0].result = 'data:video/mp4;base64,AA==';
reads[0].onloadend();
assert.equal(messages.at(-1).clipID,2);
old.onstop();
current.ondataavailable({data:{size:8}});
reads[1].error = true;
reads[1].onloadend();
assert.equal(messages.at(-1).type,'clipFailed');
assert.equal(messages.at(-1).clipID,3);
assert.equal(window.__gsClipStop(),true);
console.log('clip startup recovery, delayed chunk isolation and file reader errors passed');
