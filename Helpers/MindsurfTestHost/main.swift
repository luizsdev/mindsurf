import Darwin
import Foundation

// MindsurfTestHost: lightweight LSUIElement LaunchAgent signed with Mindsurf Local Dev.
// Runs candidate Mindsurf.app builds inside the user's Aqua session so TCC permissions
// (Accessibility, Screen Recording) persist across rebuilds.
//
// Security:
// - 0600 Unix domain socket
// - getpeereid() verifies caller UID == current UID
// - realpath() allowlist ensures only apps inside the configured repo build/ dir run
// - Only --agent-test-* arguments are allowed

private let defaultSocketPath: String = {
    let fm = FileManager.default
    let base = fm.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Mindsurf", isDirectory: true)
    try? fm.createDirectory(at: base, withIntermediateDirectories: true)
    return base.appendingPathComponent("testhost.sock").path
}()

private let socketPath = ProcessInfo.processInfo.environment["MINDSURF_TESTHOST_SOCK"] ?? defaultSocketPath
private let allowRootPath: String = {
    if let env = ProcessInfo.processInfo.environment["MINDSURF_TESTHOST_ALLOW_ROOT"], !env.isEmpty {
        return env
    }
    if let info = Bundle.main.object(forInfoDictionaryKey: "MindsurfAllowBuildRoot") as? String, !info.isEmpty {
        return info
    }
    return FileManager.default.currentDirectoryPath + "/build"
}()

private struct TestRequest: Decodable {
    let app: String
    let args: [String]
    let timeout: Double?
}

private struct TestResponse: Encodable {
    let ok: Bool
    let exitCode: Int32
    let timedOut: Bool
    let stdout: String
    let stderr: String
    let error: String?
}

private func canonicalPath(_ path: String) -> String? {
    var buf = [CChar](repeating: 0, count: Int(PATH_MAX))
    guard realpath(path, &buf) != nil else { return nil }
    let bytes = buf.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }
    return String(decoding: bytes, as: UTF8.self)
}

private func writeJSON(_ fd: Int32, _ response: TestResponse) {
    guard let data = try? JSONEncoder().encode(response) else { return }
    var payload = data
    payload.append(0x0A)
    payload.withUnsafeBytes { raw in
        var sent = 0
        while sent < raw.count {
            let n = write(fd, raw.baseAddress!.advanced(by: sent), raw.count - sent)
            if n <= 0 { break }
            sent += n
        }
    }
}

private func readLine(_ fd: Int32, maxBytes: Int = 65_536) -> Data? {
    var out = Data()
    var byte: UInt8 = 0
    while out.count < maxBytes {
        let n = read(fd, &byte, 1)
        if n <= 0 { break }
        if byte == 0x0A { break }
        out.append(byte)
    }
    return out.isEmpty ? nil : out
}

private func handleClient(_ fd: Int32) {
    defer { close(fd) }

    var uid: uid_t = 0
    var gid: gid_t = 0
    guard getpeereid(fd, &uid, &gid) == 0, uid == getuid() else {
        writeJSON(fd, TestResponse(ok: false, exitCode: -1, timedOut: false, stdout: "", stderr: "", error: "Unauthorized peer UID"))
        return
    }

    guard let raw = readLine(fd),
          let req = try? JSONDecoder().decode(TestRequest.self, from: raw) else {
        writeJSON(fd, TestResponse(ok: false, exitCode: -1, timedOut: false, stdout: "", stderr: "", error: "Invalid JSON request"))
        return
    }

    guard let rootReal = canonicalPath(allowRootPath),
          let appReal = canonicalPath(req.app),
          (appReal == rootReal || appReal.hasPrefix(rootReal + "/")),
          appReal.hasSuffix(".app") else {
        writeJSON(fd, TestResponse(ok: false, exitCode: -1, timedOut: false, stdout: "", stderr: "", error: "App path outside allowed build root"))
        return
    }

    // Only allow --agent-test-* flags and their immediate values.
    var i = 0
    while i < req.args.count {
        let arg = req.args[i]
        guard arg.hasPrefix("--agent-test-") else {
            writeJSON(fd, TestResponse(ok: false, exitCode: -1, timedOut: false, stdout: "", stderr: "", error: "Disallowed argument: \(arg)"))
            return
        }
        if arg == "--agent-test-dry-run" {
            i += 1
        } else {
            i += 2
        }
    }

    let execPath = appReal + "/Contents/MacOS/Mindsurf"
    guard FileManager.default.isExecutableFile(atPath: execPath) else {
        writeJSON(fd, TestResponse(ok: false, exitCode: -1, timedOut: false, stdout: "", stderr: "", error: "Missing executable: \(execPath)"))
        return
    }

    let process = Process()
    process.executableURL = URL(fileURLWithPath: execPath)
    process.arguments = req.args
    let outPipe = Pipe()
    let errPipe = Pipe()
    process.standardOutput = outPipe
    process.standardError = errPipe

    let doneSem = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in doneSem.signal() }

    do {
        try process.run()
    } catch {
        writeJSON(fd, TestResponse(ok: false, exitCode: -1, timedOut: false, stdout: "", stderr: "", error: "Launch failed: \(error)"))
        return
    }

    let timeoutSec = min(max(req.timeout ?? 30.0, 1.0), 120.0)
    var timedOut = false
    if doneSem.wait(timeout: .now() + timeoutSec) == .timedOut {
        timedOut = true
        process.terminate()
        _ = doneSem.wait(timeout: .now() + 2.0)
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }

    let stdout = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    let stderr = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    writeJSON(fd, TestResponse(
        ok: !timedOut && process.terminationStatus == 0,
        exitCode: process.terminationStatus,
        timedOut: timedOut,
        stdout: stdout,
        stderr: stderr,
        error: timedOut ? "Timed out after \(Int(timeoutSec))s" : nil
    ))
}

unlink(socketPath)
let serverFD = socket(AF_UNIX, SOCK_STREAM, 0)
guard serverFD >= 0 else {
    fputs("MindsurfTestHost: socket() failed\n", stderr)
    exit(1)
}

var addr = sockaddr_un()
addr.sun_family = sa_family_t(AF_UNIX)
let pathBytes = Array(socketPath.utf8)
guard pathBytes.count < MemoryLayout.size(ofValue: addr.sun_path) else {
    fputs("MindsurfTestHost: socket path too long\n", stderr)
    exit(1)
}
withUnsafeMutablePointer(to: &addr.sun_path.0) { ptr in
    for (idx, b) in pathBytes.enumerated() {
        ptr[idx] = CChar(bitPattern: b)
    }
    ptr[pathBytes.count] = 0
}

let bound = withUnsafePointer(to: &addr) {
    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        bind(serverFD, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
    }
}
guard bound == 0 else {
    fputs("MindsurfTestHost: bind(\(socketPath)) failed: \(errno)\n", stderr)
    exit(1)
}
chmod(socketPath, 0o600)
guard listen(serverFD, 8) == 0 else {
    fputs("MindsurfTestHost: listen() failed\n", stderr)
    exit(1)
}

print("MindsurfTestHost listening on \(socketPath)")
fflush(stdout)

signal(SIGTERM) { _ in
    unlink(socketPath)
    exit(0)
}
signal(SIGINT) { _ in
    unlink(socketPath)
    exit(0)
}

while true {
    let clientFD = accept(serverFD, nil, nil)
    if clientFD < 0 { continue }
    DispatchQueue.global(qos: .userInitiated).async {
        handleClient(clientFD)
    }
}
