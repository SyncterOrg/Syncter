#!/usr/bin/env python3
"""Summarises a `engine_bench.py --debug 2> trace.log` run: storage requests
per user action (count and summed latency by request kind).

  python3 tool/perf/trace_summary.py trace.log
"""
import collections
import re
import sys

step = "(setup)"
stats = collections.OrderedDict()
pattern = re.compile(r"\[storage-op\] (\w+) (\S+) (\d+)ms")
for line in open(sys.argv[1], errors="replace"):
    if line.startswith("[perf-step] "):
        step = line[len("[perf-step] "):].strip()
        continue
    m = pattern.search(line)
    if m:
        kind, path, ms = m.group(1), m.group(2), int(m.group(3))
        bucket = stats.setdefault(step, collections.defaultdict(lambda: [0, 0]))
        kinds = [part for part in path.split("/") if part in ("data", "index", "snapshots", "locks", "keys", "config", "key", "lock", "snapshot")]
        key = f"{kind} {kinds[0] if kinds else path.rsplit('/', 1)[-1]}"
        bucket[key][0] += 1
        bucket[key][1] += ms

for step, ops in stats.items():
    total = sum(c for c, _ in ops.values())
    print(f"{step}: {total} requests")
    for key, (count, ms) in sorted(ops.items(), key=lambda kv: -kv[1][1]):
        print(f"    {key:<30} x{count:<5} {ms:>7} ms summed")
