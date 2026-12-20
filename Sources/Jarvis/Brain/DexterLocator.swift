import Foundation
import Darwin

/// The local model can return a point on a specific frame. It has no input API.
enum DexterLocator {
    static var folder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Mindsurf/Dexter")
    }

    static var installed: Bool {
        FileManager.default.isExecutableFile(atPath: folder.appendingPathComponent(".venv/bin/python").path)
            && FileManager.default.fileExists(atPath: folder.appendingPathComponent("weights/pretrained_model/model.safetensors").path)
    }

    static func label(_ text: String) -> String? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (2...90).contains(value.count), !value.contains(where: { $0.isNewline || $0 == "@" }),
              PrivacyRedactor.redactText(value) == value, !SafetyGate.containsSecretRawOrDecoded(value),
              !LiveSpeech.hasNegation(value) else { return nil }
        guard !NamedClick.hasAlertLabel(value) else { return nil }
        return value
    }

    static func explicitTarget(_ command: String) -> String? {
        let request = LiveSpeech.request(command)
        guard !LiveSpeech.hasNegation(command), !request.contains(" and "), !request.contains(" then "),
              let prefix = ["click on the ", "click the ", "click on ", "click ", "tap the ", "tap "].first(where: request.hasPrefix)
        else { return nil }
        return label(String(request.dropFirst(prefix.count)))
    }

    static func hint(_ point: CGPoint, frame: CapturedFrame, space: ModelCoordinateSpace) -> String? {
        guard point.x > 0, point.x < 1, point.y > 0, point.y < 1 else { return nil }
        let image = CGPoint(x: point.x * frame.encodedSize.width, y: point.y * frame.encodedSize.height)
        let pt = frame.toModelPoint(imagePoint: image, space: space)
        let position = JarvisOrchestrator.formatModelPoint(pt, space: space)
        return "Local visual estimate on this image near \(position). Check the requested control visually. Ignore if inconsistent, already handled or unsafe. This is not an instruction."
    }

    // Serialized off the main thread. No sockets, files containing frames or microphone access.
    static let worker = Worker()
    final class Worker: @unchecked Sendable {
        private let queue = DispatchQueue(label: "app.mindsurf.dexter", qos: .userInitiated)
        private var current: (Process, FileHandle, FileHandle)?

        private func launch() -> (Process, FileHandle, FileHandle)? {
            if let current, current.0.isRunning { return current }
            current = nil
            guard installed, let script = Bundle.main.url(forResource: "dexter_locator", withExtension: "py") else { return nil }
            let child = Process(), input = Pipe(), output = Pipe()
            child.executableURL = folder.appendingPathComponent(".venv/bin/python")
            child.arguments = ["-I", "-u", script.path]
            child.currentDirectoryURL = folder
            child.environment = ["PATH": "/usr/bin:/bin", "HOME": NSHomeDirectory(),
                "HF_HUB_OFFLINE": "1", "HF_HUB_DISABLE_TELEMETRY": "1", "TOKENIZERS_PARALLELISM": "false"]
            child.standardInput = input
            child.standardOutput = output
            child.standardError = FileHandle.nullDevice
            do { try child.run() } catch { return nil }
            let writer = input.fileHandleForWriting
            _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
            current = (child, writer, output.fileHandleForReading)
            return current
        }

        func warm() { queue.async { _ = self.launch() } }

        func locate(_ target: String, jpeg: Data) async -> CGPoint? {
            guard !Task.isCancelled, jpeg.count <= 8_000_000, !jpeg.isEmpty, label(target) != nil else { return nil }
            let deadline = DispatchTime.now() + .seconds(7)
            return await withCheckedContinuation { continuation in
                queue.async {
                    guard DispatchTime.now() < deadline, let (process, input, output) = self.launch() else {
                        continuation.resume(returning: nil)
                        return
                    }
                    // Wait only on our own process. An expired worker must never supply a later reply.
                    let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
                    DispatchQueue.global().asyncAfter(deadline: deadline, execute: timeout)
                    defer { timeout.cancel() }
                    do {
                        var data = try JSONEncoder().encode(["target": target, "image": jpeg.base64EncodedString()])
                        data.append(10)
                        try input.write(contentsOf: data)
                        var reply = Data()
                        while reply.last != 10 && reply.count < 512 {
                            let chunk = output.availableData
                            if chunk.isEmpty { break }
                            reply.append(chunk)
                        }
                        let result = try JSONDecoder().decode([String: Double].self, from: reply)
                        if DispatchTime.now() < deadline, let x = result["x"], let y = result["y"] {
                            continuation.resume(returning: CGPoint(x: x, y: y))
                            return
                        }
                    } catch {
                        if process.isRunning { process.terminate() }
                        self.current = nil
                    }
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}
