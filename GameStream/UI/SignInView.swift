import SwiftUI
import SafariServices

/// Xbox owns the session. Arcveil only observes readiness on the Play origin.
enum XboxSignInRoute: String, CaseIterable, Identifiable {
    case xbox, microsoft, code, passkey
    var id: String { rawValue }
    @MainActor var url: URL {
        switch self {
        case .xbox: XboxAuth.playURL
        case .microsoft: XboxSessionPolicy.microsoft
        case .code, .passkey: XboxSessionPolicy.pairing
        }
    }
    var title: String {
        switch self {
        case .xbox: "Xbox sign-in"
        case .microsoft: "Microsoft account"
        case .code: "Sign in with a code"
        case .passkey: "Microsoft passkey"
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

    var body: some View {
        NavigationStack {
            XboxWebView(role: .signIn,
                        url: route.url,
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
                auth.endWatching()
                guard route != .microsoft else { return }
                auth.beginWatching()
                if verified { dismiss(); return }
                await auth.refresh(reason: "sign-in opened")
            }
            .onDisappear { auth.endWatching() }
            .onChange(of: verified) { _, ready in
                guard ready else { return }
                if verifying { verifying = false }
                else { dismiss() }
            }
        }
    }

    private var statusBar: some View {
        VStack(spacing: 7) {
            HStack(spacing: 10) {
                if auth.isChecking && route != .microsoft { ProgressView().controlSize(.small) }
                else { Image(systemName: route == .code ? "qrcode" : "person.badge.key") }
                Text(route == .passkey ? "Remember the code Xbox shows above. Enter it in Safari, then choose your Microsoft passkey if offered." :
                    route == .code ? "On another device, visit xbox.com/tvsetup and enter the code shown by Xbox." :
                    route == .microsoft ? "Sign in with Microsoft, then continue to Xbox." :
                    verified ? "Cloud gaming is ready." : "Finish sign-in on Xbox. Arcveil checks automatically.")
                    .font(.footnote).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if route != .microsoft {
                    Button("Check") { Task { await auth.refresh(reason: "manual check") } }
                        .disabled(auth.isChecking)
                }
            }
            if route == .passkey {
                Button {
                    verifying = true
                } label: {
                    Label("Verify code in Safari", systemImage: "person.badge.key")
                        .frame(maxWidth: .infinity, minHeight: 38)
                }
                .buttonStyle(.borderedProminent)
            } else {
                Button {
                    route = route == .xbox ? .code : .xbox
                } label: {
                    Text(route == .xbox ? "Sign in with a code" : "Continue to Xbox")
                        .font(.subheadline.bold()).frame(maxWidth: .infinity, minHeight: 38)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(.regularMaterial)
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

                        Text("Sign in here with your Microsoft account or use another device to approve a code from Xbox.")
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)

                        Button {
                            method = .xbox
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

                        Button {
                            method = .passkey
                        } label: {
                            Label("Use a passkey", systemImage: "person.badge.key")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }.buttonStyle(.bordered)

                        Button {
                            method = .code
                        } label: {
                            Label("Sign in with a code", systemImage: "qrcode")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }.buttonStyle(.bordered)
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
        .fullScreenCover(item: $method) { selection in
            SignInView(route: selection).environmentObject(auth)
        }
    }
}
