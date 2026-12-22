#!/usr/bin/env python3
"""Data-shape scenarios against real remotes.

Drives the shipped Go FFI library (like engine_bench.py) with the trees and
edits people actually have: many small files of random size, GB-scale files,
a mixed tree, and edits after the first backup (appending to a big file,
changing its middle, renaming a folder, deleting files). Every step reports
time, MB/s where it moves data, bytes uploaded (to see deduplication work)
and the process's peak memory.

Each run makes a throwaway vault in a temporary data folder, so the app's own
vault, database and keychain are never read or changed.

  python3 tool/perf/scenario_bench.py --target sftp --scenario many-small,mixed,large
  python3 tool/perf/scenario_bench.py --target r2 --scenario mixed --scale 0.3
  python3 tool/perf/scenario_bench.py --target sftp --scenario large \\
      --rclone-option chunk_size=255k --rclone-option concurrency=128

Scenarios (sizes at --scale 1):
  many-small  20,000 files, 64 B-64 KiB (log-uniform, median ~2 KiB), 800 folders
  mixed       1,000 files: 85% 100 B-1 MiB, 14% 1-16 MiB, 1% 16-128 MiB (~1.4 GB)
  large       200 small files plus 512 MiB, 256 MiB and 64 MiB files
  huge        one 2 GiB file plus 10 small ones (local and SFTP; slow on R2)

Results go to build/perf/scenario-<target>-<time>.json.
"""

import argparse
import json
import math
import os
import random
import resource
import shutil
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import engine_bench as eb  # noqa: E402

MiB = 1 << 20

SCENARIOS = {
    "many-small": dict(files=20000, dirs=800, sizes="small", big=[]),
    "mixed": dict(files=1000, dirs=60, sizes="mixed", big=[]),
    "large": dict(files=200, dirs=10, sizes="small", big=[512 * MiB, 256 * MiB, 64 * MiB]),
    "huge": dict(files=10, dirs=2, sizes="small", big=[2048 * MiB]),
}


def log_uniform(rng, lo, hi):
    return int(math.exp(rng.uniform(math.log(lo), math.log(hi))))


def file_size(rng, kind):
    if kind == "small":
        return log_uniform(rng, 64, 64 * 1024)
    roll = rng.random()
    if roll < 0.85:
        return log_uniform(rng, 100, MiB)
    if roll < 0.99:
        return log_uniform(rng, MiB, 16 * MiB)
    return log_uniform(rng, 16 * MiB, 128 * MiB)


def write_random(path, size):
    """Incompressible content, written in 8 MiB pieces (no big buffers)."""
    with open(path, "wb") as f:
        left = size
        while left > 0:
            n = min(left, 8 * MiB)
            f.write(os.urandom(n))
            left -= n


def make_tree(root, spec, scale, seed=42):
    rng = random.Random(seed)
    files = max(1, int(spec["files"] * scale))
    dirs = max(1, int(spec["dirs"] * scale))
    folders = [root / f"d{i % 40:02d}" / f"e{i:04d}" for i in range(dirs)]
    for folder in folders:
        folder.mkdir(parents=True, exist_ok=True)
    total = 0
    for i in range(files):
        size = file_size(rng, spec["sizes"])
        write_random(folders[i % dirs] / f"f{i:05d}.bin", size)
        total += size
    bigs = []
    for i, size in enumerate(spec["big"]):
        size = max(MiB, int(size * scale)) if scale < 1 else size
        path = root / "media" / f"big{i}.bin"
        path.parent.mkdir(exist_ok=True)
        write_random(path, size)
        bigs.append(path)
        total += size
    return files + len(bigs), total, bigs


def peak_mb():
    rss = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss
    return round(rss / MiB if sys.platform == "darwin" else rss / 1024, 1)


class Steps:
    def __init__(self):
        self.results = []

    def run(self, name, fn, moved_bytes=0):
        sys.stderr.write(f"[perf-step] {name}\n")
        start = time.perf_counter()
        value = fn()
        ms = (time.perf_counter() - start) * 1000
        entry = {"step": name, "ms": round(ms, 1), "peak_mb": peak_mb()}
        if moved_bytes:
            entry["mb_per_s"] = round(moved_bytes / 1e6 / (ms / 1000), 1)
        if isinstance(value, dict) and "data_added" in value:
            entry["uploaded_mb"] = round(value["data_added"] / 1e6, 2)
        self.results.append(entry)
        extra = "".join(
            f"  {k}={entry[k]}" for k in ("mb_per_s", "uploaded_mb") if k in entry
        )
        print(f"  {name:<40} {ms:>10.0f} ms  peak {entry['peak_mb']:>7} MB{extra}", flush=True)
        return value


def tree_bytes(root):
    return sum(p.stat().st_size for p in root.rglob("*") if p.is_file())


def run_scenario(args, target, name):
    spec = SCENARIOS[name]
    run_id = f"scenario-{name}-{target}-{int(time.time())}"
    workdir = Path(tempfile.mkdtemp(prefix=f"syncter-{name}-"))
    data = workdir / "data"
    data.mkdir()
    print(f"\n== {target} / {name} (scale {args.scale})  workdir={workdir}", flush=True)
    count, total, bigs = make_tree(data, spec, args.scale)
    print(f"  dataset: {count} files, {total / 1e6:.1f} MB", flush=True)

    backup_id = f"bench-{target}"
    with eb.throwaway_vault(args.lib) as ffi:
        ffi.call_json("SyncterConfigure", {"cache_dir": str(workdir / "cache"), "temp_dir": str(workdir / "tmp")})
        remote, config, repo_path = eb.target_config(target, run_id, workdir)
        if config:
            for option in args.rclone_option:
                key, value = option.split("=", 1)
                config[key] = value
            ffi.call_json("KeyStoreRegisterLogin", {"remoteName": remote, "config": config})
        req = {"sources": [str(data)], "backupId": backup_id, "compression": "auto", "skip_if_unchanged": True}
        backup = lambda: ffi.call_json("RcloneBackupAdvancedByBackup", req)  # noqa: E731
        s = Steps()

        s.run("init", lambda: ffi.call("RcloneInitForBackup", remote, repo_path, backup_id))
        first = s.run("backup: first", backup, moved_bytes=total)
        s.run("backup: unchanged", backup)

        rng = random.Random(7)
        small = sorted(p for p in data.rglob("f*.bin"))
        edited = rng.sample(small, max(10, len(small) // 100)) if small else []
        for p in edited:
            write_random(p, p.stat().st_size)
        for i in range(50):
            write_random(data / "d00" / f"new{i}.bin", log_uniform(rng, 64, 64 * 1024))
        s.run(f"backup: {len(edited)} edited + 50 new", backup)

        if bigs:
            big = max(bigs, key=lambda p: p.stat().st_size)
            with open(big, "ab") as f:
                f.write(os.urandom(16 * MiB))
            s.run("backup: 16 MiB appended to biggest", backup)
            with open(big, "r+b") as f:
                f.seek(big.stat().st_size // 2)
                f.write(os.urandom(MiB))
            s.run("backup: 1 MiB changed mid biggest", backup)

        folders = sorted(p for p in data.iterdir() if p.is_dir() and p.name.startswith("d"))
        if folders:
            folders[0].rename(folders[0].with_name(folders[0].name + "-renamed"))
            s.run("backup: folder renamed", backup)
        remaining = sorted(p for p in data.rglob("f*.bin"))
        for p in rng.sample(remaining, len(remaining) // 10):
            p.unlink()
        last = s.run("backup: 10% deleted", backup)
        snap = last.get("snapshot_id") or first["snapshot_id"]

        # Reads.
        deep = next(p for p in data.rglob("*") if p.is_dir() and any(c.is_file() for c in p.iterdir()))
        s.run("list folder", lambda: ffi.call("RcloneListDirByBackup", snap, str(deep), backup_id))
        smallest = min((p for p in deep.iterdir() if p.is_file()), key=lambda p: p.stat().st_size)
        s.run("open smallest file", lambda: ffi.call("RcloneExtractFileByBackup", snap, str(smallest), backup_id))
        biggest = max((p for p in data.rglob("*") if p.is_file()), key=lambda p: p.stat().st_size)
        size = biggest.stat().st_size
        s.run(f"open biggest file ({size / 1e6:.0f} MB)", lambda: ffi.call_json("RcloneExtractFileWithProgressByBackup", {
            "snapshot_id": snap, "file_path": str(biggest), "backupId": backup_id}), moved_bytes=size)
        subset = sorted(p for p in data.iterdir() if p.is_dir())[0]
        subset_bytes = tree_bytes(subset)
        s.run(f"restore one folder ({subset_bytes / 1e6:.0f} MB)", lambda: ffi.call_json("RcloneExtractSelectionByBackup", {
            "snapshot_id": snap, "paths": [str(subset)], "dest_path": str(workdir / "subset"), "backupId": backup_id}),
            moved_bytes=subset_bytes)
        restored = tree_bytes(data)
        s.run("restore everything", lambda: ffi.call_json("RcloneRestoreAdvancedByBackup", {
            "snapshot_id": snap, "destination": str(workdir / "restore"), "backupId": backup_id,
            "overwrite": "always"}), moved_bytes=restored)
        shutil.rmtree(workdir / "restore", ignore_errors=True)
        shutil.rmtree(workdir / "subset", ignore_errors=True)

        # Maintenance.
        s.run("forget (keep last 1)", lambda: ffi.call_json("RcloneForgetByPolicyByBackup", {
            "backupId": backup_id, "policy": {"last": 1}, "group_by": {"host": True, "path": True}}))
        s.run("prune", lambda: ffi.call_json("ResticPruneAdvancedByBackup", {"backupId": backup_id, "unused_percent": "5"}))
        s.run("check", lambda: ffi.call_json("ResticCheckAdvancedByBackup", {"backupId": backup_id}))

        # Folder sync of the same tree.
        if not args.skip_sync:
            dest = {"remote": remote, "path": (repo_path + "-sync") if config else str(workdir / "sync")}
            request = {"mode": "copy", "sources": [{"remote": "", "path": str(data)}], "destinations": [dest]}
            s.run("folder sync: first copy", lambda: eb.run_sync(ffi, request), moved_bytes=restored)
            s.run("folder sync: unchanged", lambda: eb.run_sync(ffi, request))

        ffi.call("RcloneDisconnect")
    if not args.keep:
        shutil.rmtree(workdir, ignore_errors=True)
    return {"target": target, "scenario": name, "files": count, "bytes": total, "results": s.results}


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--target", default="local", help="comma list: local,sftp,minio,r2")
    parser.add_argument("--scenario", default="many-small,mixed,large", help=f"comma list of {','.join(SCENARIOS)}")
    parser.add_argument("--scale", type=float, default=1.0, help="multiplies file counts (and big sizes below 1)")
    parser.add_argument("--lib", default=str(eb.ROOT / "go/librestic_ffi.dylib"))
    parser.add_argument("--rclone-option", action="append", default=[], help="extra remote option key=value")
    parser.add_argument("--skip-sync", action="store_true")
    parser.add_argument("--keep", action="store_true")
    parser.add_argument("--out")
    args = parser.parse_args()
    eb.load_env_files()

    runs = [run_scenario(args, t.strip(), name.strip())
            for t in args.target.split(",") if t.strip()
            for name in args.scenario.split(",") if name.strip()]
    stamp = time.strftime("%Y%m%d-%H%M%S")
    out = Path(args.out) if args.out else eb.ROOT / "build/perf" / f"scenario-{args.target.replace(',', '-')}-{stamp}.json"
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps({"created": stamp, "scale": args.scale, "options": args.rclone_option, "runs": runs}, indent=2))
    print(f"\nresults: {out}")


if __name__ == "__main__":
    main()
