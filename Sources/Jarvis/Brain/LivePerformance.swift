import Foundation

struct LiveRetryBudget {
    private var missingFrames = 0

    // Allow the original AX-only request and one forced screenshot. A third identical
    // request cannot fix a denied permission or an unavailable screen.
    mutating func cannotCapture(requested: Bool, received: Bool) -> Bool {
        if received || !requested { missingFrames = 0 }
        else { missingFrames += 1 }
        return missingFrames >= 2
    }
}

enum LiveShortcut {
    /// Only exact, bounded, reversible requests. Never infer a repeat count from free text.
    static func batch(_ text: String) -> [ActionStep]? {
        let keys: [String]
        let count: Int
        switch text.lowercased() {
        case "zoom in twice", "zoom in two times", "zoom in 2 times", "aumentar zoom duas vezes":
            keys = ["cmd", "="]; count = 2
        case "zoom out twice", "zoom out two times", "zoom out 2 times", "diminuir zoom duas vezes":
            keys = ["cmd", "-"]; count = 2
        case "zoom in three times", "zoom in 3 times": keys = ["cmd", "="]; count = 3
        case "zoom out three times", "zoom out 3 times": keys = ["cmd", "-"]; count = 3
        default: return nil
        }
        return Array(repeating: ActionStep(op: "hotkey", keys: keys), count: count)
    }
}

enum FrameReuse {
    static func identical(_ current: CapturedFrame, _ old: CapturedFrame) -> Bool {
        !current.jpegData.isEmpty && current.logicalBounds == old.logicalBounds
            && current.encodedSize == old.encodedSize && current.retryMarkerInImage == old.retryMarkerInImage
            && current.redactedCount == old.redactedCount && current.jpegData == old.jpegData
    }
}
