import Foundation
import Testing
@testable import EdgeCore

@Suite struct WebAddressTests {
    // Checks that a host with no scheme gets https.
    @Test func textWithoutSchemeGetsHTTPS() {
        #expect(WebAddress.url(typed: "music.youtube.com") == URL(string: "https://music.youtube.com"))
        #expect(WebAddress.url(typed: "example.com/a/b?q=1#top") == URL(string: "https://example.com/a/b?q=1#top"))
    }

    // Checks that a host with a port and no scheme gets https, and is not read as a scheme.
    @Test func hostWithPortGetsHTTPS() {
        #expect(WebAddress.url(typed: "localhost:8080/x") == URL(string: "https://localhost:8080/x"))
    }

    // Checks that an http or https address stays as typed, in any case of the scheme.
    @Test func webSchemeStays() {
        #expect(WebAddress.url(typed: "http://a.example/p") == URL(string: "http://a.example/p"))
        #expect(WebAddress.url(typed: "HTTPS://A.example") == URL(string: "HTTPS://A.example"))
    }

    // Checks that spaces and new lines around the text are removed.
    @Test func surroundingSpaceIsRemoved() {
        #expect(WebAddress.url(typed: "  a.example \n") == URL(string: "https://a.example"))
    }

    // Checks that empty text, text with a space inside and an address with no host give no URL.
    @Test func textThatIsNotAnAddressIsRefused() {
        for bad in ["", "   ", "hello world", "https://", "http:///path", "a.example/x y"] {
            #expect(WebAddress.url(typed: bad) == nil, "\(bad)")
        }
    }

    // Checks that each scheme other than http and https is refused, with or without "//".
    @Test func otherSchemesAreRefused() {
        let bad = [
            "javascript:alert(1)", "JavaScript:alert(1)", "file:///etc/passwd", "data:text/html,x", "about:blank",
            "ftp://a.example", "x-apple.systempreferences:", "mailto:a@b.example",
        ]
        for text in bad {
            #expect(WebAddress.url(typed: text) == nil, "\(text)")
        }
    }

    // Checks that very long text gives no URL.
    @Test func veryLongTextIsRefused() {
        let long = "a.example/" + String(repeating: "x", count: WebAddress.maxTypedLength)
        #expect(WebAddress.url(typed: long) == nil)
        #expect(WebAddress.url(typed: "a.example/x") != nil)
    }

    // Checks that the log text keeps the scheme, the host and the path, and drops a token in the query and the fragment.
    @Test func logTextDropsQueryAndFragment() throws {
        let url = try #require(URL(string:
            "https://accounts.google.com/o/oauth2/auth?client_id=1&code=SECRETCODE#access_token=SECRETTOKEN"))
        let text = WebAddress.logText(url)
        #expect(text == "https://accounts.google.com/o/oauth2/auth")
        #expect(!text.contains("SECRET"))
    }

    // Checks that the log text drops a user name, a password and a port.
    @Test func logTextDropsCredentials() throws {
        let url = try #require(URL(string: "https://user:SECRETPASS@a.example:8443/p"))
        #expect(WebAddress.logText(url) == "https://a.example/p")
    }

    // Checks that a data, blob or script URL gives only its scheme, because its body can hold page data.
    @Test func logTextOfOtherSchemesIsOnlyScheme() throws {
        #expect(WebAddress.logText(URL(string: "data:text/html,SECRET")) == "data:")
        #expect(WebAddress.logText(URL(string: "blob:https://a.example/SECRET")) == "blob:")
        #expect(WebAddress.logText(URL(string: "javascript:SECRET()")) == "javascript:")
        #expect(WebAddress.logText(URL(string: "about:blank")) == "about:blank")
        #expect(WebAddress.logText(nil) == "none")
    }

    // Checks that a very long path is cut in the log text.
    @Test func logTextCutsLongPath() throws {
        let url = try #require(URL(string: "https://a.example/" + String(repeating: "p", count: 10_000)))
        #expect(WebAddress.logText(url).count <= WebAddress.maxLogLength + 1)
    }
}
