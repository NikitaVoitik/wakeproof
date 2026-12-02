#!/usr/bin/env python3
"""Median scores per round from the reviewers' JSON blocks.

    evals/ui-council/summarize.py

Reads rounds/<round>/reviews/<reviewer>.md (the last ```json block in each),
writes rounds/<round>/scores.json, and prints a table of medians across rounds.
"""
import json
import pathlib
import re
import statistics

HERE = pathlib.Path(__file__).resolve().parent
AXES = ["visual", "glanceability", "interaction", "platform", "accessibility", "character"]


def last_json(text):
    blocks = re.findall(r"```json\s*(\{.*?\})\s*```", text, re.S)
    return json.loads(blocks[-1]) if blocks else None


def main():
    rows = []
    for rnd in sorted((HERE / "rounds").iterdir()):
        reviews = {}
        for f in sorted((rnd / "reviews").glob("*.md")) if (rnd / "reviews").exists() else []:
            data = last_json(f.read_text())
            if data:
                reviews[f.stem] = data
        if not reviews:
            continue
        medians = {a: statistics.median(r["scores"][a] for r in reviews.values()) for a in AXES}
        medians["overall"] = statistics.median(r["overall"] for r in reviews.values())
        lows = {a: min(r["scores"][a] for r in reviews.values()) for a in AXES}
        (rnd / "scores.json").write_text(json.dumps({"reviewers": {k: v["scores"] | {"overall": v["overall"]} for k, v in reviews.items()},
                                                      "median": medians, "min": lows}, indent=2))
        rows.append((rnd.name, medians, reviews))

    header = f"{'round':<6}" + "".join(f"{a[:8]:>10}" for a in AXES + ['overall'])
    print(header)
    prev = None
    for name, med, reviews in rows:
        line = f"{name:<6}" + "".join(f"{med[a]:>10.1f}" for a in AXES + ['overall'])
        print(line + f"   ({', '.join(reviews)})")
        if prev:
            print(f"{'Δ':<6}" + "".join(f"{med[a] - prev[a]:>+10.1f}" for a in AXES + ['overall']))
        prev = med


if __name__ == "__main__":
    main()
