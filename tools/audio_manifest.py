#!/usr/bin/env python3
"""Write manifest.json for the audio release, so installed apps can tell when a book has new audio.

The app downloads <voice>_<BB>.zip the first time a book is played in a voice, and remembers the
version it got. Each time it plays a book it fetches manifest.json (when it can) and re-downloads
the book if the manifest lists a higher version. Books downloaded before manifests existed count as
version 1.

A zip keeps its version while its contents are unchanged; when its SHA-256 differs from the
previous manifest's entry, its version goes up by one. New zips start at version 1.

    python tools/audio_manifest.py --zips .audio-work/zips --previous <old manifest.json or URL>
    gh release upload audio-v1 .audio-work/zips/<changed zips> .audio-work/zips/manifest.json --clobber

Upload the changed zips first and manifest.json last, so the manifest never points at a zip that
is not there yet. Without --previous, every zip gets version 1 (only right for the first manifest).
"""
import argparse
import datetime
import glob
import hashlib
import json
import os
import re
import urllib.request

NAME = re.compile(r"^[a-z]{2}_[a-z]+_(\d{2})\.zip$")


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def load_previous(src):
    if not src:
        return {}
    if re.match(r"https?://", src):
        with urllib.request.urlopen(src, timeout=30) as r:
            data = json.load(r)
    else:
        with open(src, encoding="utf-8") as f:
            data = json.load(f)
    return data.get("files", {})


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--zips", required=True, help="folder holding every <voice>_<BB>.zip to publish")
    ap.add_argument("--previous", help="the manifest.json currently published (path or URL)")
    ap.add_argument("--out", help="where to write it (default: <zips>/manifest.json)")
    args = ap.parse_args()

    previous = load_previous(args.previous)
    files, changed = {}, []
    for path in sorted(glob.glob(os.path.join(args.zips, "*.zip"))):
        name = os.path.basename(path)
        if not NAME.match(name):
            continue
        digest = sha256(path)
        old = previous.get(name)
        if old is None:
            version = 1
        elif old["sha256"] == digest:
            version = old["version"]
        else:
            version = old["version"] + 1
            changed.append(name)
        files[name] = {"version": version, "sha256": digest, "size": os.path.getsize(path)}

    missing = sorted(set(previous) - set(files))
    if missing:
        raise SystemExit(f"these zips are in the previous manifest but not in {args.zips}: {missing}")
    out = args.out or os.path.join(args.zips, "manifest.json")
    with open(out, "w", encoding="utf-8", newline="\n") as f:
        json.dump({"format": 1, "generated": datetime.date.today().isoformat(), "files": files}, f, indent=1)
        f.write("\n")
    print(f"{len(files)} zips, {len(changed)} with new versions -> {out}")
    for name in changed:
        print(f"  {name} -> version {files[name]['version']}")


if __name__ == "__main__":
    main()
