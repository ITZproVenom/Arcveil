import Foundation
import CryptoKit

private func betterXCloudSHA256(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

/// Downloads and caches the Better xCloud userscript.
///
/// The script is only ever installed as a `WKUserScript` at document start.
/// 1.x also re-ran the whole script with `evaluateJavaScript` after every
/// navigation, so the page ended up with the script applied twice and two sets
/// of event handlers and menus.
actor BetterXCloud {
    static let shared = BetterXCloud()

    // MIT port of Better xCloud for play.xbox.com. Reproduce from the pinned
    // asset with scripts/prepare_bx_play.py. Never download executable updates.
    private static let playDigest = "91c6e335f02fdd0b6c55388c20538c18754ceaedd30f2d22c4dacfb196666056"
    static let playScript: String? = {
        guard let url = Bundle.main.url(forResource: "BetterXCloud-Play", withExtension: "txt"),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              betterXCloudSHA256(data) == playDigest else { return nil }
        return String(data: data, encoding: .utf8)
    }()

    /// This is deliberately pinned: the userscript executes inside the signed-in
    /// Xbox origin. Update the version and both digests only after reviewing a
    /// new upstream release; changing the pin requires a GameStream app release.
    private static let pinnedVersion = "6.7.13"
    private static let pinnedScriptSHA256 = "2293b470bae29cd099162e5a28d77fbd532bf75bea9930e7eb5417ff5714db94"
    private static let sourceURL = URL(
        string: "https://github.com/redphx/better-xcloud/releases/download/v6.7.13/better-xcloud.user.js"
    )!
    private static let scriptKey = "betterXCloud.script"
    private static let fetchedKey = "betterXCloud.fetchedAt"
    private static let versionKey = "betterXCloud.version"
    private static let maxAge: TimeInterval = 86_400

    /// Everything Better xCloud keeps in the page's localStorage. A reinstall
    /// that leaves these behind is not a reinstall: its cached patch bundle
    /// and its settings outlive the script that wrote them, and a stale patch
    /// cache against a newer page is exactly how its buttons stop responding.
    static let storageKeys = [
        "BetterXcloud",
        "BetterXcloud.Stream",
        "BetterXcloud.Locale",
        "BetterXcloud.Locale.Translations",
        "BetterXcloud.UserAgent",
        "BetterXcloud.Patches.Cache",
        "BetterXcloud.Patches.Cache.Signature",
        "BetterXcloud.GhPages.CommitHash",
        "BetterXcloud.GhPages.CustomTouchLayouts",
        "BetterXcloud.GhPages.ForceNativeMkb",
        "BetterXcloud.GhPages.LocalCoOp"
    ]

    /// Clears that storage inside the page, including any key the script adds
    /// later that keeps to its own prefix.
    static let purgeJS: String = {
        let list = storageKeys.map { "\"\($0)\"" }.joined(separator: ", ")
        return """
        (function() {
            var removed = [];
            try {
                var known = [\(list)];
                for (var i = 0; i < known.length; i++) {
                    if (localStorage.getItem(known[i]) !== null) {
                        localStorage.removeItem(known[i]);
                        removed.push(known[i]);
                    }
                }
                for (var j = localStorage.length - 1; j >= 0; j--) {
                    var key = localStorage.key(j);
                    if (key && key.indexOf("BetterXcloud") === 0) {
                        localStorage.removeItem(key);
                        removed.push(key);
                    }
                }
            } catch (e) {}
            return removed.join(", ");
        })();
        """
    }()

    // Cache eviction, offline launches and a failed GitHub download must
    // never leave the player without its reviewed settings code.
    private static let bundledScript: String? = {
        guard let url = Bundle.main.url(forResource: "BetterXCloud-" + pinnedVersion, withExtension: "txt"),
              let data = try? Data(contentsOf: url), betterXCloudSHA256(data) == pinnedScriptSHA256
        else { return nil }
        return String(data: data, encoding: .utf8)
    }()

    nonisolated var cachedScript: String? {
        if let bundled = Self.bundledScript { return bundled }
        guard UserDefaults.standard.string(forKey: Self.versionKey) == Self.pinnedVersion,
              let value = (try? String(contentsOf: Self.scriptURL, encoding: .utf8))
                ?? UserDefaults.standard.string(forKey: Self.scriptKey),
              betterXCloudSHA256(Data(value.utf8)) == Self.pinnedScriptSHA256 else { return nil }
        return value
    }

    nonisolated var lastFetched: Date? {
        UserDefaults.standard.object(forKey: Self.fetchedKey) as? Date
    }

    /// The `@version` from the userscript header, so Settings can name the
    /// build rather than only the day it was downloaded.
    nonisolated var version: String? {
        cachedScript == nil ? nil : Self.pinnedVersion
    }

    nonisolated var bundled: Bool { Self.bundledScript != nil }

    private var refreshTask: Task<Bool, Never>?
    private var generation = 0
    private static var scriptURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("better-xcloud-pinned.user.js")
    }

    /// Fetch the script if it is missing or a day old.
    func refreshIfNeeded() async {
        guard !bundled else { return }
        let age = Date().timeIntervalSince(lastFetched ?? .distantPast)
        guard cachedScript == nil || age > Self.maxAge else { return }
        await refresh()
    }

    @discardableResult
    func refresh() async -> Bool {
        if let refreshTask { return await refreshTask.value }
        let current = generation
        let task = Task { await download(generation: current) }
        refreshTask = task
        let result = await task.value
        if current == generation { refreshTask = nil }
        return result
    }

    private func download(generation: Int) async -> Bool {

        var request = URLRequest(url: Self.sourceURL)
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode) else {
                await log(.warn, "unexpected response fetching Better xCloud")
                return false
            }
            guard betterXCloudSHA256(data) == Self.pinnedScriptSHA256 else {
                await log(.warn, "Better xCloud checksum did not match the pinned release")
                return false
            }
            guard let raw = String(data: data, encoding: .utf8), raw.count > 1000,
                  Self.parseVersion(raw) == Self.pinnedVersion else {
                await log(.warn, "Better xCloud pinned release was not valid UTF-8 or had an unexpected version")
                return false
            }

            guard generation == self.generation, !Task.isCancelled else { return false }
            let version = Self.pinnedVersion
            try data.write(to: Self.scriptURL, options: .atomic)
            UserDefaults.standard.removeObject(forKey: Self.scriptKey)
            UserDefaults.standard.set(Date(), forKey: Self.fetchedKey)
            UserDefaults.standard.set(version, forKey: Self.versionKey)
            await log(.info, "Better xCloud \(version) installed "
                      + "(\(raw.count) characters; pinned digest verified)")
            return true
        } catch {
            await log(.warn, "could not fetch Better xCloud: \(error.localizedDescription)")
            return false
        }
    }

    func clear() {
        generation &+= 1
        refreshTask?.cancel()
        refreshTask = nil
        try? FileManager.default.removeItem(at: Self.scriptURL)
        UserDefaults.standard.removeObject(forKey: Self.scriptKey)
        UserDefaults.standard.removeObject(forKey: Self.fetchedKey)
        UserDefaults.standard.removeObject(forKey: Self.versionKey)
    }

    /// A genuine reinstall: throw away the cached script, throw away what the
    /// script stored in the page, download it again, and let the next stream
    /// start from nothing. Refreshing alone left the old patch cache in place.
    @discardableResult
    func reinstall() async -> Bool {
        await log(.info, "reinstalling Better xCloud")
        let idle = await MainActor.run {
            guard !StreamCoordinator.shared.phase.isActive else { return false }
            XboxWebView.Registry.shared.purgeBetterXCloudStorage()
            XboxWebView.Registry.shared.release()
            return true
        }
        guard idle else {
            await log(.warn, "End the active stream before reinstalling Better xCloud")
            return false
        }
        clear()
        if bundled { return true }
        let ok = await refresh()
        if !ok { await log(.warn, "reinstall could not download the script") }
        return ok
    }

    private static func parseVersion(_ source: String) -> String? {
        for line in source.components(separatedBy: "\n").prefix(40) {
            guard line.contains("@version") else { continue }
            let parts = line.split(separator: " ").filter { !$0.isEmpty }
            if let value = parts.last, value != "@version" { return String(value) }
        }
        return nil
    }

    private func log(_ level: AppLog.Level, _ message: String) async {
        await MainActor.run { AppLog.shared.record(level, "betterxcloud", message) }
    }
}
