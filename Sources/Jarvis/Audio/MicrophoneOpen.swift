import AVFoundation
import Foundation
import os

/// Microphone open stays off the main thread. Core Audio can take a long time to answer,
/// and Benson moved the same wait onto its own queue.
enum MicrophoneOpen {
    /// 512 frames is about 11 ms at 48 kHz, half the old 1024-frame tap.
    static let tapBufferFrames: AVAudioFrameCount = 512
    /// A start that has not answered by then is treated as failed. The stuck engine is abandoned.
    static let startTimeout: TimeInterval = 2

    private static let queue = DispatchQueue(label: "app.mindsurf.mic-open", qos: .userInitiated)

    struct Timeout: Error {}

    /// Prepares and starts the engine on the microphone queue. The caller is not the audio thread.
    static func start(_ engine: AVAudioEngine) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let gate = ResumeGate()
            queue.async {
                do {
                    engine.prepare()
                    try engine.start()
                    gate.finish(continuation, .success(()))
                } catch {
                    gate.finish(continuation, .failure(error))
                }
            }
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + startTimeout) {
                gate.finish(continuation, .failure(Timeout()))
            }
        }
    }

    /// Same start, for the few capture rebuilds that still finish on the caller. The Core Audio call itself stays on the microphone queue.
    static func startWaiting(_ engine: AVAudioEngine) throws {
        let box = WaitBox()
        let done = DispatchSemaphore(value: 0)
        queue.async {
            do {
                engine.prepare()
                try engine.start()
                box.result = .success(())
            } catch {
                box.result = .failure(error)
            }
            done.signal()
        }
        if done.wait(timeout: .now() + startTimeout) == .timedOut {
            throw Timeout()
        }
        try box.result?.get()
    }
}

/// Keeps only the newest microphone level and hops to the main actor once per burst.
final class MicLevelRelay: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: (pending: Float?.none, scheduled: false))

    func publish(_ level: Float, deliver: @escaping @MainActor @Sendable (Float) -> Void) {
        let schedule = lock.withLock { state -> Bool in
            state.pending = level
            if state.scheduled { return false }
            state.scheduled = true
            return true
        }
        guard schedule else { return }
        Task { @MainActor in
            let value = self.lock.withLock { state -> Float? in
                state.scheduled = false
                let pending = state.pending
                state.pending = nil
                return pending
            }
            if let value { deliver(value) }
        }
    }
}

private final class ResumeGate: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: false)

    func finish(_ continuation: CheckedContinuation<Void, Error>, _ result: Result<Void, Error>) {
        let first = lock.withLock { done -> Bool in
            if done { return false }
            done = true
            return true
        }
        guard first else { return }
        continuation.resume(with: result)
    }
}

private final class WaitBox: @unchecked Sendable {
    var result: Result<Void, Error>?
}
