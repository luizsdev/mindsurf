import Foundation

/// Freefall audio/early.py, adapted to the native 16 kHz input tap.
/// A soft continuation may not trip the main speech detector. Never reuse an
/// earlier local decode across such a frame, even if the partial text is unchanged.
struct PauseTail: Sendable {
    private(set) var lastSoundEnd: Int64 = 0
    private var sampledThrough: Int64 = 0

    /// Count actual 16 kHz samples even if the 256 ms neural VAD latch still
    /// says speech. A local-only pass can start once per uninterrupted pause.
    mutating func takeEarlyPause(at cursor: Int64, after floor: Int64) -> Bool {
        guard lastSoundEnd > max(sampledThrough, floor), cursor - lastSoundEnd >= 2_880 else { return false }
        sampledThrough = lastSoundEnd
        return true
    }

    mutating func observe(rms: Float, ambient: Float, endCursor: Int64) {
        // About 6 dB above the room, with a -52 dBFS lower bound.
        if rms > max(0.002512, ambient * 1.995262) { lastSoundEnd = endCursor }
    }

    func permitsReuse(snapshotEnd: Int64) -> Bool {
        lastSoundEnd <= snapshotEnd
    }
}
