const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const script = fs.readFileSync(process.argv[2], 'utf8');
const urls = [
    ['https://www.xbox.com/en-US/play/launch/game/id', true],
    ['https://www.xbox.com/en-IN/play', true],
    ['https://www.xbox.com/zh-Hant-TW/play', true],
    ['https://www.xbox.com/en-US/auth/msa?loggedIn=true', true],
    ['https://www.xbox.com/en-US/auth/msa?notloggedIn=true', false],
    ['https://www.xbox.com/en-US/auth/msa?other=loggedIn', false],
    ['https://www.xbox.com/en-US/xbox-game-pass/play-day-one', false],
    ['https://play.xbox.com/stream/id/game', false],
    ['https://play.xbox.com/migration/clear', false],
    ['https://login.live.com/login.srf', false],
    ['https://www.xbox.com.evil.test/en-US/play', false],
    ['http://www.xbox.com/en-US/play', false],
    ['https://www.xbox.com/en-US/playstation', false],
];
for (const [url, expected] of urls) {
    const window = {};
    vm.runInNewContext(script, { window, location: new URL(url) });
    assert.equal(window.__arcveilBxAllowed, expected, url);
}
console.log('13 Better xCloud scope checks passed');
