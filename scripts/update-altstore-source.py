#!/usr/bin/env python3
"""Adds a release to the AltStore source (altstore/source.json).

Usage:
  python3 scripts/update-altstore-source.py --ipa Foyer.ipa --version 1.2.0 --build 42 \
      --url https://github.com/<owner>/<repo>/releases/download/v1.2.0/Foyer.ipa [--notes "..."]

The newest version goes first, because AltStore treats the first entry as the latest.
A version that is already listed is replaced, so a re-run of a release doesn't add it twice.
The app's privacy descriptions are read from the IPA's Info.plist, so they always match the
build: AltStore refuses an app whose permissions differ from its source entry.
"""
from __future__ import annotations

import argparse
import datetime
import json
import plistlib
import zipfile
from pathlib import Path

SOURCE = Path(__file__).resolve().parent.parent / "altstore" / "source.json"
BUNDLE_ID = "io.github.hoondyr.foyer"


def info_plist(ipa: Path) -> dict:
    with zipfile.ZipFile(ipa) as archive:
        name = next(n for n in archive.namelist() if n.count("/") == 2 and n.startswith("Payload/") and n.endswith(".app/Info.plist"))
        return plistlib.loads(archive.read(name))


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--ipa", type=Path, required=True)
    parser.add_argument("--version", required=True)
    parser.add_argument("--build", required=True)
    parser.add_argument("--url", required=True)
    parser.add_argument("--notes", default="")
    parser.add_argument("--source", type=Path, default=SOURCE)
    args = parser.parse_args()

    info = info_plist(args.ipa)
    if info.get("CFBundleShortVersionString") != args.version or str(info.get("CFBundleVersion")) != args.build:
        raise SystemExit(f"IPA is {info.get('CFBundleShortVersionString')} ({info.get('CFBundleVersion')}), not {args.version} ({args.build})")

    source = json.loads(args.source.read_text())
    app = next(a for a in source["apps"] if a["bundleIdentifier"] == BUNDLE_ID)
    app["appPermissions"]["privacy"] = {k: v for k, v in sorted(info.items()) if k.endswith("UsageDescription")}

    entry = {
        "version": args.version,
        "buildVersion": args.build,
        "date": datetime.date.today().isoformat(),
        "localizedDescription": args.notes or f"Foyer {args.version}.",
        "downloadURL": args.url,
        "size": args.ipa.stat().st_size,
        "minOSVersion": info.get("MinimumOSVersion", "27.0"),
    }
    app["versions"] = [entry] + [v for v in app["versions"] if v["version"] != args.version]
    args.source.write_text(json.dumps(source, indent=2, ensure_ascii=False) + "\n")
    print(f"Added Foyer {args.version} ({args.build}), {entry['size']} bytes")


if __name__ == "__main__":
    main()
