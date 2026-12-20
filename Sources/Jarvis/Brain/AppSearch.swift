import Foundation

/// "Open App Store and search for timers", step by step: open the app, wait for it, reach its search field, type, check, press Return.
/// The desktop is passed in, so a test can run every step against a pretend one and look at what really happened.
@MainActor enum AppSearch {
    struct Desktop {
        /// Nil when the app was opened, else why not.
        var open: () async -> String?
        var isInFront: () -> Bool
        /// True once the keyboard is in the app's search field.
        var focusField: () async -> Bool
        /// Some apps show the field only after their Search button is pressed. False when there is no single such button.
        var pressSearchButton: () async -> Bool
        /// Replaces what is in the field.
        var type: (String) async -> Bool
        /// What the field holds, or nil when the app does not say.
        var fieldText: () async -> String?
        var pressReturn: () async -> Bool
        /// False once the request was stopped or replaced.
        var isCurrent: () -> Bool
        var now: () -> Double = { CFAbsoluteTimeGetCurrent() }
        var sleep: (Double) async -> Void = { try? await Task.sleep(for: .seconds($0)) }
    }

    enum Outcome: Equatable {
        case searched
        /// Stopped or replaced by the person. Nothing more may happen.
        case stopped
        /// The main model should take over, and the log should say why.
        case failed(String)
    }

    static func run(_ query: String, on desktop: Desktop, frontWait: Double = 4, fieldWait: Double = 3) async -> Outcome {
        if let problem = await desktop.open() { return desktop.isCurrent() ? .failed(problem) : .stopped }
        var deadline = desktop.now() + frontWait
        while !desktop.isInFront() {
            guard desktop.isCurrent() else { return .stopped }
            guard desktop.now() < deadline else { return .failed("it did not come to the front") }
            await desktop.sleep(0.06)
        }
        deadline = desktop.now() + fieldWait
        let tryButton = desktop.now() + 0.4
        var pressed = false
        while true {
            guard desktop.isCurrent() else { return .stopped }
            guard desktop.isInFront() else { return .failed("another app came to the front") }
            if await desktop.focusField() { break }
            guard desktop.isCurrent() else { return .stopped }
            if !pressed, desktop.now() >= tryButton { pressed = await desktop.pressSearchButton() }
            guard desktop.now() < deadline else { return .failed("no search field was found") }
            await desktop.sleep(0.12)
        }
        // Return must never act on text that landed somewhere else.
        guard desktop.isCurrent() else { return .stopped }
        guard desktop.isInFront() else { return .failed("another app came to the front") }
        guard await desktop.type(query) else { return desktop.isCurrent() ? .failed("typing was blocked") : .stopped }
        guard desktop.isCurrent() else { return .stopped }
        if let text = await desktop.fieldText(), text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) == nil {
            return .failed("the search field did not take the text")
        }
        guard desktop.isCurrent() else { return .stopped }
        guard desktop.isInFront() else { return .failed("another app came to the front") }
        guard await desktop.pressReturn() else { return desktop.isCurrent() ? .failed("Return was blocked") : .stopped }
        return desktop.isCurrent() ? .searched : .stopped
    }
}
