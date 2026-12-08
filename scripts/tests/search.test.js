const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const source = fs.readFileSync(process.argv[2], 'utf8');
const gameId = '9ABCDEF12345';
const title = { innerText: 'Test Game' };
const card = {
    closest: () => null,
    getAttribute: key => key === 'data-product-id' ? gameId : null,
    querySelector: selector => selector.includes('-title') ? title : null
};
const link = href => ({ href, innerText: 'Test Game', querySelector: () => null });
function search(cards, links, update) {
    const sent = [];
    let scan;
    let now = 1000;
    const root = {
        innerText: 'Test Game',
        querySelectorAll: selector => selector === '[data-product-id]' ? cards : links
    };
    vm.runInNewContext(source, {
        window: { webkit: { messageHandlers: { gamestream: { postMessage: msg => sent.push(msg) } } } },
        location: { href: 'https://www.xbox.com/en-IN/play/search?q=Test+Game' },
        document: { body: root, querySelector: () => root },
        URL,
        Date: { now: () => now },
        MutationObserver: class { observe() {} disconnect() {} },
        setTimeout: () => 1,
        setInterval: callback => { scan = callback; return 1; },
        clearInterval: () => {}
    });
    for (let i = 0; i < 44; i++) {
        now += 500;
        if (update) update(i);
        scan();
    }
    return sent;
}

const classic = link('/play/games/test-game/' + gameId);
const localized = link('/en-IN/play/games/test-game/' + gameId);
const wrongHost = link('https://example.com/en-IN/play/games/test-game/' + gameId);
for (const [name, cards, links, expected] of [
    ['product card', [card], [], 1],
    ['classic link', [], [classic], 1],
    ['localized link', [], [localized], 1],
    ['duplicate card and link', [card], [localized], 1],
    ['foreign link', [], [wrongHost], 0]
]) {
    const result = search(cards, links).at(-1);
    assert.equal(result.status, expected ? 'results' : 'error', name);
    assert.equal(result.items.length, expected, name);
    if (expected) assert.equal(result.items[0].id, gameId, name);
    console.log('ok ' + name);
}

const changingLinks = [link('/play/games/first-game/9ABCDEF12345')];
const newID = '9ABCDEF12346';
const messages = search([], changingLinks, i => {
    if (i === 8) changingLinks.splice(0, 1, link('/en-IN/play/games/real-game/' + newID));
});
assert.ok(messages.some(message => message.items.some(item => item.id === gameId)), 'initial results emitted');
assert.ok(messages.some(message => message.items.some(item => item.id === newID)), 'later results emitted');
console.log('ok later results replace initial stable cards');
