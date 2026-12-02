"""Faust -> raw C codegen & UI metadata extraction bridge."""

from __future__ import annotations

import os
import re
import shutil
import subprocess
import tempfile
from dataclasses import dataclass
from pathlib import Path
from typing import Optional

from .postprocess import (
    FaustMemoryReport,
    FaustMeta,
    FaustParam,
    build_manifest_dict,
    convert_faust_c_to_zd2_kernel,
    parse_faust_dsp_metadata,
    validate_faust_allowlist,
    validate_faust_c_output,
)


@dataclass(slots=True)
class FaustCompileOutput:
    """Result of compiling/lowering a Faust .dsp file into a C674x kernel + manifest."""

    kernel_c: str
    state_bytes: int
    params: list[FaustParam]
    meta: FaustMeta
    manifest: dict
    mode_used: str
    memory_report: Optional[FaustMemoryReport] = None


def extract_metadata(dsp_path: Path) -> tuple[FaustMeta, list[FaustParam]]:
    """Parse Faust `declare` metadata and UI controls from a .dsp file."""
    dsp_text = dsp_path.read_text(encoding="utf-8")
    return parse_faust_dsp_metadata(dsp_text)


def _rewrite_wavetable_oscs(dsp_text: str) -> str:
    """Rewrite os.osc(f)/os.osccos(f) to wavetable-free sin/cos(2*ma.PI*os.phasor(1.0, f)) for faust CLI."""
    replacements = (("os.osccos", "cos"), ("os.osc", "sin"))
    out = dsp_text
    for fn_name, trig in replacements:
        pat = re.compile(rf"\b{re.escape(fn_name)}\s*\(")
        pos = 0
        chunks: list[str] = []
        while True:
            m = pat.search(out, pos)
            if not m:
                chunks.append(out[pos:])
                break
            chunks.append(out[pos : m.start()])
            i = m.end()
            depth = 1
            while i < len(out) and depth > 0:
                if out[i] == "(":
                    depth += 1
                elif out[i] == ")":
                    depth -= 1
                i += 1
            if depth != 0:
                chunks.append(out[m.start() :])
                pos = len(out)
                break
            arg = out[m.end() : i - 1].strip()
            chunks.append(f"({trig}(2.0 * ma.PI * os.phasor(1.0, ({arg}))))")
            pos = i
        out = "".join(chunks)
    return out


def compile_dsp_to_kernel(
    dsp_path: Path,
    *,
    from_c_path: Path | None = None,
    faust_bin: str | None = None,
    search_dirs: list[Path] | None = None,
) -> FaustCompileOutput:
    """Compile a Faust `.dsp` file (or pre-generated C) into a Stomphacks C674x kernel."""
    dsp_path = dsp_path.resolve()
    dsp_text = dsp_path.read_text(encoding="utf-8")
    validate_faust_allowlist(dsp_text)
    meta, params = parse_faust_dsp_metadata(dsp_text)

    faust_c_code: Optional[str] = None
    mode_used = ""
    inc_dirs = list(search_dirs or [])
    if dsp_path.parent not in inc_dirs:
        inc_dirs.insert(0, dsp_path.parent)
    if dsp_path.parent.parent not in inc_dirs:
        inc_dirs.append(dsp_path.parent.parent)
    # Append C674x shadow zoom.lib directory last: Faust searches `-I` paths in LIFO order
    # so the last `-I` flag has highest priority and shadows `effects/zoom.lib`.
    c674x_lib_dir = Path(__file__).resolve().parent / "lib_c674x"
    if c674x_lib_dir.is_dir():
        inc_dirs = [d for d in inc_dirs if d != c674x_lib_dir]
        inc_dirs.append(c674x_lib_dir)

    mem_report: Optional[FaustMemoryReport] = None
    kernel_c: Optional[str] = None
    state_bytes = 0
    helpers_h = dsp_path.parent / "helpers.h"
    extra_helpers_c = helpers_h.read_text(encoding="utf-8") if helpers_h.is_file() else ""

    if from_c_path is not None:
        faust_c_code = from_c_path.resolve().read_text(encoding="utf-8")
        mode_used = f"pre-generated FAUST C ({from_c_path.name})"
        kernel_c, state_bytes, params = convert_faust_c_to_zd2_kernel(
            faust_c_code, meta, params, extra_helpers_c=extra_helpers_c
        )
    else:
        exe_name = faust_bin or os.environ.get("FAUST_BIN", "faust")
        faust_exe = shutil.which(exe_name)
        if not faust_exe and exe_name == "faust":
            win_default = Path(r"C:\Program Files\Faust\bin\faust.exe")
            if win_default.is_file():
                faust_exe = str(win_default)
        if not faust_exe:
            raise FileNotFoundError(
                f"Faust CLI '{exe_name}' was not found on PATH. Install Faust or set FAUST_BIN."
            )

        inc_args: list[str] = []
        for d in inc_dirs:
            if d.is_dir():
                inc_args.extend(["-I", str(d)])
        rewritten_dsp = _rewrite_wavetable_oscs(dsp_text)
        with tempfile.NamedTemporaryFile(
            suffix=".dsp", mode="w", encoding="utf-8", delete=False
        ) as src_tf:
            cli_dsp_path = Path(src_tf.name)
            src_tf.write(rewritten_dsp)
        try:
            cmd = [
                faust_exe,
                "-t",
                "30",
                "-lang",
                "c",
                "-cn",
                "mydsp",
                *inc_args,
                str(cli_dsp_path),
            ]
            try:
                res = subprocess.run(
                    cmd, capture_output=True, text=True, check=True, timeout=60
                )
            except subprocess.CalledProcessError as exc:
                detail = (exc.stderr or exc.stdout or str(exc)).strip()
                raise RuntimeError(detail) from exc
            except subprocess.TimeoutExpired as exc:
                raise RuntimeError(
                    "Faust CLI timed out after 60s compiling DSP."
                ) from exc
        finally:
            cli_dsp_path.unlink(missing_ok=True)
        faust_c_code = res.stdout
        validate_faust_c_output(faust_c_code)
        kernel_c, state_bytes, params = convert_faust_c_to_zd2_kernel(
            faust_c_code, meta, params, extra_helpers_c=extra_helpers_c
        )
        mode_used = f"external faust CLI ({faust_exe})"

    kernel_filename = f"{dsp_path.stem}.c"
    manifest_dict = build_manifest_dict(meta, params, kernel_filename, state_bytes)
    return FaustCompileOutput(
        kernel_c=kernel_c,
        state_bytes=state_bytes,
        params=params,
        meta=meta,
        manifest=manifest_dict,
        mode_used=mode_used,
        memory_report=mem_report,
    )
