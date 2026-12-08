const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const source = fs.readFileSync(process.argv[2], 'utf8');
const id = '9ABCDEF12345';
function scan(hrefs) {
    const sent = [];
    const root = { querySelectorAll: () => hrefs.map(href => ({
        href, innerText: 'Sample game', querySelector: () => null
    })) };
    vm.runInNewContext(source, {
        window: { webkit: { messageHandlers: { gamestream: { postMessage: m => sent.push(m) } } } },
        document: { querySelector: () => root, body: root },
        location: { href: 'https://www.xbox.com/en-IN/play' },
        URL, MutationObserver: class { observe() {} },
        setInterval: () => 1, clearInterval: () => {}
    });
    return sent[0]?.items || [];
}
for (const [links, count] of [
    [['/play/games/sample-game/' + id], 1],
    [['/en-IN/play/games/sample-game/' + id], 1],
    [['/zh-Hant-TW/play/games/sample-game/' + id], 1],
    [['/play/games/sample-game/' + id, '/en-IN/play/games/sample-game/' + id], 1],
    [['/other/play/games/sample-game/' + id], 0],
    [['https://example.com/en-IN/play/games/sample-game/' + id], 0],
    [['https://www.xbox.com/en-IN/games/store/sample-game/' + id], 0],
    [['/en-IN/play/games/sample-game/' + id + '/extra'], 0]
]) {
    const items = scan(links);
    assert.equal(items.length, count, links.join(', '));
    if (count) assert.equal(items[0].id, id);
    console.log('ok ' + links.join(', '));
}
