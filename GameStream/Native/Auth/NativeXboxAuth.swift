import Foundation
import AuthenticationServices
import Security
import CryptoKit
import UIKit

/// Never send an authorization header or credentials to a redirect destination.
final class CloudHTTPS: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let shared = CloudHTTPS()
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 35
        return URLSession(configuration: config, delegate: shared, delegateQueue: nil)
    }()

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    static func send(_ request: URLRequest) async throws -> (Data, Int) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http.statusCode)
    }
}

@MainActor
final class NativeXboxAuth: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = NativeXboxAuth()
    private var window: UIWindow?
    private var session: ASWebAuthenticationSession?
    private var completion: CheckedContinuation<URL, Error>?
    private var cached: NativeLogin?
    private var pending: Task<NativeLogin, Error>?
    private var generation = 0
    private let clientID = NativeAuthProtocol.configuredID(
        Bundle.main.object(forInfoDictionaryKey: "ArcveilMicrosoftClientID") as? String)
    var isConfigured: Bool { clientID != nil }

    private var key: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.arcveil.app.native",
         kSecAttrAccount as String: clientID ?? ""]
    }

    private func read() throws -> String {
        var request = key
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { throw NativeAuthError.signInRequired }
        guard status == errSecSuccess, let data = result as? Data,
              let token = String(data: data, encoding: .utf8), !token.isEmpty else { throw NativeAuthError.keychain }
        return token
    }

    private func save(_ refresh: String) throws {
        guard !refresh.isEmpty else { throw NativeAuthError.signInRequired }
        let attributes: [String: Any] = [
            kSecValueData as String: Data(refresh.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        var status = SecItemUpdate(key as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(key.merging(attributes) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw NativeAuthError.keychain }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        window ?? ASPresentationAnchor()
    }

    private func finish(_ result: Result<URL, Error>) {
        let waiter = completion
        completion = nil
        session = nil
        window = nil
        waiter?.resume(with: result)
    }

    private func open(_ url: URL, generation id: Int) async throws -> URL {
        guard let anchor = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive })?.keyWindow else {
            throw NativeAuthError.unavailable
        }
        window = anchor
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { waiter in
                completion = waiter
                let auth = ASWebAuthenticationSession(url: url, callbackURLScheme: NativeAuthProtocol.callbackScheme) {
                    [weak self] url, _ in
                    Task { @MainActor in
                        guard let self, id == self.generation else { return }
                        if let url { self.finish(.success(url)) }
                        else { self.finish(.failure(NativeAuthError.declined)) }
                    }
                }
                session = auth
                auth.presentationContextProvider = self
                auth.prefersEphemeralWebBrowserSession = true
                if !auth.start() { finish(.failure(NativeAuthError.unavailable)) }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, self.generation == id else { return }
                self.session?.cancel()
                self.finish(.failure(CancellationError()))
            }
        }
    }

    private func encoded<D: DataProtocol>(_ data: D) -> String {
        Data(data).base64EncodedString().replacingOccurrences(of: "=", with: "")
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
    }

    private func random() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, 32, &bytes) == errSecSuccess else {
            throw NativeAuthError.unavailable
        }
        return encoded(Data(bytes))
    }

    private func api() throws -> NativeAuthProtocol {
        guard let clientID else { throw NativeAuthError.unconfigured }
        return NativeAuthProtocol(clientID: clientID, send: CloudHTTPS.send)
    }

    func signIn(showCode: ((NativeAuthProtocol.DevicePrompt) -> Void)? = nil) async throws -> NativeLogin {
        reset()
        let id = generation
        let service = try api()
        let tokens: NativeAuthProtocol.Tokens
        if let showCode {
            tokens = try await service.deviceTokens(show: showCode)
        } else {
            let verifier = try random(), state = try random()
            let challenge = encoded(Data(SHA256.hash(data: Data(verifier.utf8))))
            let url = try service.authorizationURL(challenge: challenge, state: state)
            let response = try await open(url, generation: id)
            let code = try NativeAuthProtocol.code(from: response, state: state)
            tokens = try await service.exchange(code: code, verifier: verifier)
        }
        try Task.checkCancellation()
        guard id == generation else { throw CancellationError() }
        let login = try await service.login(access: tokens.access_token)
        try Task.checkCancellation()
        guard id == generation else { throw CancellationError() }
        guard let refresh = tokens.refresh_token else { throw NativeAuthError.signInRequired }
        try save(refresh)
        cached = login
        return login
    }

    func refresh(force: Bool = false) async throws -> NativeLogin {
        if let pending { return try await pending.value }
        if !force, let cached, cached.expires.timeIntervalSinceNow > 120 { return cached }
        let id = generation
        let service = try api()
        pending = Task { () throws -> NativeLogin in
            let tokens = try await service.renew(read())
            guard id == generation else { throw CancellationError() }
            if let replacement = tokens.refresh_token { try save(replacement) }
            let login = try await service.login(access: tokens.access_token)
            guard id == generation else { throw CancellationError() }
            cached = login
            return login
        }
        guard let pending else { throw CancellationError() }
        defer { if id == generation { self.pending = nil } }
        return try await pending.value
    }

    func transferToken() async throws -> String {
        if let pending { _ = try await pending.value }
        return try await api().transfer(read())
    }

    func reset() {
        generation &+= 1
        pending?.cancel()
        pending = nil
        session?.cancel()
        finish(.failure(CancellationError()))
        cached = nil
    }

    func signOut() throws {
        reset()
        let status = SecItemDelete(key as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound { throw NativeAuthError.keychain }
    }
}
