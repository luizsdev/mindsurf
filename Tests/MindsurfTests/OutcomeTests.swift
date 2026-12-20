import Foundation
import Testing
@testable import JarvisCore

/// A pretend Mac with its own clock. It records what reached it, so a test can check what happened, not what was reported.
@MainActor private final class PretendMac {
    var time = 0.0
    var opensAfter = 0.3
    var opened: Double?
    var installed = true
    var fieldAppearsAfter = 0.0
    var needsSearchButton = false
    var buttonPressed = false
    var takesText = true
    var field = ""
    var searched: [String] = []
    var presses = 0
    var stopAt: Double?
    var otherAppAt: Double?

    var isInFront: Bool { opened.map { time >= $0 + opensAfter } ?? false && !(otherAppAt.map { time >= $0 } ?? false) }
    private var fieldExists: Bool {
        guard let opened, isInFront, time >= opened + opensAfter + fieldAppearsAfter else { return false }
        return !needsSearchButton || buttonPressed
    }

    func search(_ query: String) async -> AppSearch.Outcome {
        await AppSearch.run(query, on: .init(
            open: { self.time += 0.1; guard self.installed else { return "not installed" }; self.opened = self.time; return nil },
            isInFront: { self.isInFront },
            focusField: { self.time += 0.05; return self.fieldExists },
            pressSearchButton: { self.time += 0.05; self.presses += 1; self.buttonPressed = self.needsSearchButton; return self.buttonPressed },
            type: { self.time += 0.05; if self.takesText { self.field = $0 }; return true },
            fieldText: { self.field },
            pressReturn: { self.time += 0.02; self.searched.append(self.field); return true },
            isCurrent: { !(self.stopAt.map { self.time >= $0 } ?? false) },
            now: { self.time }, sleep: { self.time += $0 }))
    }
}

@MainActor @Suite struct OutcomeTests {
    @Test func theSearchReallyHappensInTheApp() async {
        let mac = PretendMac()
        #expect(await mac.search("productivity") == .searched)
        #expect(mac.searched == ["productivity"] && mac.presses == 0)
        #expect(mac.time < 1)
    }

    @Test func aFieldBehindASearchButtonIsFound() async {
        let mac = PretendMac()
        mac.opensAfter = 1.2
        mac.needsSearchButton = true
        #expect(await mac.search("timers") == .searched)
        #expect(mac.searched == ["timers"] && mac.presses == 1)
    }

    @Test func aSlowFieldIsWaitedFor() async {
        let mac = PretendMac()
        mac.fieldAppearsAfter = 1.5
        #expect(await mac.search("timers") == .searched)
        #expect(mac.searched == ["timers"])
    }

    @Test func returnIsNeverPressedWhenSomethingIsOff() async {
        func failing(_ change: (PretendMac) -> Void) async -> (AppSearch.Outcome, PretendMac) {
            let mac = PretendMac()
            change(mac)
            return (await mac.search("timers"), mac)
        }
        for (outcome, mac) in [await failing { $0.installed = false }, await failing { $0.opensAfter = 60 }, await failing { $0.fieldAppearsAfter = 60 },
                               await failing { $0.takesText = false }, await failing { $0.otherAppAt = 0.42 }] {
            guard case .failed = outcome else { Issue.record("expected a handover, got \(outcome)"); continue }
            #expect(mac.searched.isEmpty)
            #expect(mac.time < 9)
        }
    }

    @Test func stoppingEndsItAtEveryStep() async {
        for moment in stride(from: 0.0, through: 0.5, by: 0.02) {
            let mac = PretendMac()
            mac.stopAt = moment
            let outcome = await mac.search("timers")
            // Once Return went out the search is done. Before that, nothing may follow a stop.
            #expect(outcome == .stopped, "\(moment)")
            #expect(mac.searched.isEmpty || mac.time - moment <= 0.021, "\(moment)")
        }
    }

    @Test func everyWayOutOfLiveWorks() {
        // Everything said on 20 December that did not work, then the natural variations.
        for text in ["Can you close the session?", "Close life", "And live.", "Close live session.", "Close session", "Close Live", "end live",
                     "End the live session", "okay, stop Live now please", "turn off live mode", "turn Live off", "just end the session", "exit live",
                     "get out of Live", "Alright, close live mode for now"] {
            #expect(WakeAndSTTManager.isDirectSleepCommand(text), "\(text)")
        }
        for text in ["How do I end Live?", "Don't end Live", "don't close the session", "end live stream on YouTube", "close the session notes",
                     "open live", "close Live Nation", "what happens if I close the session", "stop the music", "and live in Lisbon", "close App Store",
                     "go live", "leave the live chat open", "start a session"] {
            #expect(!WakeAndSTTManager.isDirectSleepCommand(text), "\(text)")
        }
    }

    @Test func onlyClearRequestsReplaceARunningJob() {
        for text in ["Close app store.", "Can you close App Store?", "quit Chrome", "search for cats on YouTube",
                     "open App Store and search for timers"] {
            #expect(FollowUp.replacesJob(text), "\(text)")
        }
        for text in ["Scroll down a little bit.", "open the second one", "Go to videos.", "use the blue one", "close that tab", "don't close App Store",
                     "Are you listening to me?", "Hello?", "make it shorter", "search for cheaper ones"] {
            #expect(!FollowUp.replacesJob(text), "\(text)")
        }
    }

    @Test func wholeNewRequestsWaitForTheirTurn() {
        let apps: Set<String> = ["system settings", "notes", "app store"]
        func starts(_ text: String) -> Bool { FollowUp.startsNewJob(text, isApp: apps.contains) }
        // The first two were merged into the running job on 20 December.
        for text in ["Open system settings and click appearance.", "Go to YouTube and click sh click the search box.", "can you open Notes",
                     "open the App Store", "okay, go to youtube.com"] { #expect(starts(text), "\(text)") }
        for text in ["use Safari instead", "open YouTube instead", "go to videos", "open the second one", "and then open Notes", "don't open Notes",
                     "open notes folder two", "no, open Notes", "scroll down", "make it shorter", "what is YouTube"] { #expect(!starts(text), "\(text)") }
    }

    @Test func reactionsAreNotRequests() {
        for text in ["Nice.", "oh, that's great", "good job", "very cool"] { #expect(FollowUp.isReaction(text), "\(text)") }
        for text in ["show this", "okay", "open Notes", "nice, now open Notes", "is this good for me", "thanks", "yes"] {
            #expect(!FollowUp.isReaction(text), "\(text)")
        }
    }

    @Test func knownCommandsDoNotWaitForMore() {
        let live = VoiceEndpointPolicy.Context(usingEarlybird: true, isSteering: false, isLiveDictating: false, isPureLiveScroll: false, isLiveSession: true)
        let hold = VoiceEndpointPolicy.Context(usingEarlybird: true, isSteering: false, isLiveDictating: false, isPureLiveScroll: false, isLiveSession: false)
        for text in ["turn the volume down a little", "pause the music", "turn on dark mode", "go to search", "open App Store", "reopen the last tab"] {
            let decision = VoiceEndpointPolicy.decision(for: text, context: live)
            #expect(decision.isKnownCommand && decision.targetMs <= 380, "\(text) \(decision.targetMs)")
        }
        // These can go on, so they keep the longer wait.
        for text in ["copy this", "save it", "go to the top", "open App Store and search for", "turn the volume", "close App Store", "pause",
                     "tell me about the volume"] {
            #expect(!VoiceEndpointPolicy.decision(for: text, context: live).isKnownCommand || text == "pause", "\(text)")
        }
        // Outside Live nothing changes.
        #expect(!VoiceEndpointPolicy.decision(for: "turn the volume down a little", context: hold).isKnownCommand)
    }
}
