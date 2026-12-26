/// Runs only on request in the existing web player's signed-in Play origin.
/// Use an isolated content world. No page functions, authentication data,
/// cookies, storage dumps or new documents cross the player boundary.
enum LegacySettingsReader {
    static let script = #"""
    return (async () => {
        if (location.origin !== 'https://play.xbox.com') return null;
        const allowed = new Set([
            'server.ipv6.prefer', 'server.region', 'stream.locale', 'stream.video.preventResolutionDrops',
            'stream.video.codecProfile', 'audio.volume.booster.enabled', 'screenshot.applyFilters',
            'loadingScreen.gameArt.show', 'loadingScreen.waitTime.show', 'ui.controllerStatus.show',
            'ui.streamMenu.simplify', 'ui.gameCard.waitTime.show', 'gameBar.position', 'mkb.enabled',
            'nativeMkb.mode', 'nativeMkb.forcedGames', 'touchController.opacity.default',
            'touchController.style.custom', 'touchController.style.standard',
            'video.processing.sharpness', 'video.brightness', 'video.contrast', 'video.saturation',
            'video.processing', 'video.processing.mode', 'video.maxFps', 'video.ratio', 'video.position',
            'audio.volume', 'stats.showWhenPlaying', 'stats.quickGlance.enabled', 'stats.opacity.all',
            'stats.opacity.background', 'stats.textSize', 'stats.colors', 'stats.items', 'stats.position',
            'localCoOp.enabled', 'controller.pollingRate', 'deviceVibration.intensity', 'deviceVibration.mode',
            'nativeMkb.scroll.sensitivityX', 'nativeMkb.scroll.sensitivityY', 'keyboardShortcuts.preset.inGameId',
            'mkb.p1.preset.mappingId', 'mkb.p2.preset.mappingId', 'mkb.p1.slot', 'mkb.p2.slot'
        ]);
        function settings(key) {
            const raw = localStorage.getItem(key);
            if (!raw || raw.length > 65536) return {};
            try {
                const obj = JSON.parse(raw), out = {};
                for (const name of allowed) {
                    const value = obj[name];
                    if (typeof value === 'number' || typeof value === 'boolean' ||
                        (typeof value === 'string' && value.length <= 80)) out[name] = value;
                    else if (Array.isArray(value)) out[name] = value.slice(0,256).filter(v => typeof v === 'string' && v.length <= 64);
                }
                return out;
            } catch { return {}; }
        }
        const games = {};
        for (let i = 0; i < localStorage.length && Object.keys(games).length < 256; ++i) {
            const key = localStorage.key(i), match = /^BetterXcloud\.Stream\.(\d{1,20})$/.exec(key);
            if (match) games[match[1]] = settings(key);
        }
        const presets = await new Promise(resolve => {
            let db, done = false;
            function finish(value) {
                db?.close();
                if (!done) { done = true; clearTimeout(timer); resolve(value); }
            }
            const timer = setTimeout(() => finish({}), 2500);
            const stores = ['controller_customizations','controller_shortcuts','keyboard_shortcuts','virtual_controllers'];
            const open = indexedDB.open('BetterXcloud');
            open.onupgradeneeded = () => open.transaction.abort();
            open.onerror = open.onblocked = () => finish({});
            open.onsuccess = () => {
                db = open.result;
                if (done) { db.close(); return; }
                const names = stores.filter(s => db.objectStoreNames.contains(s));
                if (!names.length) { finish({}); return; }
                const tx = db.transaction(names, 'readonly'), out = {};
                for (const name of names) {
                    const request = tx.objectStore(name).getAll(null, 64);
                    request.onsuccess = () => {
                        out[name] = [];
                        for (const row of request.result) {
                            if (!row?.data || !Number.isInteger(row.id)) continue;
                            const { mapping, settings, mouse } = row.data;
                            const entry = { id: row.id, name: String(row.name || '').slice(0,60), data: { mapping, settings, mouse } };
                            try { if (JSON.stringify(entry).length < 8192) out[name].push(entry); } catch {}
                        }
                    };
                }
                tx.oncomplete = () => finish(out);
                tx.onabort = tx.onerror = () => finish({});
            };
        });
        const result = JSON.stringify({global:settings('BetterXcloud'),stream:settings('BetterXcloud.Stream'),games,presets});
        return result.length <= 524288 ? result : null;
    })();
    """#
}
