"""Summarize Mindsurf stage timestamps without reading the activity log."""
import argparse
from collections import defaultdict
import json
import math
from statistics import median
from pathlib import Path

STAGES = ("commitMs", "sttDoneMs", "dispatchMs", "firstTokenMs", "firstActionMs", "firstClickMs", "verifiedMs", "doneMs")


def percentile(values, fraction):
    return sorted(values)[math.ceil(len(values) * fraction) - 1]


def summarize(lines):
    groups = defaultdict(lambda: defaultdict(list))
    for line in lines:
        try:
            row = json.loads(line)
        except json.JSONDecodeError:
            continue
        if not isinstance(row, dict):
            continue
        source = row.get("source")
        if source not in ("wake", "open", "manual", "ptt", "typed", "live", "steer"):
            continue
        spans = row.get("spans")
        if isinstance(spans, dict):
            for work in ("ax", "screenshot", "planner",
                         "httpHeaders", "action", "verifyClick", "settle", "media"):
                samples = spans.get(work)
                if isinstance(samples, list):
                    groups[source]["span " + work].extend(
                        ms for ms in samples if type(ms) is int and ms >= 0)
        for key in STAGES:
            value = row.get(key)
            if type(value) is int and value >= 0:
                groups[source][key].append(value)
        for label, start, end in (("after commit", "commitMs", "sttDoneMs"),
                                  ("to output", "dispatchMs", "firstTokenMs"),
                                  ("to action", "dispatchMs", "firstActionMs")):
            a, b = row.get(start), row.get(end)
            if type(a) is int and type(b) is int and 0 <= a <= b:
                groups[source][label].append(b - a)
                if label == "after commit" and type(row.get("earlyDecode")) is bool:
                    groups[source]["early ready" if row["earlyDecode"] else "no early"].append(b - a)
    return groups


def compare(lines):
    """From end of speech to first action and to done, for each model or local step that finished the request."""
    groups = defaultdict(lambda: defaultdict(list))
    for line in lines:
        try:
            row = json.loads(line)
        except json.JSONDecodeError:
            continue
        if not isinstance(row, dict) or row.get("source") != "live" or not row.get("handledBy"):
            continue
        name = row["handledBy"] + (f" after {row['passedBy']}" if row.get("passedBy") else "")
        for key in ("firstActionMs", "doneMs"):
            if type(row.get(key)) is int:
                groups[name][key].append(row[key])
    return groups


def live_builds(lines):
    """Count whole turns. An observed visual change alone does not verify a click."""
    groups = defaultdict(lambda: defaultdict(list))
    for line in lines:
        try:
            row = json.loads(line)
        except json.JSONDecodeError:
            continue
        if not isinstance(row, dict) or row.get("source") not in ("live", "steer"):
            continue
        build = str(row.get("build", ""))
        if not build.isdigit():
            continue
        values = groups[build]
        values["turns"].append(row["source"])
        first, verified = row.get("firstClickMs"), row.get("verifiedMs")
        if type(first) is int and first >= 0:
            values["sent"].append(first)
            if type(verified) is int and verified >= first:
                values["verified"].append(verified)
            if type(row.get("clickCount")) is int and row["clickCount"] > 1:
                values["multiple"].append(first)
        for tag in ("accepted", "rejected"):
            if row.get("feedback") == tag:
                values[tag].append(1)
        attempts = row.get("attempts")
        outcomes = {entry.get("outcome") for entry in attempts if isinstance(entry, dict)
                    and isinstance(entry.get("outcome"), str)} if isinstance(attempts, list) else set()
        for tag in ("noProgress", "mediaVerified", "mediaUnavailable", "mediaBlocked", "clarification", "repeatBlocked"):
            if tag in outcomes:
                values[tag].append(1)
    return groups


def model_calls(lines):
    """One group per build, draft and image state, so slow requests can be told from cold caches."""
    groups = defaultdict(lambda: defaultdict(list))
    for line in lines:
        try:
            row = json.loads(line)
        except json.JSONDecodeError:
            continue
        calls = row.get("calls") if isinstance(row, dict) else None
        if not isinstance(calls, list):
            continue
        for call in calls:
            if not isinstance(call, dict):
                continue
            values = groups[(str(row.get("build", "?")), "draft" if call.get("draft") is True else "sent",
                             "image" if call.get("image") is True else "text")]
            values["count"].append(1)
            for key in ("headersMs", "firstInputMs", "firstActionMs", "totalMs", "outputTokens", "uploadKB"):
                if type(call.get(key)) is int and call[key] >= 0:
                    values[key].append(call[key])
            parts = [call.get(key) for key in ("cachedTokens", "cacheWriteTokens", "uncachedTokens")]
            if all(type(part) is int and part >= 0 for part in parts) and sum(parts):
                values["cached %"].append(round(100 * parts[0] / sum(parts)))
            if type(call.get("reusedConnection")) is bool:
                values["reused"].append(call["reusedConnection"])
    return groups


def print_model_calls(groups):
    if not groups:
        return
    print("Model requests: ms after sending, p50 / p95. Drafts are sent during the speaker's pause.")
    for (build, kind, content), values in sorted(groups.items()):
        reused = values.get("reused")
        note = f"  connection reused {sum(reused)}/{len(reused)}" if reused else ""
        print(f"build {build} {kind} {content}  {len(values['count'])} requests{note}")
        for key in ("headersMs", "firstInputMs", "firstActionMs", "totalMs", "cached %", "outputTokens", "uploadKB"):
            if samples := values.get(key):
                print(f"    {key:14} {percentile(samples, .50):7} {percentile(samples, .95):7}")


def print_live_builds(groups):
    if not groups:
        return
    print("Live + steering by build. Time from speech end to the first click in ms.")
    print("Verification counts turns with explicit evidence. Feedback is separate.")
    for build, values in sorted(groups.items(), key=lambda pair: int(pair[0])):
        sent = values["sent"]
        latency = f"median {median(sent):g} p95 {percentile(sent,.95)}" if sent else "no clicks"
        print(f"{build} turns {len(values['turns'])} steering {values['turns'].count('steer')}  "
              f"{latency}  verified {len(values['verified'])}/{len(sent)}  multi-click {len(values['multiple'])}")
        counts = " ".join(f"{tag} {len(values[tag])}" for tag in
                          ("accepted","rejected","noProgress","repeatBlocked","mediaVerified",
                           "mediaUnavailable","mediaBlocked","clarification") if values.get(tag))
        if counts:
            print("    " + counts)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("path", nargs="?", type=Path,
                        default=Path.home() / "Library/Logs/Mindsurf/stage-timings.jsonl")
    path = parser.parse_args().path
    if not path.is_file():
        parser.exit(1, "No timing file yet. Finish a command in Mindsurf first.\n")
    with path.open(encoding="utf-8") as stream:
        groups = summarize(stream)
    if not groups:
        parser.exit(1, "No completed stages found.\n")
    print("Cumulative milliseconds since speech ended or Return was pressed")
    print(f"{'Input':8} {'Stage':16} {'Count':>6} {'p50':>7} {'p95':>7}")
    for source, stages in sorted(groups.items()):
        for name in STAGES:
            if values := stages.get(name):
                print(f"{source:8} {name[:-2]:16} {len(values):6} "
                      f"{percentile(values, .50):7} {percentile(values, .95):7}")

    if any(name.startswith("span ") for stages in groups.values() for name in stages):
        print("Per-operation milliseconds (overlap possible). HTTP measures time to headers.")
        for source, stages in sorted(groups.items()):
            for name, values in sorted(stages.items()):
                if name.startswith("span ") and values:
                    print(f"{source:8} {name[5:]:16} {len(values):6} "
                          f"{percentile(values, .50):7} {percentile(values, .95):7}")
    print("Stage differences in ms. Early availability splits commit to STT. Output and action start at dispatch.")
    for source, stages in sorted(groups.items()):
        for name in ("after commit", "early ready", "no early", "to output", "to action"):
            if values := stages.get(name):
                print(f"{source:8} {name:16} {len(values):6} "
                      f"{percentile(values, .50):7} {percentile(values, .95):7}")

    with path.open(encoding="utf-8") as stream:
        handlers = compare(stream)
    if handlers:
        print("Live requests by who finished them, in ms since speech ended. Compare the same commands only.")
        for name, stages in sorted(handlers.items()):
            for key in ("firstActionMs", "doneMs"):
                if values := stages.get(key):
                    print(f"{name:42} {key[:-2]:12} {len(values):4} {percentile(values, .50):7} {percentile(values, .95):7}")

    with path.open(encoding="utf-8") as stream:
        print_model_calls(model_calls(stream))
    with path.open(encoding="utf-8") as stream:
        print_live_builds(live_builds(stream))
