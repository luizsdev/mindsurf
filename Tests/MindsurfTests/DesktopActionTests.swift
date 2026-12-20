import ApplicationServices
import CoreGraphics
import Foundation
import Testing
@testable import JarvisCore

extension MindsurfTests {
    @Test func keepCurrentTabFromLiveSession() {
        let rough = "Quoth all tabs but the one contrary, say not"
        let refined = "Close all tabs but the one I'm currently sitting at."
        let result = WakeAndSTTManager.selectBestRefinedTranscript(apple: rough, refined: refined, confidence: 0.10)
        #expect(result.usedRefined && result.text == refined)
        #expect(!WakeAndSTTManager.selectBestRefinedTranscript(apple: rough, refined: refined, confidence: 0.95).usedRefined)
        #expect(!WakeAndSTTManager.selectBestRefinedTranscript(apple: "Don't close all tabs but this one", refined: refined, confidence: 0.10).usedRefined)
        #expect(!OtherTabs.recoverable(local: rough, refined: "Close all tabs"))
        for request in [refined, "Close other tabs", "Close all tabs except this one"] {
            #expect(OtherTabs.requested(request))
        }
        for request in ["Close.", "Yeah.", "Close all tabs", "Do not close other tabs", "Close all tabs but Reddit", "Close other tabs and print"] {
            #expect(!OtherTabs.requested(request))
        }
        #expect(OtherTabs.exactMenu("Tab > Close Other Tabs"))
        #expect(!OtherTabs.exactMenu("File > Print"))
        #expect(!OtherTabs.exactMenu("File > Close All Tabs"))
        #expect(!OtherTabs.exactMenu("History > Tab > Close Other Tabs"))
    }

    @Test func closeRespectsRequestAndFocus() {
        for text in ["Why did you close all of them?", "You can use Command W",
                     "Don't close Chrome", "close all tabs but this one", "close the other tabs",
                     "Explain how to close a window", "Is it OK to press Command W?"] {
            #expect(!CloseShortcut.permits(text, browser: true))
        }
        #expect(CloseShortcut.permits("Could you close this tab?", browser: true))
        #expect(!CloseShortcut.permits("close this tab", browser: false))
        for keys in [["cmd", "w"], ["command+w"], ["Meta", "W"]] {
            #expect(CloseShortcut.isClose(keys))
            #expect(CloseShortcut.canSend(keys: keys, originalPID: 7, currentPID: 7, sameWindow: true, steering: false))
            #expect(!CloseShortcut.canSend(keys: keys, originalPID: 7, currentPID: 8, sameWindow: true, steering: false))
            #expect(!CloseShortcut.canSend(keys: keys, originalPID: 7, currentPID: 7, sameWindow: false, steering: false))
            #expect(!CloseShortcut.canSend(keys: keys, originalPID: 7, currentPID: 7, sameWindow: true, steering: true))
        }
        #expect(!CloseShortcut.canSend(keys: ["cmd+shift+w"], originalPID: 7, currentPID: 7, sameWindow: true, steering: false))
        #expect(!CloseShortcut.isClose(["cmd", "t"]))
    }

    @Test func horizontalScrollKeepsItsAxis() throws {
        for (words, direction) in [("scroll right", LiveScrollDirection.right),
                                   ("can you just scroll like sideways to the right", .right),
                                   ("scroll to the left", .left), ("scroll down", .down)] {
            let plan = try #require(WakeAndSTTManager.parseLiveScroll(from: words, lastDirection: nil, inScrollFlow: false))
            #expect(plan.isPureScroll && plan.steps.count == 1)
            #expect(plan.steps.first?.direction == direction)
        }
        let right = LiveScrollDirection.right.pixels(340)
        #expect(right.x == -340 && right.y == 0)
        #expect(LiveScrollDirection.left.pixels(340).x == 340)
        #expect(LiveScrollDirection.down.pixels(340).y == -340)
        #expect(LiveScrollDirection.lines(dx: -12, dy: nil).y == 0)
        #expect(LiveScrollDirection.lines(dx: nil, dy: nil).y == -6)
        #expect(LiveScrollDirection.lines(dx: -4, dy: 3).y == 3)
        #expect(WakeAndSTTManager.parseLiveScroll(from: "don't scroll right", lastDirection: nil, inScrollFlow: false) == nil)
        #expect(CloseShortcut.permits("Close that tab.", browser: true))
        #expect(!CloseShortcut.permits("Close that tab.", browser: false))
    }

    @Test func changeStrategyOnMiss() {
        let miss = MissedPointer(op: "click", point: .zero, pid: 7, hash: 11)
        #expect(miss.repeats(op: "click", point: CGPoint(x: 8, y: 3), pid: 7, hash: 11))
        #expect(!miss.repeats(op: "right_click", point: .zero, pid: 7, hash: 11))
        #expect(!miss.repeats(op: "click", point: .zero, pid: 7, hash: 65535))
        #expect(!miss.repeats(op: "click", point: .zero, pid: 8, hash: 11))
    }

    @Test func liveControlsRespectTheWholeUtterance() {
        for text in ["Stop listening.", "Alright, go to sleep", "Okay pause listening now",
                     "Can you stop listening please?", "Don’t listen", "Do not listen", "Go dormant"] {
            #expect(WakeAndSTTManager.matchesUnambiguousSleepPhrase(in: text), "\(text)")
            #expect(WakeAndSTTManager.isDirectSleepCommand(text), "\(text)")
        }
        for text in ["Don't stop listening", "Don’t stop listening.", "How do I stop listening?",
                     "Why did you stop listening?", "Type stop listening", "Turn off sleep mode",
                     "If I say stop listening", "Set the Mac to sleep mode", "I said don't listen",
                     "I didn't ask you to stop listening", "Please don't go to sleep"] {
            #expect(!WakeAndSTTManager.matchesUnambiguousSleepPhrase(in: text), "\(text)")
            #expect(!WakeAndSTTManager.isDirectSleepCommand(text), "\(text)")
        }
        for partial in ["Don’t stop", "How do I stop", "Why did you stop"] {
            #expect(!WakeAndSTTManager.isExplicitStopIntent(partial), "\(partial)")
        }
        for command in ["Stop", "Please stop now", "Halt right now", "No, stop!"] {
            #expect(WakeAndSTTManager.isExplicitStopIntent(command))
        }
    }

    @Test func liveCommandsAndCorrections() {
        for end in ["End Live.", "Okay, can you stop live mode?", "Please end the live session"] {
            #expect(WakeAndSTTManager.isDirectSleepCommand(end))
        }
        for keep in ["How do I end Live?", "Don't end Live", "end live stream on YouTube"] {
            #expect(!WakeAndSTTManager.isDirectSleepCommand(keep))
        }
        for correction in ["I mean, I still wanted the Chrome open dude.", "Dude, why did you close all of them?",
                           "I was asking about the price", "I don't want you to close that",
                           "I was wondering if you could compare these two machines",
                           "Is that instance worth paying extra for?"] {
            #expect(OpenMicAddressee.assess(correction) == .addressed)
            #expect(OpenMicAddressee.allowsSteering(correction))
            #expect(IgnorePolicy.directlyAddressesMindsurf(correction, wakeWord: ""))
        }
        for aside in ["I mean I love the show", "I was talking about you", "I was at home"] {
            #expect(OpenMicAddressee.assess(aside) == .sideChatter)
        }
        #expect(LiveSpeech.command("Can you please open Chrome for me?") == "open Google Chrome")
    }

    @Test func clickProofRejectsChangedTargetAndOCRWorkerReusesLanes() throws {
        let elA = AXUIElementCreateApplication(100)
        let elB = AXUIElementCreateApplication(101)
        let rect = CGRect(x: 10, y: 20, width: 80, height: 30)
        let base = AccessibilityEngine.ClickProof(element: elA, window: nil, pid: 100, front: 100,
                                                  role: "AXButton", title: "Save", frame: rect)
        #expect(base.matches(base))
        #expect(!base.matches(.init(element: elB, window: nil, pid: 100, front: 100, role: "AXButton", title: "Save", frame: rect)))
        #expect(!base.matches(.init(element: elA, window: nil, pid: 101, front: 100, role: "AXButton", title: "Save", frame: rect)))
        #expect(!base.matches(.init(element: elA, window: nil, pid: 100, front: 101, role: "AXButton", title: "Save", frame: rect)))
        #expect(!base.matches(.init(element: elA, window: nil, pid: 100, front: 100, role: "AXLink", title: "Save", frame: rect)))
        #expect(!base.matches(.init(element: elA, window: nil, pid: 100, front: 100, role: "AXButton", title: "Delete", frame: rect)))
        #expect(!base.matches(.init(element: elA, window: nil, pid: 100, front: 100, role: "AXButton", title: "Save", frame: rect.offsetBy(dx: 4, dy: 0))))
        #expect(!base.matches(.init(element: elA, window: elB, pid: 100, front: 100, role: "AXButton", title: "Save", frame: rect)))

        let ctx = try #require(CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try #require(ctx.makeImage())
        let first = try VisionTextWorker.shared.read(image, level: .fast)
        let second = try VisionTextWorker.shared.read(image, level: .fast)
        #expect(first.isEmpty && second.isEmpty)
    }
}
