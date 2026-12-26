import SwiftUI

/// Reuse the entitled catalogue for launches and visible cards. No credentials
/// are kept here. Wait times are per title and per region, with short-lived
/// negative caching and a maximum of three concurrent queries.
@MainActor
final class NativeGameCards: ObservableObject {
    static let shared = NativeGameCards()
    @Published private(set) var revision = 0
    private var region = ""
    private var titles = [String: NativeCloudTitle]()
    private var estimates = [String: (Int?, Date)]()
    private var inFlight = Set<String>()
    private var fetched = Date.distantPast

    func reset() {
        titles = [:]
        estimates = [:]
        region = ""
        revision += 1
    }

    func replace(_ list: [NativeCloudTitle], for name: String) {
        if region != name { estimates = [:] }
        region = name
        titles = Dictionary(list.map { ($0.productID, $0) }, uniquingKeysWith: { first, _ in first })
        fetched = Date()
        revision += 1
    }

    func title(_ game: Game, in name: String) -> NativeCloudTitle? {
        guard region == name, Date().timeIntervalSince(fetched) < 300 else { return nil }
        return titles[game.id.uppercased()]
    }

    func wait(for product: String) async -> Int? {
        guard let id = titles[product.uppercased()]?.titleID else { return nil }
        let version = revision
        for _ in 0..<50 {
            guard !Task.isCancelled, revision == version, XboxAuth.shared.state.isSignedIn,
                  !StreamCoordinator.shared.phase.isActive else { return nil }
            if let (value, date) = estimates[id], Date().timeIntervalSince(date) < 120 { return value }
            if inFlight.count < 3, inFlight.insert(id).inserted {
                defer { inFlight.remove(id) }
                guard let login = try? await XboxAuth.shared.streamingLogin(),
                      let server = try? login.region(named: NativePreferences.shared.config.region),
                      server.name == region, revision == version, !Task.isCancelled else { return nil }
                let value = try? await XboxStreamingAPI.native(login, server).waitTime(id)
                guard revision == version, !Task.isCancelled else { return nil }
                estimates[id] = (value,Date())
                return value
            }
            try? await Task.sleep(for: .milliseconds(150))
        }
        return nil
    }
}

struct NativeWaitBadge: View {
    let id: String
    @ObservedObject private var cards = NativeGameCards.shared
    @State private var seconds: Int?

    var body: some View {
        ZStack {
            if let seconds {
                Label(seconds < 60 ? "\(seconds)s" : "\(Int(ceil(Double(seconds)/60)))m", systemImage: "clock")
                    .font(.caption2.bold()).monospacedDigit().foregroundStyle(.white)
                    .padding(5).background(.black.opacity(0.75), in: Capsule()).padding(5)
                    .accessibilityLabel("Estimated wait \(seconds) seconds")
            }
        }
        .task(id: "\(id)-\(cards.revision)") {
            seconds = nil
            do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
            let time = await cards.wait(for: id)
            if !Task.isCancelled { seconds = time }
        }
        .allowsHitTesting(false)
    }
}
