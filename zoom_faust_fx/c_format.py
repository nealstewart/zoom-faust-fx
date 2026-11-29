"""Optional clang-format pass over generated C674x kernels.

The Faust C backend + postprocessor emit inconsistent indentation (mixed tabs,
flush-left blocks), which makes diffs of committed `gen/*.c` noisy. When
`clang-format` is available we normalize the kernel with a fixed, inline style
so the result does not depend on any `.clang-format` file near the output.

`ColumnLimit: 0` keeps Faust's long single-line expressions intact instead of
re-wrapping them. Preprocessor lines (TI `#pragma`s, `#ifdef` blocks) are left
untouched by clang-format.

Set `CLANG_FORMAT` to choose a specific binary. Pin the version (see
`pyproject.toml` `dev` extras) because output can change between majors.
"""

from __future__ import annotations

import os
import shutil
import subprocess

KERNEL_STYLE = (
    "{BasedOnStyle: LLVM, IndentWidth: 4, ColumnLimit: 0, SortIncludes: Never, "
    "AllowShortFunctionsOnASingleLine: All, UseTab: Never}"
)


def find_clang_format() -> str | None:
    exe = os.environ.get("CLANG_FORMAT") or "clang-format"
    return shutil.which(exe)


def format_kernel_c(code: str) -> tuple[str, str | None]:
    """Return `(formatted_code, warning)`; on any failure returns the input unchanged."""
    exe = find_clang_format()
    if not exe:
        return code, "clang-format not found; generated kernel left unformatted (pip install clang-format)"
    try:
        res = subprocess.run(
            [exe, f"--style={KERNEL_STYLE}", "--assume-filename=kernel.c"],
            input=code,
            capture_output=True,
            text=True,
            encoding="utf-8",
            timeout=60,
        )
    except (OSError, subprocess.SubprocessError) as exc:
        return code, f"clang-format failed ({exc}); generated kernel left unformatted"
    if res.returncode != 0 or not res.stdout.strip():
        return code, f"clang-format exited {res.returncode}; generated kernel left unformatted: {res.stderr.strip()[:200]}"
    return res.stdout, None
