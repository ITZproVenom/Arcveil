const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const source = fs.readFileSync(process.argv[2], 'utf8');
const messages = [];
let tick;
let now = 1000;
const id = '9N76QGDS5GJR';
const link = (href, text = '') => ({href, innerText: text, querySelector: () => null, getAttribute: () => null});
let links = [
    link('https://play.xbox.com/en-us/products/' + id + '/where-winds-meet'),
    link('https://example.com/products/9ABCDEF12345/foreign', 'Foreign'),
    link('https://play.xbox.com/products/INVALID/invalid-title', 'Invalid')
];
let cards = [];
const root = {querySelectorAll: selector => selector === '[data-product-id]' ? cards : links};
const window = {webkit:{messageHandlers:{gamestream:{postMessage: m => messages.push(m)}}}};
vm.runInNewContext(source, {
    window, document:{body:root},
    location:{href:'https://play.xbox.com/en-us'}, URL,
    Date:{now:()=>now}, setInterval:f=>{tick=f;return 1;},clearInterval(){}
});
assert.equal(messages.length,1);
assert.equal(messages[0].type,'cloudCatalogue');
assert.equal(messages[0].items.length,1);
assert.equal(messages[0].items[0].id,id);
assert.equal(messages[0].items[0].title.toLowerCase(),'where winds meet');
links = [link('https://www.xbox.com/en-IN/play/games/another-game/9ABCDEF12345','Another Game')];
now+=1500;
tick();
assert.equal(messages[1].items.length,2);
assert.ok(messages[1].items.some(item=>item.id===id));
cards = [{
    closest:()=>null,
    getAttribute:k=>k==='data-product-id'?'9ABCDEF12346':k==='aria-label'?'Third Game':null,
    querySelector:()=>null
}];
links = [];
now+=1500;
tick();
assert.equal(messages[2].items.length,3);
assert.ok(messages[2].items.some(item=>item.title==='Third Game'));
tick();
assert.equal(messages.length,3);
console.log('10 cloud catalogue discovery checks passed');
