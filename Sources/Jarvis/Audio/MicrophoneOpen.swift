import AVFoundation
import Foundation
import os

/// Main-actor state shared by initial opens and route rebuilds.
struct CaptureLifetime {
    private(set) var epoch: UInt64 = 0
    private(set) var opening: MicrophoneOpen?

    mutating func reserve() -> UInt64 {
        epoch &+= 1
        return epoch
    }

    mutating func beginOpen(for owner: UInt64) -> MicrophoneOpen? {
        guard owner == epoch, opening == nil else { return nil }
        let attempt = MicrophoneOpen()
        opening = attempt
        return attempt
    }

    mutating func finish(_ attempt: MicrophoneOpen) -> Bool {
        guard opening === attempt else { return false }
        opening = nil
        return true
    }

    mutating func end() -> MicrophoneOpen? {
        epoch &+= 1
        defer { opening = nil }
        return opening
    }
}

/// Microphone open stays off the main thread. Core Audio can take a long time to answer,
/// and Benson moved the same wait onto its own queue.
final class MicrophoneOpen: Sendable {
    /// 512 frames is about 11 ms at 48 kHz, half the old 1024-frame tap.
    static let tapBufferFrames: AVAudioFrameCount = 512
    /// A start that has not answered by then is treated as failed. The stuck engine is abandoned.
    static let startTimeout: TimeInterval = 2

    // An abandoned start may never return. Only its own cleanup should queue behind it.
    private let queue = DispatchQueue(label: "app.mindsurf.mic-open", qos: .userInitiated)
    private enum State { case pending, accepted, discarded }
    private let state = OSAllocatedUnfairLock(initialState: State.pending)
    var acceptsAudio: Bool { state.withLock { $0 == .accepted } }
    func accept() { state.withLock { $0 = .accepted } }

    struct Timeout: Error {}
    struct TapTimeout: LocalizedError {
        var errorDescription: String? { "System audio capture did not stop in time." }
    }

    func discard(_ engine: AVAudioEngine) {
        state.withLock { $0 = .discarded }
        queue.async {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
    }

    func start(after stopped: DispatchSemaphore, timeout: TimeInterval = startTimeout,
               operation: @escaping @Sendable () throws -> Void) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let gate = ResumeGate()
            let deadline = DispatchTime.now() + timeout
            queue.async {
                let result = Result<Void, Error> {
                    guard stopped.wait(timeout: deadline) == .success else { throw TapTimeout() }
                    guard DispatchTime.now() < deadline else { throw Timeout() }
                    guard self.state.withLock({ $0 == .pending }) else { throw CancellationError() }
                    try operation()
                }
                gate.finish(continuation, result)
            }
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: deadline) {
                gate.finish(continuation, .failure(Timeout()))
            }
        }
    }

    func startWaiting(_ engine: AVAudioEngine, after stopped: DispatchSemaphore) throws {
        let deadline = DispatchTime.now() + Self.startTimeout
        guard stopped.wait(timeout: deadline) == .success else { throw TapTimeout() }
        let box = WaitBox()
        let done = DispatchSemaphore(value: 0)
        queue.async {
            box.result = Result {
                guard DispatchTime.now() < deadline else { throw Timeout() }
                engine.prepare()
                try engine.start()
            }
            done.signal()
        }
        guard done.wait(timeout: deadline) == .success else { throw Timeout() }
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
