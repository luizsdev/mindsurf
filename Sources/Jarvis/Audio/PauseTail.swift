import Foundation

/// Freefall audio/early.py, adapted to the native 16 kHz input tap.
/// A soft continuation may not trip the main speech detector. Never reuse an
/// earlier local decode across such a frame, even if the partial text is unchanged.
struct PauseTail: Sendable {
    private(set) var lastSoundEnd: Int64 = 0

    mutating func observe(rms: Float, ambient: Float, endCursor: Int64) {
        // About 6 dB above the room, with a -52 dBFS lower bound.
        if rms > max(0.002512, ambient * 1.995262) { lastSoundEnd = endCursor }
    }

    func permitsReuse(snapshotEnd: Int64) -> Bool {
        lastSoundEnd <= snapshotEnd
    }
}
