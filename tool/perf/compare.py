#!/usr/bin/env python3
"""Prints the per-step change between two perf result files.

  python3 tool/perf/compare.py build/perf/NEW.json build/perf/OLD.json

Both engine_bench.py and app_perf.sh results work ({"runs": [{"target",
"results": [{"step", "ms"}]}]}).
"""
import json
import sys
from pathlib import Path


def compare(current, baseline_path):
    baseline = json.loads(Path(baseline_path).read_text())
    by_target = {run["target"]: {r["step"]: r["ms"] for r in run["results"]} for run in baseline["runs"]}
    for run in current["runs"]:
        old = by_target.get(run["target"], {})
        print(f"\n== {run['target']} vs {baseline_path}")
        for r in run["results"]:
            before = old.get(r["step"])
            if before is None:
                print(f"  {r['step']:<58} {'':>9}    {r['ms']:>9.0f} ms  (new)")
                continue
            delta = (r["ms"] - before) / before * 100 if before else 0.0
            print(f"  {r['step']:<58} {before:>9.0f} -> {r['ms']:>9.0f} ms  {delta:+6.1f}%")


if __name__ == "__main__":
    compare(json.loads(Path(sys.argv[1]).read_text()), sys.argv[2])
