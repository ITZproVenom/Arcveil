// A test harness for the gamepad bridge's page script: a fake page, a
// fake pad, and a check that the page sees a pad with the right shape,
// the right buttons and the right axes - and that up is up.

const fs = require('fs');
const vm = require('vm');

const sandbox = {
    window: {
        navigator: {},
        performance: { now: () => 1 },
        addEventListener: () => {},
    },
    performance: { now: () => 1 },
    Promise, Object, JSON, Array, String, Number, Boolean, Error,
};
sandbox.navigator = sandbox.window.navigator;
sandbox.window.webkit = {
    messageHandlers: { gamestream: { postMessage: (p) => {} } }
};

vm.createContext(sandbox);
vm.runInContext(fs.readFileSync(process.argv[2], "utf8"), sandbox);

function check(name, ok, detail) {
    console.log((ok ? "ok   " : "FAIL ") + name + (detail ? "  -> " + detail : ""));
    if (!ok) process.exitCode = 1;
}

const bridge = sandbox.window.__gsGamepad;
check("the bridge exists", typeof bridge === "function");

// The app sends: connected, axes, buttons, values.
const pushed = {
    connected: true,
    axes: [-0.5, 0.25, 0, 0],
    buttons: [1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0],
    values: [1, 0, 0, 0, 0, 0, 0.65, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
};

bridge(pushed);
const pads = sandbox.window.navigator.getGamepads();
check("the page sees a pad", pads && pads.length >= 2 && !!pads[1], pads ? pads.length + " slots" : "none");
const pad = pads && pads[1];
if (pad) {
    check("it is a standard mapping", pad.mapping === "standard");
    check("it has four axes", pad.axes.length === 4);
    check("it has seventeen buttons", pad.buttons.length === 17);
    check("the trigger keeps its value", Math.abs(pad.buttons[6].value - 0.65) < 0.001, String(pad.buttons[6].value));
    check("a pressed button is pressed", pad.buttons[0].pressed === true);
    check("an unpressed button is not", pad.buttons[1].pressed === false);
    check("it can vibrate", !!pad.vibrationActuator && typeof pad.vibrationActuator.playEffect === "function");
    check("the vertical axis is the browser's way round", Math.abs(pad.axes[1] - 0.25) < 0.001, String(pad.axes[1]));
}

// Hold a stick steady during repeated reads. Other clients may fill slot zero.
pads[0] = { id: 'virtual' };
const held = Array.from({length: 1000}, () => sandbox.navigator.getGamepads());
check("idle polls reuse the pad without leaking slot zero", held.every(p => p[1] === pad && p[0] === null));
bridge({...pushed, axes:[1, 0, 0, 0], buttons:new Array(17).fill(0), values:new Array(17).fill(0)});
const updated = sandbox.navigator.getGamepads()[1];
check("a fresh snapshot delivers axes and releases without changing prior readings",
    updated !== pad && updated.axes[0] === 1 && !updated.buttons[0].pressed &&
    updated.buttons[6].value === 0 && pad.axes[0] === -0.5 && pad.buttons[0].pressed);

// With nothing connected there is no pad.
bridge({ connected: false, axes: [0, 0, 0, 0], buttons: new Array(17).fill(0), values: new Array(17).fill(0) });
const empty = sandbox.window.navigator.getGamepads();
check("with no controller there is no pad", !empty[1]);

// Reconnect loads a fresh document. Model the native side retaining an
// unchanged neutral snapshot and sending it only on a bridge-ready signal.
const neutral = { connected: true, axes: [0, 0, 0, 0], buttons: new Array(17).fill(0), values: new Array(17).fill(0) };
const source = fs.readFileSync(process.argv[2], "utf8");
function loadDocument() {
    const doc = { window: { navigator: {} }, performance: { now: () => 1 } };
    doc.navigator = doc.window.navigator;
    let ready = 0;
    doc.window.webkit = {
        messageHandlers: { gamestream: { postMessage: (message) => {
            if (message.type !== "gamepadBridgeReady") return;
            ready++;
            doc.window.__gsGamepad(neutral);
        } } }
    };
    vm.createContext(doc);
    vm.runInContext(source, doc);
    vm.runInContext(source, doc); // Don’t resend for duplicate injection.
    return { ready, pad: doc.navigator.getGamepads()[1] };
}
const first = loadDocument();
const reconnected = loadDocument();
check("each new document requests a snapshot once", first.ready === 1 && reconnected.ready === 1);
check("Reconnect shows a neutral controller without a touch", !!reconnected.pad?.connected &&
    reconnected.pad.axes.every(value => value === 0) &&
    reconnected.pad.buttons.every(button => !button.pressed));

// WebKit may expose a GamepadEvent constructor that rejects synthetic pads.
const events = [];
sandbox.GamepadEvent = class { constructor() { throw new TypeError('expected a native Gamepad'); } };
sandbox.Event = class { constructor(type) { this.type = type; } };
sandbox.window.dispatchEvent = e => events.push(e);
bridge(pushed);
bridge(pushed);
bridge({ connected: false });
check('WebKit fallback sends exactly one connect and disconnect with the correct pad',
    events.length === 2 && events[0].type === 'gamepadconnected' && events[0].gamepad?.connected &&
    events[1].type === 'gamepaddisconnected' && events[1].gamepad?.connected === false &&
    events[1].gamepad.index === 1);

// Each right-hand control must work as the first input after an idle frame.
for (const index of [0, 1, 2, 3, 5, 7, 11]) {
    bridge(neutral);
    const buttons = [...neutral.buttons];
    buttons[index] = 1;
    bridge({...neutral, buttons, values: [...buttons]});
    const solo = sandbox.navigator.getGamepads()[1];
    check('right button ' + index + ' alone', solo.buttons[index].pressed &&
        solo.buttons[index].value === 1 && solo.axes.every(v => v === 0) &&
        solo.buttons.filter(b => b.pressed).length === 1);
    bridge({...neutral, axes: [1, 0, 0, 0], buttons, values: [...buttons]});
    bridge({...neutral, axes: [1, 0, 0, 0]});
    const left = sandbox.navigator.getGamepads()[1];
    check('release ' + index + ' keeps movement', !left.buttons[index].pressed && left.axes[0] === 1);
}
bridge({...neutral, axes: [0, 0, 0.75, -1]});
const aim = sandbox.navigator.getGamepads()[1];
check('aim alone', aim.axes[2] === 0.75 && aim.axes[3] === -1 && !aim.axes[0] && !aim.axes[1]);
bridge(neutral);
