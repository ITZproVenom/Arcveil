import Foundation

// Exercise the production Swift builders using the digest-checked asset.
@main struct BetterXCloudChecks {
    static func main() throws {
        let source = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
        let dir = URL(fileURLWithPath: CommandLine.arguments[2])
        precondition(BetterXCloudPlayer.makeScript(verified: "main();") == nil)
        precondition(WebScripts.legacyBootstrap("not a script") == nil)
        guard let legacy = WebScripts.legacyBootstrap(source),
              let player = BetterXCloudPlayer.makeScript(verified: source) else {
            fatalError("Review the pinned Better xCloud component boundaries")
        }
        let port = try String(contentsOfFile: CommandLine.arguments[3], encoding: .utf8)
        let prefs = WebScripts.betterXCloudPrefsJS(
            global: ["touchController.mode": "all", "touchController.autoOff": false],
            stream: ["video.brightness": 100, "stats.showWhenPlaying": false])
        let play = WebScripts.playBootstrap(port, preferences: prefs, generation: 83)
        try play.write(to: dir.appendingPathComponent("play.js"), atomically: true, encoding: .utf8)
        try legacy.write(to: dir.appendingPathComponent("legacy.js"), atomically: true, encoding: .utf8)
        try player.write(to: dir.appendingPathComponent("player.js"), atomically: true, encoding: .utf8)
    }
}
