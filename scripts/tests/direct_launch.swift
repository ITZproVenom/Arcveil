import Foundation

@main
struct DirectLaunchChecks {
    static func main() {
        let id = "9NV0ZMV5GB11"
        precondition(DirectLaunch.productID(in: "  9nv0zmv5gb11  ") == id)
        precondition(DirectLaunch.productID(in: "9NV0ZMV5GB1") == nil)
        precondition(DirectLaunch.productID(in: "9NV0ZMV5GB1é") == nil)
        precondition(DirectLaunch.productID(in: "ABCDEFGHIJKL") == nil)
        let links = [
            "https://play.xbox.com/products/\(id)/sample-game",
            "https://www.xbox.com/en-IN/play/games/sample-game/\(id)",
            "https://play.xbox.com/play/launch/sample-game/\(id)",
            "https://play.xbox.com/stream/\(id)/sample-game",
            "https://www.xbox.com/en-IN/games/store/sample-game/\(id)/0017/9PWFKCT9JGKL"
        ]
        for link in links {
            let result = DirectLaunch.productID(inLink: link)
            precondition(result?.id == id && result?.slug == "sample-game", link)
        }
        for link in [
            "https://notxbox.com/play/games/sample-game/\(id)",
            "https://xbox.com.example.org/play/games/sample-game/\(id)",
            "http://www.xbox.com/play/games/sample-game/\(id)",
            "https://www.xbox.com/other/sample-game/\(id)"
        ] { precondition(DirectLaunch.productID(inLink: link) == nil, link) }
        print("direct launch product ID and link checks passed")
    }
}
