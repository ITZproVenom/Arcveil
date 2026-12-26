const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const root = path.resolve(__dirname, "../..");
const read = name => fs.readFileSync(path.join(root, name), "utf8");

const doc = read("docs/NATIVE-CONTROLS.md");
const [global, stream] = doc.split("## Stream settings");
const entries = text => [...text.matchAll(/^\| ([^ |]+) \| (Stream|Picture|Controller|Keys|Stats|App|Web|Gap|Excluded) \| .+ \|$/gm)];
const covered = {global: entries(global), stream: entries(stream)};
for (const name of ["BetterXCloud-6.7.13.txt","BetterXCloud-Play.txt"]) {
    const block = read("GameStream/Resources/"+name).match(/var ALL_PREFS = (.*?);/)[1];
    const source = JSON.parse(block.replace(/(global|stream):/g, '"$1":'));
    for (const scope of Object.keys(covered)) {
        const keys = covered[scope].map(row => row[1]);
        assert.deepEqual(keys.sort(), source[scope].sort(), "Native audit out of sync with "+name+" "+scope);
        assert.equal(keys.length, new Set(keys).size);
        for (const [_, key, area] of covered[scope]) assert.equal(area === "Excluded", key.startsWith("xhome."));
    }
}

const code = read("scripts/tests/legacy/LegacySettingsReader.swift").match(/#"""([\s\S]+?)"""#/)[1];
const run = new (Object.getPrototypeOf(async function(){}).constructor)("location", "localStorage", "indexedDB", code);
const storage = new Map([
    ["BetterXcloud", JSON.stringify({"stream.locale":"fr-FR", "audio.mic.onPlaying":true, unknown: "ignored"})],
    ["BetterXcloud.Stream", JSON.stringify({"stats.items":["res","fps"],"video.contrast":97})],
    ["BetterXcloud.Stream.123", JSON.stringify({"video.brightness":111})],
    ["BetterXcloud.Stream.invalid", "invalid"],
    ["unrelated", "private"]
]);
const local = {
    length:storage.size,
    key:index => [...storage.keys()][index],
    getItem:key => {
        assert.ok(["BetterXcloud","BetterXcloud.Stream","BetterXcloud.Stream.123"].includes(key));
        return storage.get(key);
    }
};
const db = { open(name) {
    assert.equal(name, "BetterXcloud");
    const request = {};
    queueMicrotask(() => request.onerror());
    return request;
} };
(async () => {
    assert.equal(await run({origin:"https://example.org"},null,null),null);
    const value = JSON.parse(await run({origin:"https://play.xbox.com"},local,db));
    assert.deepEqual(value.global, {"stream.locale":"fr-FR"});
    assert.deepEqual(value.games, {"123":{"video.brightness":111}});
    assert.equal(value.stream["video.contrast"],97);
    assert.deepEqual(value.presets,{});
    console.log("ok   native five-tab inventory and archived preference importer");
})().catch(error => { console.error(error); process.exitCode = 1; });
