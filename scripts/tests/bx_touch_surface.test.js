const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const script = fs.readFileSync(process.argv[2], 'utf8');
function page(legacyUpstream) {
    let style = null;
    const parent = { appendChild(node) { style = node; node.parentNode = parent; }, removeChild() { style = null; } };
    const document = {readyState:'loading',addEventListener(){},getElementById:id=>id==='gamestream-enhance'?style:null,createElement:()=>({}),head:parent};
    const window = {__gsEnhanceConfig:{enabled:false,legacyUpstream,hideTouchControls:false}};
    vm.runInNewContext(script,{window,document});
    return {get style(){return style},setHide(hideTouchControls){window.__gsEnhanceApply({enabled:false,legacyUpstream,hideTouchControls})}};
}
const legacy = page(true);
legacy.setHide(true);
assert.match(legacy.style.textContent, /BabylonCanvasContainer-main/);
assert.equal(legacy.style.textContent.includes('[class*='),false);
legacy.setHide(false);
assert.equal(legacy.style,null);
const standard = page(false);
standard.setHide(true);
assert.match(standard.style.textContent, /#TouchControls/);
standard.setHide(false);
assert.equal(standard.style,null);
console.log('5 touch-surface ownership checks passed');
