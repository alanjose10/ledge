import Foundation
import Testing
@testable import LedgeWidgets

@MainActor @Suite struct WebTypingTests {
    // Checks that a focus message from a page counts only when it is the text "in" or "out".
    @Test func focusMessageAcceptsOnlyInAndOut() {
        #expect(WebTypingScript.isInside("in") == true)
        #expect(WebTypingScript.isInside("out") == false)
        let bad: [Any] = ["IN", "in ", "", "start", 1, true, ["in"], ["state": "in"], NSNull(), String(repeating: "in", count: 10_000)]
        for body in bad {
            #expect(WebTypingScript.isInside(body) == nil, "\(String(describing: body).prefix(20))")
        }
    }
}
