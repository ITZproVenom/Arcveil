const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const script = fs.readFileSync(process.argv[2], 'utf8');
for (const [url, expected] of [
    ['https://play.xbox.com/stream/ID/game?from=login.live.com','launch'],
    ['https://login.live.com/login.srf?return=/auth/msa','login'],
    ['https://www.xbox.com/en-US/auth/msa?loggedIn=true','auth'],
    ['https://play.xbox.com/products/ID/game?redirect=/play/launch/other','store'],
    ['https://play.xbox.com/search?q=/stream/','other']
]) {
    let kind;
    const window = {addEventListener(){},webkit:{messageHandlers:{gamestream:{postMessage:m=>kind=m.kind}}}};
    vm.runInNewContext(script, {window,document:{querySelector(){}},history:{},setInterval(){},URL,location:{href:url}});
    assert.equal(kind, expected, url);
}
console.log('navigation uses the host and path independently of the query');
