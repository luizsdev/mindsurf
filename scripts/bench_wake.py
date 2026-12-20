"""Compile and time the production Swift matcher in isolation. Pass a checkout path."""
from pathlib import Path
import subprocess, sys, tempfile
audio = Path(sys.argv[1] if len(sys.argv)>1 else ".") / "Sources/Jarvis/Audio"
src = (audio / "WakeAndSTTManager.swift").read_text()
start = src.index("    public nonisolated static func wakeWordVariants")
end = src.index("    /// Strip a wake word ONLY", start)
program = "import Foundation\nenum Matcher {\n" + src[start:end] + "}\n" + """
let input = [
    "show me the messages I got today", "can you find that for me",
    "hey Mindsurf open Notes", "turn the volume down a little",
    "we should ask Mindsurf tomorrow", "my meeting starts in five minutes",
    "what am I looking at", "Mol lus scroll down", "Mindsurf",
    "go back to the previous tab", "hello how is everyone today", "Mindsurf zoom in"
]
var results = [Double]()
for run in 0...7 {
    let start = DispatchTime.now().uptimeNanoseconds
    var count = 0
    for _ in 0..<250 {
        for text in input {
            count += Matcher.findWakeMatchRanges(in: text, wakeWord: "mindsurf").count
        }
    }
    let elapsed = DispatchTime.now().uptimeNanoseconds - start
    precondition(count == 1250)
    if run > 0 { results.append(Double(elapsed)/Double(250 * input.count)/1000) }
}
print("Median µs per partial", results.sorted()[3], "samples", results)
"""
with tempfile.TemporaryDirectory() as folder:
    main = Path(folder) / "main.swift"
    main.write_text(program)
    binary = Path(folder) / "bench"
    subprocess.run(["swiftc","-O","-whole-module-optimization",str(audio / "VoiceLexicon.swift"),str(main),"-o",str(binary)],check=True)
    subprocess.run([str(binary)],check=True)
