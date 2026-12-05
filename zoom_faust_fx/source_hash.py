"""Source fingerprint for Faust effects (`source_sha256` in `gen/manifest.json`).

The committed `gen/<slug>.c` kernels are what the GitHub Pages auditioner and
the hardware builds compile, so they must be regenerated whenever the Faust
source changes. `builder.py` stamps a fingerprint of the inputs into the
generated manifest, and `tools/check_gen_fresh.py` (run in CI) fails when the
committed fingerprint no longer matches the sources.

Kept dependency-free so the CI check needs nothing beyond the Python stdlib.
"""

from __future__ import annotations

import hashlib
import re
from pathlib import Path

PACKAGE_DIR = Path(__file__).resolve().parent
SHADOW_ZOOM_LIB = PACKAGE_DIR / "lib_c674x" / "zoom.lib"
_IMPORT_RE = re.compile(r'import\s*\(\s*"([^"]+\.lib)"\s*\)')


def source_inputs(dsp_path: Path) -> list[Path]:
    """Files whose content determines the generated kernel for `dsp_path`."""
    dsp_path = Path(dsp_path).resolve()
    inputs = [dsp_path]
    for lib in (
        dsp_path.parent / "helpers.h",
        dsp_path.parent / "helpers.lib",
        dsp_path.parent / "zoom.lib",
        dsp_path.parent.parent / "zoom.lib",
        SHADOW_ZOOM_LIB,
    ):
        if lib.is_file() and lib not in inputs:
            inputs.append(lib)
    # Track any additional local `.lib` files imported by the `.dsp` (e.g. `burrow.lib`)
    # without altering hashes for effects that do not import them.
    dsp_text = dsp_path.read_text(encoding="utf-8", errors="ignore")
    for lib_name in sorted(set(_IMPORT_RE.findall(dsp_text))):
        if lib_name in ("stdfaust.lib", "zoom.lib", "helpers.lib"):
            continue
        for search_dir in (dsp_path.parent, dsp_path.parent.parent):
            cand = search_dir / lib_name
            if cand.is_file() and cand not in inputs:
                inputs.append(cand)
                break
    return inputs


def compute_source_hash(dsp_path: Path) -> str:
    """SHA-256 over the `.dsp` and the `zoom.lib` files it is compiled against.

    Line endings are normalized to LF so Windows (autocrlf) and Linux CI
    checkouts agree.
    """
    h = hashlib.sha256()
    for p in source_inputs(dsp_path):
        h.update(p.name.encode("utf-8") + b"\0")
        h.update(p.read_bytes().replace(b"\r\n", b"\n"))
        h.update(b"\0")
    return h.hexdigest()
