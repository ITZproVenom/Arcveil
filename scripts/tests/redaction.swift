import Foundation

@main
struct RedactionChecks {
    static func main() {
        for (input, secret) in [
            ("Authorization: Bearer short123", "short123"),
            ("Bearer short456", "short456"),
            ("Cookie: a=first; b=second", "second"),
            ("https://example.com/callback?code=1234&ok=yes", "1234"),
            ("https://example.com/callback?sig=secret123", "secret123"),
            ("Authorization: XBL3.0 x=userhash;credential", "credential"),
            ("account test@example.com", "test@example.com")
        ] {
            precondition(!Redaction.apply(input).contains(secret), "credential was not redacted")
        }
        precondition(Redaction.apply("stream playing at 1080p") == "stream playing at 1080p")
        print("redaction checks passed")
    }
}
