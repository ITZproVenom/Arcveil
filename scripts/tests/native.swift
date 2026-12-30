import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@main
struct NativeTests {
    static func data(_ json: String) -> Data { Data(json.utf8) }
    static func hex(_ bytes: String) -> Data {
        var result = Data()
        var input = bytes[...]
        while !input.isEmpty {
            result.append(UInt8(input.prefix(2), radix: 16)!)
            input = input.dropFirst(2)
        }
        return result
    }

    static func auth() async throws -> NativeLogin {
        typealias API = NativeAuthProtocol
        precondition(API.configuredID("$(ARCVEIL_MICROSOFT_CLIENT_ID)") == nil)
        precondition(API.configuredID("00000000-0000-0000-0000-000000000000") == nil)
        let id = API.configuredID(UUID().uuidString)!
        let callback = API.redirect
        let code = try API.code(from: URL(string: callback + "?state=check&code=ok%2B1")!, state: "check")
        precondition(code == "ok+1")
        for invalid in ["com.arcveil.app.auth://other?state=check&code=a", callback + "?state=wrong&code=a",
                        callback + "/x?state=check&code=a", callback + "?state=check&state=check&code=a",
                        callback + "?state=check&code=a&code=b",callback + "?state=check&code=a#extra",
                        callback + "?error=access_denied&state=check", callback + "?state=check&code="] {
            precondition((try? API.code(from: URL(string: invalid)!, state: "check")) == nil)
        }
        for url in ["http://us.gssv-play-prod.xboxlive.com","https://us.gssv-play-prod.xboxlive.com.example.org",
                    "https://example.org@us.gssv-play-prod.xboxlive.com","https://us.gssv-play-prod.xboxlive.com:8080",
                    "https://us.gssv-play-prod.xboxlive.com/path"] { precondition(NativeRegion.trustedURL(url) == nil) }

        let webResult = #"{"gsToken":"cloud-only","durationInSeconds":600,"offeringSettings":{"regions":[{"name":"us","baseUri":"https://us.gssv-play-prod.xboxlive.com","isDefault":true}]}}"#
        let pending = try API.webLogin(from: #"{"signedIn":false,"error":""}"#)
        precondition(pending == nil)
        let redirected = try API.webLogin(from: #"{"signedIn":false,"error":"Unexpected origin"}"#)
        precondition(redirected == nil)
        for (response, expected) in [("denied", NativeAuthError.offering), ("expired", .signInRequired),
                                     ("unavailable", .network), ("invalid", .response),
                                     (#"{"signedIn":true,"gamertag":"Fixture"}"#, .response),
                                     (#"{"signedIn":false,"error":"Storage unavailable"}"#, .storage)] {
            do { _ = try API.webLogin(from: response); preconditionFailure() }
            catch let error as NativeAuthError { precondition(error == expected) }
        }
        let account = try API.webLogin(from: webResult)!
        precondition(account.regions.count == 1 && account.token == "cloud-only" && account.expires > Date())
        precondition(!String(reflecting: account).contains(account.token))
        for (field, bad) in [("600","0"), ("cloud-only",""), ("cloud-only","bad header"),
                             ("us.gssv-play-prod.xboxlive.com","untrusted.invalid")] {
            let invalid = data(webResult.replacingOccurrences(of: field, with: bad))
            precondition((try? API.cloudLogin(from: invalid, gamertag: "Fixture")) == nil)
        }
        let api = API(clientID: id) { request in
            precondition(request.httpMethod == "POST")
            let body = String(decoding: request.httpBody!, as: UTF8.self)
            switch request.url!.host {
            case "login.microsoftonline.com":
                precondition(body.contains("code_verifier=test") && body.contains("code=ok%2B1"))
                return (data(#"{"access_token":"opaque","refresh_token":"refresh"}"#), 200)
            case "user.auth.xboxlive.com":
                precondition(body.contains("d=opaque"))
                return (data(#"{"Token":"user"}"#), 200)
            case "xsts.auth.xboxlive.com":
                precondition(body.contains("UserTokens"))
                return (data(#"{"Token":"xsts","DisplayClaims":{"xui":[{"gtg":"Fixture"}]}}"#), 200)
            case "xgpuweb.gssv-play-prod.xboxlive.com":
                return (data(#"{"code":"OfferingAccessDenied"}"#),403)
            case "xgpuwebf2p.gssv-play-prod.xboxlive.com":
                return (data(#"{"gsToken":"sample-private-value","durationInSeconds":600,"offeringSettings":{"regions":[{"name":"fake","baseUri":"https://untrusted.invalid"},{"name":"us","baseUri":"https://us.gssv-play-prod.xboxlive.com","isDefault":true}]}}"#),200)
            default: preconditionFailure("Unexpected login host")
            }
        }
        let url = try api.authorizationURL(challenge: "s256", state: "a+b")
        precondition(url.absoluteString.contains("code_challenge_method=S256") && url.absoluteString.contains("state=a%2Bb"))
        let token = try await api.exchange(code: code, verifier: "test")
        precondition(!String(reflecting: token).contains(token.access_token))
        let login = try await api.login(access: token.access_token)
        precondition(login.gamertag == "Fixture" && login.regions.count == 1)
        precondition(!String(reflecting: login).contains(login.token))
        let rejected = API(clientID: id) { _ in (data(#"{"error":"invalid_grant","detail":"private"}"#),400) }
        do { _ = try await rejected.renew("refresh"); preconditionFailure() }
        catch NativeAuthError.signInRequired { }
        return login
    }

    @MainActor static func cloud(_ login: NativeLogin) async throws {
        let region = try login.region(named: "default")
        let root = region.baseURL
        let path = "/v5/sessions/cloud/abc-1"
        for invalid in ["https://untrusted.invalid"+path, "//untrusted.invalid"+path, path+"?token=x",
                        path+"#x",path+"/../another",path+"/state",path+"%2Fstate","/v5/sessions/home/other"] {
            precondition((try? XboxStreamingAPI.sessionURL(invalid, root: root)) == nil)
        }
        precondition(NativeCloudTitle.validID("Game_Name-2.0"))
        precondition(!NativeCloudTitle.validID("evil/../state"))
        var states = ["WaitingForResources","ReadyToConnect","ReadyToConnect","Provisioned"]
        var transfers = 0, queue: Int?, stops = 0
        let api = XboxStreamingAPI(login: login, region: region, device: "iOS", send: { request in
            precondition(request.url?.host == root.host)
            precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + login.token)
            switch (request.httpMethod!,request.url!.lastPathComponent) {
            case ("GET","titles"): return (data(#"{"results":[{"titleId":"Game","details":{"productId":"item","supportedInputTypes":["MKB","CustomTouchOverlay"]}}]}"#),200)
            case ("POST","play"): return (data(#"{"sessionPath":"/v5/sessions/cloud/abc-1"}"#), 201)
            case ("GET","state"): return (data("{\"state\":\"\(states.removeFirst())\"}"),200)
            case ("GET","Game"): return (data(#"{"estimatedTotalWaitTimeInSeconds":12}"#),200)
            case ("POST","connect"), ("GET","configuration"), ("POST","sdp"), ("POST","ice"): return (Data(),204)
            case ("GET","sdp"): return (data(#"{"exchangeResponse":"{\"sdp\":\"v=0\"}"}"#),200)
            case ("GET","ice"): return (data(#"{"exchangeResponse":[{"candidate":"a=candidate:1 1 UDP 1 ::1 80 typ host"}]}"#),200)
            case ("DELETE","abc-1"): stops += 1; return (Data(),204)
            default: preconditionFailure("Unexpected cloud endpoint")
            }
        }, pause: { _ in })
        api.onQueue = { queue = $0 }
        let titles = try await api.titles()
        precondition(titles.first?.touch == true && titles.first?.mouse == true)
        try await api.start(titleID: "Game", locale: "en-US") { transfers += 1; return "transfer" }
        precondition(states.isEmpty && transfers == 1 && queue == 12)
        let answer = try await api.exchangeSDP("v=0")
        let ice = try await api.exchangeICE([]).compactMap(NativeSDP.Candidate.init)
        precondition(answer == "v=0" && ice.first?.ipv6 == true)
        await api.stop()
        await api.stop()
        precondition(stops == 1)
        do { _ = try await api.titles(); preconditionFailure() } catch is CancellationError {}
    }

    @MainActor static func consoleAccess(_ login: NativeLogin) async throws {
        typealias Issue = ConsoleAuthorizationError
        let region = try login.region(named: "default")
        for (configured, system, expected) in [(false, false, Issue.notConfigured), (true, false, .systemSignInRequired),
                                                (true, true, .denied)] {
            var events = [String]()
            let api = XboxStreamingAPI(login: login, region: region, device: "fixture", send: { req in
                let step = req.httpMethod! + " " + req.url!.lastPathComponent
                events.append(step)
                switch step {
                case "POST play": return (data(#"{"sessionPath":"/v5/sessions/cloud/slot"}"#),201)
                case "GET state": return (data(#"{"state":"ReadyToConnect"}"#),200)
                case "DELETE slot": return (Data(),204)
                default: fatalError("Unexpected request while authorization unavailable")
                }
            }, pause: { _ in fatalError("Retried a blocked transfer") })
            do {
                try await api.start(titleID: "Game", locale: "en-US") {
                    try await Issue.grant(configured: configured, systemSignIn: system) {
                        precondition(configured && system)
                        throw NativeAuthError.transfer
                    }
                }
                fatalError("Expected a blocked console")
            } catch let issue as Issue { precondition(issue == expected) }
            precondition(events == ["POST play", "GET state", "DELETE slot"])
            await api.stop()
            precondition(events.count == 3)
        }

        // A client with a registered Microsoft login must send the transfer
        // grant in /connect and the cloud grant only in the Authorization header.
        let client = UUID().uuidString
        let auth = NativeAuthProtocol(clientID: client) { request in
            precondition(request.url?.absoluteString == "https://login.live.com/oauth20_token.srf")
            let body = String(decoding: request.httpBody!, as: UTF8.self)
            precondition(body.contains("client_id=" + client) && body.contains("refresh_token=refresh"))
            precondition(body.contains("PURPOSE_XBOX_CLOUD_CONSOLE_TRANSFER_TOKEN"))
            return (data(#"{"access_token":"console-only"}"#),200)
        }
        for value in ["direct", "ok", "refused", "empty", "wrong"] {
            var connected = false, stopped = false
            let api = XboxStreamingAPI(login: login, region: region, device: "fixture", send: { req in
                precondition(req.value(forHTTPHeaderField: "Authorization") == "Bearer " + login.token)
                switch req.url!.lastPathComponent {
                case "play": return (data(#"{"sessionPath":"/v5/sessions/cloud/slot"}"#),201)
                case "state":
                    return (data(connected || value == "direct" ? #"{"state":"Provisioned"}"# : #"{"state":"ReadyToConnect"}"#),200)
                case "connect":
                    let body = try JSONDecoder().decode([String:String].self, from: req.httpBody!)
                    precondition(body == ["userToken":"console-only"] && !connected)
                    connected = true
                    return (Data(),value == "refused" ? 403 : 204)
                case "configuration": return (Data(),204)
                case "slot": precondition(req.httpMethod == "DELETE" && !stopped); stopped = true; return (Data(),204)
                default: fatalError("Unexpected endpoint")
                }
            }, pause: { _ in })
            do {
                try await api.start(titleID: "Game", locale: "en-US") {
                    precondition(value != "direct")
                    if value == "empty" { return "" }
                    if value == "wrong" { return login.token }
                    return try await Issue.grant(configured: true, systemSignIn: true) {
                        try await auth.transfer("refresh")
                    }
                }
                precondition(!stopped && (value == "direct" || value == "ok" && connected))
            } catch Issue.denied { precondition(stopped && connected && value == "refused") }
            catch CloudFailure.invalid { precondition(stopped && !connected && (value == "empty" || value == "wrong")) }
            await api.stop()
            precondition(stopped)
        }
        print("ok   Xbox console authorization, direct provisioning and cleanup")
    }

    static func video() {
        for depth in [8,10] {
            for kind in [NativeVideoSignal.Transfer.sdr,.unknown,.pq,.hlg] {
                let signal = NativeVideoSignal(depth: depth, transfer: kind, primaries: "BT.2020")
                precondition(!signal.useEDR(capable: false))
                precondition(signal.useEDR(capable: true) == (depth == 10 && (kind == .pq || kind == .hlg)))
            }
        }
        // 64x64 gray encoded locally with x265, Main10 PQ and Main SDR.
        let pq = hex("42010102200000030090000003000003001ea0208104d96566924caf016a04041208000003000800000300c840")
        let sdr = hex("42010101600000030090000003000003001ea020810596566924caf0168080000003008000000c84")
        precondition(NativeHEVCFrame.bitDepth(sps: pq) == 10 && NativeHEVCFrame.bitDepth(sps: sdr) == 8)
        precondition(NativeHEVCFrame.bitDepth(sps: pq.prefix(12)) == nil)
        let frame = NativeHEVCFrame(hex("00000001") + pq + hex("0000014e01900403e8019080000001260180"))
        precondition(frame?.parameters[33] == pq && frame?.light == hex("03e80190") && frame?.hasPicture == true)
        for bad in ["","ffff","000001","0000018001","0000012600","0000012601000001"] {
            precondition(NativeHEVCFrame(hex(bad)) == nil)
        }
        var pacer = NativeFramePacer()
        precondition((0..<60).filter { pacer.admit(at: Double($0)/60, limit: 50) }.count == 50)
        var display = NativePresentationTracker()
        for i in 0..<20 {
            let time = Double(i)/20
            precondition(display.presented(arrival: time, display: time + Double(i)/1000))
        }
        precondition(!display.presented(arrival: 0.95, display: 0.99))
        let report = display.report(at: 1)
        precondition(report.fps == 20 && report.p95 == 18)
        precondition(display.report(at: 2).p95 == nil)
        var picture = NativePicture()
        picture.position = "bottom"
        let area = picture.viewport(source: CGSize(width:16,height:9), target: CGSize(width:320,height:240))
        precondition(area == CGRect(x:0,y:60,width:320,height:180))
    }

    static func rtc() {
        let base = "v=0\r\nm=video 9 RTP 96 97\r\nc=IN IP4 0.0.0.0\r\na=rtpmap:96 H264/90000\r\na=rtpmap:97 H265/90000\r\na=fmtp:97 profile-id=2\r\n"
        let offer = NativeSDP.offer(base, preferHEVC: true, bitrateKbps: 90000, profile: "high")
        precondition(offer.contains("RTP 97 96") && offer.contains("b=TIAS:50000000") && !offer.contains("profile-level-id"))
        let h264 = NativeSDP.offer("m=video 9 RTP 99\na=rtpmap:99 H264/90000", preferHEVC: true, bitrateKbps: 0, profile: "default")
        precondition(!h264.contains("H265") && !h264.contains("b=AS:"))
        precondition(NativeSDP.Candidate(["candidate":"a=candidate:1 1 TCP 1 ::1 80 typ host"]) == nil)
        var pad = NativePadState(slot: 2)
        var profile = NativePadProfile()
        profile.leftDeadZone = 10
        profile.mapping = [0:1]
        pad.axes = [0.05,0,0,1]
        pad.buttons[0] = 1
        pad.buttons[6] = 0.5
        pad.apply(profile)
        let packet = NativeInputPacket(sequence: 1, milliseconds: 100)
        let bytes = packet.gamepad(slot: 2, axes: pad.axes, buttons: pad.buttons, guide: true)
        precondition(bytes.count == 38 && bytes[15] == 2 && bytes[16] == 34)
        precondition(bytes[18] == 0 && bytes[25] == 128 && bytes[27] == 127)
        precondition(NativeKey.virtual(4) == 65 && packet.keyboard(code: 65, pressed: true).last == 65)
        let vibration = NativeInputPacket.Vibration(hex("8000000164320000fa00000001"))
        precondition(vibration?.duration == 250 && vibration?.motors == [1,0.5,0,0])
        precondition(NativeInputPacket.Vibration(Data()) == nil)
    }

    @MainActor
    static func deviceSignIn() async throws {
        let id = UUID().uuidString
        let challenge = #"{"verification_uri":"https://microsoft.com/devicelogin","device_code":"private-value","user_code":"TEST1234","expires_in":60,"interval":2}"#
        var time = Date(timeIntervalSince1970: 1000)
        var waits = [Int](), count = 0, shown = 0
        let api = NativeAuthProtocol(clientID: id) { request in
            precondition(request.url?.host == "login.microsoftonline.com" && request.httpMethod == "POST")
            let body = String(decoding: request.httpBody!, as: UTF8.self)
            precondition(body.contains("client_id=" + id))
            if request.url?.lastPathComponent == "devicecode" {
                precondition(body.contains("XboxLive.signin"))
                return (data(challenge), 200)
            }
            precondition(body.contains("device_code=private-value") && !body.contains("TEST1234"))
            count += 1
            if count == 1 { return (data(#"{"error":"authorization_pending"}"#), 400) }
            if count == 2 { return (data(#"{"error":"slow_down"}"#), 400) }
            return (data(#"{"access_token":"success","refresh_token":"refresh"}"#), 200)
        }
        let tokens = try await api.deviceTokens(show: { prompt in
            shown += 1
            precondition(prompt.code == "TEST1234" && !String(reflecting: prompt).contains(prompt.code))
            precondition(prompt.expires.timeIntervalSince(time) == 60)
        }, now: { time }, sleep: { time.addTimeInterval(Double($0)); waits.append($0) })
        precondition(shown == 1 && waits == [2,2,7] && tokens.access_token == "success")
        let rejected = NativeAuthProtocol(clientID: id) { request in
            if request.url?.lastPathComponent == "devicecode" { return (data(challenge), 200) }
            return (data(#"{"error":"authorization_declined"}"#), 400)
        }
        do {
            _ = try await rejected.deviceTokens(show: { _ in }, sleep: { _ in })
            fatalError("accepted denied pairing")
        } catch NativeAuthError.declined {}
        do {
            _ = try await rejected.deviceTokens(show: { _ in }, now: { time }, sleep: { _ in time.addTimeInterval(60) })
            fatalError("polled after expiry")
        } catch NativeAuthError.codeExpired {}
        do {
            _ = try await rejected.deviceTokens(show: { _ in }, sleep: { _ in throw CancellationError() })
            fatalError("ignored cancellation")
        } catch is CancellationError {}
        for (client, expected) in [(id, NativeAuthError.response), ("", .unconfigured)] {
            let invalid = NativeAuthProtocol(clientID: client) { _ in
                precondition(!client.isEmpty)
                return (data(challenge.replacingOccurrences(of: "microsoft.com", with: "example.org")), 200)
            }
            do {
                _ = try await invalid.deviceTokens(show: { _ in fatalError("displayed invalid challenge") })
                fatalError("accepted invalid pairing")
            } catch let error as NativeAuthError { precondition(error == expected) }
        }
    }

    static func main() async throws {
        try await deviceSignIn()
        let login = try await auth()
        try await cloud(login)
        try await consoleAccess(login)
        video()
        rtc()
        var config = NativeConfiguration()
        let preset: [String:Any] = ["id":7,"name":"Keys", "data":["mapping":["100":["KeyW"],"2":["Space"]]]]
        config.importLegacy(["stream":["video.brightness":300,"mkb.p2.slot":2,"mkb.p2.preset.mappingId":7],
                             "games":["123":["audio.volume":70]], "presets":["virtual_controllers":[preset]],
                             "global":["audio.mic.onPlaying":true,"stream.locale":"en-GB"]])
        precondition(!config.microphone && config.locale == "en-GB")
        var virtual = NativePadState(slot: 1, connected: false)
        config.keys[config.options.secondKeyPreset].apply([32,87],motion:(0,0),to:&virtual)
        precondition(virtual.connected && virtual.buttons[2] == 1 && virtual.axes[1] == -1)
        precondition(config.options.brightness == 150 && config.games["xbox:123"]?.gain == 70)
        config.importLegacy(["stream":["video.brightness":75]])
        let copy = try JSONDecoder().decode(NativeConfiguration.self, from: JSONEncoder().encode(config))
        precondition(copy == config && copy.options.brightness == 150)
        print("ok   native sign-in, provisioning, signal, decoder, pacing, RTC, input and preferences")
    }
}
