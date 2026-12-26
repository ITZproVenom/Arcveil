import Foundation
#if canImport(WebKit)
import WebKit
#endif

/// Runs only on the verified Xbox origin in the isolated login context.
enum WebScripts {
    #if canImport(WebKit)
    /// Supply a completion handler explicitly. The overload with an omitted
    /// handler can otherwise return Void and silently discard Xbox's reply.
    @MainActor
    static func loginReport(in view: WKWebView, body: String) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            view.callAsyncJavaScript(body, arguments: [:], in: nil, in: .defaultClient) { response in
                switch response {
                case .success(let value):
                    guard let text = value as? String else {
                        continuation.resume(throwing: NativeAuthError.response)
                        return
                    }
                    continuation.resume(returning: text)
                case .failure(let error):
                    continuation.resume(throwing: error)
                }
            }
        }
    }
    #endif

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
            out.error = "Storage unavailable";
        }

        if (out.signedIn && !out.error && typeof finishXboxLogin === "function") {
            return finishXboxLogin(grant, out);
        }
        return JSON.stringify(out);
    })();
    """#

    // Keep the async result in a local variable. A line break after a
    // JavaScript return statement can otherwise become an empty result.
    static let loginBody = finishLoginJS + "\nconst result = await " + authProbeJS + "\nreturn result;"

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
}
