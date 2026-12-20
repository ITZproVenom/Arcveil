import AVFoundation
import WebRTC
import QuartzCore

// Protocol and WebRTC integration adapted from iGreenLight (MIT, see Resources).
@MainActor
final class NativePeer: NSObject {
    static let factory: RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        return RTCPeerConnectionFactory(encoderFactory: RTCDefaultVideoEncoderFactory(), decoderFactory: NativeDecoderFactory())
    }()
    typealias JSON = [String: Any]
    private let pc: RTCPeerConnection
    private var channels: [String: RTCDataChannel] = [:]
    private var candidates: [RTCIceCandidate] = []
    private var complete = false
    private var handshake = false
    private var ready = false
    private var closed = false
    private var sequence: UInt32 = 0
    private var start = CACurrentMediaTime()
    private var video: RTCVideoTrack?
    private var audio: RTCAudioTrack?
    private var mic: RTCAudioTrack?
    private var volume = 100
    private let renderer: NativeVideoRenderer
    private var disconnected: Task<Void, Never>?
    private var statsTask: Task<Void, Never>?
    private var slots = Set<Int>()
    private var pads: [Int: NativePadState] = [:]
    private var guideDown = false
    private var presented: (Int, Int)?
    private var playing = false
    private var lastFrame: CFTimeInterval = 0
    private var requestedKeyframe = false
    private var lastStats: (time: Double, bytes: Double, frames: Double, decode: Double)?
    var onPlaying: ((Int, Int) -> Void)?
    var onStats: ((StreamStats) -> Void)?
    var onFailure: ((String) -> Void)?
    var onRumble: ((NativeInputPacket.Vibration) -> Void)?
    var onDialog: ((NativeDialog) -> Void)?
    var onTitle: ((String) -> Void)?
    var quality = "auto"
    var preferIPv6 = false

    init(renderer: NativeVideoRenderer) throws {
        self.renderer = renderer
        let config = RTCConfiguration()
        config.sdpSemantics = .unifiedPlan
        config.iceServers = [RTCIceServer(urlStrings: ["stun:stun.l.google.com:19302"])]
        config.continualGatheringPolicy = .gatherOnce
        config.bundlePolicy = .maxBundle
        config.rtcpMuxPolicy = .require
        config.audioJitterBufferFastAccelerate = true
        config.tcpCandidatePolicy = .disabled
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        guard let connection = Self.factory.peerConnection(with: config, constraints: constraints, delegate: nil)
        else { throw CloudFailure.unavailable }
        pc = connection
        super.init()
        pc.delegate = self
        let audioOptions = RTCRtpTransceiverInit(), videoOptions = RTCRtpTransceiverInit()
        audioOptions.direction = .sendRecv
        videoOptions.direction = .recvOnly
        guard pc.addTransceiver(of: .audio, init: audioOptions) != nil,
              pc.addTransceiver(of: .video, init: videoOptions) != nil else { close(); throw CloudFailure.invalid }
        for (label, proto) in [("control","controlV1"),("input","1.0"),("message","messageV1"),("chat","chatV1")] {
            let opt = RTCDataChannelConfiguration()
            opt.isOrdered = true
            opt.protocol = proto
            guard let channel = pc.dataChannel(forLabel: label, configuration: opt) else { close(); throw CloudFailure.invalid }
            channels[label] = channel
            channel.delegate = self
        }
        renderer.onPresented = { [weak self] timestamp, width, height in
            self?.didPresent(timestamp, width, height)
        }
    }

    func negotiate(_ api: XboxStreamingAPI, preferHEVC: Bool, bitrateKbps: Int, profile: String,
                   chatOnly: Bool = false) async throws {
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        let offer: RTCSessionDescription = try await withCheckedThrowingContinuation { waiter in
            pc.offer(for: constraints) { sdp, _ in
                if let sdp { waiter.resume(returning: sdp) } else { waiter.resume(throwing: CloudFailure.invalid) }
            }
        }
        let sdp = NativeSDP.offer(offer.sdp, preferHEVC: preferHEVC, bitrateKbps: bitrateKbps, profile: profile)
        try Task.checkCancellation()
        try await pc.setLocalDescription(RTCSessionDescription(type: .offer, sdp: sdp))
        let response = try await api.exchangeSDP(sdp, chatOnly: chatOnly)
        try Task.checkCancellation()
        try await pc.setRemoteDescription(RTCSessionDescription(type: .answer, sdp: response))
        for t in pc.transceivers {
            if let track = t.receiver.track as? RTCVideoTrack, video == nil {
                video = track
                track.add(renderer)
            }
            if let track = t.receiver.track as? RTCAudioTrack { audio = track; setVolume(volume) }
        }
        guard !chatOnly else { return }
        for _ in 0..<60 where !complete {
            try await Task.sleep(for: .milliseconds(50))
        }
        var local: [JSON] = candidates.map { ["candidate": "a=" + $0.sdp, "sdpMid": $0.sdpMid ?? "0",
                                            "sdpMLineIndex": Int($0.sdpMLineIndex)] }
        guard !local.isEmpty else { throw CloudFailure.interrupted }
        local.append(["candidate": "a=end-of-candidates", "sdpMid": "0", "sdpMLineIndex": 0])
        var remote = try await api.exchangeICE(local).compactMap(NativeSDP.Candidate.init)
        if preferIPv6 { remote.sort { $0.ipv6 && !$1.ipv6 } }
        var added = false
        for item in remote {
            try Task.checkCancellation()
            do {
                try await pc.add(RTCIceCandidate(sdp: item.sdp, sdpMLineIndex: item.index, sdpMid: item.mid))
                added = true
            } catch { continue }
        }
        guard added else { throw CloudFailure.interrupted }
        statsTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self, !self.closed else { return }
                let report = await withCheckedContinuation { waiter in
                    self.pc.statistics { waiter.resume(returning: $0) }
                }
                self.consume(report)
            }
        }
    }

    func setVolume(_ percent: Int) {
        volume = min(max(percent, 0), 600)
        audio?.source.volume = Double(volume) / 100
    }

    func setMic(_ enabled: Bool) async throws -> Bool {
        guard !closed, let audio = pc.transceivers.first(where: { $0.mediaType == .audio }) else { throw CloudFailure.invalid }
        if !enabled { mic?.isEnabled = false; audio.sender.track = nil; mic = nil; return false }
        guard await AVAudioApplication.requestRecordPermission(), !Task.isCancelled, !closed else {
            throw CloudFailure.denied
        }
        let track = Self.factory.audioTrack(withTrackId: "arcveil-chat")
        mic = track
        audio.sender.track = track
        track.isEnabled = true
        return true
    }

    func close() {
        guard !closed else { return }
        for slot in slots { announce(slot, false) }
        closed = true
        disconnected?.cancel()
        statsTask?.cancel()
        renderer.onPresented = nil
        mic?.isEnabled = false
        video?.remove(renderer)
        pc.delegate = nil
        for channel in channels.values { channel.delegate = nil; channel.close() }
        pc.close()
        channels.removeAll()
    }

    private func send(_ data: Data, _ name: String = "input") {
        guard !closed, let channel = channels[name], channel.readyState == .open else { return }
        if channel.bufferedAmount > 256 * 1024 || !channel.sendData(RTCDataBuffer(data: data, isBinary: true)) {
            onFailure?("Xbox input channel stalled.")
        }
    }
    private func json(_ value: JSON, _ name: String = "control") {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: .withoutEscapingSlashes) else { return }
        send(data, name)
    }
    private func message(_ target: String, _ content: JSON) {
        guard let payload = try? JSONSerialization.data(withJSONObject: content, options: .withoutEscapingSlashes) else { return }
        json(["type": "Message", "id": UUID().uuidString.lowercased(), "target": target, "cv": "",
              "content": String(decoding: payload, as: UTF8.self)], "message")
    }
    func answer(id: String, choice: Int?) {
        let body = choice.map { "{\"Result\":\($0)}" } ?? "{}"
        json(["type": "TransactionComplete", "id": id, "content": body, "cv": ""], "message")
    }

    func requestResolution() {
        let alias = ["720p": "720", "1080p": "1080", "1080p-hq": "1080HQ"][quality]
        if let alias { json(["message": "userRequestedResolutionUpdate", "resolutionAlias": alias]) }
    }
    private func activateIfReady() {
        guard !closed, handshake, !ready, channels["control"]?.readyState == .open,
              channels["input"]?.readyState == .open else { return }
        ready = true
        start = CACurrentMediaTime()
        // Fixed controlV1 protocol identifier. Account authorization happened during provisioning.
        json(["message": "authorizationRequest", "accessKey": "4BDB3609-C1F1-4195-9B37-FEFF45DA8B8E"])
        send(packet().hello)
        message("/streaming/systemUi/configuration", ["version": [0,2,0], "systemUis": [Int]()])
        message("/streaming/properties/clientappinstallidchanged", ["clientAppInstallId": UUID().uuidString.lowercased()])
        message("/streaming/characteristics/orientationchanged", ["orientation": 0])
        message("/streaming/characteristics/touchinputenabledchanged", ["touchInputEnabled": false])
        message("/streaming/characteristics/clientdevicecapabilities", [:])
        let (w,h) = quality == "720p" ? (1280,720) : (1920,1080)
        message("/streaming/characteristics/dimensionschanged", ["horizontal": w, "vertical": h,
                "preferredWidth": w, "preferredHeight": h, "safeAreaLeft": 0, "safeAreaTop": 0,
                "safeAreaRight": w, "safeAreaBottom": h, "supportsCustomResolution": true])
        requestResolution()
        json(["message": "videoKeyframeRequested", "ifrRequested": true])
        for (_, pad) in pads { sendPad(pad) }
        beginIfReady()
    }
    private func beginIfReady() {
        guard ready, let (w,h) = presented, !playing, !closed else { return }
        playing = true
        onPlaying?(w,h)
    }
    private func didPresent(_ timestamp: UInt32, _ width: Int, _ height: Int) {
        guard !closed else { return }
        presented = (width,height)
        lastFrame = CACurrentMediaTime()
        requestedKeyframe = false
        beginIfReady()
        if ready { send(packet().feedback(rtp: timestamp, presented: (lastFrame - start)*1000)) }
    }
    private func packet() -> NativeInputPacket {
        defer { sequence &+= 1 }
        return NativeInputPacket(sequence: sequence, milliseconds: (CACurrentMediaTime() - start)*1000)
    }
    private func announce(_ index: Int, _ added: Bool) {
        json(["message": "gamepadChanged", "gamepadIndex": index, "wasAdded": added])
    }
    func sendPad(_ pad: NativePadState) {
        pads[pad.slot] = pad
        guard ready, !closed else { return }
        if !pad.connected {
            if slots.remove(pad.slot) != nil { announce(pad.slot, false) }
            return
        }
        if slots.insert(pad.slot).inserted { announce(pad.slot, true) }
        send(packet().gamepad(slot: pad.slot, axes: pad.axes, buttons: pad.buttons, guide: pad.slot == 0 && guideDown))
    }
    func key(_ code: UInt8, _ pressed: Bool) {
        if ready { send(packet().keyboard(code: code, pressed: pressed)) }
    }
    func mouse(_ dx: Int, _ dy: Int, _ buttons: Int, _ sx: Int, _ sy: Int) {
        if ready { send(packet().mouse(x: dx, y: dy, buttons: buttons, wheelX: sx, wheelY: sy)) }
    }
    func guide() {
        guard ready, !guideDown else { return }
        guideDown = true
        let old = pads[0]
        var pad = old ?? NativePadState(slot: 0)
        pad.connected = true
        sendPad(pad)
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard let self, !self.closed else { return }
            self.guideDown = false
            self.sendPad(self.pads[0] ?? pad)
            if old?.connected != true, self.pads[0] == pad { self.sendPad(NativePadState(slot: 0, connected: false)) }
        }
    }
    private func received(_ label: String, _ data: Data) {
        guard !closed else { return }
        if label == "input", let packet = NativeInputPacket.Vibration(data) { onRumble?(packet); return }
        guard label == "message", let object = try? JSONSerialization.jsonObject(with: data) as? JSON else { return }
        if object["type"] as? String == "HandshakeAck" { handshake = true; activateIfReady(); return }
        let target = object["target"] as? String ?? ""
        let id = object["id"] as? String ?? ""
        let content = ((object["content"] as? String).flatMap {
            try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? JSON
        }) ?? [:]
        if target == "/streaming/systemUi/messages/ShowMessageDialog", let text = content["ContentText"] as? String {
            let options = (1...3).compactMap { content["CommandLabel\($0)"] as? String }.filter { !$0.isEmpty }
            onDialog?(NativeDialog(id: id, text: text, options: options.isEmpty ? ["OK"] : options))
            return
        }
        if target.hasSuffix("/titleinfo"), let number = content["xboxTitleId"] { onTitle?(String(describing: number)) }
        if object["type"] as? String == "TransactionStart" { answer(id: id, choice: nil) }
        if target.hasSuffix("/serverInitiatedDisconnect") { onFailure?("Xbox ended the stream.") }
    }

    private func consume(_ report: RTCStatisticsReport) {
        guard !closed else { return }
        let now = CACurrentMediaTime()
        if playing && now - lastFrame > 12 { onFailure?("Video stopped arriving."); return }
        if playing && now - lastFrame > 2 && !requestedKeyframe {
            requestedKeyframe = true
            json(["message":"videoKeyframeRequested", "ifrRequested":true])
        }
        var result = StreamStats()
        for entry in report.statistics.values {
            let v = entry.values
            func number(_ name: String) -> Double { (v[name] as? NSNumber)?.doubleValue ?? 0 }
            if entry.type == "candidate-pair", number("nominated") > 0 {
                result.rttMs = Int(number("currentRoundTripTime") * 1000)
                result.bytesReceived = UInt64(max(0, number("bytesReceived")))
                result.bytesSent = UInt64(max(0, number("bytesSent")))
            }
            guard entry.type == "inbound-rtp", v["kind"] as? String == "video", number("framesDecoded") > 0 else { continue }
            result.width = Int(number("frameWidth"))
            result.height = Int(number("frameHeight"))
            result.fps = Int(number("framesPerSecond").rounded())
            result.jitterMs = Int(number("jitter") * 1000)
            result.packetsLost = Int(number("packetsLost"))
            result.framesDropped = Int(number("framesDropped"))
            result.framesReplaced = renderer.replacedFrames
            (result.presentedFPS, result.renderP95ms) = renderer.report(at: now)
            let bytes = number("bytesReceived"), frames = number("framesDecoded"), decode = number("totalDecodeTime")
            if let previous = lastStats, now > previous.time {
                result.sampleSeconds = now - previous.time
                result.bitrateKbps = Int(max(0, bytes - previous.bytes) * 0.008 / result.sampleSeconds)
                result.decodeMs = Int(max(0, decode - previous.decode) * 1000 / max(1, frames - previous.frames))
            }
            lastStats = (now, bytes, frames, decode)
            if let id = v["codecId"] as? String, let mime = report.statistics[id]?.values["mimeType"] as? String {
                result.codec = String(mime.split(separator: "/").last ?? "").uppercased()
            }
            result.powerEfficientDecoder = v["powerEfficientDecoder"] as? Bool
        }
        if result.width > 0 { onStats?(result) }
    }
}

struct NativeDialog: Identifiable {
    let id: String
    let text: String
    let options: [String]
}

extension NativePeer: RTCPeerConnectionDelegate, RTCDataChannelDelegate {
    nonisolated func peerConnection(_ pc: RTCPeerConnection, didChange state: RTCSignalingState) {}
    nonisolated func peerConnection(_ pc: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    nonisolated func peerConnection(_ pc: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    nonisolated func peerConnectionShouldNegotiate(_ pc: RTCPeerConnection) {}
    nonisolated func peerConnection(_ pc: RTCPeerConnection, didChange state: RTCIceConnectionState) {
        Task { @MainActor [weak self] in
            guard let self, !self.closed else { return }
            self.disconnected?.cancel()
            if state == .failed { self.onFailure?("Couldn't connect to the Xbox video server.") }
            if state == .disconnected {
                self.disconnected = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(4))
                    if !Task.isCancelled { self?.onFailure?("The connection was interrupted.") }
                }
            }
        }
    }
    nonisolated func peerConnection(_ pc: RTCPeerConnection, didChange state: RTCIceGatheringState) {
        if state == .complete { Task { @MainActor [weak self] in self?.complete = true } }
    }
    nonisolated func peerConnection(_ pc: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        Task { @MainActor [weak self] in self?.candidates.append(candidate) }
    }
    nonisolated func peerConnection(_ pc: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    nonisolated func peerConnection(_ pc: RTCPeerConnection, didOpen channel: RTCDataChannel) {}
    nonisolated func dataChannelDidChangeState(_ channel: RTCDataChannel) {
        let state = channel.readyState, name = channel.label
        Task { @MainActor [weak self] in
            guard let self, !self.closed else { return }
            if state == .open {
                if name == "message" {
                    self.json(["type":"Handshake","id":UUID().uuidString.lowercased(),"version":"messageV1","cv":"0"], "message")
                }
                self.activateIfReady()
            } else if state == .closed && name != "chat" { self.onFailure?("Xbox closed the \(name) channel.") }
        }
    }
    nonisolated func dataChannel(_ channel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {
        let data = buffer.data, name = channel.label
        guard data.count < 512 * 1024 else { return }
        Task { @MainActor [weak self] in self?.received(name, data) }
    }
}
