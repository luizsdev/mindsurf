import Foundation

// Private pipes only. Never give the worker a desktop, account or action interface.
enum VoiceWorker {
    static func run() throws {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let cache = home.appendingPathComponent("Library/Caches/app.mindsurf.mac/Skyfall")
        try fm.createDirectory(at: cache, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let model = home.appendingPathComponent("Library/Application Support/Skyfall/models/gemma-4-E2B-skyfall_coreai_4k.litertlm")
        let engine = try LiteRT(model: model.path, cache: cache.path)
        let image = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("frame.jpg")
        func send(_ line: String) throws {
            try FileHandle.standardOutput.write(contentsOf: Data((line + "\n").utf8))
        }
        try send("ready")
        while let line = readLine() {
            guard let request = try? JSONDecoder().decode(Request.self, from: Data(line.utf8)),
                  request.label.map({ (1...160).contains($0.count) }) ?? true,
                  request.jpeg.map({ (1...4_000_000).contains($0.count) }) ?? true
            else { throw ProbeError("Invalid frame") }
            if let jpeg = request.jpeg {
                try jpeg.write(to: image, options: .withoutOverwriting)
                defer { try? fm.removeItem(at: image) }
                try engine.look(at: image)
            }
            // Every request gets one answer, also one that only brings a picture.
            let reply = try request.label.map { try engine.point(target: $0) } ?? "seen"
            try send(Data(reply.utf8).base64EncodedString())
        }
    }

    private struct Request: Decodable {
        let label: String?
        let jpeg: Data?
    }
}
