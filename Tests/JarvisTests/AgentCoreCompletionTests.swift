import Foundation
import XCTest
@testable import JarvisCore

/// Done is shown first; a finished task is then checked once and Mindsurf only speaks up if it did not work.
final class AgentCoreCompletionTests: XCTestCase {

    func testOnlyTasksThatChangedSomethingAreChecked() {
        // Answering a question or reading the screen changes nothing: no check.
        XCTAssertEqual(
            CompletionCheck.mode(planDone: true, expect: "Sent", taskChangedSomething: false, localEnabled: true),
            .none
        )
        // A task that ended without `done` (stalled, step limit) is not "finished".
        XCTAssertEqual(
            CompletionCheck.mode(planDone: false, expect: "Sent", taskChangedSomething: true, localEnabled: true),
            .none
        )
    }

    func testOnlyALocalMatchIsChecked() {
        XCTAssertEqual(
            CompletionCheck.mode(planDone: true, expect: " Running late ", taskChangedSomething: true, localEnabled: true),
            .local("Running late")
        )
        // Nothing to look for: no check.
        XCTAssertEqual(
            CompletionCheck.mode(planDone: true, expect: nil, taskChangedSomething: true, localEnabled: true),
            .none
        )
        XCTAssertEqual(
            CompletionCheck.mode(planDone: true, expect: "  ", taskChangedSomething: true, localEnabled: true),
            .none
        )
        XCTAssertEqual(
            CompletionCheck.mode(planDone: true, expect: "Sent", taskChangedSomething: true, localEnabled: false),
            .none
        )
    }

    func testLongExpectationsAreAlsoTriedByTheirOpeningWords() {
        XCTAssertEqual(CompletionCheck.searchTerms(for: "Sent"), ["Sent"])
        XCTAssertEqual(
            CompletionCheck.searchTerms(for: "Running 10 minutes late, start without me"),
            ["Running 10 minutes late, start without me", "Running 10 minutes late,"]
        )
        let long = String(repeating: "word ", count: 30)
        XCTAssertEqual(CompletionCheck.searchTerms(for: long), ["word word word word"])
        XCTAssertTrue(CompletionCheck.searchTerms(for: "   ").isEmpty)
    }

    func testUnconfirmedReplyIsSoftAndOffersARetry() {
        let reply = CompletionCheck.unconfirmedReply(expected: "Running 10 minutes late")
        XCTAssertEqual(reply, "I could not confirm that worked: I do not see \"Running 10 minutes late\" on screen. Check it, or have me retry.")
        XCTAssertFalse(reply.contains("\u{2014}"))
        XCTAssertFalse(CompletionCheck.retryCommand.isEmpty)
    }
}
