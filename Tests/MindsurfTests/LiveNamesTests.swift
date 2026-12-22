import AVFoundation
import Foundation
import Testing
@testable import JarvisCore

extension MindsurfTests {
    @Test @MainActor func liveKnowsSitesAndAppsWithoutLosingTheUsualNames() {
        let names = ["Excalidraw", "Zed Nightly"]
        func terms(_ names: [String]) -> [String] {
            ParakeetLocalSTT.extractVocabularyStrings(wakeWord: "Mindsurf", memorySnippet: nil, frontmostApp: "Safari", names: names)
        }
        #expect(Set(names).isSubset(of: terms(names)))
        #expect(Set(terms([])).isSubset(of: terms(names)))
        #expect(ParakeetLocalSTT.speechChoice == ParakeetLocalSTT.activeChoice)
        func fixed(_ text: String) -> String { ParakeetLocalSTT.closestNames(in: text, names: ["Discord", "Excalidraw", "Notion"]) }
        #expect(fixed("Open Excalidra, and draw") == "Open Excalidraw, and draw")
        #expect(fixed("Go to Excaladra.") == "Go to Excalidraw.")
        #expect(fixed("discard the motion") == "discard the motion")
        #expect(WakeAndSTTManager.resolveSiteOrAppTarget(for: "excalidraw") != nil)
    }

    @Test func garbledPlaceNamesReachThePlannerAsANote() {
        func note(_ text: String) -> String? {
            ParakeetLocalSTT.speechNote(for: text, names: ["Excalidraw", "YouTube", "Discord", "Wikipedia", "Instagram", "Spotifast"])
        }
        for heard in ["Go to what go to ex-college, yeah?", "No, go to ex college raw.", "open Excalibur and draw a cat", "Go to Skeletra"] {
            #expect(note(heard)?.contains("Excalidraw") == true, "\(heard)")
        }
        for fine in ["Can you open YouTube?", "goes to Excalidraw.", "open Notes", "Create new account.", "go to the next page",
                     "Can you close all the tabs and leave one with YouTube open?", "open the second video", "open settings"] {
            #expect(note(fine) == nil, "\(fine)")
        }
    }

    @Test func closingTheSessionEndsLiveThroughFalseStarts() {
        for text in ["No, you're you go you can close the session. Stop.", "close the session", "Yeah, you can end the session", "end Live"] {
            #expect(LiveSpeech.endsLive(text), "\(text)")
        }
        for text in ["close the tab", "don't close the session", "stop", "can you close the session tab", "no, go to YouTube", "I think you can close Chrome"] {
            #expect(!LiveSpeech.endsLive(text), "\(text)")
        }
    }

    /// Opt-in: hears one recording with each model. Takes a folder of 16 kHz mono wav files.
    @Test @MainActor func testHearNames() async throws {
        guard let path = ProcessInfo.processInfo.environment["MINDSURF_HEAR"] else { return }
        ParakeetLocalSTT.setActiveChoice(.englishV2)
        for live in [false, true] {
            ParakeetLocalSTT.shared.liveChanged(live)
            try await Task.sleep(for: .seconds(2))
            for file in try FileManager.default.contentsOfDirectory(atPath: path).sorted() where file.hasSuffix(".wav") {
                let audio = try AVAudioFile(forReading: URL(fileURLWithPath: path + "/" + file), commonFormat: .pcmFormatInt16, interleaved: true)
                let buffer = try #require(AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: AVAudioFrameCount(audio.length)))
                try audio.read(into: buffer)
                let pcm = Array(UnsafeBufferPointer(start: buffer.int16ChannelData![0], count: Int(buffer.frameLength)))
                for _ in 0..<2 {
                    let heard = await ParakeetLocalSTT.shared.transcribe(pcm16k: pcm, wakeWord: "mindsurf", capturedViaWakeWord: false)
                    print("HEAR \(ParakeetLocalSTT.speechChoice.rawValue) \(file) \(heard?.latencyMs ?? -1)ms \(heard?.text ?? "nothing")")
                }
            }
        }
        ParakeetLocalSTT.shared.liveChanged(false)
    }
}
