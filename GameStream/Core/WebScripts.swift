import Foundation

/// Every piece of JavaScript GameStream puts into an Xbox page.
///
/// Keeping them in one file makes it obvious which scripts run in which
/// context. In 1.x the stream-isolation CSS was injected into *every* xbox.com
/// page, including the plain browser, which set `overflow: hidden` on the
/// document and hid anything whose class merely contained "header" — that is
/// why the Xbox site could not be scrolled and looked broken.
enum WebScripts {

    // MARK: - Home-screen (PWA) spoof

    /// Makes the page believe it is running as an iOS home-screen web app.
    ///
    /// Xbox gates cloud play on iOS behind the PWA: its `isPwaRequired` check
    /// fires for iOS user agents when `navigator.standalone` is false, and the
    /// launch then bounces to the store page with the "Add to Home Screen"
    /// gate. The site reads `navigator.standalone` (and the
    /// `display-mode: standalone` media query) at document start, so the
    /// override has to run before any page script. Injected only into the
    /// stream player, at document start.
    static let pwaStandaloneJS = #"""
    (function() {
        if (window.__gsPwaStandalone) return;
        window.__gsPwaStandalone = true;
        try {
            Object.defineProperty(navigator, "standalone", {
                get: function() { return true; },
                configurable: true
            });
        } catch (e) {}
        try {
            var original = window.matchMedia.bind(window);
            window.matchMedia = function(query) {
                if (typeof query === "string"
                    && query.indexOf("display-mode") !== -1
                    && query.indexOf("standalone") !== -1) {
                    return { matches: true, media: query, onchange: null,
                             addListener: function() {}, removeListener: function() {},
                             addEventListener: function() {}, removeEventListener: function() {},
                             dispatchEvent: function() { return false; } };
                }
                return original(query);
            };
        } catch (e) {}
    })();
    """#

    // MARK: - Authentication

    /// Reads the real streaming credential out of the page's own storage.
    ///
    /// xbox.com/play does not decide you are signed in from cookies. After the
    /// site's `/auth/msa?...loggedIn` round trip it stores XSTS tokens in
    /// localStorage, and the one that matters for cloud gaming is the token
    /// whose relying party is `gssv.xboxlive.com`. If that token is absent or
    /// expired, the player will bounce to a sign-in page no matter how many
    /// Microsoft cookies exist. Checking for it directly is the difference
    /// between "we think you're signed in" and "you can actually stream".
    static let authProbeJS = #"""
    (function() {
        var grant = null;
        var out = { signedIn: false, gamertag: "", source: "", expires: "", error: "" };

        if (typeof location === "undefined" || location.origin !== "https://play.xbox.com") {
            out.error = "Unexpected origin";
            return JSON.stringify(out);
        }

        function usable(data) {
            if (!data || typeof data.token !== "string" || data.token.length <= 20) return false;
            if (data.expiration == null || data.expiration === "") return true;
            var numeric = typeof data.expiration === "number" || /^\d+(?:\.\d+)?$/.test(data.expiration);
            var expiry = numeric ? Number(data.expiration) : Date.parse(data.expiration);
            if (numeric && expiry < 1e12) expiry *= 1000;
            return Number.isFinite(expiry) && expiry > Date.now();
        }

        // The XSTS token itself carries the gamertag in its display claims,
        // which is the only place it appears once the site stores tokens under
        // Auth.User.* keys. Without this the app showed "Xbox account".
        function fromClaims(data) {
            if (!data || typeof data !== "object") return "";
            var claims = data.displayClaims || data.DisplayClaims;
            var xui = claims && (claims.xui || claims.Xui || claims.XUI);
            if (xui && xui.length) {
                var entry = xui[0] || {};
                var tag = entry.gtg || entry.Gtg || entry.gamertag || entry.umg;
                if (typeof tag === "string" && tag.length) return tag;
            }
            return "";
        }

        function readGamertag(info) {
            if (!info || typeof info !== "object") return "";
            var candidates = [info.gamertag, info.Gamertag, info.displayName,
                              info.DisplayName, info.uniqueModernGamertag];
            if (info.profile) {
                candidates.push(info.profile.gamertag, info.profile.displayName);
            }
            for (var i = 0; i < candidates.length; i++) {
                if (typeof candidates[i] === "string" && candidates[i].length) {
                    return candidates[i];
                }
            }
            return "";
        }

        try {
            // Fast path: the shape the Xbox web app writes today.
            try {
                var raw = localStorage.getItem("xboxcom_xbl_user_info");
                if (raw) {
                    var info = JSON.parse(raw);
                    out.gamertag = readGamertag(info);
                    var direct = info && info.tokens && info.tokens["http://gssv.xboxlive.com/"];
                    // The expiry is checked here as it is in the fallback
                    // below: a token that has run out is still sitting in
                    // the storage, and believing it is signed in meant the
                    // app showed the library and then bounced the launch
                    // back to the sign-in page.
                    if (usable(direct)) {
                        grant = direct.token;
                        out.signedIn = true;
                        out.source = "xboxcom_xbl_user_info";
                        out.expires = String(direct.expiration || "");
                        if (!out.gamertag) out.gamertag = fromClaims(direct);
                    }
                }
            } catch (e) {}

            // Fallback: the per-user token cache, which survives shape changes.
            if (!out.signedIn) {
                for (var i = 0; i < localStorage.length; i++) {
                    var key = localStorage.key(i);
                    if (!key || key.indexOf("Auth.User.") !== 0) continue;

                    var user = null;
                    try { user = JSON.parse(localStorage.getItem(key)); } catch (e) { continue; }
                    if (!user || !user.tokens || !user.tokens.length) continue;

                    for (var j = 0; j < user.tokens.length; j++) {
                        var entry = user.tokens[j];
                        if (!entry || !/^(?:https?:\/\/)?gssv\.xboxlive\.com\/?$/i.test(entry.relyingParty)) continue;
                        var data = entry.tokenData;
                        if (!usable(data)) continue;

                        grant = data.token;
                        out.signedIn = true;
                        out.source = "Auth.User";
                        out.expires = String(data.expiration || "");
                        out.gamertag = fromClaims(data) || fromClaims(entry) || readGamertag(user);
                        break;
                    }
                    if (out.signedIn) break;
                }
            }
        } catch (e) {
            out.error = String(e);
        }

        if (out.signedIn && !out.error && typeof finishXboxLogin === "function") {
            return finishXboxLogin(grant, out);
        }
        return JSON.stringify(out);
    })();
    """#

    // Executed only in the isolated login world. Keep the account grant on
    // Xbox's origin. The app receives only the scoped cloud login response.
    static let finishLoginJS = #"""
    async function finishXboxLogin(grant, account) {
        if (location.origin !== "https://play.xbox.com" || !grant) return "invalid";
        const controller = new AbortController();
        const timeout = setTimeout(() => controller.abort(), 15000);
        try {
            for (const offeringId of ["xgpuweb", "xgpuwebf2p"]) {
                const response = await fetch("https://" + offeringId + ".gssv-play-prod.xboxlive.com/v2/login/user", {
                    method: "POST", redirect: "error", credentials: "omit", cache: "no-store",
                    referrerPolicy: "no-referrer", signal: controller.signal,
                    headers: {"Content-Type": "application/json", "Accept": "application/json"},
                    body: JSON.stringify({offeringId, token: grant})
                });
                if (response.status === 401) return "expired";
                if (response.status === 403) {
                    if (offeringId === "xgpuweb" && (await response.json()).code === "OfferingAccessDenied") continue;
                    return "denied";
                }
                if (!response.ok) return "unavailable";
                const {gsToken, durationInSeconds, offeringSettings} = await response.json();
                if (!gsToken || !offeringSettings || !Array.isArray(offeringSettings.regions)) return "invalid";
                const regions = offeringSettings.regions.map(({name, baseUri, isDefault}) => ({name, baseUri, isDefault}));
                return JSON.stringify({gamertag: account.gamertag, gsToken, durationInSeconds,
                                       offeringSettings: {regions}});
            }
            return "denied";
        } catch (_) { return "unavailable"; }
        finally { clearTimeout(timeout); }
    }
    """#

    // MARK: - Navigation reporting

    /// Tells the app which page the webview is on, including SPA route changes
    /// that never fire a navigation delegate callback.
    static let navigationBridgeJS = #"""
    (function() {
        if (window.__gsNav) return;
        window.__gsNav = true;

        function classify(href) {
            var url;
            try { url = new URL(href); } catch (e) { return "other"; }
            var host = url.hostname, path = url.pathname.toLowerCase();
            if (host === "login.live.com" || host === "login.microsoftonline.com") return "login";
            if (host !== "www.xbox.com" && host !== "play.xbox.com") return "other";
            if (/\/auth\/msa(?:\/|$)/.test(path)) return "auth";
            if (/\/(?:play\/launch|stream)(?:\/|$)/.test(path)) return "launch";
            if (/\/(?:play\/games|products)(?:\/|$)/.test(path)) return "store";
            if (/\/play(?:\/|$)/.test(path)) return "play";
            return "other";
        }

        var reportedGameURL = null;
        function report() {
            try {
                // Keep the SPA fallback for a missed navigation, but don't
                // send the same playing URL across the bridge indefinitely.
                if (window.__gsGamePlaying && reportedGameURL === location.href) return;
                reportedGameURL = window.__gsGamePlaying ? location.href : null;
                window.webkit.messageHandlers.gamestream.postMessage({
                    type: "nav",
                    href: location.href || "",
                    kind: classify(location.href),
                    title: document.title || "",
                    hasVideo: !!document.querySelector("video")
                });
            } catch (e) {}
        }

        report();

        ["pushState", "replaceState"].forEach(function(name) {
            var original = history[name];
            if (typeof original !== "function") return;
            history[name] = function() {
                var result = original.apply(this, arguments);
                setTimeout(report, 60);
                return result;
            };
        });

        window.addEventListener("popstate", function() { setTimeout(report, 60); });
        window.addEventListener("hashchange", function() { setTimeout(report, 60); });
        // Fallback for navigation that bypasses the history wrappers.
        setInterval(report, 4000);
    })();
    """#

    /// Only separate launch media can be silenced safely. Leave the WebRTC
    /// tracks, device volume, page controls and ad timing to Xbox.
    static let launchAudioJS = #"""
    (function () {
        if (window.__arcveilLaunchAudio || window.__gsGamePlaying ||
            !["https://play.xbox.com", "https://www.xbox.com"].includes(location.origin)) return;

        const changed = new Set();
        const events = ["loadedmetadata", "play", "playing", "emptied", "ended", "error"];
        let finished = false;
        function onLaunchPage() {
            return /^\/(?:[a-z]{2,3}(?:-[a-z0-9]{2,8}){1,2}\/)?(?:play\/launch|stream)(?:\/|$)/i.test(location.pathname);
        }
        function restore(media) {
            if (changed.delete(media) && media.muted) media.muted = false;
        }
        function detach() {
            for (const event of events) document.removeEventListener(event, update, true);
            window.removeEventListener("pagehide", reset);
            delete window.__arcveilLaunchAudio;
        }
        function reset() {
            changed.forEach(restore);
            if (finished) detach();
        }
        function update(event) {
            const media = event.target;
            if (!media || (media.tagName !== "VIDEO" && media.tagName !== "AUDIO")) return;
            if (media.srcObject && typeof media.srcObject.getTracks === "function" ||
                event.type === "ended" || event.type === "emptied" || event.type === "error" ||
                !onLaunchPage()) {
                restore(media);
                if (finished && !changed.size) detach();
                return;
            }
            if (finished || event.type === "loadedmetadata" || media.muted) return;
            media.muted = true;
            changed.add(media);
        }
        window.__arcveilLaunchAudio = function (game) {
            finished = true;
            for (const media of changed) {
                // Restore a reused element before the first game frame, but
                // keep a separate ad quiet while its last frame fades out.
                if (media === game || media.isConnected === false || media.ended || media.paused ||
                    (media.srcObject && typeof media.srcObject.getTracks === "function")) restore(media);
            }
            if (!changed.size) detach();
        };
        for (const event of events) document.addEventListener(event, update, true);
        window.addEventListener("pagehide", reset);
    })();
    """#

    /// Reports when the stream's <video> element actually starts playing.
    ///
    /// This is the only trustworthy "the game is on screen" signal. 1.x hid its
    /// loading overlay on the first URL message instead, so the overlay
    /// disappeared the moment the launch page loaded and the user stared at a
    /// black screen while the session was still negotiating.
    static let streamStateJS = #"""
    (function() {
        if (window.__gsStreamState) return;
        window.__gsStreamState = true;

        var announced = false;

        function post(type, extra) {
            try {
                var payload = extra || {};
                payload.type = type;
                window.webkit.messageHandlers.gamestream.postMessage(payload);
            } catch (e) {}
        }

        // Product pages can autoplay trailers before the WebRTC session exists.
        function hasGameTrack(video) {
            var media = video.srcObject;
            return !!(media && media.getVideoTracks && media.getVideoTracks().some(function(track) {
                return track.readyState === "live";
            }));
        }

        var playingVideo = null;
        function check(video) {
            if (announced || video.isConnected === false || video.paused || video.ended ||
                video.readyState < 2 || !video.videoWidth || !video.videoHeight || !hasGameTrack(video)) return;
            playingVideo = video;
            window.__gsGamePlaying = true;
            announced = true;
            try {
                if (typeof window.__arcveilLaunchAudio === "function") window.__arcveilLaunchAudio(video);
            } catch (e) {}
            post("streamPlaying", {width: video.videoWidth, height: video.videoHeight});
        }

        function watch(video) {
            if (!video || video.__gsWatched) return;
            video.__gsWatched = true;
            video.addEventListener("playing", function() { check(video); });
            video.addEventListener("error", function() {
                if (video.isConnected === false || (announced ? playingVideo !== video : !hasGameTrack(video))) return;
                post("streamError", { message: "The video element reported an error." });
            });
        }

        function scan() {
            var videos = document.querySelectorAll("video");
            for (var i = 0; i < videos.length; i++) {
                watch(videos[i]);
                check(videos[i]);
            }

            // A video element existing is not the same as the game arriving:
            // the product page also carries a trailer. Report what each one
            // is doing, so "the player never started" can be told apart from
            // "a promotional clip was playing instead".
            //
            // The playback position is deliberately left out of the report.
            // It changes every tick, so a signature that included it turned
            // a two-minute stream into hundreds of log lines.
            var parts = [];
            for (var v = 0; v < videos.length && v < 4; v++) {
                var video = videos[v];
                var tracks = 0;
                try {
                    var stream = video.srcObject;
                    if (stream && stream.getVideoTracks) tracks = stream.getVideoTracks().length;
                } catch (e) {}
                parts.push(video.videoWidth + "x" + video.videoHeight
                    + " ready=" + video.readyState
                    + " paused=" + video.paused
                    + " tracks=" + tracks);
            }
            var signature = parts.join(" ; ");
            if (signature !== lastVideoSignature) {
                lastVideoSignature = signature;
                post("videoState", { detail: signature.length ? signature : "no video element" });
            }
        }

        var lastVideoSignature = "";

        scan();
        // The scan exists to catch a stream that began before this script
        // was injected. Once a video with a remote track is playing there is
        // nothing left to find, and the scan stops rather than walking the
        // page every seven hundred milliseconds for the rest of the session.
        var videoTimer = setInterval(function() {
            scan();
            if (announced) {
                clearInterval(videoTimer);
                videoTimer = null;
            }
        }, 700);

        // Surface the site's own error dialogs instead of leaving a black screen.
        // Error screens can remain mounted during a reconnect; emit only once
        // per visible node/message, then allow the same message again after it
        // disappears or changes.
        var lastErrorNode = null;
        var lastErrorText = "";
        var unhealthySince = 0;
        var lossReported = false;
        function checkConnection() {
            if (!announced || lossReported) return;
            var pc = window.__gsVideoPeer;
            var state = pc && (pc.connectionState || pc.iceConnectionState);
            // Ignore brief network handoffs, background suspension and a
            // replacement peer that is still negotiating.
            if (document.hidden || !["failed", "closed", "disconnected"].includes(state)) {
                unhealthySince = 0;
                return;
            }
            if (!unhealthySince) unhealthySince = Date.now();
            if (Date.now() - unhealthySince >= 9000) {
                lossReported = true;
                post("streamError", {message: "The Xbox video connection was interrupted."});
            }
        }
        setInterval(function() {
            try {
                checkConnection();
                if (document.hidden) return;
                var errors = '[class*="ErrorScreen"], [class*="error-screen"], [data-testid*="error"]';
                var nodes = document.querySelectorAll(window.__gsGamePlaying ? errors :
                    errors + ',[role="dialog"],[role="alertdialog"],[role="alert"],[aria-modal="true"],[class*="Dialog"],dialog[open]');
                var node = Array.from(nodes).find(function(candidate) {
                    if (candidate.hidden || !candidate.getClientRects().length) return false;
                    var style = getComputedStyle(candidate);
                    if (style.display === "none" || style.visibility === "hidden" || style.opacity === "0") return false;
                    var label = (candidate.innerText || "").trim();
                    // Normal Xbox dialogs, such as controller selection, are not launch failures.
                    if (candidate.matches && !candidate.matches(errors)) {
                        return /sign\s+in\s+required|sign\s+in\s+again\s+to\s+continue\s+streaming/i.test(label);
                    }
                    return label.length > 4;
                });
                if (!node) {
                    lastErrorNode = null;
                    lastErrorText = "";
                    return;
                }
                var text = (node.innerText || "").trim();
                if (text.length > 4 && text.length < 400
                    && (node !== lastErrorNode || text !== lastErrorText)) {
                    lastErrorNode = node;
                    lastErrorText = text;
                    post("streamError", { message: text });
                }
            } catch (e) {}
        }, 1500);
    })();
    """#

    // MARK: - Stream presentation

    /// Extracts only Xbox Cloud Gaming's rendered search-result cards so the
    /// native Search tab can present live Xbox results without showing the site.
    /// This intentionally reads the cards the site renders instead of relying on
    /// an undocumented search API; if Xbox changes its page markup, extraction
    /// fails with a visible state rather than silently falling back locally.
    /// Reads the titles Xbox's own cloud pages list.
    ///
    /// The Game Pass feed the app uses leaves out anything outside the
    /// subscription, so a title that launched yesterday is not in it. The
    /// site's own pages list what the cloud can play, including the free
    /// titles and the new arrivals, and the app can read that list the same
    /// way it reads the search results.
    static let cloudCardReaderJS = #"""
    (function() {
        window.__arcveilReadCloudCards = function(root) {
            var seen = {};
            var items = [];

            // The current site renders each result as a button or a div, not
            // as a game link. Its product id is the stable part; the title and
            // artwork live inside that card. A virtual grid also keeps an
            // inert measuring copy of each card, which must not become the
            // result in place of the visible one.
            var cards = root.querySelectorAll("[data-product-id]");
            for (var c = 0; c < cards.length; c++) {
                var card = cards[c];
                if (card.closest("[data-sentinel], [inert]")) continue;
                var cardID = (card.getAttribute("data-product-id") || "").trim();
                if (!/^(?=[A-Za-z0-9]*[0-9])(?=[A-Za-z0-9]*[A-Za-z])[A-Za-z0-9]{12}$/.test(cardID) || seen[cardID.toUpperCase()]) continue;
                var cardImage = card.querySelector("img.game-tile-primary-image")
                    || card.querySelector("img");
                var titleElement = card.querySelector('[id$="-title"]');
                var cardTitle = titleElement
                    ? (titleElement.innerText || titleElement.textContent || "").trim() : "";
                if (!cardTitle && cardImage) {
                    cardTitle = (cardImage.getAttribute("alt") || "").trim();
                }
                if (!cardTitle) {
                    titleElement = card.querySelector('[class~="game-title"], [class~="gameTitle"]');
                    cardTitle = titleElement
                        ? (titleElement.innerText || titleElement.textContent || "").trim() : "";
                }
                if (!cardTitle) cardTitle = (card.getAttribute("aria-label") || "").trim();
                if (!cardTitle || cardTitle.length > 160) continue;
                var normalized = cardTitle.normalize ? cardTitle.normalize("NFKD") : cardTitle;
                var cardSlug = normalized.toLowerCase().replace(/[\u0300-\u036f]/g, "")
                    .replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "") || cardID.toLowerCase();
                seen[cardID.toUpperCase()] = true;
                var cardImageURL = cardImage
                    ? (cardImage.currentSrc || cardImage.src || "") : "";
                items.push({ id: cardID, slug: cardSlug, title: cardTitle, image: cardImageURL });
            }

            // Keep reading the old link markup as well, so a market which
            // has not received the new cards does not lose search.
            var links = root.querySelectorAll('a[href*="/play/games/"], a[href*="/products/"], a[href*="/games/"]');
            for (var i = 0; i < links.length; i++) {
                var link = links[i];
                if (link.closest && link.closest("[data-sentinel], [inert]")) continue;
                var url;
                try { url = new URL(link.href, location.href); } catch (e) { continue; }
                if ((url.hostname !== "www.xbox.com" && url.hostname !== "play.xbox.com") ||
                    url.protocol !== "https:" || url.username || url.password || url.port) continue;
                var parts = url.pathname.split("/").filter(Boolean);
                // Some results retain the market prefix, e.g. /en-IN/play/games/…
                var offset = /^[a-z]{2,3}(?:-[a-z0-9]{2,8}){1,2}$/i.test(parts[0] || "") ? 1 : 0;
                var slug, id;
                if (parts.length === offset + 4 && parts[offset] === "play" && parts[offset + 1] === "games") {
                    slug = parts[offset + 2]; id = parts[offset + 3];
                } else if (parts.length === offset + 3 && url.hostname === "play.xbox.com" && parts[offset] === "products") {
                    id = parts[offset + 1]; slug = parts[offset + 2];
                } else if (parts.length === offset + 3 && url.hostname === "play.xbox.com" && parts[offset] === "games") {
                    slug = parts[offset + 1]; id = parts[offset + 2];
                } else continue;
                if (!/^(?=[A-Za-z0-9]*[0-9])(?=[A-Za-z0-9]*[A-Za-z])[A-Za-z0-9]{12}$/.test(id) || seen[id.toUpperCase()]) continue;
                var titleNode = link.querySelector('[class*="title"]');
                var title = titleNode ? (titleNode.innerText || titleNode.textContent || "").trim()
                                      : (link.innerText || "").trim().split("\n")[0].trim();
                var image = link.querySelector("img");
                if (!title && image) title = (image.getAttribute("alt") || "").trim();
                if (!title && link.getAttribute) title = (link.getAttribute("aria-label") || "").trim();
                if (!title && /^[a-z0-9]+(?:-[a-z0-9]+)+$/i.test(slug)) title = slug.replace(/-/g, " ");
                if (!title || title.length > 160) continue;
                slug = slug.toLowerCase().replace(/[^a-z0-9-]/g, "") || id.toLowerCase();
                seen[id.toUpperCase()] = true;
                var imageURL = image ? (image.currentSrc || image.src || "") : "";
                items.push({ id: id, slug: slug, title: title, image: imageURL });
            }
            return items;
        };
    })();
    """#

    static let cloudCatalogueJS = #"""
    (function() {
        if (window.__gsCloudCatalogue) return;
        window.__gsCloudCatalogue = true;
        var deadline = Date.now() + 45000;
        var timer = null;
        var lastSignature = "";
        var accumulated = Object.create(null);
        function scan() {
            if (Date.now() >= deadline) { clearInterval(timer); return; }
            // The modern homepage includes free/ad-supported product cards,
            // not only the old Game Pass root. Scan the entire document body.
            var root = document.body;
            if (!root) return;
            var items = window.__arcveilReadCloudCards(root);
            for (var i = 0; i < items.length; i++) {
                accumulated[items[i].id.toUpperCase()] = items[i];
            }
            var merged = Object.keys(accumulated).sort().map(function(key) { return accumulated[key]; });
            var signature = merged.map(function(item) { return item.id + "|" + item.title; }).join(",");
            if (!merged.length || signature === lastSignature) return;
            lastSignature = signature;
            try {
                window.webkit.messageHandlers.gamestream.postMessage({ type: "cloudCatalogue", items: merged });
            } catch (_) {}
        }
        timer = setInterval(scan, 1500);
        scan();
    })();
    """#

    static let cloudServersJS = #"""
    (function() {
        if (window.__gsCloudServers) return;
        window.__gsCloudServers = true;

        var CHOSEN = "";
        var SEEN = {};

        function post(payload) {
            try {
                window.webkit.messageHandlers.gamestream.postMessage(payload);
            } catch (e) {}
        }

        window.__gsSetCloudChoice = function(name) {
            CHOSEN = name || "";
        };

        function narrow(regions) {
            if (!CHOSEN || !regions || !regions.length) return regions;
            var picked = null;
            for (var i = 0; i < regions.length; i++) {
                if (regions[i] && regions[i].name === CHOSEN) { picked = regions[i]; break; }
            }
            if (!picked) return regions;
            picked = Object.assign({}, picked);
            picked.isDefault = true;
            return [picked];
        }

        /// Reads the sign-in answer: reports the servers, and narrows it to the
        /// one that was chosen.
        function handleSignIn(text) {
            var payload;
            try { payload = JSON.parse(text); } catch (e) { return null; }
            var offering = payload.offeringSettings || {};
            var regions = offering.regions || [];
            if (!regions.length) return null;
            var key = JSON.stringify(regions.map(function(r) { return r && [r.name, r.baseUri, r.isDefault]; }));
            if (!SEEN[key]) {
                SEEN[key] = true;
                post({ type: "cloudServers", regions: regions });
            }
            if (!CHOSEN) return null;
            offering.regions = narrow(regions);
            payload.offeringSettings = offering;
            try { return JSON.stringify(payload); } catch (e) { return null; }
        }

        /// Reads the answer that carries the queue.
        ///
        /// The service says how long the wait is before the session is
        /// ready: the time the player has been waiting, and the time it
        /// expects to wait in all. The second one is what the picker shows.
        function handleQueue(text) {
            try {
                var payload = JSON.parse(text);
                // The service's answer names the total wait and when it was
                // measured. It does not name a region: the wait belongs to
                // the server the session was asked for, which is the one
                // that was chosen - so that is what it is reported against.
                var total = Number(payload.estimatedTotalWaitTimeInSeconds);
                var allocation = Number(payload.estimatedAllocationTimeInSeconds);
                if (payload.estimatedTotalWaitTimeInSeconds == null) total = allocation;
                if (!Number.isFinite(total) || total < 0) return null;
                post({ type: "cloudWait",
                       seconds: Math.round(total),
                       region: CHOSEN || "" });
                return null;
            } catch (e) {
                return null;
            }
        }

        /// Reads the session answer: the estimated wait.
        function handleSession(text) {
            var payload;
            try { payload = JSON.parse(text); } catch (e) { return null; }
            var wait = payload.provisioningEstimatedWaitTimeInSeconds;
            if (wait === undefined || wait === null) return null;
            if (!Number.isFinite(Number(wait)) || Number(wait) < 0) return null;
            post({ type: "cloudWait", seconds: Math.round(Number(wait)), region: payload.region || "" });
            return null;
        }

        function requestPath(url) {
            return String(url).split(/[?#]/, 1)[0].replace(/^https?:\/\/[^/]+/i, "");
        }
        function isSignIn(url) { return /\/login\/user(?:\/|$)/i.test(requestPath(url)); }
        function isSession(url) {
            return /\/(?:sessions?|provisioning|allocation|queue|waittime|play)(?:\/|$)/i.test(requestPath(url));
        }

        /// Reads a response, reports what it holds, and hands back a new one
        /// when the answer should be changed.
        function handleResponse(response, url) {
            try {
                if (!isSignIn(url) && !isSession(url)) return response;
                if (!response || !response.ok || !response.body) return response;
                var clone = response.clone();
                return clone.text().then(function(text) {
                    var rewritten = null;
                    if (isSignIn(url)) rewritten = handleSignIn(text);
                    else rewritten = handleQueue(text) || handleSession(text);
                    if (rewritten === null) return response;
                    try {
                        return new Response(rewritten, {
                            status: response.status,
                            statusText: response.statusText,
                            headers: response.headers
                        });
                    } catch (e) {
                        return response;
                    }
                }).catch(function() { return response; });
            } catch (e) {
                return response;
            }
        }

        var nativeFetch = window.fetch;
        if (typeof nativeFetch === "function") {
            window.fetch = function(input, init) {
                try {
                    var url = (typeof input === "string") ? input : ((input && (input.url || input.href)) || "");
                    // The request is passed on exactly as the page made it.
                    // Nothing is added to it and nothing is taken from it:
                    // the app does not say what it is to the service, and a
                    // request that is rebuilt here loses the headers the
                    // service answers differently.
                    return nativeFetch.call(window, input, init).then(function(response) {
                        return handleResponse(response, url);
                    });
                } catch (e) {
                    return nativeFetch.apply(this, arguments);
                }
            };
        }

        var nativeOpen = XMLHttpRequest.prototype.open;
        var nativeSend = XMLHttpRequest.prototype.send;
        XMLHttpRequest.prototype.open = function(method, url) {
            try {
                this.__gsUrl = String(url || "");
            } catch (e) {}
            return nativeOpen.apply(this, arguments);
        };
        XMLHttpRequest.prototype.send = function(body) {
            var xhr = this;
            try {
                xhr.addEventListener("load", function() {
                    try {
                        var url = xhr.__gsUrl || "";
                        if (!isSignIn(url) && !isSession(url)) return;
                        var type = xhr.responseType || "text";
                        if (type !== "json" && type !== "text") return;
                        var text = type === "json" ? JSON.stringify(xhr.response) : xhr.responseText;
                        if (isSignIn(url)) handleSignIn(text);
                        else { handleQueue(text); handleSession(text); }
                    } catch (e) {}
                });
            } catch (e) {}
            return nativeSend.apply(this, arguments);
        };
    })();

    """#

    static let xboxSearchResultsJS = #"""
    (function() {
        if (window.__gsXboxSearchResults) return;
        window.__gsXboxSearchResults = true;
        var lastSignature = "";
        var deadline = Date.now() + 20000;
        var scanPending = false;
        var observer = null;
        var timer = null;
        var finished = false;

        function send(status, items, message) {
            var href = location.href || "";
            var signature = status + "|" + href + "|" + JSON.stringify(items || []) + "|" + (message || "");
            if (signature === lastSignature) return;
            lastSignature = signature;
            try {
                window.webkit.messageHandlers.gamestream.postMessage({
                    type: "xboxSearchResults", href: href, status: status,
                    items: items || [], message: message || ""
                });
            } catch (e) {}
        }

        function stop() {
            finished = true;
            if (timer) clearInterval(timer);
            if (observer) observer.disconnect();
        }
        function scheduleScan() {
            if (finished || scanPending) return;
            scanPending = true;
            setTimeout(function() { scanPending = false; scan(); }, 250);
        }
        function scan() {
            if (finished) return;
            // The results live in an element the site names. If it is
            // renamed - which it has been before - the whole page is read
            // instead, and the same cards are found in it.
            var root = document.querySelector("#gamepass-root")
                || document.querySelector("[id*=gamepass]")
                || document.body;
            if (!root) {
                if (Date.now() >= deadline) {
                    stop();
                    send("error", [], "Xbox search did not load. Check your connection and try again.");
                }
                return;
            }
            if (!observer) {
                observer = new MutationObserver(scheduleScan);
                observer.observe(root, { childList: true, subtree: true, characterData: true });
            }
            // Results can live outside a still-mounted Game Pass root.
            var items = window.__arcveilReadCloudCards(document.body || root);
            if (items.length) {
                // Native search filters out unrelated cards. Keep observing
                // so a stable recommendation grid cannot end the search
                // before the actual query results are rendered.
                if (Date.now() >= deadline) {
                    stop();
                    send("complete", items, "");
                } else {
                    send("results", items, "");
                }
                return;
            }
            var text = (root.innerText || "").toLowerCase();
            if (text.indexOf("nothing's come up yet") !== -1
                || text.indexOf("no results") !== -1) {
                // A loading or stale empty-state banner can precede the
                // actual results. It is terminal only at the deadline.
                if (Date.now() >= deadline) {
                    stop();
                    send("empty", [], "No Xbox Cloud Gaming titles match this search.");
                }
                return;
            }
            if (Date.now() >= deadline && !finished) {
                stop();
                send("error", [], "Xbox search results did not arrive. Try again.");
            }
        }

        timer = setInterval(scan, 500);
        scan();
    })();
    """#

    /// Hides site chrome, but only on a launch page and only what is safe.
    ///
    /// The 1.x version matched `[class*="header"]`, `[class*="banner"]` and
    /// `[class*="social"]` and forced `overflow: hidden` on every xbox.com
    /// page. That removed real interface elements and made the site
    /// unscrollable. This version scopes itself to the launch route and touches
    /// only the document chrome around the player.
    static let streamChromeJS = #"""
    (function() {
        if (window.__gsChrome) return;
        window.__gsChrome = true;
        var STYLE_ID = "gamestream-stream-chrome";
        // The verified upstream script owns the legacy HUD, game bar, video
        // layout, dialog stacking, and overlays. Never blanket-hide its
        // controls, override its scrolling rules, or sweep its dialogs.
        var standardCSS = [
            "html, body { background: #000 !important; margin: 0 !important; padding: 0 !important; }",
            "header[role=\"banner\"], footer[role=\"contentinfo\"] { display: none !important; }",
            "video { width: 100% !important; height: 100% !important; object-fit: contain !important; background: #000 !important; }",
            "#StreamHud { opacity: 0 !important; pointer-events: none !important; }",
            "#StreamHud button[class^=GripHandle], button[class^=GripHandle], button[class*=\" GripHandle\"] { opacity: 0 !important; pointer-events: none !important; }"
        ].join("\n");
        function onLaunchPage() {
            var path = location.pathname || "";
            if (location.hostname === "play.xbox.com") return /^\/(?:[a-z]{2,3}(?:-[a-z0-9]{2,8}){1,2}\/)?(?:play\/launch|stream)(?:\/|$)/i.test(path);
            return location.hostname === "www.xbox.com" &&
                /^\/(?:[a-z]{2,3}(?:-[a-z0-9]{2,8}){1,2}\/)?play\/launch(?:\/|$)/i.test(path);
        }
        function tick() {
            var existing = document.getElementById(STYLE_ID);
            if ((window.__gsBxInstalled && !window.__arcveilModern) || !onLaunchPage()) {
                if (existing && existing.parentNode) existing.parentNode.removeChild(existing);
                return;
            }
            // Recover if a SPA route replaces its head without changing URL.
            if (!existing) {
                existing = document.createElement("style");
                existing.id = STYLE_ID;
                existing.textContent = window.__arcveilModern
                    ? standardCSS.split("\n").filter(function(rule) { return !rule.startsWith("video {"); }).join("\n")
                    : standardCSS;
                (document.head || document.documentElement).appendChild(existing);
            }
        }
        tick();
        setInterval(tick, 1000);
    })();
    """#

    /// Only style the upstream dialog elements. Repair a replaced head without
    /// polling the DOM or competing with the player's own settings observer.
    static func betterXCloudSkinJS(css: String) -> String {
        #"""
        (function() {
            if (location.protocol !== "https:" || !["play.xbox.com","www.xbox.com","xbox.com"].includes(location.hostname)) return;
            if (window.__gsSkin) return;
            window.__gsSkin = true;
            const node = document.createElement("style");
            node.id = "arcveil-bx-skin";
            node.textContent = "__CSS__";
            let attached;
            const watcher = new MutationObserver(install);
            function install() {
                const head = document.head;
                if (!head) return;
                if (head !== attached) {
                    attached = head;
                    watcher.disconnect();
                    watcher.observe(document.documentElement, {childList:true});
                    watcher.observe(head, {childList:true});
                }
                if (node.parentNode !== head) head.appendChild(node);
            }
            install();
            if (!attached) document.addEventListener("DOMContentLoaded", install, {once:true});
        })();
        """#.replacingOccurrences(of: "__CSS__", with: Self.escapedForJS(css))
    }

    /// A CSS payload safe to embed in a JavaScript string literal.
    private static func escapedForJS(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
    }

    /// Sample live HUD metrics each second and history less often during play.
    ///
    /// The figures come from the peer connection itself rather than from
    /// scraping somebody else's overlay, so the native HUD keeps working
    /// regardless of what the enhancement script does with its own stats bar.
    static let streamStatsJS = #"""
    (function() {
        if (window.__gsStats) return;
        window.__gsStats = true;

        // The document-start RTC hook knows which peer received video.
        // A second constructor wrapper here missed peers opened before DOM ready.
        var previous = null;
        var sampling = null;
        var timer = null, interval = 0, hud = false;

        function schedule(ms) {
            if (ms === interval) return;
            if (timer !== null) clearInterval(timer);
            interval = ms;
            timer = ms ? setInterval(sample, ms) : null;
        }
        function updateSchedule() {
            schedule(document.hidden ? 0 : (hud || !previous ? 1000 : 5000));
        }
        window.__gsStatsHUD = function(visible) {
            hud = !!visible;
            updateSchedule();
            if (hud) sample();
        };
        document.addEventListener("visibilitychange", function() {
            previous = null;
            updateSchedule();
            if (!document.hidden) sample();
        });

        function report(payload) {
            try {
                window.webkit.messageHandlers.gamestream.postMessage(payload);
            } catch (e) {}
        }

        async function sample() {
            var pc = window.__gsVideoPeer;
            if (document.hidden || !pc || pc.connectionState === "closed" || sampling === pc) return;
            sampling = pc;
            try {
                var entries = await pc.getStats();
                if (document.hidden || pc !== window.__gsVideoPeer || pc.connectionState === "closed") return;
                var video = null, pair = null, selectedPair = null;
                var codecs = {};
                entries.forEach(function(entry) {
                    if (entry.type === "inbound-rtp" && (entry.kind || entry.mediaType) === "video"
                        && (!video || (entry.bytesReceived || 0) > (video.bytesReceived || 0))) video = entry;
                    if (entry.type === "transport" && entry.selectedCandidatePairId) selectedPair = entry.selectedCandidatePairId;
                    if (entry.type === "candidate-pair" && (entry.nominated || entry.selected)) pair = entry;
                    if (entry.type === "codec") codecs[entry.id] = (entry.mimeType || "").replace(/^video\//i, "");
                });
                if (!video) return;
                if (selectedPair) pair = entries.get(selectedPair) || pair;
                var codecName = codecs[video.codecId] || "";
                var last = previous;
                var bitrate = 0, fps = video.framesPerSecond, seconds = 0;
                if (last && last.pc === pc && last.id === video.id && video.timestamp > last.timestamp) {
                    seconds = (video.timestamp - last.timestamp) / 1000;
                    if (video.bytesReceived >= last.bytesReceived) {
                        bitrate = Math.round((video.bytesReceived - last.bytesReceived) * 8 / seconds / 1000);
                    }
                    if (fps == null && video.framesDecoded >= last.framesDecoded) {
                        fps = (video.framesDecoded - last.framesDecoded) / seconds;
                    }
                }
                previous = {pc: pc, id: video.id, timestamp: video.timestamp,
                    bytesReceived: video.bytesReceived, framesDecoded: video.framesDecoded};

                report({
                    type: "stats",
                    sampleSeconds: seconds,
                    powerEfficientDecoder: typeof video.powerEfficientDecoder === "boolean"
                        ? video.powerEfficientDecoder : null,
                    fps: Math.round(fps || 0),
                    bitrateKbps: bitrate,
                    rttMs: pair && pair.currentRoundTripTime
                        ? Math.round(pair.currentRoundTripTime * 1000) : 0,
                    jitterMs: video.jitter ? Math.round(video.jitter * 1000) : 0,
                    packetsLost: video.packetsLost || 0,
                    framesDropped: video.framesDropped || 0,
                    decodeMs: video.totalDecodeTime && video.framesDecoded
                        ? Math.round((video.totalDecodeTime / video.framesDecoded) * 1000)
                        : 0,
                    width: video.frameWidth || 0,
                    height: video.frameHeight || 0,
                    codec: codecName
                });
                // First get a one-second baseline on each new track.
                if (seconds > 0) updateSchedule();
                else schedule(1000);
            } catch (e) {
                // A closing peer may reject getStats while a replacement starts.
            } finally {
                if (sampling === pc) sampling = null;
            }
        }

        updateSchedule();
    })();
    """#

    /// Native HUD buttons, carried out inside the page.
    ///
    /// The enhancement's menu and the Xbox guide are the site's own controls,
    /// so the only honest way to press them from a native button is to find
    /// and click them. Every attempt reports what it matched, so a failure
    /// shows up in Diagnostics instead of looking like a dead button.
    static let streamCommandsJS = #"""
    (function() {
        if (window.__gsCommands) return;
        window.__gsCommands = true;

        function note(command, detail) {
            try {
                window.webkit.messageHandlers.gamestream.postMessage({
                    type: "command", command: command, detail: detail
                });
            } catch (e) {}
        }

        function visible(node) {
            if (!node) return false;
            var box = node.getBoundingClientRect();
            if (box.width < 4 || box.height < 4) return false;
            var style = window.getComputedStyle(node);
            return style.visibility !== "hidden" && style.display !== "none";
        }

        function click(node) {
            try {
                node.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
                node.dispatchEvent(new PointerEvent("pointerup", { bubbles: true }));
                node.click();
                return true;
            } catch (e) { return false; }
        }

        function describe(node) {
            var label = node.getAttribute("aria-label") || (node.textContent || "").trim();
            return (node.tagName || "?").toLowerCase() + " \"" + label.slice(0, 40) + "\"";
        }

        function match(selectors, pattern) {
            for (var i = 0; i < selectors.length; i++) {
                var found = document.querySelectorAll(selectors[i]);
                for (var j = 0; j < found.length; j++) {
                    if (visible(found[j])) return found[j];
                }
            }
            if (!pattern) return null;
            var buttons = document.querySelectorAll("button, [role=\"button\"]");
            for (var k = 0; k < buttons.length; k++) {
                var node = buttons[k];
                var text = ((node.getAttribute("aria-label") || "") + " "
                            + (node.textContent || "")).toLowerCase();
                if (pattern.test(text) && visible(node)) return node;
            }
            return null;
        }

        /// Opens Better xCloud's own menu, the way its own button does.
        ///
        /// Better xCloud is not wrapped in a closure: its top-level classes
        /// live in the page's global lexical scope, so its dialog can be
        /// opened by the same calls its own button makes - it focuses one
        /// of its tabs, then shows the dialog.
        ///
        /// Both parts matter. Without the tab, the dialog opens with
        /// nothing in it and comes up as a thin empty strip. Without the
        /// scroll, it opens in the document where this webview has put it,
        /// which is below the fold - opened, and invisible to the player.
        ///
        /// Nothing about the menu's own look is touched. It keeps its size,
        /// its colours and its styles; the app only opens it and makes sure
        /// it can be seen.
        function openBxMenu() {
            var tab = "";
            try {
                if (typeof SettingsDialog !== "undefined" && SettingsDialog.getInstance) {
                    var dialog = SettingsDialog.getInstance();
                    // Upstream's own button mounts the dialog before focusing
                    // it. Focusing an unmounted tab can leave it empty.
                    dialog.show();
                    tab = focusBxTab(dialog);
                }
            } catch (e) {
                note("bxMenu", "dialog API: " + (e && e.name || "error"));
            }

            // In the pinned upstream, this is the site's own header control.
            // If the dialog API is unavailable, let its normal handler try.
            var mounted = document.querySelector(".bx-navigation-dialog .bx-settings-tabs");
            if (!mounted) {
                var opener = document.querySelector(".bx-header-settings-button");
                if (opener && !opener.disabled) {
                    try { opener.click(); } catch (e) {}
                }
                mounted = document.querySelector(".bx-navigation-dialog .bx-settings-tabs");
            }
            if (!mounted || !revealBxDialog()) return "";
            return "Better xCloud's menu" + (tab ? " on its " + tab + " tab" : "");
        }

        /// Picks one of the script's tabs.
        ///
        /// Its tabs are pictures carrying the name of the group they show,
        /// and focusing one is a click on that picture.
        function focusBxTab(dialog) {
            var preferred = ["general", "stream", "mkb", "touch-control", "ui", "advanced"];
            var container = null;
            try { container = dialog && dialog.$container; } catch (e) {}
            if (!container) return "";
            var tabs = container.querySelectorAll(".bx-settings-tabs svg[data-group]");
            for (var i = 0; i < preferred.length; i++) {
                for (var j = 0; j < tabs.length; j++) {
                    if (tabs[j].getAttribute("data-group") !== preferred[i]) continue;
                    try {
                        tabs[j].dispatchEvent(new Event("click"));
                        return preferred[i];
                    } catch (e) {}
                }
            }
            if (tabs.length > 0) {
                try {
                    tabs[0].dispatchEvent(new Event("click"));
                    return tabs[0].getAttribute("data-group") || "first tab";
                } catch (e) {}
            }
            return "";
        }

        /// Brings the dialog into view.
        ///
        /// The script places its menu with `position: absolute` and no
        /// offset, so it lands where it would have sat in the flow of a
        /// normal page - which, in a full-screen player, is below the fold:
        /// opened, and invisible to the player. The app pins it to the
        /// screen and lets it scroll.
        ///
        /// That is all it touches. The menu keeps its own colours, fonts,
        /// sizes and spacing; only where it sits is decided here.
        function revealBxDialog() {
            try {
                var node = document.querySelector(".bx-navigation-dialog");
                if (!node) return "";
                // The script hides the dialog by moving it off the screen
                // with a class; if it is still hidden, that class is what
                // needs to go.
                if (node.classList.contains("bx-gone")) return "";
                var style = node.style;
                style.setProperty("position", "fixed", "important");
                style.setProperty("top", "0", "important");
                style.setProperty("left", "0", "important");
                style.setProperty("right", "0", "important");
                style.setProperty("bottom", "auto", "important");
                style.setProperty("max-height", "92vh", "important");
                style.setProperty("overflow-y", "auto", "important");
                var box = node.getBoundingClientRect();
                if (!visible(node) || box.right <= 0 || box.bottom <= 0) return "";
                return "at " + Math.round(box.left) + "," + Math.round(box.top)
                    + " " + Math.round(box.width) + "x" + Math.round(box.height);
            } catch (e) {
                return "";
            }
        }

        /// Closes the script's menu.
        function closeBxMenu() {
            try {
                if (typeof SettingsDialog !== "undefined" && SettingsDialog.getInstance) {
                    var dialog = SettingsDialog.getInstance();
                    if (dialog && dialog.hide) dialog.hide();
                } else if (window.BX_EXPOSED && window.BX_EXPOSED.backButtonPressed) {
                    window.BX_EXPOSED.backButtonPressed();
                }
                return "closed";
            } catch (e) {
                return "could not be closed";
            }
        }

        function guideButton() {
            var hud = document.querySelector("#StreamHud");
            if (!hud) return null;
            var wrapper = hud.querySelector("div[class^=HUDButton]");
            if (!wrapper) return null;
            return wrapper.querySelector("button") || wrapper;
        }

        function expandHud() {
            var grip = document.querySelector("#StreamHud button[class^=GripHandle]");
            if (!grip || grip.ariaExpanded === "true") return;
            grip.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
            grip.click();
        }

        /// Better xCloud can leave pointer-events off on the HUD subtree.
        function enable(node) {
            while (node && node !== document.body) {
                if (node.style && node.style.pointerEvents === "none") {
                    node.style.pointerEvents = "auto";
                }
                node = node.parentElement;
            }
        }

        /// Closes the enhancement's dialog and clears what it leaves behind.
        ///
        /// Tapping outside the dialog dismisses it visually but can leave the
        /// dimming overlay in the document. That overlay swallows every touch
        /// meant for the game, which reads as a frozen, frosted picture that
        /// only a reconnect clears.

        /// Removes any dimming overlay that no longer has a dialog to dim.
        function sweepOverlays() {
            var removed = 0;
            var dialogs = document.querySelectorAll(
                ".bx-settings-dialog, .bx-navigation-dialog, .bx-centered-dialog, .bx-key-binding-dialog"
            );
            var open = false;
            for (var d = 0; d < dialogs.length; d++) {
                var node = dialogs[d];
                if (node.classList.contains("bx-gone") || node.getAttribute("aria-hidden") === "true") continue;
                var style = window.getComputedStyle(node);
                var box = node.getBoundingClientRect();
                var opacity = parseFloat(style.opacity || "1");
                if (style.display !== "none" && style.visibility !== "hidden"
                    && style.visibility !== "collapse" && opacity > 0.01
                    && box.width > 8 && box.height > 8) { open = true; break; }
            }
            if (open) return "a dialog is still open";

            var overlays = document.querySelectorAll(".bx-dialog-overlay");
            for (var i = 0; i < overlays.length; i++) {
                if (overlays[i].parentNode) {
                    overlays[i].parentNode.removeChild(overlays[i]);
                    removed++;
                }
            }
            // Anything the script blurred directly, unblurred.
            var blurred = document.querySelectorAll("[style*=\"blur\"]");
            for (var b = 0; b < blurred.length; b++) {
                blurred[b].style.removeProperty("filter");
                blurred[b].style.removeProperty("-webkit-filter");
                blurred[b].style.removeProperty("backdrop-filter");
            }
            return removed ? ("cleared " + removed + " stale overlay(s)") : "nothing to clear";
        }

        // A dialog dismissed by tapping outside never routes through our
        // close command, so the sweep also runs on a slow timer. It is a
        // cheap query and only acts when there is nothing open.
        if (window.__gsBxInstalled && !window.__arcveilModern) setInterval(function() {
            try {
                if (!document.hidden && document.querySelector(".bx-dialog-overlay")) sweepOverlays();
            } catch (e) {}
        }, 1000);

        function bxStatus() {
            if (window.__arcveilBx) return window.__arcveilBx.status();
            var host = window.location && window.location.hostname;
            var path = window.location && window.location.pathname;
            if (host && (host !== "www.xbox.com" || !/^\/[a-z]{2}-[a-z]{2}\/play(?:\/|$)/i.test(path || ""))) return "unsupported-site";
            if (document.querySelector(".bx-reload-overlay")) return "startup-failed";
            if (window.BX_EXPOSED || typeof SettingsDialog !== "undefined") return "ready";
            return window.__gsBxInstalled ? "startup-failed" : "missing-script";
        }

        window.__gsCommand = function(command) {
            var target = null;

            if (command === "bxVisible") {
                if (window.__arcveilBx) return window.__arcveilBx.visible();
                var dialog = document.querySelector(".bx-navigation-dialog:not(.bx-gone)");
                return !!(dialog && visible(dialog) && document.querySelector(".bx-navigation-dialog:not(.bx-gone) .bx-settings-tabs"));
            } else if (command === "bxStatus") {
                return bxStatus();
            } else if (command === "bxMenu") {
                var status = bxStatus();
                if (status === "unsupported-site" || status === "startup-failed") {
                    note(command, "Better xCloud: " + status);
                    return false;
                }
                var how = openBxMenu();
                if (how) {
                    note(command, "opened " + how);
                    return true;
                }
                // The script has not set itself up yet; its own button
                // appears when it has.
                note(command, "Better xCloud menu did not mount: " + status);
                return false;
            } else if (command === "bxClose") {
                note(command, closeBxMenu());
                return true;
            } else if (command === "quit") {
                // Ending the session properly is the site's own quit, inside
                // the guide. Closing the player only stops the picture; the
                // session stays open and the next launch resumes into it.
                expandHud();
                var quit = document.querySelector("a[class*=QuitGameButton], button[class*=QuitGameButton]");
                if (!quit) {
                    var guide = guideButton();
                    if (guide) { click(guide); }
                    quit = document.querySelector("a[class*=QuitGameButton], button[class*=QuitGameButton]");
                }
                target = quit;
                enable(target);
            } else if (command === "guide") {
                expandHud();
                target = guideButton();
                enable(target);
                if (!target) {
                    target = match([
                        "button[aria-label*=\"guide\" i]",
                        "button[class*=\"GuideButton\"]"
                    ], /xbox guide|open guide|guide menu|nexus/);
                }
            }

            if (target && click(target)) {
                note(command, "pressed " + describe(target));
                return true;
            }

            // A dead button with no explanation is what made this hard to
            // fix the first time. Report what the page is actually offering.
            var candidates = [];
            var all = document.querySelectorAll("button, [role=\"button\"], [title]");
            for (var i = 0; i < all.length && candidates.length < 8; i++) {
                if (!visible(all[i])) continue;
                var cls = (all[i].className || "").toString().slice(0, 30);
                candidates.push(describe(all[i]) + " ." + cls);
            }
            note(command, "no match; bx="
                 + (typeof SettingsDialog !== "undefined" ? "loaded" : "absent")
                 + "; visible controls: " + candidates.join(" | "));
            return false;
        };
    })();
    """#

    /// Captures the decoded video frame itself, at its own resolution.
    ///
    /// Snapshotting the web view returns what the phone is showing: the frame
    /// scaled down to a few hundred points, with the touch controls, the
    /// site's HUD and any overlay drawn on top. Reading the `<video>` element
    /// into a canvas returns the frame the decoder produced — 1920x1080 when
    /// that is what is being streamed — with nothing over it.
    ///
    /// WebRTC video does not taint a canvas, so the pixels can be read back.
    static let captureJS = #"""
    (function() {
        if (window.__gsCapture) return;

        function biggestVideo() {
            // The game is the video with a remote track on it. The site
            // shows trailers and pictures of its own, and the biggest one is
            // often one of those - a screenshot of an advert is not what the
            // player asked for.
            var videos = document.querySelectorAll("video");
            var live = null;
            var best = null;
            for (var i = 0; i < videos.length; i++) {
                var v = videos[i];
                if (!v.videoWidth || !v.videoHeight) continue;
                var tracks = 0;
                try {
                    var stream = v.srcObject;
                    if (stream && stream.getVideoTracks) tracks = stream.getVideoTracks().length;
                } catch (e) {}
                if (tracks > 0 && !live) live = v;
                if (!best || v.videoWidth * v.videoHeight > best.videoWidth * best.videoHeight) {
                    best = v;
                }
            }
            return live || best;
        }

        function grab(video) {
            var canvas = document.createElement("canvas");
            canvas.width = video.videoWidth;
            canvas.height = video.videoHeight;
            var context = canvas.getContext("2d", { alpha: false });
            context.imageSmoothingEnabled = false;
            context.drawImage(video, 0, 0, canvas.width, canvas.height);
            // PNG: the frame has already been through one lossy encoder on
            // the way here, and adding a second one for no reason would be
            // the only avoidable quality loss in the whole path.
            return {
                data: canvas.toDataURL("image/png"),
                width: canvas.width,
                height: canvas.height
            };
        }

        /// Collects several consecutive frames and makes one image out of
        /// them.
        ///
        /// The bitrate cannot be raised on demand -- the encoder is on the
        /// server and decides for itself -- but the picture is not equally
        /// bad in every frame. Two things are true of a heavily compressed
        /// stream, and both can be used:
        ///
        ///  * On a scene that is holding still, the encoder keeps refining
        ///    the same picture, and the quantisation noise it leaves is
        ///    different in each frame. Averaging several frames of the same
        ///    still scene cancels much of that noise and recovers real
        ///    detail. This is the only genuine quality gain available here.
        ///  * On a scene that is moving, averaging would smear it, so the
        ///    sharpest single frame is used instead. Frames right after a
        ///    keyframe carry far more detail than the ones between, and
        ///    sharpness is a good proxy for catching one.
        ///
        /// Which of the two applies is decided by measuring how much the
        /// frames actually differ, not by asking the user.
        function stack(video, frames) {
            var width = video.videoWidth;
            var height = video.videoHeight;
            if (!frames.length) return null;

            // Cheap motion measure on a coarse grid: full-resolution
            // comparison of several 1080p frames is far too slow here.
            var step = Math.max(1, Math.floor(width / 160)) * 4;
            var moved = 0;
            var first = frames[0];
            for (var f = 1; f < frames.length; f++) {
                var other = frames[f];
                var total = 0;
                var samples = 0;
                for (var i = 0; i < first.length; i += step) {
                    total += Math.abs(first[i] - other[i]);
                    samples++;
                }
                if (samples) moved = Math.max(moved, total / samples);
            }

            var canvas = document.createElement("canvas");
            canvas.width = width;
            canvas.height = height;
            var context = canvas.getContext("2d", { alpha: false });
            var output = context.createImageData(width, height);
            var out = output.data;

            // Roughly a tenth of a level of average movement. Above this the
            // scene is not still and averaging would ghost.
            if (moved > 2.5) {
                var sharpest = 0;
                var best = -1;
                for (var g = 0; g < frames.length; g++) {
                    var data = frames[g];
                    var energy = 0;
                    for (var p = 4; p < data.length - 4; p += step) {
                        var d = data[p] - data[p - 4];
                        energy += d * d;
                    }
                    if (energy > best) { best = energy; sharpest = g; }
                }
                out.set(frames[sharpest]);
                context.putImageData(output, 0, 0);
                return {
                    data: canvas.toDataURL("image/png"),
                    width: width,
                    height: height,
                    method: "sharpest of " + frames.length
                };
            }

            var count = frames.length;
            for (var q = 0; q < out.length; q += 4) {
                var r = 0, g2 = 0, b = 0;
                for (var k = 0; k < count; k++) {
                    var frame = frames[k];
                    r += frame[q];
                    g2 += frame[q + 1];
                    b += frame[q + 2];
                }
                out[q] = r / count;
                out[q + 1] = g2 / count;
                out[q + 2] = b / count;
                out[q + 3] = 255;
            }
            context.putImageData(output, 0, 0);
            return {
                data: canvas.toDataURL("image/png"),
                width: width,
                height: height,
                method: "averaged " + count + " still frames"
            };
        }

        /// Grabs `count` presented frames in a row, then stacks them.
        function captureStacked(video, count, resolve) {
            var reader = document.createElement("canvas");
            reader.width = video.videoWidth;
            reader.height = video.videoHeight;
            var context = reader.getContext("2d", { alpha: false, willReadFrequently: true });
            var frames = [];
            // A stalled stream never presents another frame, and without a
            // deadline the promise simply never settles: the screenshot
            // button would spin for the rest of the session. Whatever has
            // been collected by then is stacked instead.
            var settled = false;
            var deadline = Date.now() + 1500;

            function finish() {
                if (settled) return;
                settled = true;
                if (!frames.length) {
                    resolve({ error: "no frame was presented" });
                    return;
                }
                try {
                    resolve(stack(video, frames) || { error: "nothing was captured" });
                } catch (e) {
                    resolve({ error: String(e) });
                }
            }

            setTimeout(finish, 1800);

            function next() {
                if (settled) return;
                if (frames.length >= count || Date.now() > deadline) {
                    finish();
                    return;
                }
                try {
                    context.drawImage(video, 0, 0, reader.width, reader.height);
                    frames.push(context.getImageData(0, 0, reader.width, reader.height).data);
                } catch (e) {
                    settled = true;
                    resolve({ error: String(e) });
                    return;
                }
                if (typeof video.requestVideoFrameCallback === "function") {
                    video.requestVideoFrameCallback(next);
                } else {
                    setTimeout(next, 20);
                }
            }
            next();
        }

        /// Resolves with the next presented frame where possible, so the
        /// capture is a real frame rather than whatever the element happens
        /// to be holding between them.
        window.__gsCapture = function(options) {
            return new Promise(function(resolve) {
                var video = biggestVideo();
                if (!video) {
                    resolve({ error: "no video is playing" });
                    return;
                }

                var stackFrames = options && options.stack ? options.stack : 0;
                if (stackFrames > 1) {
                    captureStacked(video, Math.min(stackFrames, 8), resolve);
                    return;
                }

                function done() {
                    try {
                        resolve(grab(video));
                    } catch (e) {
                        resolve({ error: String(e) });
                    }
                }

                if (typeof video.requestVideoFrameCallback === "function") {
                    var settled = false;
                    video.requestVideoFrameCallback(function() {
                        if (settled) return;
                        settled = true;
                        done();
                    });
                    // Do not hang if the stream is paused or stalled.
                    setTimeout(function() {
                        if (settled) return;
                        settled = true;
                        done();
                    }, 250);
                } else {
                    done();
                }
            });
        };
    })();
    """#

    /// Presses the site's own Play button on a launch page.
    ///
    /// 1.x clicked anything labelled "play", "ok", "continue" or "start"
    /// anywhere on xbox.com every 600 ms for 45 seconds, which meant it pressed
    /// unrelated buttons on browse pages. This only runs on a launch URL, only
    /// matches the launch prompts exactly, stops as soon as video is playing,
    /// and gives up after a bounded number of attempts.
    /// Records the stream from the media the page is already receiving.
    ///
    /// Screen capture records the glass, so the app's own controls and the
    /// site's on-screen pad were burnt into every clip, and the only way
    /// around that was to hide them from the player as well. Recording the
    /// incoming media instead separates the two completely: the clip is the
    /// game and its sound, and everything drawn over it stays on screen for
    /// the person holding the phone.
    static let clipJS = #"""
    (function() {
        if (window.__gsClipReady) return;
        window.__gsClipReady = true;

        var recorder = null;

        function post(payload) {
            try { window.webkit.messageHandlers.gamestream.postMessage(payload); } catch (e) {}
        }

        /// What the peer connection handed the page, kept by the enhancement
        /// layer because it is the only place that sees the track arrive.
        function source() {
            // The game arrives as a video element carrying a remote track.
            // The element that has one is the game; the others on the page
            // are the site's own pictures and trailers, and recording one
            // of those would save a clip of an advert.
            var videos = document.querySelectorAll("video");
            for (var i = 0; i < videos.length; i++) {
                try {
                    var stream = videos[i].srcObject;
                    if (!videos[i].paused && stream && stream.getVideoTracks &&
                        stream.getVideoTracks().some(function(t) { return t.readyState === "live"; })) {
                        return stream;
                    }
                } catch (e) {}
            }
            // The remote stream the site handed over directly, if there is
            // one.
            try {
                var media = window.__gsMediaStream;
                if (media && media.getVideoTracks && media.getVideoTracks().some(function(t) { return t.readyState === "live"; })) {
                    return media;
                }
            } catch (e) {}
            return null;
        }

        /// Only MP4. A WebM clip cannot be added to Photos, so producing one
        /// would mean recording something nobody can keep.
        function container() {
            var candidates = ["video/mp4;codecs=avc1.42E01E,mp4a.40.2",
                              "video/mp4;codecs=avc1",
                              "video/mp4"];
            for (var i = 0; i < candidates.length; i++) {
                try {
                    if (window.MediaRecorder && MediaRecorder.isTypeSupported(candidates[i])) {
                        return candidates[i];
                    }
                } catch (e) {}
            }
            return null;
        }

        window.__gsClipAvailable = function() {
            return !!(window.MediaRecorder && container() && source());
        };

        window.__gsClipStart = function(bitrate, clipID) {
            if (recorder) return false;
            var media = source();
            var type = container();
            if (!media || !type) return false;
            try {
                recorder = new MediaRecorder(media, {
                    mimeType: type,
                    videoBitsPerSecond: bitrate || 8000000
                });
            } catch (e) {
                recorder = null;
                return false;
            }
            var current = recorder;
            var sequence = 0;
            current.ondataavailable = function(event) {
                if (!event.data || !event.data.size) return;
                // Numbered here rather than on the way out: turning a blob
                // into text is asynchronous and finishes out of order.
                var index = sequence++;
                var reader = new FileReader();
                reader.onloadend = function() {
                    var text = String(reader.result || "");
                    var comma = text.indexOf(",");
                    if (reader.error || comma < 0 || comma === text.length - 1) {
                        post({ type: "clipFailed", clipID: clipID, message: "Could not read the recorded video." });
                        return;
                    }
                    post({ type: "clipChunk", clipID: clipID, index: index, data: text.slice(comma + 1) });
                };
                try { reader.readAsDataURL(event.data); }
                catch (e) { post({ type: "clipFailed", clipID: clipID, message: "Could not read the recording." }); }
            };
            current.onstop = function() {
                if (recorder === current) recorder = null;
                post({ type: "clipEnd", clipID: clipID, count: sequence });
            };
            current.onerror = function() {
                if (recorder === current) recorder = null;
                post({ type: "clipFailed", clipID: clipID, message: "the page stopped recording" });
            };
            // A timeslice keeps the clip flowing out of the page rather than
            // piling up in its memory until the end, which is the difference
            // between a long clip and the app being reclaimed mid-recording.
            try { current.start(1000); }
            catch (e) { recorder = null; return false; }
            return true;
        };

        window.__gsClipStop = function() {
            if (!recorder) return false;
            var current = recorder;
            try {
                current.stop();
            } catch (e) {
                current.onerror();
                return false;
            }
            return true;
        };
    })();
    """#

    static let autoStartJS = #"""
    (function() {
        if (window.__gsAutoStart) return;
        window.__gsAutoStart = true;

        // Xbox does not label its cloud-play button "Play". On the product
        // page it renders "Play with cloud (with ads)" (and "Play with
        // cloud" when there are no ads), and on the player route the button
        // is plain "Play". Matching a fixed list of exact strings meant the
        // product page's button was never pressed at all, so the launch sat
        // on the product page until the watchdog gave up.
        var EXACT = ["play", "play now", "play with ads", "resume",
                     "continue playing"];
        // Only on a product page does a bare "Play" risk being the store's
        // own purchase call to action, so there the cloud wording is
        // required.
        var PREFIX = ["play with cloud", "start streaming", "play for free"];
        // After the cloud-play button is pressed, Xbox asks for a controller
        // before it will start the session: "Let's get ready - You'll need a
        // controller to play - Controller not detected - Connect controller |
        // Connect later". On a phone that has no controller paired, that
        // dialog is where the launch stops: the app kept pressing Play every
        // few seconds and nothing ever began. "Connect later" is the way past
        // it, and the session that follows is where the app's touch-control
        // bridge adds the on-screen controls.
        var GATE = ["connect later", "play without controller",
                    "continue without controller", "play without a controller",
                    "not now", "skip", "continue anyway", "remind me later"];
        var attempts = 0;
        var maxAttempts = 100;     // ~75 seconds at 750 ms
        // The route can change while the script waits (launch -> products),
        // and the budget used to be spent on the first route even when the
        // button only appeared on the second one.
        var lastHref = "";
        // A click is given time to have an effect. Without this the same
        // Play button was pressed again every 750 ms until the video started,
        // and a second press can cancel what the first one began.
        var clickedAt = 0;
        var clickCooldown = 4000;
        // Once the cloud-play button has been pressed the page is busy
        // starting a session; pressing it again every few seconds did
        // nothing but spam the log and occasionally cancel the session that
        // the first press had begun.
        var playPressedAt = 0;
        var playCooldown = 30000;
        var gatePressedAt = 0;
        var gateCooldown = 6000;
        // The labels that were on the page when nothing matched, so the same
        // set is not reported on every poll.
        var lastMiss = "";

        function matches(text, onProductPage) {
            if (!text) return false;
            if (EXACT.indexOf(text) !== -1) {
                if (!onProductPage || text !== "play") return true;
            }
            for (var i = 0; i < PREFIX.length; i++) {
                if (text.indexOf(PREFIX[i]) === 0) return true;
            }
            return false;
        }

        function actionable(button) {
            if (button.disabled || button.hidden || button.getAttribute("aria-disabled") === "true") return false;
            if (button.closest('[inert], [aria-hidden="true"]')) return false;
            var rect = button.getBoundingClientRect();
            var style = getComputedStyle(button);
            return rect.width > 0 && rect.height > 0 && style.visibility !== "hidden"
                && style.display !== "none" && style.pointerEvents !== "none";
        }

        function isGate(text, node) {
            if (!text) return false;
            text = text.toLowerCase();
            if (GATE.indexOf(text) !== -1) {
                if (text.indexOf("controller") !== -1 || text === "connect later") return true;
                var dialog = node.closest('[role="dialog"], [class*="Dialog"], [class*="dialog"]');
                return !!(dialog && /controller|gamepad|fullscreen/i.test(dialog.innerText || ""));
            }
            // "Connect later" can arrive with a longer sentence around it.
            return text.indexOf("connect later") !== -1
                || text.indexOf("without a controller") !== -1
                || text.indexOf("without controller") !== -1;
        }

        /// Better xCloud asks whether the game should launch fullscreen and
        /// puts a "Continue anyway" button on its dialog. Left alone it sits
        /// over the game with the question still open.
        function dismissFullscreenPrompt() {
            var dialogs = document.querySelectorAll('[role="dialog"], [class*="Dialog"], [class*="dialog"]');
            for (var i = 0; i < dialogs.length; i++) {
                var dialog = dialogs[i];
                var text = (dialog.innerText || "").toLowerCase();
                if (text.indexOf("fullscreen") === -1) continue;
                var buttons = dialog.querySelectorAll('button, [role="button"]');
                for (var j = 0; j < buttons.length; j++) {
                    var label = (buttons[j].innerText || buttons[j].textContent ||
                                 buttons[j].getAttribute("aria-label") || "").trim().toLowerCase();
                    if (label !== "continue anyway" || !actionable(buttons[j])) continue;
                    buttons[j].click();
                    try {
                        window.webkit.messageHandlers.gamestream.postMessage({
                            type: "autoStart", label: label
                        });
                    } catch (e) {}
                    return true;
                }
            }
            return false;
        }

        var timer = setInterval(function() {
            try {
                if (location.hostname !== "www.xbox.com" && location.hostname !== "play.xbox.com") return;
                var href = (location.pathname || "").toLowerCase();
                var onProductPage = (location.hostname === "play.xbox.com" && /\/games\//.test(href)) || /\/(?:products|play\/games)\//.test(href);
                if (!/\/(?:play\/launch|stream)\//.test(href) && !onProductPage) return;
                if (href !== lastHref) { lastHref = href; attempts = 0; }
                attempts++;
                if (attempts > maxAttempts) { clearInterval(timer); return; }

                if (window.__gsGamePlaying) {
                    clearInterval(timer);
                    return;
                }
                var nodes = document.querySelectorAll('button, [role="button"]');

                // A dialog that is only asking a question is dealt with
                // before anything else, so it does not sit over the game.
                if (dismissFullscreenPrompt()) return;

                // The controller gate comes first: while it is up, the page
                // is waiting for an answer and not for another Play press.
                if (Date.now() - gatePressedAt >= gateCooldown) {
                    for (var g = 0; g < nodes.length; g++) {
                        var gateNode = nodes[g];
                        if (!actionable(gateNode)) continue;
                        var gateText = (gateNode.innerText || gateNode.textContent ||
                                        gateNode.getAttribute("aria-label") || "").trim().toLowerCase();
                        if (!isGate(gateText, gateNode)) continue;
                        gateNode.click();
                        gatePressedAt = Date.now();
                        try {
                            window.webkit.messageHandlers.gamestream.postMessage({
                                type: "autoStart", label: gateText
                            });
                        } catch (e) {}
                        return;
                    }
                }

                if (Date.now() - clickedAt < clickCooldown) return;
                if (Date.now() - playPressedAt < playCooldown) return;

                for (var j = 0; j < nodes.length; j++) {
                    var node = nodes[j];
                    if (!actionable(node)) continue;
                    var text = (node.innerText || node.textContent ||
                                node.getAttribute("aria-label") || "").trim().toLowerCase();
                    if (!text) continue;
                    if (!matches(text, onProductPage) &&
                        !matches((node.getAttribute("aria-label") || "").trim().toLowerCase(), onProductPage)) continue;
                    node.click();
                    clickedAt = Date.now();
                    playPressedAt = Date.now();
                    try {
                        window.webkit.messageHandlers.gamestream.postMessage({
                            type: "autoStart", label: text
                        });
                    } catch (e) {}
                    return;
                }

                // No button matched. Say what was actually on the page, or
                // "nothing matched" looks exactly like "nothing was there".
                var seen = [];
                for (var k = 0; k < nodes.length && seen.length < 12; k++) {
                    var label = (nodes[k].innerText || nodes[k].textContent ||
                                 nodes[k].getAttribute("aria-label") || "").trim();
                    if (!label || label.length > 60) continue;
                    var rect = nodes[k].getBoundingClientRect();
                    if (rect.width <= 0 || rect.height <= 0) continue;
                    seen.push(label);
                }
                if (seen.length > 0) {
                    var signature = seen.join("|");
                    if (signature !== lastMiss) {
                        lastMiss = signature;
                        try {
                            window.webkit.messageHandlers.gamestream.postMessage({
                                type: "autoStartMiss", labels: seen.join(" | ")
                            });
                        } catch (e) {}
                    }
                }
            } catch (e) {}
        }, 750);
    })();
    """#

    // MARK: - Touch input

    /// Gives the page a gamepad it can see.
    ///
    /// WKWebView never exposes an attached controller to a web page:
    /// `navigator.getGamepads()` is empty no matter what is paired. Xbox's
    /// cloud client asks the page for a controller before it starts a
    /// session and keeps asking while one is missing - the "Let's get ready"
    /// dialog, then a "Controller not detected" chip for the whole session.
    ///
    /// The page is given one gamepad, and it mirrors the real controller: it
    /// appears when a controller is attached and disappears when it is not,
    /// so the page is never told about a controller the player does not have,
    /// and the game receives the buttons and sticks they press. The pad's
    /// vibration actuator is part of the same object, which is how the
    /// game's rumble requests reach the controller.
    static let gamepadBridgeJS = #"""
    (function() {
        if (window.__gsGamepadBridge) return;
        window.__gsGamepadBridge = true;

        var state = { connected: false, axes: [0, 0, 0, 0], buttons: [], values: [] };

        function post(payload) {
            try {
                window.webkit.messageHandlers.gamestream.postMessage(payload);
            } catch (e) {}
        }

        function makePad() {
            var buttons = [];
            for (var i = 0; i < 17; i++) {
                var analog = (i === 6 || i === 7);   // the two triggers
                var value = state.values && state.values.length > i
                    ? Number(state.values[i]) || 0
                    : 0;
                var pressed;
                if (analog) {
                    // A trigger is analog: how far it is pulled is the
                    // value, and it is pressed when it has been pulled at
                    // all. Forcing the value to one turned every pull into
                    // a full pull.
                    pressed = value > 0.1;
                } else {
                    pressed = !!state.buttons[i];
                    value = pressed ? 1 : 0;
                }
                buttons.push({
                    pressed: pressed,
                    touched: pressed,
                    value: value
                });
            }
            return {
                id: "Xbox Wireless Controller (STANDARD GAMEPAD Vendor: 045e Product: 02fd)",
                // Slot 1, not slot 0. Better xCloud puts its own virtual pad
                // - the one it uses for mouse and keyboard - in slot 0 and
                // overwrites whatever is there, so the real controller would
                // have been hidden behind it.
                index: 1,
                connected: !!state.connected,
                mapping: "standard",
                timestamp: performance.now(),
                axes: state.axes.slice(0, 4),
                buttons: buttons,
                vibrationActuator: {
                    type: "dual-rumble",
                    playEffect: function(type, params) {
                        var p = params || {};
                        post({
                            type: "rumble",
                            left: Number(p.strongMagnitude) || 0,
                            right: Number(p.weakMagnitude) || 0,
                            leftTrigger: 0,
                            rightTrigger: 0,
                            durationMs: Number(p.duration) || 0
                        });
                        return Promise.resolve("complete");
                    },
                    reset: function() {
                        post({ type: "rumble", left: 0, right: 0,
                               leftTrigger: 0, rightTrigger: 0, durationMs: 0 });
                        return Promise.resolve("complete");
                    }
                }
            };
        }

        // Xbox polls even when a stick is resting. Reuse the immutable
        // input snapshot until the next native update, with a fresh slot
        // array for Better xCloud to populate. Timestamp means last change.
        var currentPad = null;
        function pads() {
            return [null, currentPad];
        }

        try {
            Object.defineProperty(navigator, "getGamepads", {
                value: pads, writable: true,
                configurable: true
            });
        } catch (e) {
            navigator.getGamepads = pads;
        }

        window.__gsGamepad = function(next) {
            try {
                var was = state.connected;
                if (next && typeof next.connected === "boolean") state.connected = next.connected;
                if (next && next.axes) state.axes = next.axes;
                if (next && next.buttons) state.buttons = next.buttons;
                if (next && next.values) state.values = next.values;
                currentPad = state.connected ? makePad() : null;
                if (was !== state.connected) {
                    var type = state.connected ? "gamepadconnected" : "gamepaddisconnected";
                    var pad = currentPad || makePad();
                    var event;
                    try {
                        event = new GamepadEvent(type, { gamepad: pad });
                    } catch (e) {
                        // WebKit expects a native Gamepad in GamepadEventInit.
                        event = new Event(type);
                        Object.defineProperty(event, "gamepad", { value: pad });
                    }
                    window.dispatchEvent(event);
                }
            } catch (e) {}
            return true;
        };
        // Reconnect creates a new document, but native input deduplication
        // survives the reload. Ask for the current pad even if it is idle.
        post({ type: "gamepadBridgeReady" });
    })();
    """#

    /// Reports what the page believes about itself and what it is offering.
    ///
    /// The cloud-play gate is decided by the site's own JavaScript, and it
    /// looks at things a log of navigation kinds cannot show: whether the
    /// page thinks it is a standalone installed app, what user agent and
    /// touch capabilities it sees, and which buttons it has actually
    /// rendered. Without those, a launch that stops on the product page is
    /// indistinguishable from a launch that is merely slow.
    static let pageSignalsJS = #"""
    (function() {
        if (window.__gsPageSignals) return;
        window.__gsPageSignals = true;

        var lastSignature = "";

        function text(node) {
            return ((node.innerText || node.textContent || "") + "").trim();
        }

        function buttons() {
            var out = [];
            var nodes = document.querySelectorAll('button, [role="button"], a[href*="/play/"], a[href*="/stream/"]');
            for (var i = 0; i < nodes.length && out.length < 12; i++) {
                var label = text(nodes[i]);
                if (!label || label.length > 60) continue;
                var rect = nodes[i].getBoundingClientRect();
                var visible = rect.width > 0 && rect.height > 0;
                if (!visible) continue;
                out.push(label);
            }
            return out;
        }

        function dialogs() {
            var out = [];
            var nodes = document.querySelectorAll('[role="dialog"], [role="alert"], [class*="ErrorScreen"], [class*="error-screen"]');
            for (var i = 0; i < nodes.length && out.length < 4; i++) {
                var label = text(nodes[i]);
                if (!label || label.length < 4 || label.length > 240) continue;
                out.push(label);
            }
            return out;
        }

        function report() {
            try {
                var href = location.href || "";
                // Button labels and dialog text are launch diagnostics.
                // Reading innerText and bounding boxes forces layout during
                // play. Error and connection monitoring run independently.
                var playing = !!window.__gsGamePlaying;
                if (document.hidden || (playing && (!window.__arcveilBx || window.__arcveilBx.observing))) return;
                var labels = playing ? [] : buttons();
                var dialog = playing ? [] : dialogs();
                var standalone = false;
                try { standalone = navigator.standalone === true; } catch (e) {}
                var displayMode = false;
                try { displayMode = matchMedia("(display-mode: standalone)").matches; } catch (e) {}
                var serviceWorker = false;
                try { serviceWorker = !!navigator.serviceWorker; } catch (e) {}
                var touchPoints = 0;
                try { touchPoints = navigator.maxTouchPoints || 0; } catch (e) {}
                var platform = "";
                try { platform = navigator.platform || ""; } catch (e) {}
                var ua = "";
                try { ua = navigator.userAgent || ""; } catch (e) {}
                // Whether Better xCloud managed to set itself up. Its menu
                // depends on the export it publishes, and when that was
                // missing the menu simply did nothing.
                var bx = "no";
                try {
                    if (window.__arcveilBx) bx = window.__arcveilBx.status();
                    else if (window.__gsCommand) bx = window.__gsCommand("bxStatus");
                    else if (typeof window.BX_EXPOSED !== "undefined") bx = "exported";
                    else if (typeof SettingsDialog !== "undefined") bx = "dialog only";
                } catch (e) {}
                // The cloud region is deliberately NOT looked for here.
                // The page's storage holds no streaming host: the only
                // xboxlive.com addresses in it are the artwork CDN and the
                // account-enrolment service, and timing either of them says
                // nothing about the stream. The media itself comes over a
                // relay that cannot be timed with an HTTP request at all.
                // What can be timed is the origin the session is negotiated
                // over, which is play.xbox.com.
                var region = "";
                var bxVisible = false;
                try { bxVisible = !!(window.__arcveilBx && window.__arcveilBx.visible()); } catch (_) {}
                var signature = href + "|" + labels.join("|") + "|" + dialog.join("|")
                    + "|" + standalone + displayMode + serviceWorker + bx + "|" + bxVisible;
                if (signature === lastSignature) return;
                lastSignature = signature;
                window.webkit.messageHandlers.gamestream.postMessage({
                    type: "pageSignals",
                    href: href,
                    standalone: standalone,
                    displayMode: displayMode,
                    serviceWorker: serviceWorker,
                    touchPoints: touchPoints,
                    platform: platform,
                    userAgent: ua,
                    bx: bx,
                    bxVisible: bxVisible,
                    bxGeneration: window.__arcveilBxGeneration,
                    region: region,
                    buttons: labels,
                    dialogs: dialog
                });
            } catch (e) {}
        }

        report();
        setInterval(report, 2000);
    })();
    """#

    /// Applies the player's touch and decoding choices where this web client
    /// reads them: clientStreamingConfigOverrides in the /configuration answer.
    /// Session request bodies are passed through unchanged. Existing override
    /// sections are edited in place; missing sections are never invented.
    static let touchInputJS = #"""
    (function() {
        if (window.__gsTouchInput || window.__arcveilModern) return;
        window.__gsTouchInput = true;

        var MAX_TOUCH_POINTS = 10;
        var reported = "";

        function post(state, detail) {
            var summary = state + "|" + (detail || "");
            if (summary === reported) return;
            reported = summary;
            try {
                window.webkit.messageHandlers.gamestream.postMessage({
                    type: "touchInput", state: state, detail: detail || ""
                });
            } catch (e) {}
        }

        function urlOf(input) {
            try {
                if (!input) return "";
                if (typeof input === "string") return input;
                if (typeof input.url === "string") return input.url;
                if (typeof input.href === "string") return input.href;
            } catch (e) {}
            return "";
        }

        function isConfigurationRequest(url) {
            return /\/configuration(?:[?#]|$)/i.test(String(url || ""));
        }

        function setValue(node, key, value) {
            if (node[key] === value) return false;
            node[key] = value;
            return true;
        }

        // Only edit configurations that the service actually supplied. In
        // particular, do not create clientStreamingConfigOverrides, or one of
        // its video/input/audio children, when the answer does not contain it.
        function applyOverrides(answer) {
            if (!answer || typeof answer !== "object" || Array.isArray(answer)) {
                return { changed: false, reason: "the /configuration answer is not an object" };
            }
            var overrides = answer.clientStreamingConfigOverrides;
            var encoded = typeof overrides === "string";
            if (encoded) {
                try { overrides = JSON.parse(overrides); }
                catch (_) { return {changed: false, reason: "invalid configuration text"}; }
            }
            if (!overrides || typeof overrides !== "object" || Array.isArray(overrides)) {
                return { changed: false, reason: "no clientStreamingConfigOverrides in the /configuration answer" };
            }

            var changed = false;
            var present = [];
            var video = overrides.videoConfiguration;
            if (video && typeof video === "object" && !Array.isArray(video)) {
                present.push("videoConfiguration");
                if (window.__gsPreferHEVC) {
                    if (setValue(video, "enableHevc", true)) changed = true;
                    if (setValue(video, "useSoftwareRendering", false)) changed = true;
                    if (setValue(video, "decoderType", 4)) changed = true;
                }
            }

            var input = overrides.inputConfiguration;
            if (input && typeof input === "object" && !Array.isArray(input)) {
                present.push("inputConfiguration");
                if (window.__gsGamepadBridge && setValue(input, "offloadGamepadInputToWorker", false)) changed = true;
                if (window.__gsWantTouch) {
                    if (setValue(input, "enableTouchInput", true)) changed = true;
                    if (setValue(input, "maxTouchPoints", MAX_TOUCH_POINTS)) changed = true;
                }
            }

            var audio = overrides.audioConfiguration;
            if (audio && typeof audio === "object" && !Array.isArray(audio)) {
                present.push("audioConfiguration");
                if (setValue(audio, "useHardwareAudioDecoding", true)) changed = true;
            }

            if (present.length === 0) {
                return { changed: false, reason: "clientStreamingConfigOverrides has no video, input or audio configuration" };
            }
            if (encoded && changed) answer.clientStreamingConfigOverrides = JSON.stringify(overrides);
            return { changed: changed, reason: "existing " + present.join(", ") };
        }

        function rewriteConfigurationResponse(body, url) {
            if (typeof body !== "string" || body.length === 0) return null;
            var answer;
            try { answer = JSON.parse(body); } catch (e) {
                post("configuration unchanged", "could not parse the /configuration answer " + url);
                return null;
            }
            var result = applyOverrides(answer);
            if (!result.changed) {
                post("configuration unchanged", result.reason + " - " + url);
                return null;
            }
            post("configuration changed", "changed /configuration answer " + url
                 + " (" + result.reason + ")");
            return JSON.stringify(answer);
        }

        var nativeFetch = window.fetch;
        if (typeof nativeFetch === "function") {
            window.fetch = function(input, init) {
                var target = urlOf(input);
                if (!isConfigurationRequest(target)) {
                    // Session requests pass through byte-for-byte. Their body
                    // is not where this web client accepts these overrides.
                    return nativeFetch.call(window, input, init);
                }
                try {
                    return nativeFetch.call(window, input, init).then(function(response) {
                        if (!response || response.ok === false || typeof response.clone !== "function") {
                            return response;
                        }
                        var copy = response.clone();
                        if (!copy || typeof copy.text !== "function") return response;
                        return copy.text().then(function(body) {
                            var replacement = rewriteConfigurationResponse(body, target);
                            if (replacement === null) return response;
                            return new Response(replacement, {
                                status: response.status,
                                statusText: response.statusText,
                                headers: response.headers
                            });
                        }).catch(function() { return response; });
                    });
                } catch (e) {
                    return nativeFetch.call(window, input, init);
                }
            };
        }

        setTimeout(function() {
            if (reported === "") {
                post("not offered", "no /configuration answer supplied clientStreamingConfigOverrides");
            }
        }, 30000);
    })();
    """#

    // WKUserScript does not honor userscript metadata.
    // Install page hooks before the Xbox app is evaluated. UI creation waits
    // for the user or site hydration, so the initial empty document is safe.
    static func playBootstrap(_ source: String, preferences: String, generation: Int) -> String {
        #"""
        (function() {
            "use strict";
            if (window.top !== window || location.origin !== "https://play.xbox.com" || window.__arcveilModern) return;
            window.__arcveilBxGeneration = \#(generation);
            window.__arcveilBxAllowed = true;
            window.__arcveilModern = true;
            \#(preferences)
            try {
                let arcveilStyled = false;
                window.BX_FLAGS = {Debug:false, CheckForUpdate:false};
                \#(source)
                startPlayXbox();
                window.__arcveilBxDialog = function() {
                    addCss();
                    return SettingsDialog.getInstance();
                };
                window.__arcveilPicture = function(c) {
                    const values = {
                        "video.processing.sharpness": c.enabled ? c.sharpness : 0,
                        "video.saturation": c.enabled ? c.saturation : 100,
                        "video.contrast": c.enabled ? c.contrast : 100,
                        "video.brightness": c.enabled ? c.brightness : 100
                    };
                    for (const [k,v] of Object.entries(values)) if (Number.isFinite(v)) setStreamPref(k,v);
                    updateVideoPlayer();
                };
                window.__gsBxInstalled = window.__gsBxBootCompleted = true;
            } catch (error) {
                window.__arcveilModern = false;
                window.__gsBxBootFailed = true;
                console.warn("Better xCloud could not initialize", error.name);
            }
        })();
        """#
    }

    static let betterXCloudScopeJS = #"""
    "use strict";
    window.__arcveilBxAllowed = (function() {
        if (location.protocol !== "https:" || location.hostname !== "www.xbox.com") return false;
        var path = location.pathname || "";
        if (/^\/[a-z]{2,3}(?:-[a-z0-9]{2,8}){1,2}\/play(?:\/|$)/i.test(path)) return true;
        return /^\/[a-z]{2,3}(?:-[a-z0-9]{2,8}){1,2}\/auth\/msa\/?$/i.test(path) &&
            /(?:^|[?&])loggedIn(?:[=&]|$)/i.test(location.search || "");
    })();
    """#

    // Keep upstream declarations at document start. Delay only main() if
    // WebKit has not created the root that the stylesheet and UI require.
    static func legacyBootstrap(_ source: String) -> String? {
        let original = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let entry = "main();"
        guard original.hasSuffix(entry) else { return nil }
        return betterXCloudBootstrapPrefixJS + "\n" + original.dropLast(entry.count)
            + "\n" + betterXCloudBootstrapSuffixJS
    }

    static let betterXCloudBootstrapPrefixJS = #"""
    "use strict";
    if (!window.__arcveilBxAllowed) throw new Error("Better xCloud: skipped unsupported page");
    window.__gsBxInstalled = true;
    """#

    static let betterXCloudBootstrapSuffixJS = #"""
    ;(function() {
        function start() {
            if (!document.documentElement || window.__gsBxBootStarted) return;
            window.__gsBxBootStarted = true;
            try {
                main();
                // WebKit does not guarantee a later WKUserScript can resolve
                // a lexical class created in this evaluation. Keep its binding.
                window.__arcveilBxDialog = function() { return SettingsDialog.getInstance(); };
                window.__gsBxBootCompleted = true;
            } catch (error) {
                window.__gsBxBootFailed = true;
            }
        }
        if (document.documentElement) { start(); return; }
        var observer = new MutationObserver(function() {
            if (!document.documentElement) return;
            observer.disconnect();
            start();
        });
        observer.observe(document, {childList: true});
        document.addEventListener("DOMContentLoaded", function() {
            observer.disconnect();
            start();
        }, {once: true});
    })();
    """#

    static let arcveilBxBridgeJS = #"""
    (function() {
        if (window.__arcveilBx) return;
        function dialogNode() {
            var node = document.querySelector(".bx-navigation-dialog:not(.bx-gone)");
            // In 6.7.13 the navigation wrapper measures 0 × 0. Its fixed
            // settings panel owns the visible, interactive rectangle.
            if (!node || node.getAttribute("aria-hidden") === "true") return null;
            var panel = node.querySelector(".bx-settings-dialog");
            return panel && panel.querySelector(".bx-settings-tabs") ? panel : null;
        }
        function visible() {
            var node = dialogNode();
            if (!node || node.getAttribute("aria-hidden") === "true") return false;
            var style = window.getComputedStyle(node);
            var rect = node.getBoundingClientRect();
            return style.display !== "none" && style.visibility !== "hidden" &&
                style.visibility !== "collapse" && parseFloat(style.opacity || "1") > 0.01 &&
                rect.width > 8 && rect.height > 8 && rect.bottom > 0 && rect.right > 0 &&
                rect.left < window.innerWidth && rect.top < window.innerHeight;
        }
        function instance() {
            try {
                if (window.__arcveilBxDialog) return window.__arcveilBxDialog();
                if (typeof SettingsDialog !== "undefined" && SettingsDialog.getInstance)
                    return SettingsDialog.getInstance();
            } catch (_) {}
            return null;
        }
        function opener() {
            var button = document.querySelector(".bx-header-settings-button");
            return button && !button.disabled ? button : null;
        }
        function status() {
            if (!window.__arcveilModern && (location.hostname !== "www.xbox.com" ||
                !/^\/(?:[a-z]{2,3}(?:-[a-z0-9]{2,8}){1,2}\/)?play(?:\/|$)/i.test(location.pathname)))
                return "unsupported-site";
            if (!window.__gsBxInstalled) return "missing-script";
            if (window.__gsBxBootFailed || document.querySelector(".bx-reload-overlay")) return "startup-failed";
            // The injection marker alone is not proof the upstream main()
            // completed. Do not call a partially initialized dialog class.
            if (!window.__gsBxBootCompleted)
                return document.readyState === "loading" ? "initializing" : "startup-failed";
            if (typeof window.__arcveilBxDialog === "function" ||
                (typeof SettingsDialog !== "undefined" && typeof SettingsDialog.getInstance === "function") || opener()) return "ready";
            return "initializing";
        }
        function delay() { return new Promise(function(resolve) { setTimeout(resolve, 100); }); }
        async function waitVisible(wanted, count) {
            for (var i = 0; i <= count; i++) {
                if (wanted) {
                    var node = dialogNode();
                    if (node) {
                        node.style.setProperty("max-height", "100dvh", "important");
                        node.style.setProperty("max-width", "100vw", "important");
                    }
                }
                if (visible() === wanted) return true;
                if (i < count) await delay();
            }
            return false;
        }
        async function toggle() {
            var initial = status();
            if (initial === "unsupported-site" || initial === "startup-failed" || initial === "missing-script") return initial;
            if (visible()) {
                var dialog = instance();
                try { if (dialog && dialog.hide) dialog.hide(); } catch (_) {}
                if (await waitVisible(false, 8)) return "closed";
                try {
                    if (window.BX_EXPOSED && window.BX_EXPOSED.backButtonPressed)
                        window.BX_EXPOSED.backButtonPressed();
                } catch (_) {}
                return await waitVisible(false, 8) ? "closed" : "still-open";
            }
            for (var j = 0; j < 20 && status() === "initializing"; j++) await delay();
            if (status() !== "ready") return status();
            var api = instance();
            if (api && api.show) {
                try { if (api.focusTab) api.focusTab("stream"); } catch (_) {}
                try { api.show(); } catch (_) {}
                if (await waitVisible(true, 20)) return "opened";
            }
            // The upstream header control invokes the actual settings API.
            // Try it even when the direct call returned without mounting.
            if (!dialogNode()) {
                var button = opener();
                try { if (button) button.click(); } catch (_) {}
                if (await waitVisible(true, 20)) return "opened";
            }
            return "menu-not-mounted";
        }
        var api = window.__arcveilBx = { status: status, visible: visible, toggle: toggle };
        // The settings panel, its remapping dialogs and the close button share
        // one navigation container. Follow its lifetime, not the video frame rate.
        if (window.__gsBxBootCompleted && typeof MutationObserver !== "undefined" && document.documentElement) {
            var last = false;
            var notify = function(container) {
                var shown = !container.classList.contains("bx-gone") &&
                    container.getAttribute("aria-hidden") !== "true" && !!container.firstElementChild;
                if (last === shown) return;
                last = shown;
                try {
                    window.webkit.messageHandlers.gamestream.postMessage({
                        type:"bxVisibility", bxGeneration:window.__arcveilBxGeneration, bxVisible:shown
                    });
                } catch (_) {}
            };
            var root = new MutationObserver(bind);
            function bind() {
                var container = document.querySelector(".bx-navigation-dialog");
                if (!container) return;
                root.disconnect();
                new MutationObserver(function() { notify(container); }).observe(container, {
                    childList:true, attributes:true, attributeFilter:["class","aria-hidden"]
                });
                notify(container);
            }
            root.observe(document.documentElement, {childList:true});
            bind();
            api.observing = true;
        }
    })();
    """#

    // MARK: - Better xCloud preferences

    /// Encode actual upstream types, not strings containing "false" or "0".
    static func betterXCloudPrefsJS(global: [String: Any],
                                    stream: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: ["global": global, "stream": stream], options: [.sortedKeys]),
              let json = String(data: data, encoding: .utf8) else { return "" }
        return "window.__arcveilBxPreferences = \(json);\n" + betterXCloudPreferenceWriterJS
    }

    static let betterXCloudPreferenceWriterJS = #"""
    (function() {
        if (!window.__arcveilBxAllowed) return;
        var prefs = window.__arcveilBxPreferences || {};
        function write(storageKey, updates) {
            var data = {};
            try {
                var parsed = JSON.parse(localStorage.getItem(storageKey) || "{}");
                if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) data = parsed;
            } catch (_) {}
            // Seed once. A reconnect must not undo changes made inside Better xCloud.
            var seed = storageKey + ".ArcveilSeed";
            var previous = {};
            if (window.__arcveilModern) {
                try { previous = JSON.parse(localStorage.getItem(seed) || "{}") || {}; } catch (_) {}
            }
            Object.keys(updates || {}).forEach(function(key) {
                if (window.__arcveilModern && key in data &&
                    (!(key in previous) || previous[key] === updates[key])) return;
                if (key !== "__proto__" && key !== "constructor" && key !== "prototype")
                    data[key] = updates[key];
            });
            localStorage.setItem(storageKey, JSON.stringify(data));
            if (window.__arcveilModern) localStorage.setItem(seed, JSON.stringify(updates || {}));
        }
        try {
            write("BetterXcloud", prefs.global);
            write("BetterXcloud.Stream", prefs.stream);
        } catch (_) {}
    })();
    """#

    static let betterXCloudPurgeOnceJS = #"""
    (function() {
        var token = window.__arcveilBxPurgeToken;
        if (!window.__arcveilBxAllowed || typeof token !== "string" || !token) return;
        var marker = "Arcveil.BetterXCloud.PurgeToken";
        try {
            if (localStorage.getItem(marker) !== token) {
                for (var i = localStorage.length - 1; i >= 0; i--) {
                    var key = localStorage.key(i);
                    if (key && key.indexOf("BetterXcloud") === 0) localStorage.removeItem(key);
                }
                localStorage.setItem(marker, token);
            }
            window.webkit.messageHandlers.gamestream.postMessage({ type: "bxPurgeComplete", token: token });
        } catch (_) {
            // No acknowledgment on failure: retain the request for retry.
        }
    })();
    """#
}
