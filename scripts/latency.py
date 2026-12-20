"""Summarize Mindsurf stage timestamps without reading the activity log."""
import argparse
from collections import defaultdict
import json
import math
from pathlib import Path

STAGES = ("commitMs", "sttDoneMs", "dispatchMs", "firstTokenMs", "firstActionMs", "doneMs")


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
        if source not in ("wake", "open", "manual", "ptt", "typed", "live"):
            continue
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
