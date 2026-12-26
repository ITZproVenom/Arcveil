const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const script = fs.readFileSync(process.argv[2], 'utf8');
const token = 'test-only-placeholder-at-least-twenty-characters';
const valid = {token, expiration: '2099-01-01T00:00:00Z'};
const entry = (tag, data, relyingParty = 'http://gssv.xboxlive.com/') => ({
    gamertag: tag, tokens:[{relyingParty, tokenData:data}]
});
const location = {origin: 'https://play.xbox.com'};
function probe(items) {
    const storage = {length: Object.keys(items).length, key: i => Object.keys(items)[i],
        getItem: k => JSON.stringify(items[k])};
    const report = vm.runInNewContext(script, {location, localStorage: storage});
    assert.ok(!report.includes(token));
    return JSON.parse(report);
}
for (const expiration of ['2000-01-01T00:00:00Z', 'invalid', 0, 1000000000]) {
    const data = {token, expiration};
    assert.equal(probe({xboxcom_xbl_user_info:{tokens:{'http://gssv.xboxlive.com/':data}}}).signedIn, false);
    assert.equal(probe({'Auth.User.old':entry('old',data)}).signedIn, false);
}
for (const expiration of [4070908800, '4070908800', '4070908800000', 4070908800000]) {
    const check = probe({'Auth.User.now':entry('active', {token, expiration})});
    assert.equal(check.signedIn, true);
    assert.equal(check.expires, String(expiration));
}
let read = false;
const redirected = JSON.parse(vm.runInNewContext(script, {
    location: {origin: 'https://login.live.com'}, get localStorage() { read = true; return {}; }
}));
assert.equal(redirected.signedIn, false);
assert.equal(read, false);
assert.ok(redirected.error);
const current = probe({'Auth.User.old':entry('old', {token,expiration:1}),
    'Auth.User.private-id':entry('current',valid)});
assert.equal(current.signedIn, true);
assert.equal(current.gamertag, 'current');
assert.equal(current.source, 'Auth.User');
assert.equal(probe({xboxcom_xbl_user_info:{tokens:{'http://gssv.xboxlive.com/':valid}}}).signedIn, true);
assert.equal(probe({'Auth.User.1':entry('other',valid,'http://gssv.xboxlive.com.example/')}).signedIn,false);
const error = JSON.parse(vm.runInNewContext(script, {location, localStorage:{get length(){throw new Error('storage denied');}}}));
assert.ok(error.error);
console.log('auth expiry, account isolation, storage errors and diagnostic privacy passed');

// Exercise the isolated login completion with a synthetic Xbox account.
const completion = fs.readFileSync(require('node:path').join(__dirname, '../../GameStream/Core/WebScripts.swift'), 'utf8')
    .match(/static let finishLoginJS = #"""([\s\S]*?)"""#/)[1];
async function login(items, responses, origin = location.origin) {
    const requests = [];
    const storage = {length: Object.keys(items).length, key: i => Object.keys(items)[i],
        getItem: k => JSON.stringify(items[k])};
    const result = await vm.runInNewContext('(async function(){' + completion + '\nconst result = await ' + script.trim() + '\nreturn result;\n})()', {
        location: {origin}, localStorage: storage, AbortController, setTimeout, clearTimeout,
        fetch: async (url, options) => {
            requests.push([url, options]);
            const [status, body] = responses.shift();
            return {status, ok: status === 200, json: async () => body};
        }
    });
    assert.ok(!result.includes(token));
    requests.forEach(([url, options], i) => {
        const offeringId = i === 0 ? 'xgpuweb' : 'xgpuwebf2p';
        assert.equal(url, 'https://' + offeringId + '.gssv-play-prod.xboxlive.com/v2/login/user');
        assert.deepEqual(JSON.parse(options.body), {offeringId, token});
        assert.equal(options.credentials, 'omit');
        assert.equal(options.redirect, 'error');
        assert.equal(options.cache, 'no-store');
        assert.equal(options.method, 'POST');
    });
    return {result, calls: requests.length};
}
(async function() {
    const payload = {gsToken:'cloud', durationInSeconds:300,
        offeringSettings:{regions:[{name:'us',baseUri:'https://us.gssv-play-prod.xboxlive.com'}]}};
    const account = {'Auth.User.test':entry('Fixture', valid)};
    const direct = {xboxcom_xbl_user_info:{gamertag:'Fixture',tokens:{'http://gssv.xboxlive.com/':valid}}};
    for (const items of [account, direct]) {
        const {result,calls} = await login(items, [[200,{...payload,other:'private'}]]);
        assert.equal(calls,1);
        assert.deepEqual(JSON.parse(result), {...payload,gamertag:'Fixture'});
        assert.equal((await login(items, [], 'https://example.org')).calls,0);
        assert.deepEqual(await login(items, [[401,{}]]), {calls:1,result:'expired'});
        assert.deepEqual(await login(items, [[403,{}]]), {calls:1,result:'denied'});
        assert.deepEqual(await login(items, [[500,{}]]), {calls:1,result:'unavailable'});
        const free = await login(items, [[403,{code:'OfferingAccessDenied'}],[200,payload]]);
        assert.equal(free.calls,2);
        assert.equal(JSON.parse(free.result).gsToken,'cloud');
    }
    assert.equal((await login({'Auth.User.old':entry('old',{token,expiration:1})},[])).calls,0);
    assert.equal((await login({'Auth.User.other':entry('other',valid,'https://example.org')},[])).calls,0);
    console.log('isolated login, trusted offering and denial handling passed');
})().catch(error => { console.error(error); process.exitCode = 1; });
