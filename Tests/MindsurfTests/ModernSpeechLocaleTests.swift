import Testing
@testable import JarvisCore

@MainActor
struct ModernSpeechLocaleTests {
    @Test func prefersPortugueseWhenFirstPreferredLanguage() {
        guard #available(macOS 26.0, *) else { return }
        let list = ModernSpeechEngine.candidateLocaleIdentifiers(preferredLanguages: ["pt-BR", "en-US"])
        #expect(list.first == "pt-BR")
        #expect(list.contains("en-US"))
    }

    @Test func expandsRegionalPortugueseAndEnglishFallbacks() {
        guard #available(macOS 26.0, *) else { return }
        let pt = ModernSpeechEngine.candidateLocaleIdentifiers(preferredLanguages: ["pt-PT"])
        #expect(pt.first == "pt-PT")
        #expect(pt.contains("pt-BR"))
        #expect(pt.contains("en-US"))

        let en = ModernSpeechEngine.candidateLocaleIdentifiers(preferredLanguages: ["en-GB"])
        #expect(en.first == "en-GB")
        #expect(en.contains("en-US"))
        #expect(en.contains("pt-BR"))
    }

    @Test func fallsBackToEnglishAndPortugueseWhenEmpty() {
        guard #available(macOS 26.0, *) else { return }
        #expect(ModernSpeechEngine.candidateLocaleIdentifiers(preferredLanguages: []) == ["en-US", "pt-BR"])
    }
}
