import Testing
@testable import JarvisCore

struct PersonalVocabularyTests {
    @Test func extractsRankedBrandLabelsAndFiltersNoise() {
        let urls = [
            "https://app.excalidraw.com/#room=1",
            "https://excalidraw.com/",
            "https://www.excalidraw.com/guide",
            "https://linear.app/team/issue",
            "https://linear.app/inbox",
            "https://supabase.com/dashboard",
            "http://localhost:3000/test",
            "http://127.0.0.1:8080/health",
            "https://accounts.google.com/signin",
            "https://cdn.jsdelivr.net/npm/pkg"
        ]
        let terms = PersonalVocabulary.extractDomainTerms(fromURLs: urls, maxTerms: 10)
        #expect(terms == ["Excalidraw", "Linear", "Supabase"])
    }

    @Test func parsesPersonalWordsWithCommentsDedupAndCap() {
        let raw = """
        # My custom words
        Excalidraw
        Mindsurf
        excalidraw

        Zed Nightly
        ab
        """
        #expect(PersonalVocabulary.parsePersonalWords(raw, maxTerms: 10) == ["Excalidraw", "Mindsurf", "Zed Nightly"])
        #expect(PersonalVocabulary.parsePersonalWords(raw, maxTerms: 2) == ["Excalidraw", "Mindsurf"])
    }

    @Test func parakeetVocabularyRetainsPersonalTermsAlongsideApps() {
        let terms = ParakeetLocalSTT.extractVocabularyStrings(
            wakeWord: "Mindsurf",
            memorySnippet: nil,
            frontmostApp: "Safari",
            names: ["Discord", "Excalidraw", "Supabase"]
        )
        #expect(terms.contains("Mindsurf"))
        #expect(terms.contains("Discord"))
        #expect(terms.contains("Excalidraw"))
        #expect(terms.contains("Supabase"))
    }
}
