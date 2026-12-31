#!/usr/bin/env python3
"""Collects the licences of everything the app ships that Flutter does not know: the Go
engine, the bundled CLI, the Android libraries, the fonts, the icons and Syncter itself.

    python3 tool/licenses.py          writes frontend/assets/licenses.json
    python3 tool/licenses.py --check  fails when that file is out of date

Run it after a change to go/go.mod. The app adds the list to Flutter's own, and
Settings shows both under Open-source licences.
"""

import json
import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "frontend/assets/licenses.json"
PROGRAMS = ["./cmd/ffi", "./cmd/syncter"]
SYSTEMS = ["darwin/arm64", "ios/arm64", "android/arm64", "linux/amd64", "windows/amd64"]
# What Gradle puts into the Android app, all under the Apache License 2.0. The packages of
# Google Play services have terms of their own, not an open-source licence.
ANDROID = ["AndroidX", "Error Prone annotations", "Gson", "Guava", "JSpecify", "JSR 305",
           "Kotlin", "ReLinker", "Tink"]
NAMES = re.compile(r"^(licen[sc]e|copying|copyright|notice|patents|unlicense)", re.I)


def modules():
    """Every module that is linked into a program we ship, with its folder."""
    jobs = [
        (system, program, subprocess.Popen(
            ["go", "list", "-deps", "-f", "{{with .Module}}{{.Path}}\t{{.Dir}}{{end}}", program],
            cwd=ROOT / "go", text=True, stdout=subprocess.PIPE,
            env={**os.environ, "GOOS": system.split("/")[0], "GOARCH": system.split("/")[1], "CGO_ENABLED": "1"},
        ))
        for system, program in [(s, p) for s in SYSTEMS for p in PROGRAMS]
        + [("js/wasm", "./cmd/wasm")]
    ]
    found = {}
    for system, program, job in jobs:
        out, _ = job.communicate()
        if job.returncode:
            sys.exit(f"go list failed for {program} on {system}")
        found.update(line.split("\t") for line in out.splitlines() if line)
    return {path: Path(folder) for path, folder in found.items() if "SyncterOrg/Syncter" not in path}


def texts(folder):
    files = sorted(f for f in folder.iterdir() if f.is_file() and NAMES.match(f.name) and f.suffix != ".go")
    return [f.read_text(errors="replace").strip() for f in files]


def main():
    goroot = Path(subprocess.check_output(["go", "env", "GOROOT"], text=True).strip())
    linked = modules()
    apache = texts(linked["google.golang.org/grpc"])[:1]
    packages = {
        "Syncter": [(ROOT / "LICENSE").read_text().strip()],
        # Homebrew keeps the licence of Go beside GOROOT, not in it.
        "Go": texts(goroot) if (goroot / "LICENSE").exists() else texts(goroot.parent) + texts(goroot),
        "Inter": texts(ROOT / "frontend/assets/fonts/inter"),
        "JetBrains Mono": texts(ROOT / "frontend/assets/fonts/jetbrainsmono"),
        "Lucide icons": texts(ROOT / "frontend/assets/icons"),
        **{name: apache for name in ANDROID},
        **{path: texts(folder) for path, folder in linked.items()},
    }
    missing = [name for name, found in packages.items() if not found]
    if missing:
        sys.exit("no licence file: " + ", ".join(missing))
    # The same text stands once, with everybody who uses it.
    users = {}
    for name in sorted(packages, key=str.lower):
        for text in packages[name]:
            users.setdefault(text, []).append(name)
    made = json.dumps([{"packages": names, "text": text} for text, names in users.items()],
                      ensure_ascii=False, indent=0) + "\n"
    if "--check" in sys.argv:
        if OUT.read_text() != made:
            sys.exit("frontend/assets/licenses.json is out of date: run python3 tool/licenses.py")
        return
    OUT.write_text(made)
    print(f"{len(packages)} packages, {len(users)} texts, {len(made) // 1024} kB")


main()
