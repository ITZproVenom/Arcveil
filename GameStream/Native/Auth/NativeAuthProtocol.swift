import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct NativeRegion: Sendable {
    let name: String
    let baseURL: URL
    let isDefault: Bool

    // A subsequent session request sends an authorization header to this origin.
    static func trustedURL(_ raw: String) -> URL? {
        guard let url = URL(string: raw), url.scheme == "https",
              let host = url.host?.lowercased(), host.hasSuffix(".gssv-play-prod.xboxlive.com"),
              !host.hasPrefix("."), !host.contains(".."),
              url.user == nil, url.password == nil, url.port == nil || url.port == 443,
              url.query == nil, url.fragment == nil,
              url.path.isEmpty || url.path == "/" else { return nil }
        return url
    }
}

struct NativeLogin: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    let gamertag: String
    let token: String
    let regions: [NativeRegion]
    let expires: Date

    var description: String { "Xbox cloud login (redacted)" }
    var debugDescription: String { description }
}

// Do not propagate raw server replies, callback URLs or NSError.userInfo to the HUD.
enum NativeAuthError: LocalizedError {
    case unconfigured, signInRequired, unavailable, invalidCallback, declined, codeExpired
    case microsoft, xbox, offering, transfer, response, network, keychain, storage

    var errorDescription: String? {
        switch self {
        case .unconfigured: return "This build has no registered Microsoft client for system sign-in."
        case .signInRequired: return "Sign in to Microsoft again to continue streaming."
        case .unavailable: return "Couldn’t open Microsoft sign-in. Return to Arcveil and try again."
        case .invalidCallback: return "Arcveil couldn’t verify the Microsoft sign-in response."
        case .codeExpired: return "The code expired. Request a new code to try again."
        case .declined: return "Microsoft sign-in was declined."
        case .microsoft: return "Microsoft did not authorize this app for Xbox sign-in."
        case .xbox: return "Xbox did not authorize cloud gaming. Check your Xbox profile and account permissions."
        case .offering: return "Xbox Cloud Gaming is unavailable for this account or region."
        case .transfer: return "Microsoft didn’t grant this app permission to connect to the cloud console."
        case .response: return "Xbox returned an incomplete sign-in response."
        case .storage: return "This Xbox page couldn’t access sign-in data. Reload it or try Xbox code or passkey."
        case .network: return "Couldn’t reach Xbox or Microsoft. Check your connection and try again."
        case .keychain: return "Couldn’t access the iOS Keychain. Unlock your device and try again."
        }
    }
}

/// A cloud login can browse the catalogue. Only ReadyToConnect needs a
/// separate, purpose-scoped Microsoft grant. Never send a cloud login in its place.
enum ConsoleAuthorizationError: LocalizedError, Equatable {
    case notConfigured, systemSignInRequired, denied

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Your Xbox sign-in worked. This build can’t authorize the cloud console for this game. A build with Microsoft support is required."
        case .systemSignInRequired:
            return "This game needs extra Xbox authorization. System sign-in saves the selected account on this device and restarts the game."
        case .denied:
            return "Microsoft or Xbox declined the cloud console connection for this app and account."
        }
    }

    @MainActor
    static func grant(configured: Bool, systemSignIn: Bool,
                      request: () async throws -> String) async throws -> String {
        try Task.checkCancellation()
        guard configured else { throw Self.notConfigured }
        guard systemSignIn else { throw Self.systemSignInRequired }
        do {
            let grant = try await request()
            try Task.checkCancellation()
            return grant
        } catch NativeAuthError.transfer {
            throw Self.denied
        }
    }
}

struct NativeAuthProtocol {
    static let callbackScheme = "com.arcveil.app.auth"
    static let redirect = "\(callbackScheme)://oauth"
    private static let oauth = "https://login.microsoftonline.com/consumers/oauth2/v2.0/"
    private static let scope = "XboxLive.signin XboxLive.offline_access"
    private static let transferScope = "service::http://Passport.NET/purpose::PURPOSE_XBOX_CLOUD_CONSOLE_TRANSFER_TOKEN"

    // A public client registration contains no secret. Only a build configured
    // with its own registration may offer native sign-in.
    static func configuredID(_ value: String?) -> String? {
        guard let value, let id = UUID(uuidString: value),
              id.uuidString != "00000000-0000-0000-0000-000000000000" else { return nil }
        return id.uuidString.lowercased()
    }

    let clientID: String
    let send: (URLRequest) async throws -> (Data, Int)

    static func form(_ fields: [String: String]) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return fields.sorted { $0.key < $1.key }.map { key, value in
            key + "=" + (value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
        }.joined(separator: "&")
    }

    func authorizationURL(challenge: String, state: String) throws -> URL {
        let query = Self.form([
            "client_id": clientID, "response_type": "code", "response_mode": "query",
            "redirect_uri": Self.redirect, "scope": Self.scope, "state": state,
            "code_challenge": challenge, "code_challenge_method": "S256",
            "prompt": "select_account"
        ])
        guard let url = URL(string: Self.oauth + "authorize?" + query) else { throw NativeAuthError.unconfigured }
        return url
    }

    static func code(from url: URL, state: String) throws -> String {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme == callbackScheme, components.host == "oauth",
              components.user == nil, components.password == nil, components.port == nil,
              components.fragment == nil, components.percentEncodedPath.isEmpty,
              let items = components.queryItems, !state.isEmpty else { throw NativeAuthError.invalidCallback }
        let states = items.filter { $0.name == "state" }
        guard states.count == 1, states.first?.value == state else { throw NativeAuthError.invalidCallback }
        if let error = items.first(where: { $0.name == "error" }) {
            throw error.value == "access_denied" ? NativeAuthError.declined : NativeAuthError.microsoft
        }
        let codes = items.filter { $0.name == "code" }
        guard codes.count == 1, let code = codes.first?.value, !code.isEmpty else { throw NativeAuthError.invalidCallback }
        return code
    }

    struct Tokens: Decodable, CustomStringConvertible, CustomDebugStringConvertible {
        var description: String { "Microsoft tokens (redacted)" }
        var debugDescription: String { description }
        let access_token: String
        let refresh_token: String?
    }

    // Microsoft identity platform device authorization (RFC 8628).
    // Only the short user code and verified URL are displayed in SwiftUI.
    struct DevicePrompt: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
        let code: String
        let verificationURL: URL
        let expires: Date
        var description: String { "Microsoft sign-in code (redacted)" }
        var debugDescription: String { description }
    }

    private struct Challenge: Decodable {
        let user_code: String
        let device_code: String
        let verification_uri: String
        let expires_in: Int
        let interval: Int?
    }

    private enum Poll: Error { case pending, slowDown }

    @MainActor
    func deviceTokens(show: (DevicePrompt) -> Void,
                      now: () -> Date = Date.init,
                      sleep: (Int) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) async throws -> Tokens {
        guard Self.configuredID(clientID) != nil else { throw NativeAuthError.unconfigured }
        let start = now()
        let challenge: Challenge = try await post(Self.oauth + "devicecode",
            data: Data(Self.form(["client_id": clientID, "scope": "XboxLive.signin offline_access"]).utf8),
            failure: .microsoft, form: true)
        let links = ["https://microsoft.com/devicelogin", "https://www.microsoft.com/devicelogin",
                     "https://www.microsoft.com/link", "https://microsoft.com/link"]
        guard links.contains(challenge.verification_uri), let url = URL(string: challenge.verification_uri),
              !challenge.device_code.isEmpty, (1...3600).contains(challenge.expires_in),
              (1...300).contains(challenge.interval ?? 5),
              challenge.user_code.range(of: #"^[A-Za-z0-9-]{4,32}\z"#, options: .regularExpression) != nil
        else { throw NativeAuthError.response }

        let expiry = start.addingTimeInterval(TimeInterval(challenge.expires_in))
        var delay = challenge.interval ?? 5
        guard now() < expiry else { throw NativeAuthError.codeExpired }
        show(DevicePrompt(code: challenge.user_code, verificationURL: url, expires: expiry))
        let fields = ["client_id": clientID, "device_code": challenge.device_code,
                      "grant_type": "urn:ietf:params:oauth:grant-type:device_code"]
        let data = Data(Self.form(fields).utf8)
        while now() < expiry {
            let remaining = Int(ceil(expiry.timeIntervalSince(now())))
            try await sleep(max(0, min(delay, remaining)))
            try Task.checkCancellation()
            guard now() < expiry else { break }
            do {
                let tokens: Tokens = try await post(Self.oauth + "token", data: data,
                                                      failure: .microsoft, form: true, polling: true)
                guard !tokens.access_token.isEmpty else { throw NativeAuthError.response }
                return tokens
            } catch Poll.pending { continue }
            catch Poll.slowDown { delay += 5 }
        }
        throw NativeAuthError.codeExpired
    }

    func exchange(code: String, verifier: String) async throws -> Tokens {
        try await tokenRequest([
            "grant_type": "authorization_code", "code": code, "code_verifier": verifier,
            "redirect_uri": Self.redirect
        ])
    }

    func renew(_ refresh: String) async throws -> Tokens {
        try await tokenRequest(["grant_type": "refresh_token", "refresh_token": refresh])
    }

    // Transfer is separately authorized by Microsoft. Request it only for a
    // pending cloud session and never cache the result as a sign-in credential.
    func transfer(_ refresh: String) async throws -> String {
        try await tokenRequest(["grant_type": "refresh_token", "refresh_token": refresh],
                               isTransfer: true).access_token
    }

    private func tokenRequest(_ parameters: [String: String], isTransfer: Bool = false) async throws -> Tokens {
        var fields = parameters
        fields["client_id"] = clientID
        fields["scope"] = isTransfer ? Self.transferScope : Self.scope
        let endpoint = isTransfer ? "https://login.live.com/oauth20_token.srf" : Self.oauth + "token"
        let result: Tokens = try await post(endpoint, data: Data(Self.form(fields).utf8),
                                            failure: isTransfer ? .transfer : .microsoft, form: true)
        guard !result.access_token.isEmpty else { throw NativeAuthError.response }
        return result
    }

    private struct XboxToken: Decodable {
        struct Claims: Decodable {
            struct User: Decodable { let gtg: String? }
            let xui: [User]?
        }
        let Token: String
        let DisplayClaims: Claims?
        var tag: String? { DisplayClaims?.xui?.first?.gtg }
    }

    private struct CloudToken: Decodable {
        struct Settings: Decodable {
            struct Region: Decodable {
                let name: String
                let baseUri: String
                let isDefault: Bool?
            }
            let regions: [Region]
        }
        let gsToken: String
        let durationInSeconds: TimeInterval
        let offeringSettings: Settings
    }

    func login(access: String) async throws -> NativeLogin {
        let user: XboxToken = try await post("https://user.auth.xboxlive.com/user/authenticate", data: json([
            "RelyingParty": "http://auth.xboxlive.com", "TokenType": "JWT",
            "Properties": ["AuthMethod": "RPS", "SiteName": "user.auth.xboxlive.com", "RpsTicket": "d=" + access]
        ]), failure: .xbox)
        guard !user.Token.isEmpty else { throw NativeAuthError.response }
        let xsts: XboxToken = try await post("https://xsts.auth.xboxlive.com/xsts/authorize", data: json([
            "RelyingParty": "http://gssv.xboxlive.com/", "TokenType": "JWT",
            "Properties": ["SandboxId": "RETAIL", "UserTokens": [user.Token]]
        ]), failure: .xbox)
        guard !xsts.Token.isEmpty else { throw NativeAuthError.response }
        let cloud: CloudToken
        do {
            cloud = try await offering("xgpuweb", token: xsts.Token)
        } catch NativeAuthError.offering {
            cloud = try await offering("xgpuwebf2p", token: xsts.Token)
        }
        return try Self.validate(cloud, gamertag: xsts.tag ?? user.tag ?? "Xbox account")
    }

    /// A pending Microsoft sign-in is normal. Only a confirmed Xbox cloud
    /// response with a trusted endpoint can finish the sheet.
    static func webLogin(from result: String) throws -> NativeLogin? {
        switch result {
        case "denied": throw NativeAuthError.offering
        case "expired": throw NativeAuthError.signInRequired
        case "unavailable": throw NativeAuthError.network
        default: break
        }
        struct Report: Decodable {
            let signedIn: Bool?
            let error: String?
            let gamertag: String?
        }
        let data = Data(result.utf8)
        guard data.count <= 1048576, let report = try? JSONDecoder().decode(Report.self, from: data) else {
            throw NativeAuthError.response
        }
        if report.error == "Storage unavailable" { throw NativeAuthError.storage }
        if report.error == "Unexpected origin" { return nil }
        if report.signedIn == false && report.error == "" { return nil }
        guard report.signedIn == nil, report.error == nil else { throw NativeAuthError.response }
        return try cloudLogin(from: data, gamertag: report.gamertag ?? "")
    }

    // Only a short-lived Xbox streaming login can cross the sign-in boundary.
    static func cloudLogin(from data: Data, gamertag: String) throws -> NativeLogin {
        guard data.count <= 1048576, let cloud = try? JSONDecoder().decode(CloudToken.self, from: data) else {
            throw NativeAuthError.response
        }
        return try validate(cloud, gamertag: gamertag)
    }

    private static func validate(_ cloud: CloudToken, gamertag: String) throws -> NativeLogin {
        let regions = cloud.offeringSettings.regions.compactMap { region -> NativeRegion? in
            guard !region.name.isEmpty, let url = NativeRegion.trustedURL(region.baseUri) else { return nil }
            return NativeRegion(name: region.name, baseURL: url, isDefault: region.isDefault ?? false)
        }
        guard !cloud.gsToken.isEmpty, !cloud.gsToken.contains(where: { $0.isWhitespace }),
              !regions.isEmpty, cloud.durationInSeconds.isFinite, cloud.durationInSeconds > 0 else {
            throw NativeAuthError.response
        }
        return NativeLogin(gamertag: gamertag, token: cloud.gsToken,
                           regions: regions, expires: Date().addingTimeInterval(cloud.durationInSeconds))
    }

    private func offering(_ id: String, token: String) async throws -> CloudToken {
        try await post("https://\(id).gssv-play-prod.xboxlive.com/v2/login/user",
                       data: json(["token": token, "offeringId": id]), failure: .offering)
    }

    private func json(_ value: [String: Any]) throws -> Data {
        do { return try JSONSerialization.data(withJSONObject: value) }
        catch { throw NativeAuthError.response }
    }

    private struct Failure: Decodable {
        let error: String?
        let code: String?
    }

    private func post<T: Decodable>(_ endpoint: String, data: Data, failure: NativeAuthError,
                                    form: Bool = false, polling: Bool = false) async throws -> T {
        try Task.checkCancellation()
        guard let url = URL(string: endpoint) else { throw NativeAuthError.unconfigured }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        request.setValue(form ? "application/x-www-form-urlencoded" : "application/json", forHTTPHeaderField: "Content-Type")
        if failure == .xbox { request.setValue("1", forHTTPHeaderField: "x-xbl-contract-version") }
        if failure == .offering { request.setValue("Arcveil", forHTTPHeaderField: "X-Gssv-Client") }
        request.httpBody = data
        let body: Data, status: Int
        do { (body, status) = try await send(request) }
        catch {
            try Task.checkCancellation()
            throw NativeAuthError.network
        }
        try Task.checkCancellation()
        guard (200...299).contains(status) else {
            if status >= 500 || status == 429 { throw NativeAuthError.network }
            let details = try? JSONDecoder().decode(Failure.self, from: body)
            if polling && status == 400 {
                switch details?.error {
                case "authorization_pending": throw Poll.pending
                case "slow_down": throw Poll.slowDown
                case "authorization_declined", "access_denied": throw NativeAuthError.declined
                case "expired_token", "code_expired": throw NativeAuthError.codeExpired
                default: break
                }
            }
            if form && details?.error == "invalid_grant" { throw NativeAuthError.signInRequired }
            if failure == .offering && !(status == 403 && details?.code == "OfferingAccessDenied") {
                throw NativeAuthError.xbox
            }
            throw failure
        }
        do { return try JSONDecoder().decode(T.self, from: body) }
        catch { throw NativeAuthError.response }
    }
}
