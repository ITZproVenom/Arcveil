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
