import SwiftUI

/// Experimental web presentation only. The Xbox service remains responsible
/// for account, game, device eligibility and session authorization.
enum LabsWebProfile: String, CaseIterable, Identifiable {
    case standard, desktopEdge, consoleEdge
    var id: String { rawValue }
    static let key = "labs.webProfile"

    var title: String {
        switch self {
        case .standard: return "Standard Arcveil"
        case .desktopEdge: return "Desktop Edge"
        case .consoleEdge: return "Xbox-style Edge (experimental)"
        }
    }

    @MainActor static func userAgent(for role: XboxWebView.Role) -> String? {
        let standard = role == .stream ? XboxAuth.desktopUserAgent : nil
        guard AppInfo.channel == "labs", role != .signIn else { return standard }
        let profile = Self(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .standard
        switch profile {
        case .standard: return standard
        case .desktopEdge:
            return "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36 Edg/131.0.0.0"
        case .consoleEdge:
            return "Mozilla/5.0 (Windows NT 10.0; Win64; x64; Xbox; Xbox One) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36 Edg/131.0.0.0"
        }
    }
}

struct LabsProfileControls: View {
    @AppStorage(LabsWebProfile.key) private var profile = LabsWebProfile.standard.rawValue
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Arcveil Labs", systemImage: "flask.fill")
                .font(.headline)
            Picker("Web presentation", selection: $profile) {
                ForEach(LabsWebProfile.allCases) { item in
                    Text(item.title).tag(item.rawValue)
                }
            }
            Text("Changes the browser user agent on new Xbox pages. Restart the app after changing profiles. Does not change the underlying WebKit engine, ownership, entitlement or server eligibility. GTA VI playback is unverified.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button {
                openURL(URL(string: "https://play.xbox.com/remoteplay")!)
            } label: {
                Label("Official Xbox Remote Play", systemImage: "gamecontroller")
            }
            Text("Remote Play requires your own compatible Xbox console with remote features enabled.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
