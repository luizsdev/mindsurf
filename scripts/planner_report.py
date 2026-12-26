#!/usr/bin/env python3
"""Print a side-by-side comparison of the latest JSON vs Line-streaming planner benchmark runs."""
import json
from pathlib import Path
import statistics
import sys

OPEN_MIC_CASES = {"dinner_chat", "phone_chat", "wait"}


def latest_file(lab_dir: Path, prefix: str) -> Path:
    files = sorted(lab_dir.glob(f"{prefix}-*.json"))
    if not files:
        raise SystemExit(f"No {prefix}-*.json found in {lab_dir}")
    return files[-1]


def summarize(data: dict, model_name: str) -> dict:
    rows = [r for r in data.get("results", []) if r["model"] == model_name]
    warms = [w for w in data.get("warmups", []) if w["model"] == model_name]
    valid = [r for r in rows if not r.get("error")]
    ui_rows = [r for r in valid if r.get("case") not in OPEN_MIC_CASES]
    costs = [r.get("cost_usd") for r in rows + warms if r.get("cost_usd") is not None]

    def med(items, key):
        vals = [r[key] for r in items if r.get(key) is not None]
        return statistics.median(vals) if vals else None

    return {
        "ok": sum(1 for r in valid if r.get("correct")),
        "n": len(valid),
        "ui_ok": sum(1 for r in ui_rows if r.get("correct")),
        "ui_n": len(ui_rows),
        "first_action": med(valid, "first_action_ms"),
        "total": med(valid, "total_ms"),
        "usd": sum(costs),
    }


def fmt_ms(v):
    return f"{v:.0f}ms" if v is not None else "-"


def main():
    lab = Path(__file__).resolve().parents[1] / ".build/live-lab-82"
    if len(sys.argv) == 3:
        json_path, line_path = Path(sys.argv[1]), Path(sys.argv[2])
    else:
        json_path = latest_file(lab, "planner-json")
        line_path = latest_file(lab, "planner-line")

    jdata = json.loads(json_path.read_text(encoding="utf-8"))
    ldata = json.loads(line_path.read_text(encoding="utf-8"))
    print(f"JSON: {json_path.name}")
    print(f"LINE: {line_path.name}\n")

    models = []
    for m in jdata.get("models", []) + ldata.get("models", []):
        if m["name"] not in [x["name"] for x in models]:
            models.append(m)

    header = ("model", "JSON acc", "JSON UI", "JSON 1st/tot", "JSON $", "LINE acc", "LINE UI", "LINE 1st/tot", "LINE $", "speedup", "cost ratio")
    rows = [header]
    for m in models:
        js = summarize(jdata, m["name"])
        ls = summarize(ldata, m["name"])
        speed = f"{js['total'] / ls['total']:.2f}x" if js["total"] and ls["total"] else "-"
        cost_ratio = f"{js['usd'] / ls['usd']:.2f}x cheaper" if js["usd"] > 0 and ls["usd"] > 0 else "-"
        rows.append((
            m["id"],
            f"{js['ok']}/{js['n']}",
            f"{js['ui_ok']}/{js['ui_n']}",
            f"{fmt_ms(js['first_action'])}/{fmt_ms(js['total'])}",
            f"${js['usd']:.4f}",
            f"{ls['ok']}/{ls['n']}",
            f"{ls['ui_ok']}/{ls['ui_n']}",
            f"{fmt_ms(ls['first_action'])}/{fmt_ms(ls['total'])}",
            f"${ls['usd']:.4f}",
            speed,
            cost_ratio,
        ))
    widths = [max(len(r[i]) for r in rows) for i in range(len(header))]
    for r in rows:
        print("  ".join(c.ljust(w) for c, w in zip(r, widths)).rstrip())


if __name__ == "__main__":
    main()
