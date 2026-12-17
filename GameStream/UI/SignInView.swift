import SwiftUI
import AuthenticationServices

/// The sign-in surface: Microsoft's own page, unmodified.
///
/// GameStream does not build a login URL and does not inject anything here.
/// 1.x constructed a legacy `login.srf?wp=MBI_SSL` request and then declared
/// success when a cookie with a familiar-looking name appeared. Those cookies
/// are not what xbox.com/play streams with, which is why sign-in appeared to
/// work and then the player asked the user to sign in again. Letting the site
/// run its own flow produces the tokens the cloud service actually checks.
struct SignInView: View {
    @EnvironmentObject private var auth: XboxAuth
    @Environment(\.dismiss) private var dismiss

    @State private var reloadToken = 0
    @State private var passkeyMessage: String?
    @State private var requestingPasskeys = false
    @State private var showPasskeyHelp = false

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                XboxWebView(role: .signIn, url: XboxAuth.playURL, reloadToken: reloadToken)
                    .ignoresSafeArea(edges: .bottom)

                statusBar
            }
            .navigationTitle("Sign in")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task { await preparePasskeys() }
                    } label: {
                        if requestingPasskeys {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "person.badge.key")
                        }
                    }
                    .disabled(requestingPasskeys)
                    .accessibilityLabel("Use a Microsoft passkey")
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
            .alert("Microsoft passkeys", isPresented: $showPasskeyHelp) {
                Button("Continue", role: .cancel) { }
            } message: {
                Text(passkeyMessage ?? "Choose a passkey on Microsoft's sign-in page.")
            }
            .task {
                auth.beginWatching()
                await auth.refresh(reason: "sign-in opened")
            }
            .onDisappear { auth.endWatching() }
            .onChange(of: auth.state) { _, state in
                // Close the moment a real streaming token exists, so nobody has
                // to guess whether the sign-in "took".
                if state.isSignedIn { dismiss() }
            }
        }
    }

    /// WebKit owns the WebAuthn ceremony. Never manufacture an assertion,
    /// intercept credentials, or treat access permission as an Xbox login.
    @MainActor
    private func preparePasskeys() async {
        guard !requestingPasskeys else { return }
        requestingPasskeys = true
        defer { requestingPasskeys = false }

        let manager = ASAuthorizationWebBrowserPublicKeyCredentialManager()
        var state = manager.authorizationStateForPlatformCredentials
        if state == .notDetermined {
            state = await manager.requestAuthorizationForPublicKeyCredentials()
        }
        guard !Task.isCancelled, !auth.state.isSignedIn else { return }

        switch state {
        case .authorized:
            passkeyMessage = "Passkey access is allowed. Choose Sign-in options, then your passkey on Microsoft's page. iOS will show its credential picker if the website and app are eligible."
        case .denied:
            passkeyMessage = "iOS did not grant browser passkey access. You can still try Microsoft's passkey option, or use your password, Authenticator, or another sign-in method. Sideloaded apps may not qualify for passkey access."
        case .notDetermined:
            passkeyMessage = "Passkey access has not been granted. Choose a sign-in method on Microsoft's page."
        @unknown default:
            passkeyMessage = "Choose a sign-in method on Microsoft's page."
        }
        showPasskeyHelp = true
    }

    private var statusBar: some View {
        HStack(spacing: 12) {
            if auth.state.isSignedIn {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .accessibilityHidden(true)
            } else {
                ProgressView().controlSize(.small)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(auth.state.isSignedIn ? "Signed in" : "Waiting for Xbox sign-in")
                    .font(.footnote.weight(.semibold))
                Text(auth.state.isSignedIn
                     ? "Cloud gaming is ready."
                     : "Finish signing in above. This closes itself when Xbox is ready.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            Button("Check") {
                Task { await auth.refresh(reason: "manual check") }
            }
            .font(.footnote.weight(.semibold))
            .buttonStyle(.glass)
            .buttonBorderShape(.capsule)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .glassEffect(.regular, in: Theme.cardShape)
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
    }
}

/// Shown instead of the app when there is no usable Xbox session.
struct WelcomeView: View {
    @Environment(\.menuInk) private var ink
    @Environment(\.interfaceMotion) private var motion
    @Environment(\.reloadStyle) private var reload
    @EnvironmentObject private var auth: XboxAuth
    @ScaledMetric(relativeTo: .largeTitle) private var headingSize: CGFloat = 46
    @State private var showingSignIn = false
    @State private var appear = false

    var body: some View {
        ZStack {
            AuroraBackground()

            GeometryReader { geometry in
                ScrollView {
                    VStack(alignment: .leading, spacing: 26) {
                        ArcveilArt(name: "ArcveilPortal")
                            .frame(height: 180)
                            .clipShape(Theme.heroShape)

                        VStack(alignment: .leading, spacing: 10) {
                            Text(reload ? "ARCVEIL" : "Arcveil")
                                .font(reload ? ink.type(headingSize) : .system(size: headingSize, weight: .bold, design: .rounded))
                            Text("Your games. Anywhere.")
                                .font(.title3)
                                .foregroundStyle(.secondary)
                        }

                        Text("Sign in with your Microsoft account to play the games included "
                             + "with Xbox Game Pass Ultimate. Use your password or a passkey when Microsoft offers it.")
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)

                        Button {
                            showingSignIn = true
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
        .sheet(isPresented: $showingSignIn) {
            SignInView().environmentObject(auth)
        }
    }
}
