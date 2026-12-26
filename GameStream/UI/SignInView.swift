import SwiftUI
import SafariServices
import AuthenticationServices

/// Xbox owns the session. Arcveil only observes readiness on the Play origin.
enum XboxSignInRoute: String, CaseIterable, Identifiable {
    case xbox, microsoft, code, privatePairing
    var isPairing: Bool { self == .code || self == .privatePairing }
    var id: String { rawValue }
    @MainActor var url: URL {
        switch self {
        case .xbox: XboxAuth.playURL
        case .microsoft: XboxSessionPolicy.microsoft
        case .code, .privatePairing: XboxSessionPolicy.pairing
        }
    }
    var title: String {
        switch self {
        case .xbox: "Xbox sign-in"
        case .microsoft: "Microsoft account"
        case .code: "Xbox code or passkey"
        case .privatePairing: "Private sign-in"
        }
    }
}

struct SignInView: View {
    @EnvironmentObject private var auth: XboxAuth
    @Environment(\.dismiss) private var dismiss

    @State private var route: XboxSignInRoute
    @State private var reloadToken = 0
    private let recovery: Bool

    init(route: XboxSignInRoute = .xbox, recovery: Bool = false) {
        _route = State(initialValue: route)
        self.recovery = recovery
    }

    private var verified: Bool {
        route != .microsoft && auth.state.isSignedIn && !auth.renewalRequired
    }

    @State private var verifying = false
    @State private var approval = XboxPasskeyApproval()

    var body: some View {
        NavigationStack {
            XboxSignInWebView(route: route,
                        reloadToken: reloadToken,
                        onMicrosoftLanding: { if route == .microsoft { route = .xbox } })
                .id(route)
                .safeAreaInset(edge: .bottom, spacing: 0) { statusBar }
            .navigationTitle(recovery && route == .xbox ? "Reconnect Xbox" : route.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        if route.isPairing {
                            Button("Verify in Safari") { verifying = true }
                            Divider()
                        }
                        ForEach(XboxSignInRoute.allCases) { method in
                            Button(method.title) { route = method }
                        }
                    } label: {
                        Image(systemName: "person.badge.key")
                    }
                    .accessibilityLabel("Sign-in options")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        reloadToken &+= 1
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("Reload the page")
                }
            }
            .sheet(isPresented: $verifying, onDismiss: {
                if verified { dismiss() }
                else {
                    auth.beginWatching()
                    Task { await auth.refresh(reason: "pairing returned") }
                }
            }) {
                XboxVerification()
                    .ignoresSafeArea()
            }
            .task(id: route) {
                approval.cancel()
                auth.endWatching()
                guard route != .microsoft else { return }
                auth.beginWatching()
                if verified { dismiss(); return }
                await auth.refresh(reason: "sign-in opened")
            }
            .onDisappear {
                approval.cancel()
                auth.endWatching()
            }
            .onChange(of: verified) { _, ready in
                guard ready else { return }
                approval.cancel()
                if verifying { verifying = false }
                else { dismiss() }
            }
        }
    }

    private var statusBar: some View {
        VStack(spacing: 7) {
            HStack(spacing: 10) {
                if auth.isChecking && route != .microsoft { ProgressView().controlSize(.small) }
                else { Image(systemName: route.isPairing ? "qrcode" : "person.badge.key") }
                Text(route == .privatePairing ? "Remember the code above. This won’t replace your saved Xbox login." :
                    route.isPairing ? "Remember the code above. Enter it on Microsoft’s site, then choose your saved passkey." :
                    route == .microsoft ? "Sign in with Microsoft, then continue to Xbox." :
                    verified ? "Cloud gaming is ready." :
                    auth.lastError != nil ? "Check again after signing in." : "Finish sign-in on Xbox. Arcveil checks automatically.")
                    .font(.footnote).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if route != .microsoft {
                    Button("Check") { Task { await auth.refresh(reason: "manual check") } }
                        .disabled(auth.isChecking)
                }
            }
            if let error = auth.lastError { Text(error).font(.footnote).foregroundStyle(.orange) }
            if route.isPairing {
                Button {
                    let started = approval.start(in: auth.loginWindow, isPrivate: route == .privatePairing) {
                        auth.beginWatching()
                        Task { await auth.refresh(reason: "pairing returned") }
                    }
                    if !started { verifying = true }
                } label: {
                    Label("Continue on this device", systemImage: "person.badge.key")
                        .frame(maxWidth: .infinity, minHeight: 38)
                }
                .buttonStyle(.borderedProminent)
                Text("Use Face ID or Touch ID if prompted. Only approve a code you requested.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Button {
                    route = route == .xbox ? .code : .xbox
                } label: {
                    Text(route == .xbox ? "Use a saved passkey" : "Continue to Xbox")
                        .font(.subheadline.bold()).frame(maxWidth: .infinity, minHeight: 38)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(.regularMaterial)
    }
}

/// Keep the Xbox pairing document alive while iOS handles Microsoft’s passkey.
/// There is no OAuth redirect in this flow. Dismissing the system sheet is
/// never proof of login. Only the original Xbox document can confirm access.
@MainActor
private final class XboxPasskeyApproval: NSObject, ASWebAuthenticationPresentationContextProviding {
    private weak var anchor: ASPresentationAnchor?
    private var session: ASWebAuthenticationSession?
    private var attempt: UUID?

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        anchor ?? ASPresentationAnchor()
    }

    func start(in window: UIWindow?, isPrivate: Bool, finished: @escaping @MainActor () -> Void) -> Bool {
        if session != nil { return true }
        guard let window else { return false }
        anchor = window
        let id = UUID()
        attempt = id
        let sheet = ASWebAuthenticationSession(url: XboxSessionPolicy.passkeyVerification,
                                               callbackURLScheme: nil) { [weak self] _, _ in
            Task { @MainActor in
                guard let self, self.attempt == id else { return }
                self.attempt = nil
                self.session = nil
                self.anchor = nil
                finished()
            }
        }
        sheet.presentationContextProvider = self
        sheet.prefersEphemeralWebBrowserSession = isPrivate
        session = sheet
        guard sheet.start() else { cancel(); return false }
        return true
    }

    func cancel() {
        attempt = nil
        session?.cancel()
        session = nil
        anchor = nil
    }
}

/// Keep the Xbox pairing page alive behind Safari. Only the user can see
/// or enter the code. Closing Safari never confirms that sign-in succeeded.
private struct XboxVerification: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(dismiss: dismiss) }

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let browser = SFSafariViewController(url: XboxSessionPolicy.verification)
        browser.delegate = context.coordinator
        return browser
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}

    final class Coordinator: NSObject, SFSafariViewControllerDelegate {
        let dismiss: DismissAction
        init(dismiss: DismissAction) { self.dismiss = dismiss }
        @MainActor func safariViewControllerDidFinish(_ controller: SFSafariViewController) { dismiss() }
    }
}

/// Shown instead of the app when there is no usable Xbox session.
struct WelcomeView: View {
    @State private var nativeMenu = false
    @State private var videoCheck = false
    @State private var deviceLogin = false
    @Environment(\.menuInk) private var ink
    @Environment(\.interfaceMotion) private var motion
    @Environment(\.reloadStyle) private var reload
    @EnvironmentObject private var auth: XboxAuth
    @ScaledMetric(relativeTo: .largeTitle) private var headingSize: CGFloat = 46
    @State private var method: XboxSignInRoute?
    @State private var appear = false

    var body: some View {
        ZStack {
            AuroraBackground()

            GeometryReader { geometry in
                ScrollView {
                    VStack(alignment: .leading, spacing: 26) {
                        Group {
                            if ink.alternate { LiveMenuArt(surface: .cover) }
                            else { ArcveilArt(name: "ArcveilPortal") }
                        }
                        .frame(height: 154)
                        .clipShape(Theme.heroShape)

                        VStack(alignment: .leading, spacing: 10) {
                            Text(reload ? "ARCVEIL" : "Arcveil")
                                .font(reload ? ink.type(headingSize) : .system(size: headingSize, weight: .bold, design: .rounded))
                            Text("Your games. Anywhere.")
                                .font(.title3)
                                .foregroundStyle(.secondary)
                        }

                        Button {
                            if auth.usesSystemSignIn { Task { await auth.nativeSignIn() } }
                            else { method = .xbox }
                        } label: {
                            HStack {
                                Text("Continue with Microsoft").font(.headline)
                                Spacer()
                                Image(systemName: "arrow.up.right")
                            }
                            .padding(.horizontal, 18)
                            .padding(.vertical, 16)
                        }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.roundedRectangle(radius: reload ? 2 : 14))
                        .tint(reload ? ink.signal : nil)
                        .reloadEntry(.row, index: 3)
                        .disabled(auth.usesSystemSignIn && auth.isChecking)

                        Menu {
                            if auth.usesSystemSignIn {
                                Button("Use a Microsoft device code", systemImage: "number.square") {
                                    deviceLogin = true
                                }.disabled(auth.isChecking)
                            } else {
                                Button("Use a saved passkey", systemImage: "person.badge.key") { method = .code }
                                Button("Private sign-in", systemImage: "person.crop.circle.dashed") { method = .privatePairing }
                            }
                            if NativeXboxAuth.shared.isConfigured {
                                Button(auth.usesSystemSignIn ? "Use Xbox web sign-in" : "Use iOS system sign-in") {
                                    Task { await auth.chooseSystemSignIn(!auth.usesSystemSignIn) }
                                }.disabled(auth.isChecking)
                            }
                            Divider()
                            Button("Stream settings", systemImage: "slider.horizontal.3") { nativeMenu = true }
                            Button("Test SDR and HDR", systemImage: "rectangle.on.rectangle") { videoCheck = true }
                        } label: {
                            Label("More options", systemImage: "ellipsis.circle")
                                .font(.callout).frame(maxWidth: .infinity, minHeight: 44)
                        }
                        if let error = auth.lastError { Text(error).font(.footnote).foregroundStyle(.orange) }
                        if auth.isChecking {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("Checking your Xbox session…")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .frame(maxWidth: 520)
                    .frame(minHeight: geometry.size.height, alignment: .center)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 28)
                    .opacity(appear ? 1 : 0)
                    .offset(y: appear || reload ? 0 : 16)
                }
                .scrollIndicators(.hidden)
            }
        }
        .task {
            withAnimation(reload ? motion.feedback : .smooth(duration: 0.5)) { appear = true }
        }
        .sheet(isPresented: $nativeMenu) { NativeStreamMenu() }
        .fullScreenCover(isPresented: $videoCheck) { NativeVideoCheck() }
        .sheet(isPresented: $deviceLogin) { MicrosoftDeviceSignIn() }
        .fullScreenCover(item: $method) { selection in
            SignInView(route: selection).environmentObject(auth)
        }
    }
}

/// Microsoft issues both codes. Only the short verification code is shown.
struct MicrosoftDeviceSignIn: View {
    @EnvironmentObject private var auth: XboxAuth
    @Environment(\.dismiss) private var dismiss
    @State private var prompt: NativeAuthProtocol.DevicePrompt?
    @State private var attempt = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    if let prompt {
                        Text("Enter this code on Microsoft’s site. Only approve a request for Arcveil that you started.")
                        Text(prompt.code).font(.largeTitle.monospaced().bold())
                            .minimumScaleFactor(0.6).lineLimit(1).privacySensitive()
                        Text(timerInterval: Date.distantPast...prompt.expires, countsDown: true)
                            .font(.headline.monospacedDigit()).foregroundStyle(.secondary)
                        Text(prompt.verificationURL.absoluteString).font(.callout)
                        Link("Open Microsoft on this device", destination: prompt.verificationURL)
                            .buttonStyle(.borderedProminent)
                        Text("You can also use another device. Leave this sheet open until the account is verified.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else if let error = auth.lastError {
                        Text(error)
                        Button("Get a new code") { attempt += 1 }.disabled(auth.isChecking)
                    } else {
                        ProgressView("Requesting a code from Microsoft…")
                    }
                }
                .multilineTextAlignment(.center).padding(24)
            }
            .navigationTitle("Microsoft device code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task(id: attempt) {
                await auth.nativeSignIn { prompt = $0 }
                guard !Task.isCancelled else { return }
                prompt = nil
                if auth.state.isSignedIn && !auth.renewalRequired { dismiss() }
            }
        }
    }
}
