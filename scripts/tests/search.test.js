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
    ['modern product link', [], [link('https://play.xbox.com/products/' + gameId + '/test-game')], 1],
    ['modern games link', [], [link('https://play.xbox.com/games/test-game/' + gameId)], 1],
    ['noncloud store product link', [], [link('https://www.xbox.com/products/' + gameId + '/test-game')], 0],
    ['duplicate card and link', [card], [localized], 1],
    ['inert copy', [], [{...classic,closest:()=>({})}], 0],
    ['non-default port', [], [link('https://play.xbox.com:8080/games/test-game/' + gameId)], 0],
    ['foreign link', [], [wrongHost], 0]
]) {
    const result = search(cards, links).at(-1);
    assert.equal(result.status, expected ? 'complete' : 'error', name);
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

assert.equal(messages.at(-1).status, 'complete', 'explicit terminal message');
assert.ok(messages.slice(0, -1).every(message => message.status === 'results'), 'intermediate results are nonterminal');
console.log('ok terminal result is distinct from intermediate results');

const brief = [classic];
const flashed = search([], brief, i => { if (i === 0) brief.length = 0; });
assert.ok(flashed.some(m=>m.items.some(g=>g.id === gameId)), 'virtual cards must survive grid replacement');
console.log('ok transient cards');
