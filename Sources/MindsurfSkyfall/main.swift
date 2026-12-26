import Foundation
import JarvisCore

func run() throws {
    let args = Array(CommandLine.arguments.dropFirst())
    guard args.isEmpty || ((2...13).contains(args.count) && args.dropFirst().allSatisfy { (1...160).contains($0.count) })
    else { throw ProbeError("Usage: scripts/skyfall.sh [image.png 'Save button']") }
    let replay = try Replay(file: args.first)
    let fm = FileManager.default
    let model = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Skyfall/models/gemma-4-E2B-skyfall_coreai_4k.litertlm")
    guard fm.isReadableFile(atPath: model.path) else { throw ProbeError("Skyfall E2B model unavailable") }
    let cache = URL(fileURLWithPath: ".build/skyfall-cache")
    try fm.createDirectory(at: cache, withIntermediateDirectories: true)
    let directory = cache.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? fm.removeItem(at: directory) }
    let image = directory.appendingPathComponent("frame.jpg")
    try replay.frame.jpegData.write(to: image)
    let start = ContinuousClock.now
    let runtime = try LiteRT(model: model.path, cache: cache.path)
    print("Skyfall E2B • \(replay.image.width)×\(replay.image.height) • load \(start.duration(to: .now))")
    let demo = args.isEmpty
    try runtime.look(at: image)
    let labels = demo ? ["Save", "Export", "Open", "Delete", "Back"] : Array(args.dropFirst())
    for (index, label) in labels.enumerated() {
        let before = ContinuousClock.now
        let raw = try runtime.point(target: demo ? label + " button" : label)
        let time = before.duration(to: .now)
        let point = replay.frame.skyfallPoint(raw)
        let location = point.map { "(\(Int($0.x)), \(Int($0.y)))" } ?? "no unique point"
        var result = ""
        if demo {
            let matches = Replay.buttons.indices.filter { Replay.buttons[$0] == label }
            if matches.count == 1 {
                result = point.map { Replay.box(matches[0]).contains($0) } == true ? "hit" : "miss"
            } else {
                result = point == nil ? "no unique point" : "unsafe guess"
            }
        }
        print("\(demo ? label : "Proposal #\(index + 1)") \(location) \(time) \(result)")
        if let point, !demo || index == 0 {
            let file = cache.appendingPathComponent(demo ? "example-\(UUID().uuidString).png" : "preview-\(UUID().uuidString).png")
            try replay.mark(point, at: file)
            print(file.path)
        }
    }
}

do {
    if CommandLine.arguments == [CommandLine.arguments[0], "--voice-worker"] {
        try VoiceWorker.run()
    } else {
        try run()
    }
}
catch {
    FileHandle.standardError.write(Data("Skyfall: \(error)\n".utf8))
    exit(1)
}
