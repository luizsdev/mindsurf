"""Summarize Mollus stage timestamps without reading the activity log."""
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
    return groups


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("path", nargs="?", type=Path,
                        default=Path.home() / "Library/Logs/Mollus/stage-timings.jsonl")
    path = parser.parse_args().path
    if not path.is_file():
        parser.exit(1, "No timing file yet. Finish a command in Mollus first.\n")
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
