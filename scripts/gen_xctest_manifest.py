#!/usr/bin/env python3
"""Scan Tests/JarvisTests/*.swift and emit a standalone @main runner using our CLT XCTest shim."""
from pathlib import Path
import re
import sys

CLASS_RE = re.compile(
    r'^(?P<attrs>(?:@[A-Za-z0-9_()]+\s+)*)(?:final\s+)?class\s+(?P<name>[A-Za-z_][A-Za-z0-9_]*)\s*:\s*XCTestCase\b'
)
FUNC_RE = re.compile(
    r'^\s{4}(?P<attrs>(?:@[A-Za-z0-9_()]+\s+)*)func\s+(?P<name>test[A-Za-z0-9_]*)\s*\(\s*\)\s*(?P<async>async\s*)?(?P<throws>throws\s*)?\{'
)
TYPE_START_RE = re.compile(r'^(?:@[A-Za-z0-9_()]+\s+)*(?:private\s+|internal\s+|public\s+|final\s+)*(?:class|struct|enum|actor|extension)\s+')


def scan_file(path: Path):
    classes = []
    current_class = None
    brace_depth = 0
    class_depth = None
    pending_main_actor = False

    for raw in path.read_text(encoding="utf-8").splitlines():
        stripped = raw.strip()
        if stripped.startswith("//"):
            continue
        code_no_str = re.sub(r'"(?:\\.|[^"\\])*"', '""', raw)
        code_no_str = code_no_str.split("//", 1)[0]

        if stripped == "@MainActor":
            pending_main_actor = True
            continue

        if current_class is None and brace_depth == 0:
            m = CLASS_RE.match(stripped)
            if m:
                attrs = m.group("attrs") or ""
                current_class = {
                    "name": m.group("name"),
                    "main_actor": pending_main_actor or ("@MainActor" in attrs),
                    "methods": [],
                }
                class_depth = brace_depth + 1
                pending_main_actor = False
        elif current_class is not None and brace_depth == class_depth:
            m = FUNC_RE.match(raw)
            if m:
                attrs = m.group("attrs") or ""
                current_class["methods"].append({
                    "name": m.group("name"),
                    "main_actor": current_class["main_actor"] or pending_main_actor or ("@MainActor" in attrs),
                    "is_async": bool(m.group("async")),
                    "is_throws": bool(m.group("throws")),
                })
                pending_main_actor = False
            elif stripped:
                pending_main_actor = False
        elif stripped:
            pending_main_actor = False

        brace_depth += code_no_str.count("{") - code_no_str.count("}")
        if current_class is not None and brace_depth < class_depth:
            classes.append(current_class)
            current_class = None
            class_depth = None

    if current_class is not None:
        classes.append(current_class)
    return classes


def main():
    if len(sys.argv) != 3:
        raise SystemExit(f"usage: {sys.argv[0]} <Tests/JarvisTests> <out.swift>")
    src_dir = Path(sys.argv[1])
    out_path = Path(sys.argv[2])

    all_classes = []
    for path in sorted(src_dir.glob("*.swift")):
        all_classes.extend(scan_file(path))

    lines = [
        "import Darwin",
        "import Foundation",
        "import XCTest",
        "",
        "private struct TestEntry: Sendable {",
        "    let suite: String",
        "    let name: String",
        "    let execute: @Sendable () async -> (skipped: Bool, skipMessage: String)",
        "}",
        "",
        "private let allTests: [TestEntry] = [",
    ]
    for cls in all_classes:
        cname = cls["name"]
        for m in cls["methods"]:
            mname = m["name"]
            call = f"tc.{mname}()"
            if m["is_async"]:
                call = f"await {call}"
            if m["is_throws"]:
                call = f"try {call}"
            actor_attr = "@MainActor " if m["main_actor"] else ""
            exec_body = (
                f"{{ {actor_attr}() async -> (Bool, String) in "
                f"let tc = {cname}(); var skipped = false; var msg = \"\"; "
                f"do {{ tc.setUp(); try tc.setUpWithError(); {call} }} "
                f"catch let s as XCTSkip {{ skipped = true; msg = s.description }} "
                f"catch {{ XCTFail(\"Uncaught error: \\(error)\") }}; "
                f"do {{ try tc.tearDownWithError() }} catch {{ XCTFail(\"tearDownWithError threw: \\(error)\") }}; "
                f"tc.tearDown(); return (skipped, msg) }}"
            )
            lines.append(
                f'    TestEntry(suite: "{cname}", name: "{mname}", execute: {exec_body}),'
            )
    lines.extend([
        "]",
        "",
        "@main",
        "struct JarvisTestsMain {",
        "    static func main() async {",
        "        let args = CommandLine.arguments",
        "        var filter: String? = nil",
        "        if let i = args.firstIndex(of: \"--filter\"), i + 1 < args.count {",
        "            filter = args[i + 1]",
        "        }",
        "        let selected = allTests.filter { entry in",
        "            guard let filter, !filter.isEmpty else { return true }",
        "            let full = \"\\(entry.suite).\\(entry.name)\"",
        "            return full.localizedCaseInsensitiveContains(filter)",
        "        }",
        "        let start = ContinuousClock.now",
        "        var passed = 0",
        "        var failed = 0",
        "        var skipped = 0",
        "        for entry in selected {",
        "            let full = \"\\(entry.suite).\\(entry.name)\"",
        "            _XCTestRunnerBridge.resetFailures()",
        "            let (testSkipped, skipMsg) = await entry.execute()",
        "            let failures = _XCTestRunnerBridge.drainFailures()",
        "            if !failures.isEmpty {",
        "                failed += 1",
        "                print(\"FAIL \\(full)\")",
        "                for f in failures {",
        "                    let base = URL(fileURLWithPath: f.file).lastPathComponent",
        "                    print(\"  \\(base):\\(f.line): \\(f.message)\")",
        "                }",
        "            } else if testSkipped {",
        "                skipped += 1",
        "                print(\"SKIP \\(full) (\\(skipMsg))\")",
        "            } else {",
        "                passed += 1",
        "            }",
        "        }",
        "        let elapsed = start.duration(to: .now)",
        "        let ms = Double(elapsed.components.seconds) * 1000.0 + Double(elapsed.components.attoseconds) / 1e15",
        "        print(String(format: \"JarvisTests: %d passed, %d failed, %d skipped (%.2fs)\", passed, failed, skipped, ms / 1000.0))",
        "        exit(failed == 0 ? 0 : 1)",
        "    }",
        "}",
        "",
    ])

    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text("\n".join(lines), encoding="utf-8")


if __name__ == "__main__":
    main()
