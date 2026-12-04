#!/usr/bin/env python3
"""Syncter engine benchmark.

Drives the shipped Go FFI library (the same C exports the Flutter app calls
through dart:ffi) against real remotes and times every user-facing action.
No Flutter, no fakes: each step is one or more real FFI calls with the request
JSON the app sends.

Usage (from the repo root):

  python3 tool/perf/engine_bench.py --target local
  python3 tool/perf/engine_bench.py --target sftp,minio,r2 --profile quick
  python3 tool/perf/engine_bench.py --target r2 --lib go/librestic_ffi.dylib

Targets read their settings from ~/.config/syncter-perf/ (see
tool/perf/targets.env.example and docs/performance.md).
Results go to build/perf/engine-<target>-<timestamp>.json; pass --baseline FILE
to print the change against an earlier run.
"""

import argparse
import ctypes
import json
import os
import random
import shutil
import statistics
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PASSWORD = "perf-bench-password-123"

PROFILES = {
    # files, small file size range, large files, large size
    "quick": dict(small_files=1500, small_min=1024, small_max=16384, dirs=30, large_files=2, large_size=8 << 20),
    "full": dict(small_files=10000, small_max=65536, small_min=1024, dirs=200, large_files=4, large_size=48 << 20),
}


# ---------------------------------------------------------------------------
# FFI
# ---------------------------------------------------------------------------


class FfiError(RuntimeError):
    pass


class Ffi:
    def __init__(self, path):
        self.lib = ctypes.CDLL(str(path))
        self.lib.FreeCString.argtypes = [ctypes.c_void_p]
        self.lib.FreeCString.restype = None

    def call(self, name, *args):
        fn = getattr(self.lib, name)
        fn.restype = ctypes.c_void_p
        fn.argtypes = [ctypes.c_char_p] * len(args)
        ptr = fn(*[a.encode() for a in args])
        try:
            raw = ctypes.string_at(ptr).decode()
        finally:
            self.lib.FreeCString(ptr)
        resp = json.loads(raw)
        if not resp.get("success"):
            raise FfiError(f"{name}: {resp.get('error')} ({resp.get('code')})")
        return resp.get("data")

    def call_json(self, name, payload):
        return self.call(name, json.dumps(payload))


# ---------------------------------------------------------------------------
# Targets
# ---------------------------------------------------------------------------


def load_env_files():
    for candidate in (Path.home() / ".config/syncter-perf/r2.env", Path.home() / ".config/syncter-perf/targets.env"):
        if candidate.is_file():
            for line in candidate.read_text().splitlines():
                line = line.strip()
                if line and not line.startswith("#") and "=" in line:
                    key, value = line.split("=", 1)
                    os.environ.setdefault(key.strip(), value.strip())


def target_config(name, run_id, workdir):
    """Returns (remote_name, remote_config or None, repo_path)."""
    env = os.environ.get
    host = env("PERF_HOST", "192.0.2.17")
    if name == "local":
        return "local", None, str(workdir / "repo")
    if name == "sftp":
        return "perf_sftp", {
            "type": "sftp", "host": host, "port": env("PERF_SFTP_PORT", "12222"),
            "user": env("PERF_SFTP_USER", "backup-user"), "pass": env("PERF_SFTP_PASS", "backup123"),
            "shell_type": "none", "disable_hashcheck": "true",
        }, f"/srv/data/{run_id}"
    if name == "minio":
        return "perf_minio", {
            "type": "s3", "provider": "Minio",
            "endpoint": env("PERF_MINIO_URL", f"http://{host}:19000"),
            "access_key_id": env("PERF_MINIO_KEY", "minioadmin"),
            "secret_access_key": env("PERF_MINIO_SECRET", "minioadmin"),
            "region": "us-east-1", "force_path_style": "true",
        }, f"{env('PERF_MINIO_BUCKET', 'syncter-perf')}/{run_id}"
    if name == "r2":
        for key in ("R2_ACCESS_KEY_ID", "R2_SECRET_ACCESS_KEY", "R2_ENDPOINT", "R2_BUCKET"):
            if not env(key):
                raise SystemExit(f"r2 target needs {key} (see tool/perf/targets.env.example)")
        # Same keys the app's Cloudflare setup registers (oauth_service.dart).
        return "perf_r2", {
            "type": "s3", "provider": "Cloudflare",
            "access_key_id": env("R2_ACCESS_KEY_ID"),
            "secret_access_key": env("R2_SECRET_ACCESS_KEY"),
            "endpoint": env("R2_ENDPOINT"),
        }, f"{env('R2_BUCKET')}/{run_id}"
    if name in ("gdrive", "onedrive"):
        raise SystemExit(f"{name}: sign-in runs through the app; use tool/perf/app_perf.sh --target {name}")
    raise SystemExit(f"unknown target {name}")


# ---------------------------------------------------------------------------
# Dataset
# ---------------------------------------------------------------------------


def make_dataset(root, profile, seed=42):
    """Deterministic, incompressible tree: many small files plus a few large."""
    rng = random.Random(seed)
    p = PROFILES[profile]
    dirs = [root / f"dir{d:03d}" / f"sub{d % 7}" for d in range(p["dirs"])]
    for d in dirs:
        d.mkdir(parents=True, exist_ok=True)
    total = 0
    for i in range(p["small_files"]):
        size = rng.randint(p["small_min"], p["small_max"])
        (dirs[i % len(dirs)] / f"doc{i:05d}.bin").write_bytes(rng.randbytes(size))
        total += size
    media = root / "media"
    media.mkdir(exist_ok=True)
    for i in range(p["large_files"]):
        (media / f"video{i}.bin").write_bytes(rng.randbytes(p["large_size"]))
        total += p["large_size"]
    return total, p["small_files"] + p["large_files"]


def mutate_dataset(root, seed=7):
    """A typical day: edit 10 small files, add 5 new ones."""
    rng = random.Random(seed)
    files = sorted(root.glob("dir*/sub*/doc*.bin"))
    for f in rng.sample(files, 10):
        f.write_bytes(rng.randbytes(f.stat().st_size))
    for i in range(5):
        (root / "dir000" / "sub0" / f"new{i}.bin").write_bytes(rng.randbytes(8192))


# ---------------------------------------------------------------------------
# Bench
# ---------------------------------------------------------------------------


class Recorder:
    def __init__(self):
        self.results = []

    def time(self, name, fn, repeat=1, note=""):
        samples = []
        value = None
        # Marks the Go [storage-op] trace (stderr) so --debug can attribute requests.
        sys.stderr.write(f"[perf-step] {name}\n")
        sys.stderr.flush()
        for _ in range(repeat):
            start = time.perf_counter()
            value = fn()
            samples.append((time.perf_counter() - start) * 1000)
        entry = {"step": name, "ms": round(statistics.median(samples), 1), "samples": [round(s, 1) for s in samples]}
        if note:
            entry["note"] = note
        self.results.append(entry)
        extra = f" (n={repeat}, min {min(samples):.0f})" if repeat > 1 else ""
        print(f"  {name:<34} {entry['ms']:>10.1f} ms{extra}", flush=True)
        return value


def first_file(ffi, snap, directory):
    """Walks down listDir until a file is found; returns its path."""
    path = directory.rstrip("/") or "/"
    for _ in range(12):
        entries = ffi.call("RcloneListDir", snap, path, PASSWORD)["entries"]
        files = [e for e in entries if e["type"] == "file"]
        if files:
            return f"{path.rstrip('/')}/{files[0]['name']}"
        dirs = [e for e in entries if e["type"] == "dir"]
        if not dirs:
            return None
        path = f"{path.rstrip('/')}/{dirs[0]['name']}"
    return None


def run_target(args, target):
    run_id = f"perf-{target}-{int(time.time())}"
    workdir = Path(tempfile.mkdtemp(prefix=f"syncter-{target}-"))
    data_dir = workdir / "data"
    data_dir.mkdir()
    cache_dir = workdir / "cache"
    print(f"\n== {target}  ({args.profile})  workdir={workdir}", flush=True)
    total_bytes, file_count = make_dataset(data_dir, args.profile)
    print(f"  dataset: {file_count} files, {total_bytes / 1e6:.1f} MB", flush=True)

    env = os.environ.copy()

    ffi = Ffi(args.lib)
    ffi.call_json("SyncterConfigure", {"cache_dir": str(cache_dir), "debug_logging": bool(args.debug)})
    remote, config, repo_path = target_config(target, run_id, workdir)
    if config:
        ffi.call_json("RcloneRegisterRemote", {"remoteName": remote, "config": config})

    rec = Recorder()
    backup_req = {"sources": [str(data_dir)], "password": PASSWORD, "tags": [], "include_patterns": [],
                  "exclude_patterns": [], "exclude_paths": [], "exclude_if_present": [], "compression": "auto"}

    rec.time("init (create location)", lambda: ffi.call("RcloneInit", remote, repo_path, PASSWORD))
    rec.time("connect", lambda: ffi.call("RcloneConnect", remote, repo_path))
    rec.time("prepare (open repo)", lambda: ffi.call("RclonePrepareRepository", PASSWORD))

    first = rec.time("backup: first", lambda: ffi.call_json("RcloneBackupAdvanced", backup_req))
    snap1 = first["snapshot_id"]
    rec.results[-1]["mb_per_s"] = round(total_bytes / 1e6 / (rec.results[-1]["ms"] / 1000), 2)
    rec.time("backup: unchanged", lambda: ffi.call_json("RcloneBackupAdvanced", backup_req), repeat=args.repeat)
    mutate_dataset(data_dir)
    changed = rec.time("backup: 15 files changed", lambda: ffi.call_json("RcloneBackupAdvanced", backup_req))
    snap2 = changed["snapshot_id"]

    snaps = rec.time("list snapshots", lambda: ffi.call("RcloneListSnapshots"), repeat=args.repeat)
    ids = [s["id"] if isinstance(s, dict) else s for s in (snaps or [])]
    rec.time("snapshot summaries (batch)", lambda: ffi.call_json(
        "RcloneGetSnapshotSummariesBatch", {"snapshotIDs": ids, "password": PASSWORD}), repeat=args.repeat)
    rec.time("get snapshot", lambda: ffi.call("RcloneGetSnapshot", snap2, PASSWORD), repeat=args.repeat)
    rec.time("list dir: root", lambda: ffi.call("RcloneListDir", snap2, "/", PASSWORD), repeat=args.repeat)
    deep = str(data_dir / "dir001" / "sub1")
    rec.time("list dir: deep", lambda: ffi.call("RcloneListDir", snap2, deep, PASSWORD), repeat=args.repeat)
    small = first_file(ffi, snap2, deep)
    rec.time("extract: small file", lambda: ffi.call("RcloneExtractFile", snap2, small, PASSWORD))
    large = str(data_dir / "media" / "video0.bin")
    rec.time("extract: large file", lambda: ffi.call_json("RcloneExtractFileWithProgress", {
        "snapshot_id": snap2, "file_path": large, "password": PASSWORD}))
    rec.results[-1]["mb_per_s"] = round(PROFILES[args.profile]["large_size"] / 1e6 / (rec.results[-1]["ms"] / 1000), 2)
    rec.time("diff snapshots", lambda: ffi.call_json("RcloneDiffSnapshots", {
        "snapshot_id_1": snap1, "snapshot_id_2": snap2, "password": PASSWORD}))
    rec.time("repo stats", lambda: ffi.call_json("RcloneGetRepoStats", {"password": PASSWORD}))

    restore_dir = workdir / "restore"
    rec.time("restore: full snapshot", lambda: ffi.call_json("RcloneRestoreAdvanced", {
        "snapshot_id": snap2, "destination": str(restore_dir), "password": PASSWORD, "overwrite": "always"}))
    rec.results[-1]["mb_per_s"] = round(total_bytes / 1e6 / (rec.results[-1]["ms"] / 1000), 2)

    rec.time("forget (keep last 1)", lambda: ffi.call_json("RcloneForgetByPolicy", {
        "password": PASSWORD, "policy": {"last": 1}, "group_by": {"host": True, "path": True}}))
    rec.time("prune", lambda: ffi.call_json("ResticPruneAdvanced", {"password": PASSWORD, "unused_percent": "5"}))
    rec.time("check (metadata)", lambda: ffi.call_json("ResticCheckAdvanced", {"password": PASSWORD}))
    ffi.call("RcloneDisconnect")

    # App relaunch: a fresh process with the on-disk cache from this run.
    reopen = subprocess.run([sys.executable, __file__, "--reopen", json.dumps({
        "lib": str(args.lib), "cache": str(cache_dir), "remote": remote, "config": config, "path": repo_path,
        "snap": snap2, "dir": deep, "debug": bool(args.debug)})], env=env, capture_output=True, text=True)
    sys.stderr.write(reopen.stderr)  # keeps the child's [storage-op] trace in --debug logs
    if reopen.returncode != 0:
        raise SystemExit("reopen step failed")
    for entry in json.loads(reopen.stdout.strip().splitlines()[-1]):
        rec.results.append(entry)
        print(f"  {entry['step']:<34} {entry['ms']:>10.1f} ms", flush=True)

    # Folder sync (copy) local -> remote and an unchanged re-run.
    sync_dest = {"remote": remote, "path": (repo_path + "-sync") if config else str(workdir / "sync-dest")}
    for label in ("folder sync: copy first", "folder sync: copy unchanged"):
        rec.time(label, lambda: run_sync(ffi, {"mode": "copy", "sources": [{"remote": "", "path": str(data_dir)}],
                                               "destinations": [sync_dest]}))

    if not args.keep:
        shutil.rmtree(workdir, ignore_errors=True)
    return {"target": target, "profile": args.profile, "files": file_count, "bytes": total_bytes,
            "repo": f"{remote}:{repo_path}", "results": rec.results}


def run_sync(ffi, request):
    run_id = ffi.call_json("SyncStart", {"runId": f"perf-{time.time_ns()}", **request})["runId"]
    while True:
        state = ffi.call("SyncPoll", run_id)
        status = state.get("status")
        if status == "success":
            return state
        if status in ("failed", "cancelled", "error"):
            raise FfiError(f"sync {status}: {state.get('error') or state}")
        time.sleep(0.05)


def reopen_main(spec):
    """Child process: measures an app relaunch (warm disk cache, cold memory)."""
    spec = json.loads(spec)
    ffi = Ffi(spec["lib"])
    ffi.call_json("SyncterConfigure", {"cache_dir": spec["cache"], "debug_logging": spec["debug"]})
    # rclone's config lives in the library's memory, so a new process registers again.
    if spec["config"]:
        ffi.call_json("RcloneRegisterRemote", {"remoteName": spec["remote"], "config": spec["config"]})
    rec = Recorder()
    sys.stdout = sys.stderr  # keep stdout for the JSON result
    rec.time("relaunch: connect", lambda: ffi.call("RcloneConnect", spec["remote"], spec["path"]))
    rec.time("relaunch: prepare (open repo)", lambda: ffi.call("RclonePrepareRepository", PASSWORD))
    rec.time("relaunch: list snapshots", lambda: ffi.call("RcloneListSnapshots"))
    rec.time("relaunch: list dir", lambda: ffi.call("RcloneListDir", spec["snap"], spec["dir"], PASSWORD))
    sys.stdout = sys.__stdout__
    print(json.dumps(rec.results))


def median_run(runs):
    """Merges repeated runs of one target: each step reports its median."""
    if len(runs) == 1:
        return runs[0]
    merged = dict(runs[0])
    merged["results"] = []
    for i, first in enumerate(runs[0]["results"]):
        values = [run["results"][i]["ms"] for run in runs]
        merged["results"].append({"step": first["step"], "ms": round(statistics.median(values), 1), "runs": values})
    print(f"\n== {merged['target']} median of {len(runs)} runs")
    for r in merged["results"]:
        print(f"  {r['step']:<34} {r['ms']:>10.1f} ms   {' '.join(f'{v:.0f}' for v in r['runs'])}")
    return merged


def main():
    if len(sys.argv) == 3 and sys.argv[1] == "--reopen":
        return reopen_main(sys.argv[2])
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--target", default="local", help="comma list: local,sftp,minio,r2")
    parser.add_argument("--profile", default="quick", choices=sorted(PROFILES))
    parser.add_argument("--lib", default=str(ROOT / "go/librestic_ffi.dylib"))
    parser.add_argument("--repeat", type=int, default=3, help="repeats for fast read steps")
    parser.add_argument("--runs", type=int, default=1, help="full runs per target; steps report the median")
    parser.add_argument("--baseline", help="earlier result JSON to compare against")
    parser.add_argument("--out", help="result JSON path")
    parser.add_argument("--keep", action="store_true", help="keep the temp workdir")
    parser.add_argument("--debug", action="store_true", help="enable Go debug logging")
    args = parser.parse_args()
    load_env_files()

    runs = [median_run([run_target(args, t.strip()) for _ in range(args.runs)])
            for t in args.target.split(",") if t.strip()]
    result = {"created": time.strftime("%Y-%m-%dT%H:%M:%S"), "lib": args.lib, "runs": runs}
    out = Path(args.out) if args.out else ROOT / "build/perf" / f"engine-{args.target.replace(',', '-')}-{time.strftime('%Y%m%d-%H%M%S')}.json"
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(result, indent=2))
    print(f"\nresults: {out}")
    if args.baseline:
        from compare import compare
        compare(result, args.baseline)


if __name__ == "__main__":
    main()
