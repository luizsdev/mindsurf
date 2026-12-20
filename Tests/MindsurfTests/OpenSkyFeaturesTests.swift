import CoreGraphics
import Foundation
import Testing
@testable import JarvisCore

extension MindsurfTests {
    @Test func apiKeyAutoDetectIdentifiesProviders() {
        #expect(APIKeyAutoDetect.provider(for: "  sk-ant-api03-1234\n") == .anthropic)
        #expect(APIKeyAutoDetect.provider(for: "sk-or-v1-abcd") == .openRouter)
        #expect(APIKeyAutoDetect.provider(for: "AIzaSyExampleKey") == .gemini)
        #expect(APIKeyAutoDetect.provider(for: "AQ.Ab8RN6Example") == .gemini)
        #expect(APIKeyAutoDetect.provider(for: "sk-proj-12345") == .openAI)
        #expect(APIKeyAutoDetect.provider(for: "sk-legacy12345") == .openAI)
        #expect(APIKeyAutoDetect.provider(for: "") == nil)
        #expect(APIKeyAutoDetect.provider(for: "not-a-key") == nil)
    }

    @Test func systemHotkeyConflictCheckDetectsEnabledOnly() {
        let spotlightOptionSpace: [String: Any] = [
            "64": [
                "enabled": true,
                "value": ["parameters": [32, 49, 524_288]]
            ]
        ]
        #expect(SystemHotkeyConflicts.warning(for: .optionSpace, symbolicHotKeys: spotlightOptionSpace)?.contains("Spotlight") == true)
        #expect(SystemHotkeyConflicts.warning(for: .ctrlSpace, symbolicHotKeys: spotlightOptionSpace) == nil)
        #expect(SystemHotkeyConflicts.warning(for: .optionJ, symbolicHotKeys: spotlightOptionSpace) == nil)

        let disabled: [String: Any] = [
            "64": [
                "enabled": false,
                "value": ["parameters": [32, 49, 524_288]]
            ]
        ]
        #expect(SystemHotkeyConflicts.warning(for: .optionSpace, symbolicHotKeys: disabled) == nil)
    }

    @Test func conversationalBypassSkipsScreenshotsSafely() {
        #expect(ScreenshotPolicy.isConversationalBypass("Explain photosynthesis simply", hasHistory: false))
        #expect(ScreenshotPolicy.isConversationalBypass("O que é gravidade quântica?", hasHistory: false))
        #expect(ScreenshotPolicy.isConversationalBypass("Repeat that", hasHistory: true))
        #expect(ScreenshotPolicy.isConversationalBypass("Me explica melhor", hasHistory: true))
        #expect(!ScreenshotPolicy.isConversationalBypass("Repeat that", hasHistory: false))

        #expect(!ScreenshotPolicy.isConversationalBypass("What is on my screen?", hasHistory: true))
        #expect(!ScreenshotPolicy.isConversationalBypass("Summarize this page", hasHistory: true))
        #expect(!ScreenshotPolicy.isConversationalBypass("Open Safari", hasHistory: true))
        #expect(!ScreenshotPolicy.isConversationalBypass("Click the submit button", hasHistory: true))
    }

    @Test func openSkyLocalFastPathHelpers() {
        #expect(EasyRequest.browserTabNumber("tab 3") == 3)
        #expect(EasyRequest.browserTabNumber("go to the second tab") == 2)
        #expect(EasyRequest.browserTabNumber("ir para aba 4") == 4)
        #expect(EasyRequest.browserTabNumber("última aba") == 9)
        #expect(EasyRequest.browserTabNumber("don't go to tab 2") == nil)
        #expect(EasyRequest.browserTabNumber("tab 12") == nil)

        #expect(EasyRequest.safeFolder("open downloads")?.lastPathComponent == "Downloads")
        #expect(EasyRequest.safeFolder("abrir documentos")?.lastPathComponent == "Documents")
        #expect(EasyRequest.safeFolder("open applications")?.path == "/Applications")
        #expect(EasyRequest.safeFolder("open /etc") == nil)
        #expect(EasyRequest.safeFolder("don't open downloads") == nil)

        #expect(EasyRequest.simplify("nova aba") == "new tab")
        #expect(EasyRequest.simplify("próxima aba") == "switch to the next tab")
        #expect(EasyRequest.simplify("barra de endereço") == "address bar")
        #expect(EasyRequest.simplify("negrito") == "bold text")
        #expect(EasyRequest.simplify("italicize that") == "italic text")
        #expect(EasyRequest.simplify("desfazer") == "undo that")
    }

    @Test func controlNumbersParseAndLayoutWithoutOverlap() {
        #expect(ControlNumbers.parse("show numbers", active: false) == .show)
        #expect(ControlNumbers.parse("mostrar números", active: false) == .show)
        #expect(ControlNumbers.parse("hide numbers", active: true) == .hide)
        #expect(ControlNumbers.parse("click 3", active: false) == nil)
        #expect(ControlNumbers.parse("click 3", active: true) == .click(3))
        #expect(ControlNumbers.parse("clica cinco", active: true) == .click(5))
        #expect(ControlNumbers.parse("click number twelve", active: true) == .click(12))
        #expect(ControlNumbers.parse("click number 99", active: true) == .invalidNumber)
        #expect(ControlNumbers.parse("número banana", active: true) == .invalidNumber)
        #expect(ControlNumbers.parse("don't click 3", active: true) == nil)

        let controls: [Swooplet.Control] = (0..<60).map { i in
            let row = i / 6
            let col = i % 6
            let node = AXNodeSnapshot(
                id: i + 1, role: "AXButton", title: "Btn \(i)", value: nil,
                x: 80 + col * 140, y: 80 + row * 60, w: 60, h: 28,
                isFocused: false, isEnabled: true, isSelected: false, isExpanded: false
            )
            return Swooplet.Control(number: i + 1, node: node, kind: "button", label: "Btn \(i)")
        }
        let badges = ControlNumbers.layout(controls: controls)
        #expect(badges.count == 48)
        let w = ControlNumbers.badgeSize.width
        let h = ControlNumbers.badgeSize.height
        let rects = badges.map {
            CGRect(x: $0.badgeCenter.x - w / 2, y: $0.badgeCenter.y - h / 2, width: w, height: h)
        }
        for i in rects.indices {
            for j in (i + 1)..<rects.count {
                #expect(!rects[i].intersects(rects[j]), "Badge \(i + 1) overlaps \(j + 1)")
            }
        }
    }
}
