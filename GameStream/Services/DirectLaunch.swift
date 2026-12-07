import Foundation

/// A title the app can start, even when its own catalogue has never heard of it.
///
/// The catalogue the app reads is the Game Pass list, which lags and leaves
/// out anything that is not part of the subscription. A title that has just
/// been announced, or one that is free to play, can be in the cloud and
/// still missing from that list - and a title that is missing from the list
/// cannot be started from the app at all.
///
/// Given its product id, the app can ask for it directly. Whether the cloud
/// then streams it is the service's decision, not the app's: the session is
/// created on Microsoft's side, and if the title is not hosted there, no
/// claim the client makes will produce a picture.
enum DirectLaunch {

    /// A product id on its own, such as "9NNFG8BQRCXL".
    static func productID(in text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Microsoft Store product IDs are 12 ASCII alphanumeric characters.
        // See Microsoft Learn, Xbox GDK DeepLinking sample.
        guard trimmed.utf8.count == 12 else { return nil }
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
        guard trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        guard trimmed.rangeOfCharacter(from: .letters) != nil,
              trimmed.rangeOfCharacter(from: .decimalDigits) != nil else { return nil }
        return trimmed.uppercased()
    }

    /// The product id inside an Xbox link.
    ///
    /// The store and player links both end in the product id, with the slug
    /// before it: play.xbox.com/games/warzone/9NNFG8BQRCXL, or
    /// www.xbox.com/play/games/warzone/9NNFG8BQRCXL.
    static func productID(inLink text: String) -> (id: String, slug: String)? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == "https",
              components.user == nil, components.password == nil,
              let host = components.host?.lowercased(),
              ["xbox.com", "www.xbox.com", "play.xbox.com"].contains(host) else { return nil }
        var parts = components.path.split(separator: "/").map(String.init)
        if let first = parts.first,
           first.range(of: #"^[a-zA-Z]{2,3}(?:-[a-zA-Z0-9]{2,8}){1,2}$"#,
                       options: .regularExpression) != nil {
            parts.removeFirst()
        }
        // Current product pages use /products/<ID>/<slug>; older Xbox
        // cloud links use /play/games/<slug>/<ID> or /games/<slug>/<ID>.
        if parts.count == 3, parts[0] == "products",
           let id = productID(in: parts[1]) {
            return (id, Game.slugify(parts[2]))
        }
        if parts.count == 3, parts[0] == "stream",
           let id = productID(in: parts[1]) {
            return (id, Game.slugify(parts[2]))
        }
        if parts.count == 4, parts[0] == "play",
           ["games", "launch"].contains(parts[1]),
           let id = productID(in: parts[3]) {
            return (id, Game.slugify(parts[2]))
        }
        if parts.count == 3, parts[0] == "games",
           let id = productID(in: parts[2]) {
            return (id, Game.slugify(parts[1]))
        }
        if parts.count >= 4, parts[0] == "games", parts[1] == "store",
           let id = productID(in: parts[3]) {
            return (id, Game.slugify(parts[2] == "p" ? id : parts[2]))
        }
        return nil
    }

    /// The title a product id refers to, as far as the app can tell.
    static func game(forID id: String, slug: String = "") -> Game {
        Game(id: id, slug: slug, title: id, tagline: "Opened by its product id")
    }
}
