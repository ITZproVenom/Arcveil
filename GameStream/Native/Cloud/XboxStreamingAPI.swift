import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Session protocol adapted from iGreenLight, Andre Encarnacao (MIT).
enum CloudFailure: LocalizedError {
    case unauthorized, denied, unavailable, invalid, timedOut, interrupted, title
    var errorDescription: String? {
        switch self {
        case .unauthorized: return "Xbox needs a new sign-in."
        case .denied: return "Xbox denied cloud access. Check the account, title and region."
        case .unavailable: return "Xbox couldn’t start this session. Try again in a moment."
        case .invalid: return "Xbox returned an unsupported session response."
        case .timedOut: return "Xbox did not finish preparing this stream."
        case .interrupted: return "The connection to Xbox was interrupted."
        case .title: return "This game is unavailable in the selected Xbox cloud region."
        }
    }
}

struct NativeCloudTitle {
    let productID: String
    let titleID: String
    let name: String
    let xboxTitleID: String?
    let touch: Bool
    let mouse: Bool

    static func validID(_ value: String) -> Bool {
        value.utf8.count <= 180 && value.range(of: #"^[a-zA-Z0-9][a-zA-Z0-9_.-]*\z"#, options: .regularExpression) != nil
    }

    init?(_ row: [String: Any]) {
        guard let details = row["details"] as? [String: Any],
              let product = details["productId"] as? String, !product.isEmpty,
              let id = row["titleId"] as? String, Self.validID(id) else { return nil }
        productID = product.uppercased()
        titleID = id
        name = details["name"] as? String ?? product
        xboxTitleID = (details["xboxTitleId"] ?? row["xboxTitleId"]).map { String(describing: $0) }
        let inputs = details["supportedInputTypes"] as? [String] ?? []
        touch = inputs.contains { $0.lowercased().contains("touch") }
        mouse = inputs.contains("MKB")
    }
}

extension NativeLogin {
    func region(named name: String) throws -> NativeRegion {
        if !name.isEmpty, name != "default" {
            guard let match = regions.first(where: { $0.name == name }) else { throw CloudFailure.denied }
            return match
        }
        guard let result = regions.first(where: \.isDefault) ?? regions.first else { throw CloudFailure.denied }
        return result
    }
}

@MainActor
final class XboxStreamingAPI {
    typealias JSON = [String: Any]
    typealias Sender = (URLRequest) async throws -> (Data, Int)
    private let root: URL
    private let token: String
    private let send: Sender
    private let pause: (Int) async throws -> Void
    private var session: URL?
    private var stopped = false
    private var interval = 20
    private var offerIndex = 0
    var onQueue: ((Int?) -> Void)?
    var onStage: ((String) -> Void)?
    private let device: String

    init(login: NativeLogin, region: NativeRegion, device: String,
         send: @escaping Sender, pause: @escaping (Int) async throws -> Void = {
             try await Task.sleep(for: .milliseconds($0))
         }) {
        self.root = region.baseURL
        self.token = login.token
        self.device = device
        self.send = send
        self.pause = pause
    }

    /// Session identifiers are data. Never follow a service-supplied URL to a different origin.
    static func sessionURL(_ path: String, root: URL) throws -> URL {
        guard NativeRegion.trustedURL(root.absoluteString) != nil, !path.contains(".."),
              !path.contains("%"), !path.contains("\\"), !path.contains(where: { $0.isWhitespace }) else {
            throw CloudFailure.invalid
        }
        let url = URL(string: path, relativeTo: root)?.absoluteURL
        guard let url, url.scheme == root.scheme, url.host == root.host, url.port == root.port,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.path(percentEncoded: true).range(of: #"^/v5/sessions/cloud/[a-zA-Z0-9_-]{1,160}$"#,
                                                  options: .regularExpression) != nil else {
            throw CloudFailure.invalid
        }
        return url
    }

    private func request(_ method: String, _ url: URL, body: JSON? = nil) async throws -> JSON {
        if method != "DELETE" {
            try Task.checkCancellation()
            if stopped { throw CancellationError() }
        }
        guard NativeRegion.trustedURL(root.absoluteString) != nil else { throw CloudFailure.invalid }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Arcveil", forHTTPHeaderField: "X-Gssv-Client")
        request.setValue(device, forHTTPHeaderField: "X-MS-Device-Info")
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body, options: .withoutEscapingSlashes)
        }
        let data: Data, status: Int
        do { (data, status) = try await send(request) }
        catch { try Task.checkCancellation(); throw CloudFailure.interrupted }
        switch status {
        case 401: throw CloudFailure.unauthorized
        case 403: throw CloudFailure.denied
        case 200...299: break
        case 429, 500...599: throw CloudFailure.interrupted
        default: throw CloudFailure.unavailable
        }
        if data.isEmpty || method == "DELETE" { return [:] }
        guard let result = try? JSONSerialization.jsonObject(with: data) as? JSON else { throw CloudFailure.invalid }
        if let error = result["errorDetails"] as? JSON, let code = error["code"], !(code is NSNull) {
            throw CloudFailure.unavailable
        }
        return result
    }

    func titles() async throws -> [NativeCloudTitle] {
        let payload = try await request("GET", root.appendingPathComponent("v2/titles"))
        guard let results = payload["results"] as? [JSON] else { throw CloudFailure.invalid }
        return results.compactMap(NativeCloudTitle.init)
    }

    func waitTime(_ titleID: String) async throws -> Int? {
        guard NativeCloudTitle.validID(titleID) else { throw CloudFailure.invalid }
        let url = root.appendingPathComponent("v1/waittime").appendingPathComponent(titleID)
        let result = try await request("GET",url)
        guard let seconds = result["estimatedTotalWaitTimeInSeconds"] as? Int, (0...86400).contains(seconds) else { return nil }
        return seconds
    }

    func start(titleID: String, locale: String, transfer: () async throws -> String) async throws {
        guard session == nil, NativeCloudTitle.validID(titleID) else { throw CloudFailure.invalid }
        let settings: JSON = ["nanoVersion": "V3;WebrtcTransport.dll", "enableOptionalDataCollection": false,
            "enableTextToSpeech": false, "highContrast": 0, "locale": locale, "useIceConnection": false,
            "timezoneOffsetMinutes": TimeZone.current.secondsFromGMT() / 60, "sdkType": "web", "osName": "iOS"]
        let reply = try await request("POST", root.appendingPathComponent("v5/sessions/cloud/play"),
            body: ["clientSessionId": "", "titleId": titleID, "systemUpdateGroup": "", "serverId": "",
                   "settings": settings, "fallbackRegionNames": [String]()])
        guard let path = reply["sessionPath"] as? String else { throw CloudFailure.invalid }
        let url = try Self.sessionURL(path, root: root)
        session = url
        do {
            guard !stopped else { throw CancellationError() }
            try await provision(url, titleID: titleID, transfer: transfer)
        } catch {
            // Release an allocated slot before publishing a failure or retry.
            // A cancelled launch must not also cancel the DELETE.
            await Task { await self.stop() }.value
            throw error
        }
    }

    private func provision(_ url: URL, titleID: String, transfer: () async throws -> String) async throws {
        var connected = false, queued = false
        for _ in 0..<1800 {
            let result = try await request("GET", url.appendingPathComponent("state"))
            switch result["state"] as? String {
            case "WaitingForResources":
                if !queued {
                    queued = true
                    onStage?("Waiting for a cloud console…")
                    let estimate = try? await waitTime(titleID)
                    try Task.checkCancellation()
                    onQueue?(estimate)
                }
            case "ReadyToConnect":
                if !connected {
                    onStage?("Authorizing the Xbox connection…")
                    try Task.checkCancellation()
                    let grant = try await transfer()
                    guard !grant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, grant != token else {
                        throw CloudFailure.invalid
                    }
                    do {
                        _ = try await request("POST", url.appendingPathComponent("connect"), body: ["userToken": grant])
                    } catch CloudFailure.denied {
                        throw ConsoleAuthorizationError.denied
                    }
                    connected = true
                }
            case "Provisioned":
                let config = try await request("GET", url.appendingPathComponent("configuration"))
                interval = min(30, max(5, config["keepAlivePulseInSeconds"] as? Int ?? 20))
                return
            case "Failed", "Ended": throw CloudFailure.unavailable
            default: break
            }
            try await pause(queued ? 1000 : 500)
        }
        throw CloudFailure.timedOut
    }

    private func exchange(_ route: String, _ body: JSON) async throws -> Any {
        guard let url = session?.appendingPathComponent(route) else { throw CloudFailure.invalid }
        _ = try await request("POST", url, body: body)
        for _ in 0..<60 {
            let response = try await request("GET", url)
            if let exchange = response["exchangeResponse"], !(exchange is NSNull) {
                if let value = exchange as? String {
                    guard let obj = try? JSONSerialization.jsonObject(with: Data(value.utf8)) else { throw CloudFailure.invalid }
                    return obj
                }
                return exchange
            }
            try await pause(500)
        }
        throw CloudFailure.timedOut
    }

    func exchangeSDP(_ offer: String, chatOnly: Bool = false) async throws -> String {
        let config: JSON = chatOnly ? ["isMediaStreamsChatRenegotiation": true] : [
            "chatConfiguration": ["bytesPerSample": 2, "expectedClipDurationMs": 20,
                "format": ["codec": "opus", "container": "webm"], "numChannels": 1, "sampleFrequencyHz": 24000] as JSON,
            "chat": ["minVersion": 1, "maxVersion": 1], "control": ["minVersion": 1, "maxVersion": 3],
            "input": ["minVersion": 1, "maxVersion": 8], "message": ["minVersion": 1, "maxVersion": 1]]
        offerIndex += 1
        let reply = try await exchange("sdp", ["messageType": "offer", "sdp": offer,
                                              "requestId": String(offerIndex), "configuration": config])
        guard let answer = reply as? JSON, (answer["status"] as? String ?? "success") == "success",
              let sdp = answer["sdp"] as? String, sdp.hasPrefix("v=0") else { throw CloudFailure.invalid }
        return sdp
    }

    func exchangeICE(_ candidates: [JSON]) async throws -> [JSON] {
        let reply = try await exchange("ice", ["messageType": "iceCandidate", "candidate": candidates])
        guard let list = reply as? [JSON], !list.isEmpty else { throw CloudFailure.invalid }
        return list
    }

    func keepAlive() async throws {
        guard let url = session?.appendingPathComponent("keepalive") else { throw CloudFailure.invalid }
        while !stopped {
            try await pause(interval * 1000)
            _ = try await request("POST", url, body: [:])
        }
    }

    func stop() async {
        stopped = true
        guard let url = session else { return }
        session = nil
        _ = try? await request("DELETE", url)
    }
}
