#!/usr/bin/env python3
"""Fail when committed generated kernels are stale relative to their Faust source.

Every `effects/<slug>/<slug>.dsp` must have a generated manifest
(`effects/<slug>/gen/manifest.json`, or `effects/<slug>/manifest.json`) whose
`source_sha256` matches the current fingerprint of the `.dsp` + `zoom.lib`
inputs (see `zoom_faust_fx/source_hash.py`). The fingerprint is written by
`zoom-faust-fx build`, so a mismatch means the `.dsp` was edited without
regenerating and committing `gen/*.c` + `gen/manifest.json` -- which is exactly
what silently shipped a broken BRR DSP kernel to the live auditioner.

Usage:
    python tools/check_gen_fresh.py              # check all effects (CI)
    python tools/check_gen_fresh.py --stamp SLUG # re-stamp without rebuilding

Only use `--stamp` when you know the committed kernel already matches the
source (e.g. a comment-only `.dsp` edit); otherwise rebuild the effect.

Stdlib only, so CI needs no dependencies.
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))

from zoom_faust_fx.source_hash import compute_source_hash  # noqa: E402

EFFECTS_DIR = ROOT / "effects"


def find_manifest(effect_dir: Path) -> Path | None:
    for cand in (effect_dir / "gen" / "manifest.json", effect_dir / "manifest.json"):
        if cand.is_file():
            return cand
    return None


def faust_effects() -> list[tuple[str, Path]]:
    out = []
    for d in sorted(EFFECTS_DIR.iterdir()):
        dsp = d / f"{d.name}.dsp"
        if d.is_dir() and dsp.is_file():
            out.append((d.name, dsp))
    return out


def stamp(slugs: list[str]) -> int:
    known = dict(faust_effects())
    rc = 0
    for slug in slugs:
        if slug not in known:
            print(f"ERROR {slug}: no effects/{slug}/{slug}.dsp")
            rc = 1
            continue
        mpath = find_manifest(known[slug].parent)
        if mpath is None:
            print(f"ERROR {slug}: no generated manifest.json to stamp; build the effect first")
            rc = 1
            continue
        data = json.loads(mpath.read_text(encoding="utf-8-sig"))
        data["source_sha256"] = compute_source_hash(known[slug])
        mpath.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")
        print(f"stamped {mpath.relative_to(ROOT).as_posix()}")
    return rc


def check() -> int:
    problems = []
    effects = faust_effects()
    for slug, dsp in effects:
        mpath = find_manifest(dsp.parent)
        rel = dsp.relative_to(ROOT).as_posix()
        if mpath is None:
            problems.append(f"{slug}: {rel} has no generated manifest.json / kernel committed")
            continue
        data = json.loads(mpath.read_text(encoding="utf-8-sig"))
        kernel = mpath.parent / data.get("kernel", f"{slug}.c")
        if not kernel.is_file():
            problems.append(f"{slug}: generated kernel {kernel.relative_to(ROOT).as_posix()} is missing")
        want = compute_source_hash(dsp)
        have = data.get("source_sha256")
        if have is None:
            problems.append(f"{slug}: {mpath.relative_to(ROOT).as_posix()} has no source_sha256")
        elif have != want:
            problems.append(
                f"{slug}: generated kernel is stale ({rel} or zoom.lib changed since it was generated)"
            )

    if problems:
        print("Stale or missing generated kernels:\n")
        for p in problems:
            print(f"  - {p}")
        print(
            "\nRegenerate with `python -m zoom_faust_fx.cli build effects/<slug>` and commit "
            "effects/<slug>/gen/. For comment-only .dsp edits you may instead run "
            "`python tools/check_gen_fresh.py --stamp <slug>`."
        )
        return 1
    print(f"OK: all {len(effects)} Faust effects have up-to-date generated kernels.")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--stamp", nargs="+", metavar="SLUG", help="write the current source_sha256 into these manifests")
    args = ap.parse_args()
    return stamp(args.stamp) if args.stamp else check()


if __name__ == "__main__":
    raise SystemExit(main())
