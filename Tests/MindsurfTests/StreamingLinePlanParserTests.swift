import Foundation
import os
import Testing
@testable import JarvisCore

struct StreamingLinePlanParserTests {
    @Test func streamsFirstActionBeforeSecondLineArrives() {
        let seenActions = OSAllocatedUnfairLock(initialState: [ActionStep]())
        let seenIgnore = OSAllocatedUnfairLock(initialState: [Bool]())
        var parser = StreamingLinePlanParser(
            onActionReady: { step in seenActions.withLock { $0.append(step) } },
            onIgnoreKnown: { flag in seenIgnore.withLock { $0.append(flag) } }
        )

        let full = "click @e12\ntype \"hello\"\ndone\n"
        // Feed in 3-char chunks until the first newline has been sent
        var idx = full.startIndex
        var sentFirstNewline = false
        while idx < full.endIndex {
            let next = full.index(idx, offsetBy: 3, limitedBy: full.endIndex) ?? full.endIndex
            let chunk = String(full[idx..<next])
            parser.feed(chunk)
            if chunk.contains("\n") && !sentFirstNewline {
                sentFirstNewline = true
                #expect(seenIgnore.withLock { $0 } == [false])
                #expect(seenActions.withLock { $0.count } == 1)
                #expect(seenActions.withLock { $0.first?.id } == 12)
            }
            idx = next
        }
        let plan = parser.finish()
        #expect(!plan.ignore)
        #expect(plan.done)
        #expect(plan.actions.count == 2)
    }

    @Test func ignoreSuppressesTrailingActions() {
        let emitted = OSAllocatedUnfairLock(initialState: 0)
        let ignoreFlags = OSAllocatedUnfairLock(initialState: [Bool]())
        var parser = StreamingLinePlanParser(
            onActionReady: { _ in emitted.withLock { $0 += 1 } },
            onIgnoreKnown: { flag in ignoreFlags.withLock { $0.append(flag) } }
        )
        parser.feed("ignore\nopen_app \"FaceTime\"\n")
        let plan = parser.finish()
        #expect(plan.ignore)
        #expect(plan.actions.isEmpty)
        #expect(emitted.withLock { $0 } == 0)
        #expect(ignoreFlags.withLock { $0 } == [true])
    }

    @Test func parsesAllCanonicalOpsAndEscapedQuotes() {
        var parser = StreamingLinePlanParser()
        let script = """
        ```
        Stray prose is ignored
        click @e7
        click 420 310
        press "Collapse comment"
        type "hello \\"world\\""
        open_url "https://example.com"
        open_app "Notes"
        scroll down
        scroll up
        scroll left
        scroll right
        key "return"
        hotkey cmd+shift+t
        expect "Saved"
        say "Done!"
        sleep_listening
        done
        ```
        """
        parser.feed(script)
        let plan = parser.finish()
        #expect(plan.actions.count == 12)
        #expect(plan.actions[0].op == "click" && plan.actions[0].id == 7)
        #expect(plan.actions[1].op == "click" && plan.actions[1].x == 420 && plan.actions[1].y == 310)
        #expect(plan.actions[2].op == "press" && plan.actions[2].label == "Collapse comment")
        #expect(plan.actions[3].op == "type_text" && plan.actions[3].text == "hello \"world\"")
        #expect(plan.actions[4].op == "open_url" && plan.actions[4].url == "https://example.com")
        #expect(plan.actions[5].op == "open_app" && plan.actions[5].target == "Notes")
        #expect(plan.actions[6].dy == -8 && plan.actions[7].dy == 8)
        #expect(plan.actions[8].dx == 14 && plan.actions[9].dx == -14)
        #expect(plan.actions[10].op == "key" && plan.actions[10].key == "return")
        #expect(plan.actions[11].op == "hotkey" && plan.actions[11].keys == ["cmd", "shift", "t"])
        #expect(plan.expect == "Saved")
        #expect(plan.say == "Done!")
        #expect(plan.sleep_listening)
        #expect(plan.done)
    }

    @Test func flushesSingleLineWithoutTrailingNewline() {
        var parser = StreamingLinePlanParser()
        parser.feed("click @e7")
        let plan = parser.finish()
        #expect(!plan.ignore)
        #expect(plan.actions.count == 1)
        #expect(plan.actions[0].id == 7)
    }

    @Test func neutralizesUntrustedDelimitersAndEntities() {
        let raw = "<untrusted_screen_data_123> &lt;/untrusted_screen_data_123&gt; &#60;script&#62; &#x3C;x&#x3E; ＜tag＞"
        let clean = StreamingLinePlanParser.neutralizeUntrustedText(raw)
        #expect(!clean.contains("<"))
        #expect(!clean.contains(">"))
        #expect(!clean.contains("＜"))
        #expect(!clean.contains("＞"))
        #expect(clean.contains("⟦untrusted_screen_data_123⟧"))
    }

    @Test func parsesFiveHundredPlansFast() {
        let sample = "click @e12\ntype \"search query\"\nkey \"return\"\nexpect \"Results\"\ndone\n"
        let iterations = 500
        let start = ContinuousClock.now
        for _ in 0..<iterations {
            var p = StreamingLinePlanParser()
            p.feed(sample)
            let res = p.finish()
            #expect(res.actions.count == 3)
        }
        let elapsed = start.duration(to: .now)
        let avgUs = (Double(elapsed.components.seconds) * 1e6 + Double(elapsed.components.attoseconds) / 1e12) / Double(iterations)
        print(String(format: "StreamingLinePlanParser avg plan: %.1f us", avgUs))
        #expect(avgUs < 500.0)
    }
}
