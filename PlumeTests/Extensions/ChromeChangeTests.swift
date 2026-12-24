import SwiftUI
import Testing

@testable import Plume

/// Checks what the person is asked before an installed Chrome extension changes.
struct ChromeChangeTests {
    private let all: [ChromeChange] = [.enable, .disable, .allowScripts, .stopScripts, .takeBack, .remove]

    /// Giving more power or deleting data needs an answer even when no page would reload.
    @Test func riskyChangesAlwaysAsk() {
        #expect(all.filter(\.alwaysAsks) == [.allowScripts, .remove])
        #expect(all.filter(\.destructive) == [.allowScripts, .remove])
    }

    /// A question that reads like another one could win an agreement meant for something else.
    @Test func everyQuestionIsItsOwn() {
        for (index, change) in all.enumerated() {
            for other in all.dropFirst(index + 1) {
                #expect(change.title("Fern") != other.title("Fern"))
                #expect(change.action != other.action)
            }
            #expect(change.title("Fern") != change.title("Moss"))
        }
        #expect(ChromeChange.allowScripts.explanation != ChromeChange.enable.explanation)
    }
}
