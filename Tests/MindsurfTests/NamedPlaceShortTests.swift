import CoreGraphics
import Testing
@testable import JarvisCore

struct NamedPlaceShortTests {
    private func best(_ wanted: String, _ titles: String...) -> Int? {
        NamedPlace.best(wanted, titles.map { .init(point: .zero, title: $0) })
    }

    @Test func aDigitGoesToItsOwnButton() {
        for wanted in ["6", "6 button", "number 6 button", "button 6 in the Calculator keypad", "\"6\" key", "botão 6"] {
            #expect(best(wanted, "9", "6") == 1, "\(wanted)")
            #expect(NamedPlace.isAnother(wanted, "9"), "\(wanted)")
            #expect(!NamedPlace.isAnother(wanted, "6"), "\(wanted)")
        }
        #expect(best("OK button", "Cancel", "OK") == 1)
    }

    @Test func aCountIsNotAButton() {
        #expect(best("6 replies link", "Reply", "6") == nil)
        #expect(!NamedPlace.isAnother("6 replies link", "9"))
        #expect(!NamedPlace.isAnother("6 button", "Tuesday 9"))
        #expect(!NamedPlace.isAnother("× button", "Multiply"))
    }
}
