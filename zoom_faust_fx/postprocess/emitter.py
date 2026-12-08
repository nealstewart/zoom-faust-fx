"""
tools/faust2zd2_pkg/emitter.py — Shared C674x Zoom MS Plus kernel & `manifest.json` emitter.
"""

from __future__ import annotations

import math
import re
from typing import List, Optional, Tuple

from .c_ast import (
    Edit,
    analyze_slot0_liveness,
    apply_edits,
    collect_dsp_accesses,
    dsp_field_access,
    find_nodes,
    node_text,
    parse_c,
    unwrap_parens,
)
from .models import (
    MAX_DELAY_LINES,
    MAX_SAFE_SDRAM_BYTES,
    MAX_SAMPLE_TEMPS,
    MAX_STATE_BYTES,
    FaustMemoryLimitError,
    FaustMeta,
    FaustParam,
    LfoSpec,
)
from .rewriter import (
    C674X_FAUST_HEADER,
    collapse_selectn_luts,
    elide_redundant_clamps_and_floor,
    hoist_block_rate_smoothers,
    rewrite_c_divisions_and_math,
)


def _build_lfo_loop1_c(
    lfo_specs: List[LfoSpec],
    params: List[FaustParam],
    replace_dsp_refs,
) -> str:
    """Emit stock-style 16-sample Q31 LFO Loop 1 streaming `ctx[9..10]`."""
    if not lfo_specs:
        return ""

    buf_decls = [f"    float {lfo.buf_name}[SH_FRAMES];" for lfo in lfo_specs]

    # Group phase accumulators by phase_group_id
    groups: dict[int, List[LfoSpec]] = {}
    for lfo in lfo_specs:
        groups.setdefault(lfo.phase_group_id, []).append(lfo)

    uses_q31_ramp = any(lfo.rate_param_idx is not None for lfo in lfo_specs)
    pre_lines: List[str] = ["    {"]
    body_lines: List[str] = []
    if uses_q31_ramp:
        pre_lines.extend(
            [
                "        volatile int32_t *i_dst = (ctx[9] && ctx[10]) ? *(volatile int32_t * const *)ctx[9] : (volatile int32_t *)0;",
                "        const int32_t * restrict i_buf = (const int32_t * restrict)ctx[10];",
            ]
        )
        body_lines.append("            if (i_dst) *i_dst = i_buf[i0];")
    post_lines: List[str] = []

    for gid, group_lfos in groups.items():
        rep = group_lfos[0]
        pre_lines.append(f"        uint32_t ph_{gid} = st_lfo_ph_{gid};")
        post_lines.append(f"        st_lfo_ph_{gid} = ph_{gid};")
        needs_prev = any(l.shape == "sh" for l in group_lfos)
        if rep.rate_param_idx is not None:
            pmacro = params[rep.rate_param_idx].c_macro_name
            inc_rhs = f"(uint32_t)icoef[{pmacro}]"
        else:
            rc = rewrite_c_divisions_and_math(replace_dsp_refs(rep.rate_expr or "1.0f"))
            pre_lines.append(
                f"        uint32_t inc_{gid} = (uint32_t)(int32_t)(sh_clipf(({rc}), 0.0f, 22050.0f) * 97391.548f);"
            )
            inc_rhs = f"inc_{gid}"
        if needs_prev:
            body_lines.append(f"            uint32_t prev_ph_{gid} = ph_{gid};")
        body_lines.append(f"            ph_{gid} += {inc_rhs};")

        for lfo in group_lfos:
            lid = lfo.lfo_id
            if lfo.phase_expr is not None:
                pe = rewrite_c_divisions_and_math(replace_dsp_refs(lfo.phase_expr))
                cyc_expr = f"(({pe}) * 0.15915494f)" if lfo.phase_is_radians else f"({pe})"
                p_expr = f"(ph_{gid} + sh_phase_u32({cyc_expr}))"
            elif lfo.phase_offset_u32:
                p_expr = f"(ph_{gid} + 0x{lfo.phase_offset_u32:08x}u)"
            else:
                p_expr = f"ph_{gid}"

            if lfo.shape == "sawpos":
                body_lines.append(
                    f"            {lfo.buf_name}[i0] = (float)(int32_t)({p_expr} >> 8) * (1.0f / 16777216.0f);"
                )
            elif lfo.shape == "saw":
                body_lines.append(
                    f"            {lfo.buf_name}[i0] = (float)(int32_t)({p_expr} >> 8) * (1.0f / 8388608.0f) - 1.0f;"
                )
            elif lfo.shape == "trianglepos":
                body_lines.append(f"            {{")
                body_lines.append(f"                int32_t _s = (int32_t){p_expr};")
                body_lines.append(f"                uint32_t _t = (_s < 0) ? (0u - (uint32_t)_s) : (uint32_t)_s;")
                body_lines.append(f"                {lfo.buf_name}[i0] = (float)(int32_t)(_t >> 8) * (1.0f / 8388608.0f);")
                body_lines.append(f"            }}")
            elif lfo.shape == "triangle":
                body_lines.append(f"            {{")
                body_lines.append(f"                int32_t _s = (int32_t)({p_expr} + 0x40000000u);")
                body_lines.append(f"                uint32_t _t = (_s < 0) ? (0u - (uint32_t)_s) : (uint32_t)_s;")
                body_lines.append(f"                {lfo.buf_name}[i0] = 1.0f - (float)(int32_t)(_t >> 8) * (1.0f / 4194304.0f);")
                body_lines.append(f"            }}")
            elif lfo.shape == "squarewavepos":
                body_lines.append(
                    f"            {lfo.buf_name}[i0] = ({p_expr} < 0x80000000u) ? 1.0f : 0.0f;"
                )
            elif lfo.shape == "squarewave":
                body_lines.append(
                    f"            {lfo.buf_name}[i0] = ({p_expr} < 0x80000000u) ? 1.0f : -1.0f;"
                )
            elif lfo.shape in ("sin", "cos"):
                p_sin = f"({p_expr} + 0x40000000u)" if lfo.shape == "cos" else p_expr
                body_lines.append(f"            {{")
                body_lines.append(f"                float _x = (float)((int32_t){p_sin} >> 8) * (1.0f / 8388608.0f);")
                body_lines.append(f"                float _y = 4.0f * _x * (1.0f - sh_fabsf(_x));")
                body_lines.append(f"                {lfo.buf_name}[i0] = _y * (0.225f * sh_fabsf(_y) + 0.775f);")
                body_lines.append(f"            }}")
            elif lfo.shape == "sh":
                pre_lines.append(f"        uint32_t rng_{lid} = st_lfo_rng_{lid};")
                pre_lines.append(f"        float hold_{lid} = st_lfo_hold_{lid};")
                post_lines.append(f"        st_lfo_rng_{lid} = rng_{lid};")
                post_lines.append(f"        st_lfo_hold_{lid} = hold_{lid};")
                body_lines.append(f"            if (ph_{gid} < prev_ph_{gid} || rng_{lid} == 0u) {{")
                body_lines.append(f"                rng_{lid} = rng_{lid} * 1664525u + 1013904223u;")
                body_lines.append(f"                hold_{lid} = (float)((int32_t)(rng_{lid} >> 8)) * (1.0f / 8388608.0f);")
                body_lines.append(f"            }}")
                body_lines.append(f"            {lfo.buf_name}[i0] = hold_{lid};")

    return "\n".join(
        ["    /* ---- 4b. Stock-style Q31 LFO Loop 1 (16 frames, ctx[9..10]) ------- */"]
        + buf_decls
        + pre_lines
        + [
            "#ifdef __TI_COMPILER_VERSION__",
            "#pragma MUST_ITERATE(SH_FRAMES, SH_FRAMES)",
            "#pragma UNROLL(1)",
            "#endif",
            "        for (i0 = 0; i0 < SH_FRAMES; i0++) {",
        ]
        + body_lines
        + ["        }"]
        + post_lines
        + ["    }"]
    )


def _parse_emitter_block(code: str):
    """Wrap a C statement/expression block in a dummy function for tree-sitter-c."""
    prefix = "void _sh_em(void) {\n"
    suffix = "\n}"
    src_bytes, tree = parse_c(prefix + code + suffix)
    body = tree.root_node.children[0].child_by_field_name("body")
    return src_bytes, body


def _unwrap_emitter_block(updated: str) -> str:
    first_nl = updated.find("\n")
    last_nl = updated.rfind("\n}")
    return updated[first_nl + 1 : last_nl]


def _fold_inline_consts_44100(inline_const_decls: List[str]) -> Optional[List[str]]:
    """Pre-fold pure `SH_SAMPLE_RATE`-derived `const float/int st_[fi]ConstN` lines at 44.1 kHz.

    TI `cl6x` cannot constant-fold `sh_rcp` (`_rcpsp`), `sh_expf` (union bit-cast), or `sh_tanf`
    at compile time, causing every 16-frame audio block to recompute fixed 44.1 kHz constants
    in the prologue. Emitting folded literals under `#ifdef __TI_COMPILER_VERSION__` eliminates
    that prologue overhead on hardware while preserving dynamic `SH_SAMPLE_RATE` for WASM/tests.
    """
    if not inline_const_decls:
        return None

    env: dict[str, float | int] = {"SH_SAMPLE_RATE": 44100.0}

    def _to_c_int(v: float | int) -> int:
        iv = int(v)
        # Signed 32-bit wrap semantics matching C `int` on C674x
        iv &= 0xFFFFFFFF
        return iv - 0x100000000 if iv >= 0x80000000 else iv

    def _eval(node, src_bytes: bytes) -> Optional[float | int]:
        n = unwrap_parens(node)
        nt = n.type
        if nt == "number_literal":
            txt = node_text(n, src_bytes).strip().rstrip("fFuUlL")
            try:
                return int(txt, 0) if re.fullmatch(r"0[xX][0-9a-fA-F]+|\d+", txt) else float(txt)
            except ValueError:
                return None
        if nt == "identifier":
            return env.get(node_text(n, src_bytes).strip())
        if nt == "unary_expression":
            op = n.child_by_field_name("operator")
            arg = n.child_by_field_name("argument")
            if op is None or arg is None:
                return None
            val = _eval(arg, src_bytes)
            if val is None:
                return None
            op_s = node_text(op, src_bytes).strip()
            if op_s == "-":
                return -val
            if op_s == "+":
                return +val
            return None
        if nt == "cast_expression":
            ty = n.child_by_field_name("type")
            inner = n.child_by_field_name("value")
            if ty is None or inner is None:
                return None
            val = _eval(inner, src_bytes)
            if val is None or not math.isfinite(float(val)):
                return None
            ty_s = node_text(ty, src_bytes).strip()
            if ty_s == "float":
                return float(val)
            if ty_s == "int":
                return _to_c_int(val)
            return None
        if nt == "binary_expression":
            left = n.child_by_field_name("left")
            op = n.child_by_field_name("operator")
            right = n.child_by_field_name("right")
            if left is None or op is None or right is None:
                return None
            lv = _eval(left, src_bytes)
            rv = _eval(right, src_bytes)
            if lv is None or rv is None:
                return None
            op_s = node_text(op, src_bytes).strip()
            if op_s == "+":
                return lv + rv
            if op_s == "-":
                return lv - rv
            if op_s == "*":
                return lv * rv
            if op_s == "/":
                if rv == 0:
                    return None
                if isinstance(lv, int) and isinstance(rv, int):
                    return int(lv / rv)
                return float(lv) / float(rv)
            return None
        if nt == "call_expression":
            fn = n.child_by_field_name("function")
            args_node = n.child_by_field_name("arguments")
            if fn is None or args_node is None:
                return None
            fname = node_text(fn, src_bytes).strip()
            raw_args = [c for c in args_node.children if c.is_named]
            vals = [_eval(a, src_bytes) for a in raw_args]
            if any(v is None or not math.isfinite(float(v)) for v in vals):
                return None
            fvals = [float(v) for v in vals]
            try:
                if fname == "sh_fdiv" and len(fvals) == 2 and abs(fvals[1]) > 1e-18:
                    return fvals[0] / fvals[1]
                if fname == "sh_rcp" and len(fvals) == 1 and abs(fvals[0]) > 1e-18:
                    return 1.0 / fvals[0]
                if fname == "sh_rcp_pos" and len(fvals) == 1 and fvals[0] > 1e-18:
                    return 1.0 / fvals[0]
                if fname == "sh_minf" and len(fvals) == 2:
                    return min(fvals[0], fvals[1])
                if fname == "sh_maxf" and len(fvals) == 2:
                    return max(fvals[0], fvals[1])
                if fname == "sh_clipf" and len(fvals) == 3:
                    return min(fvals[2], max(fvals[1], fvals[0]))
                if fname == "sh_fabsf" and len(fvals) == 1:
                    return abs(fvals[0])
                if fname == "sh_floorf" and len(fvals) == 1:
                    return float(math.floor(fvals[0]))
                if fname == "sh_ceilf" and len(fvals) == 1:
                    return float(math.ceil(fvals[0]))
                if fname == "sh_roundf" and len(fvals) == 1:
                    return float(math.floor(fvals[0] + 0.5))
                if fname == "sh_sqrtf" and len(fvals) == 1 and fvals[0] >= 0.0:
                    return math.sqrt(fvals[0])
                if fname == "sh_expf" and len(fvals) == 1:
                    return math.exp(max(-20.0, min(20.0, fvals[0])))
                if fname == "sh_exp2f" and len(fvals) == 1:
                    return math.pow(2.0, max(-28.0, min(28.0, fvals[0])))
                if fname == "sh_logf" and len(fvals) == 1 and fvals[0] > 1e-18:
                    return math.log(fvals[0])
                if fname == "sh_log2f" and len(fvals) == 1 and fvals[0] > 1e-18:
                    return math.log2(fvals[0])
                if fname == "sh_log10f" and len(fvals) == 1 and fvals[0] > 1e-18:
                    return math.log10(fvals[0])
                if fname == "sh_powf" and len(fvals) == 2 and fvals[0] > 1e-18:
                    return math.pow(fvals[0], fvals[1])
                if fname == "sh_sinf" and len(fvals) == 1:
                    return math.sin(fvals[0])
                if fname == "sh_cosf" and len(fvals) == 1:
                    return math.cos(fvals[0])
                if fname == "sh_tanf" and len(fvals) == 1 and abs(fvals[0]) <= 1.42:
                    return math.tan(fvals[0])
                if fname == "sh_tanhf" and len(fvals) == 1:
                    return math.tanh(fvals[0])
                if fname == "mydsp_faustpower2_f" and len(fvals) == 1:
                    return fvals[0] * fvals[0]
                if fname == "mydsp_faustpower3_f" and len(fvals) == 1:
                    return fvals[0] * fvals[0] * fvals[0]
                if fname == "mydsp_faustpower4_f" and len(fvals) == 1:
                    x2 = fvals[0] * fvals[0]
                    return x2 * x2
                if fname == "faustmini" and len(vals) == 2:
                    return min(_to_c_int(vals[0]), _to_c_int(vals[1]))
                if fname == "faustmaxi" and len(vals) == 2:
                    return max(_to_c_int(vals[0]), _to_c_int(vals[1]))
                if fname == "faust_wrap_add" and len(vals) == 2:
                    return _to_c_int(_to_c_int(vals[0]) + _to_c_int(vals[1]))
                if fname == "faust_wrap_sub" and len(vals) == 2:
                    return _to_c_int(_to_c_int(vals[0]) - _to_c_int(vals[1]))
                if fname == "faust_wrap_mul" and len(vals) == 2:
                    return _to_c_int(_to_c_int(vals[0]) * _to_c_int(vals[1]))
            except (ValueError, OverflowError, ZeroDivisionError):
                return None
        return None

    folded: List[str] = []
    any_folded = False
    decl_re = re.compile(r"^(\s*const\s+(float|int)\s+(st_[fi]Const\d+)\s*=\s*)(.+?)\s*;\s*$")
    for line in inline_const_decls:
        m = decl_re.match(line)
        if not m:
            folded.append(line)
            continue
        prefix, ctype, name, rhs = m.group(1), m.group(2), m.group(3), m.group(4)
        src_bytes, body = _parse_emitter_block(f"float _v = {rhs};")
        init_nodes = find_nodes(body, "init_declarator")
        val = None
        if init_nodes:
            vnode = init_nodes[0].child_by_field_name("value")
            if vnode is not None:
                val = _eval(vnode, src_bytes)
        if val is not None and math.isfinite(float(val)):
            if ctype == "int":
                iv = _to_c_int(val)
                env[name] = iv
                folded.append(f"{prefix}{iv};")
            else:
                fv = float(val)
                env[name] = fv
                lit = f"{fv:.8g}"
                if "." not in lit and "e" not in lit and "E" not in lit:
                    lit += ".0"
                folded.append(f"{prefix}{lit}f;")
            any_folded = True
        else:
            folded.append(line)

    return folded if any_folded else None


def _emit_c674x_kernel_from_parts(
    meta: FaustMeta,
    params: List[FaustParam],
    state_vars: List[Tuple[str, str, int]],
    smoo_bindings: List[Tuple[str, str]],
    pre_loop: str,
    loop_inner: str,
    delay_wpos_var: Optional[str] = None,
    delay_line_count: int = 0,
    delay_step_expr: Optional[str] = None,
    delay_line_len: int = 1024,
    sdram_arrays: Optional[List[Tuple[str, str, int]]] = None,
    init_const_lines: Optional[List[str]] = None,
    bpm_var_name: Optional[str] = None,
    fsw_active_var_name: Optional[str] = None,
    is_unlatch_var_name: Optional[str] = None,
    lfo_specs: Optional[List[LfoSpec]] = None,
    extra_helpers_c: str = "",
) -> Tuple[str, int, List[FaustParam]]:
    """
    Assembles the complete, self-contained C674x C kernel source file.
    Operates directly on `instance[2]` with zero stack-struct duplication,
    zero 64-bit `double` constants, first-block smoother snap, and full NaN guards.
    """
    lfo_list = list(lfo_specs or [])
    lfo_state_vars: List[Tuple[str, str, int]] = []
    seen_lfo_groups: set[int] = set()
    for lfo in lfo_list:
        if lfo.phase_group_id not in seen_lfo_groups:
            seen_lfo_groups.add(lfo.phase_group_id)
            lfo_state_vars.append(("uint32_t", f"lfo_ph_{lfo.phase_group_id}", 1))
        if lfo.shape == "sh":
            lfo_state_vars.append(("uint32_t", f"lfo_rng_{lfo.lfo_id}", 1))
            lfo_state_vars.append(("float", f"lfo_hold_{lfo.lfo_id}", 1))

    # Parse `pre_loop` and `loop_inner` once for AST def-use, liveness, and dead-state checks.
    pre_bytes, pre_ast = _parse_emitter_block(pre_loop)
    loop_bytes, loop_ast = _parse_emitter_block(loop_inner)
    pre_reads, pre_writes = collect_dsp_accesses(pre_ast, pre_bytes)
    loop_reads, loop_writes = collect_dsp_accesses(loop_ast, loop_bytes)
    all_compute_reads = pre_reads | loop_reads
    all_compute_writes = pre_writes | loop_writes

    # Detect Faust compile-time constants (`fConstN` / `iConstN` initialized from SH_SAMPLE_RATE)
    # that are never written inside `compute` (`pre_loop` / `loop_inner`).
    # Hoisting them to block-local `const` variables saves 4 B each in `instance[2]` AND lets cl6x
    # constant-fold them at compile time (0 SRAM, 0 LDW loads).
    init_const_raw = list(init_const_lines or [])
    init_const_assigned: set[str] = set()
    for line in init_const_raw:
        cb, cast_ast = _parse_emitter_block(line)
        for assign in find_nodes(cast_ast, "assignment_expression"):
            lhs = assign.child_by_field_name("left")
            if lhs is not None:
                acc = dsp_field_access(unwrap_parens(lhs), cb)
                if acc is not None and acc[1] is None and re.match(r"^[fi]Const\d+$", acc[0]):
                    init_const_assigned.add(acc[0])

    inline_const_types: dict[str, str] = {}
    persisted_state_vars: List[Tuple[str, str, int]] = []
    for ctype, vname, alen in state_vars:
        if alen == 1 and vname in init_const_assigned and vname not in all_compute_writes:
            inline_const_types[vname] = ctype
        elif vname not in all_compute_reads and vname not in all_compute_writes:
            # Dead-state pruning: omit dsp->* state fields never read or written in compute
            continue
        else:
            persisted_state_vars.append((ctype, vname, alen))

    # Detect Faust shift-register arrays (`fRecN[alen]`, `fVecN[alen]`, `iRecN[alen]`, `iVecN[alen]`)
    # where slot [0] is definitely written before any read on every path in the sample loop
    # (must-def before use). Omitting slot [0] from `faust_zd2_state_t` cuts on-chip state nearly in half.
    slot0_candidates = [
        vname
        for _, vname, alen in persisted_state_vars
        if alen >= 2 and re.match(r"^[fi](?:Rec|Vec)\d+$", vname)
    ]
    ephemeral_slot0: set[str] = analyze_slot0_liveness(loop_ast, slot0_candidates, loop_bytes)

    def _persisted_words(vname: str, alen: int) -> int:
        return (alen - 1) if vname in ephemeral_slot0 else alen

    extra_state_words = 0
    m_ew = re.search(r"^\s*#\s*define\s+SH_EXTRA_STATE_WORDS\s+(\d+)", extra_helpers_c, re.MULTILINE)
    if m_ew:
        extra_state_words = int(m_ew.group(1))
    has_extra_init = bool(extra_state_words and "sh_extra_state_init" in extra_helpers_c)
    has_extra_scrub = bool(extra_state_words and "sh_extra_state_scrub" in extra_helpers_c)

    all_dsp_state_vars = persisted_state_vars + lfo_state_vars
    all_state_vars = all_dsp_state_vars + [("uint32_t", "init_magic", 1)]
    total_words = sum(_persisted_words(vname, alen) for _, vname, alen in all_state_vars) + extra_state_words

    if total_words * 4 > MAX_STATE_BYTES:
        raise FaustMemoryLimitError(
            f"FAUST DSP struct requires {total_words * 4} bytes ({total_words} words) of state, "
            f"which exceeds the Zoom MS Plus {MAX_STATE_BYTES}-byte instance[2] limit."
        )
    state_bytes = min(MAX_STATE_BYTES, ((total_words * 4 + 7) // 8) * 8)
    if state_bytes < 16:
        state_bytes = 16

    sample_temp_decls = sum(
        1
        for decl in find_nodes(loop_ast, "declaration")
        for ch in decl.children
        if ch.type == "init_declarator"
    )
    if sample_temp_decls > MAX_SAMPLE_TEMPS:
        raise FaustMemoryLimitError(
            f"FAUST DSP audio loop emits {sample_temp_decls} per-sample local temporary variables "
            f"({sample_temp_decls * 4} bytes), exceeding the {MAX_SAMPLE_TEMPS}-variable "
            f"({MAX_SAMPLE_TEMPS * 4}-byte) C674x stack/register spill limit across function invocations."
        )

    # Rewrite `input{0,1}[i0]` -> `in{0,1}` and `output{0,1}[i0]` -> `out{0,1}` via AST
    io_map = {"input0": "in0", "input1": "in1", "output0": "out0", "output1": "out1"}
    io_edits: list[Edit] = []
    for sub in find_nodes(loop_ast, "subscript_expression"):
        arg = sub.child_by_field_name("argument")
        idx = sub.child_by_field_name("index")
        if arg is not None and idx is not None and arg.type == "identifier":
            aname = node_text(arg, loop_bytes)
            if aname in io_map and node_text(unwrap_parens(idx), loop_bytes).strip() == "i0":
                io_edits.append(Edit(sub.start_byte, sub.end_byte, io_map[aname]))
    if io_edits:
        loop_inner = _unwrap_emitter_block(apply_edits(loop_bytes, io_edits))
        loop_bytes, loop_ast = _parse_emitter_block(loop_inner)

    uses_out1 = any(
        node_text(ident, loop_bytes) == "out1"
        for ident in find_nodes(loop_ast, "identifier")
    )
    mono_tail = "\n        out1 = out0;" if not uses_out1 else ""

    def _build_state_io_lines(
        svars: List[Tuple[str, str, int]], indent: str = "    "
    ) -> Tuple[List[str], List[str], List[str]]:
        u_lines: List[str] = []
        s_lines: List[str] = []
        c_lines: List[str] = []
        for ctype, vname, alen in svars:
            if alen == 1:
                u_lines.append(f"{indent}{ctype} st_{vname} = pstate->{vname};")
                if ctype == "float":
                    s_lines.append(
                        f"{indent}if (!(st_{vname} > -1.0e12f && st_{vname} < 1.0e12f)) st_{vname} = 0.0f;"
                    )
                c_lines.append(f"{indent}pstate->{vname} = st_{vname};")
            else:
                if vname in ephemeral_slot0:
                    zero_lit = "0.0f" if ctype == "float" else "0"
                    u_lines.append(f"{indent}{ctype} st_{vname}_0 = {zero_lit};")
                    p_len = alen - 1
                    for k in range(1, alen):
                        field_ref = f"pstate->{vname}" if p_len == 1 else f"pstate->{vname}[{k - 1}]"
                        u_lines.append(f"{indent}{ctype} st_{vname}_{k} = {field_ref};")
                        if ctype == "float":
                            s_lines.append(
                                f"{indent}if (!(st_{vname}_{k} > -1.0e12f && st_{vname}_{k} < 1.0e12f)) st_{vname}_{k} = 0.0f;"
                            )
                        c_lines.append(f"{indent}{field_ref} = st_{vname}_{k};")
                else:
                    for k in range(alen):
                        u_lines.append(f"{indent}{ctype} st_{vname}_{k} = pstate->{vname}[{k}];")
                        if ctype == "float":
                            s_lines.append(
                                f"{indent}if (!(st_{vname}_{k} > -1.0e12f && st_{vname}_{k} < 1.0e12f)) st_{vname}_{k} = 0.0f;"
                            )
                        c_lines.append(f"{indent}pstate->{vname}[{k}] = st_{vname}_{k};")
        return u_lines, s_lines, c_lines

    unpack_lines, scrub_lines, commit_lines = _build_state_io_lines(all_dsp_state_vars, "    ")
    if has_extra_scrub:
        scrub_lines.append("    sh_extra_state_scrub(&pstate->extra);")
    sdram_arr_list = list(sdram_arrays or [])
    sdram_arr_names = {vname for _, vname, _ in sdram_arr_list}
    direct_var_names = {p.var_name for p in params}
    if bpm_var_name:
        direct_var_names.add(bpm_var_name)
    if fsw_active_var_name:
        direct_var_names.add(fsw_active_var_name)
    if is_unlatch_var_name:
        direct_var_names.add(is_unlatch_var_name)

    def replace_dsp_refs(code_str: str) -> str:
        if "dsp->" not in code_str:
            return code_str
        cb, cast_ast = _parse_emitter_block(code_str)
        edits: list[Edit] = []
        # Process subscript_expression (`dsp->arr[N]`) before field_expression (`dsp->var`)
        # and skip inner `field_expression` when its parent `subscript_expression` was already replaced.
        handled_ranges: list[tuple[int, int]] = []
        for sub in find_nodes(cast_ast, "subscript_expression"):
            acc = dsp_field_access(sub, cb)
            if acc is None:
                continue
            fname, idx_node = acc
            if fname in sdram_arr_names or idx_node is None:
                continue
            idx_txt = node_text(unwrap_parens(idx_node), cb).strip()
            if idx_txt.isdigit():
                edits.append(Edit(sub.start_byte, sub.end_byte, f"st_{fname}_{idx_txt}"))
                handled_ranges.append((sub.start_byte, sub.end_byte))
        for fld in find_nodes(cast_ast, "field_expression"):
            if any(s <= fld.start_byte and fld.end_byte <= e for s, e in handled_ranges):
                continue
            acc = dsp_field_access(fld, cb)
            if acc is None:
                continue
            fname, _ = acc
            if fname in direct_var_names:
                repl = fname
            else:
                repl = f"st_{fname}"
            edits.append(Edit(fld.start_byte, fld.end_byte, repl))
        if not edits:
            return code_str
        return _unwrap_emitter_block(apply_edits(cb, edits))

    pre_loop_clean = collapse_selectn_luts(rewrite_c_divisions_and_math(replace_dsp_refs(pre_loop)))
    loop_inner_clean = elide_redundant_clamps_and_floor(
        rewrite_c_divisions_and_math(replace_dsp_refs(loop_inner))
    )

    coef_load_lines = ["    float fade = coef[SH_COEFF_BYPASS];"]
    coef_check_lines = ["    if (!(fade >= 0.0f && fade <= 1.0f)) ok = 0u;"]
    slider_map_lines = []
    raw_decls: List[str] = []
    raw_loads: List[str] = []

    for idx, p in enumerate(params):
        if p.is_q31_lfo_rate:
            cvar = f"raw_i{idx}"
            raw_decls.append(f"    int32_t {cvar} = 0;")
            raw_loads.append(f"        {cvar} = icoef[{p.c_macro_name}];")
            coef_check_lines.append(f"    if (!({cvar} >= 0 && {cvar} <= 0x20000000)) ok = 0u;")
            slider_map_lines.append(
                f"    float {p.var_name} = (float){cvar} * 1.0267831e-5f; (void){p.var_name};"
            )
            continue
        cvar = f"raw_p{idx}"
        raw_decls.append(f"    float {cvar} = 0.0f;")
        raw_loads.append(f"        {cvar} = coef[{p.c_macro_name}];")
        coef_load_lines.append(f"    float {cvar} = coef[{p.c_macro_name}];")
        if p.is_stock_vol:
            coef_check_lines.append(f"    if (!({cvar} >= 0.0f && {cvar} <= 1.6f)) ok = 0u;")
            slider_map_lines.append(f"    float {p.var_name} = {cvar};")
        else:
            coef_check_lines.append(f"    if (!({cvar} >= 0.0f && {cvar} <= 1.0f)) ok = 0u;")
            span = p.max_val - p.min_val
            if p.scale == "log" and p.min_val > 0.0 and p.max_val > p.min_val:
                ln_ratio = math.log(p.max_val / p.min_val)
                slider_map_lines.append(
                    f"    float {p.var_name} = {p.min_val:.6f}f * sh_expf({cvar} * {ln_ratio:.6f}f);"
                )
            elif p.scale == "exp":
                slider_map_lines.append(
                    f"    float {p.var_name} = {p.min_val:.6f}f + ({cvar} * {cvar}) * {span:.6f}f;"
                )
            else:
                slider_map_lines.append(
                    f"    float {p.var_name} = {p.min_val:.6f}f + {cvar} * {span:.6f}f;"
                )

    if bpm_var_name:
        slider_map_lines.append("    float host_qtr_ms = coef[15];")
        slider_map_lines.append(
            "    if (!(host_qtr_ms >= 150.0f && host_qtr_ms <= 2000.0f)) host_qtr_ms = 500.0f;"
        )
        slider_map_lines.append(
            f"    float {bpm_var_name} = sh_fdiv(60000.0f, host_qtr_ms);"
        )
    if fsw_active_var_name:
        slider_map_lines.append(
            f"    float {fsw_active_var_name} = (fade >= 0.05f) ? 1.0f : 0.0f;"
        )
    if is_unlatch_var_name:
        if meta.footswitch is not None:
            slider_map_lines.append(
                f"    float {is_unlatch_var_name} = fsw_unlatch;"
            )
        else:
            slider_map_lines.append(
                f"    float {is_unlatch_var_name} = 0.0f;"
            )

    inline_const_decls: List[str] = []
    remaining_init_consts: List[str] = []
    for raw_line in init_const_raw:
        clean_line = rewrite_c_divisions_and_math(replace_dsp_refs(raw_line))
        m_c = re.match(r"^\s*st_([fi]Const\d+)\s*=", clean_line)
        if m_c and m_c.group(1) in inline_const_types:
            ctype = inline_const_types[m_c.group(1)]
            inline_const_decls.append(f"    const {ctype} {clean_line.lstrip()}")
        else:
            remaining_init_consts.append(clean_line)

    hoisted_smoo_bases: List[str] = []
    pre_loop_clean, loop_inner_clean = hoist_block_rate_smoothers(
        pre_loop_clean, loop_inner_clean, inline_const_decls, hoisted_bases=hoisted_smoo_bases
    )

    folded_const_decls = _fold_inline_consts_44100(inline_const_decls)
    if folded_const_decls is not None:
        smoo_lines = [
            "#ifdef __TI_COMPILER_VERSION__",
            *folded_const_decls,
            "#else",
            *inline_const_decls,
            "#endif",
        ]
    else:
        smoo_lines = list(inline_const_decls)
    if smoo_bindings or remaining_init_consts or sdram_arr_list or has_extra_init:
        smoo_lines.append("    if (pstate->init_magic != 0x46535431u) {")
        if has_extra_init:
            smoo_lines.append("        sh_extra_state_init(&pstate->extra);")
        for ctype, vname, alen in sdram_arr_list:
            zero_val = "0" if ctype == "int" else "0.0f"
            smoo_lines.append(
                f"        for (int _k = 0; _k < {alen}; _k++) st_{vname}[_k] = {zero_val};"
            )
        for line in remaining_init_consts:
            smoo_lines.append(f"        {line}")
        for svar, texpr in smoo_bindings:
            texpr_clean = replace_dsp_refs(rewrite_c_divisions_and_math(texpr))
            smoo_lines.append(f"        st_{svar} = {texpr_clean};")
        smoo_lines.append("        pstate->init_magic = 0x46535431u;")
        if smoo_bindings:
            smoo_lines.append("    } else {")
            for svar, texpr in smoo_bindings:
                texpr_clean = replace_dsp_refs(rewrite_c_divisions_and_math(texpr))
                smoo_lines.append(
                    f"        st_{svar} += 0.03152f * (({texpr_clean}) - st_{svar});"
                )
        smoo_lines.append("    }")

    sdram_limit = getattr(meta, "sdram_limit", MAX_SAFE_SDRAM_BYTES)
    sdram_guard_lines = []
    sdram_ptr_lines = []
    wpos_step_tail = ""
    delay_defines = ""
    if delay_line_count > 0 and delay_wpos_var:
        if delay_line_count > MAX_DELAY_LINES:
            raise FaustMemoryLimitError(
                f"FAUST DSP allocates {delay_line_count} parallel SDRAM delay lines across function "
                f"invocations, exceeding the {MAX_DELAY_LINES}-line C6745 L1D/L2 cache-set thrashing limit."
            )
        p2_len = 1024
        while p2_len < delay_line_len:
            p2_len *= 2
        p2_mask = p2_len - 1
        delay_defines = f"#define SH_DELAY_LEN  {p2_len}u\n#define SH_DELAY_MASK {p2_mask}u\n"
        # Pad each power-of-two ring buffer by +16 floats (+64 B = 1 L1D cache line)
        # so multi-line accesses at the same `wpos` skew across distinct L1D cache sets
        # and never thrash the C6745's 2-way set-associative L1D cache.
        line_stride_floats = p2_len + 16
        need_bytes = delay_line_count * line_stride_floats * 4
        if need_bytes > sdram_limit:
            raise FaustMemoryLimitError(
                f"FAUST DSP requires {need_bytes} bytes ({delay_line_count} x {line_stride_floats}-float lines) of "
                f"instance[3] SDRAM delay memory, which exceeds the {sdram_limit}-byte limit."
            )
        sdram_guard_lines = [
            "    const uint32_t * restrict dd = (const uint32_t * restrict)instance[3];",
            "    uintptr_t dbaseAddr = 0u;",
            "    if (!dd) {",
            "        ok = 0u;",
            "    } else {",
            "        uint32_t b = dd[0], e = dd[1], sz = dd[2];",
            f"        if (b == 0u || (b & 3u) != 0u || sz < {need_bytes}u || e <= b || (uint32_t)(e - b) != sz) {{",
            "            ok = 0u;",
            "        } else {",
            "            dbaseAddr = (uintptr_t)b;",
            "        }",
            "    }",
        ]
        for idx in range(delay_line_count):
            sdram_ptr_lines.append(
                f"    float * restrict dline_{idx} = ((float *)dbaseAddr) + {idx * line_stride_floats}u;"
            )
        sdram_ptr_lines.append(f"    st_{delay_wpos_var} &= {p2_mask}u;")
        if delay_step_expr:
            step_clean = replace_dsp_refs(rewrite_c_divisions_and_math(delay_step_expr))
            for _hb in hoisted_smoo_bases:
                step_clean = re.sub(rf"\b{_hb}_0\b", f"{_hb}_1", step_clean)
            wpos_step_tail = f"\n        st_{delay_wpos_var} = (st_{delay_wpos_var} + ((({step_clean}) > 0.5f) ? 1u : 0u)) & {p2_mask}u;"
        else:
            wpos_step_tail = f"\n        st_{delay_wpos_var} = (st_{delay_wpos_var} + 1u) & {p2_mask}u;"
    elif sdram_arr_list:
        offset_words = 0
        arr_offsets: List[Tuple[str, str, int, int]] = []
        for ctype, vname, alen in sdram_arr_list:
            arr_offsets.append((ctype, vname, alen, offset_words))
            offset_words += alen + 16  # +64 B L1D cache-set skew
        need_bytes = offset_words * 4
        if need_bytes > sdram_limit:
            raise FaustMemoryLimitError(
                f"FAUST DSP requires {need_bytes} bytes of instance[3] SDRAM array memory, "
                f"exceeding the {sdram_limit}-byte limit."
            )
        sdram_guard_lines = [
            "    const uint32_t * restrict dd = (const uint32_t * restrict)instance[3];",
            "    uintptr_t dbaseAddr = 0u;",
            "    if (!dd) {",
            "        ok = 0u;",
            "    } else {",
            "        uint32_t b = dd[0], e = dd[1], sz = dd[2];",
            f"        if (b == 0u || (b & 3u) != 0u || sz < {need_bytes}u || e <= b || (uint32_t)(e - b) != sz) {{",
            "            ok = 0u;",
            "        } else {",
            "            dbaseAddr = (uintptr_t)b;",
            "        }",
            "    }",
        ]
        for ctype, vname, _alen, off in arr_offsets:
            ptr_type = "int" if ctype == "int" else "float"
            sdram_ptr_lines.append(
                f"    {ptr_type} * restrict st_{vname} = (({ptr_type} *)dbaseAddr) + {off}u;"
            )

    loop_section_c = f"""    /* ---- 5. FAUST sample-rate loop (16 frames, stereo in-place) -------- */
#ifdef __TI_COMPILER_VERSION__
#pragma MUST_ITERATE(SH_FRAMES, SH_FRAMES)
#pragma UNROLL(1)
#endif
    for (i0 = 0; i0 < SH_FRAMES; i0++) {{
        float dryL = eff[i0];
        float dryR = eff[i0 + SH_CH_B_OFFSET];
        if (!(dryL > -8.0f && dryL < 8.0f)) dryL = 0.0f;
        if (!(dryR > -8.0f && dryR < 8.0f)) dryR = 0.0f;

        float in0  = dryL;
        float in1  = dryR;
        float out0 = 0.0f;
        float out1 = 0.0f;
        (void)in1;

        {loop_inner_clean}{mono_tail}

        /* Firmware bypass crossfade & mandatory (-8, +8) output NaN clamp */
        float outL = dryL + fade * (out0 - dryL);
        float outR = dryR + fade * (out1 - dryR);
        if (!(outL > -8.0f && outL < 8.0f)) outL = 0.0f;
        if (!(outR > -8.0f && outR < 8.0f)) outR = 0.0f;

        eff[i0]                  = outL;
        eff[i0 + SH_CH_B_OFFSET] = outR;{wpos_step_tail}
    }}"""

    fsw_decl = "    float fsw_unlatch = 0.0f;\n" if meta.footswitch is not None else ""
    fsw_load = "        fsw_unlatch = coef[SH_PARAM_ON_OFF];\n" if meta.footswitch is not None else ""
    if meta.footswitch is not None:
        coef_check_lines.append("    if (!(fsw_unlatch >= 0.0f && fsw_unlatch <= 1.0f)) ok = 0u;")

    lfo_loop1_c = _build_lfo_loop1_c(lfo_list, params, replace_dsp_refs)
    # Section 4b runs BEFORE the sample loop (section 5), so slot-0 scratch locals
    # (`st_fRecK_0` / `st_iRecK_0`) are still 0.0f/0 here. Any hoisted smoother OR
    # unhoisted recurrence (e.g., cascaded si.smoo or an.amp_follower_ud envelope)
    # holds its live state in `st_fRecK_1` / `st_iRecK_1`.
    _persistent_recs = {vname for _, vname, alen in state_vars if alen >= 2}
    lfo_loop1_c = re.sub(
        r"\bst_([fi]Rec\d+)_0\b",
        lambda m: f"st_{m.group(1)}_1" if m.group(1) in _persistent_recs else m.group(0),
        lfo_loop1_c,
    )
    has_icoef = any(p.is_q31_lfo_rate for p in params)
    icoef_decl = (
        "    const int32_t * restrict icoef = (const int32_t * restrict)instance[1];\n"
        if has_icoef else ""
    )

    edit_c_blocks = []
    for p in params:
        if p.time_sync and bpm_var_name:
            ts = p.time_sync
            steps = (int(ts["max_ms"]) - int(ts["min_ms"])) + len(ts["notes"])
            edit_c_blocks.append(
                f"void {p.c_edit_macro_name}(int click, float *coeff, void **ctx, int slot)\n"
                f"{{\n"
                f"    coeff[slot] = (float)click * (1.0f / {steps}.0f);\n"
                f"    int qtr_ms = sh_note_to_ms(ctx, 6, 4000);\n"
                f"    if (qtr_ms > 0) coeff[15] = (float)qtr_ms;\n"
                f"}}\n"
            )
        elif p.lfo_sync:
            ls = p.lfo_sync
            min_dhz = int(ls["min_dhz"])
            max_dhz = int(ls["max_dhz"])
            step_dhz = int(ls.get("step_dhz", 1))
            hz_max_click = (max_dhz - min_dhz) // step_dhz
            note_start = hz_max_click + 1
            edit_c_blocks.append(
                f"void {p.c_edit_macro_name}(int click, float *coeff, void **ctx, int slot)\n"
                f"{{\n"
                f"    int32_t *icoeff = (int32_t *)coeff;\n"
                f"    float hz;\n"
                f"    if (click <= {hz_max_click}) {{\n"
                f"        hz = (float)({min_dhz} + click * {step_dhz}) * 0.1f;\n"
                f"    }} else {{\n"
                f"        int nidx = click - {note_start};\n"
                f"        int ms = 500;\n"
                f"        if (nidx == 0) {{\n"
                f"            int s16 = sh_note_to_ms(ctx, 0, 4000);\n"
                f"            if (s16 > 1) ms = s16 >> 1;\n"
                f"        }} else {{\n"
                f"            int synced = sh_note_to_ms(ctx, nidx - 1, 4000);\n"
                f"            if (synced > 0) ms = synced;\n"
                f"        }}\n"
                f"        hz = sh_fdiv(1000.0f, (float)ms);\n"
                f"    }}\n"
                f"    int32_t inc_q31 = (int32_t)(hz * 97391.548f);\n"
                f"    if (inc_q31 < 0) inc_q31 = 0;\n"
                f"    sh_smooth_i32(ctx, &icoeff[slot], inc_q31, 0x003deb7d);\n"
                f"}}\n"
            )
        elif p.is_q31_lfo_rate:
            steps = int(round((p.max_val - p.min_val) / p.step)) if p.step > 0 else 100
            if steps < 1 or steps > 255:
                steps = 100
            span = p.max_val - p.min_val
            if p.scale == "log" and p.min_val > 0.0 and p.max_val > p.min_val:
                ln_ratio = math.log(p.max_val / p.min_val)
                hz_line = f"    float hz = {p.min_val:.6f}f * sh_expf(norm * {ln_ratio:.6f}f);"
            elif p.scale == "exp":
                hz_line = f"    float hz = {p.min_val:.6f}f + (norm * norm) * {span:.6f}f;"
            else:
                hz_line = f"    float hz = {p.min_val:.6f}f + norm * {span:.6f}f;"
            edit_c_blocks.append(
                f"void {p.c_edit_macro_name}(int click, float *coeff, void **ctx, int slot)\n"
                f"{{\n"
                f"    int32_t *icoeff = (int32_t *)coeff;\n"
                f"    float norm = (float)click * (1.0f / {steps}.0f);\n"
                f"{hz_line}\n"
                f"    int32_t inc_q31 = (int32_t)(hz * 97391.548f);\n"
                f"    if (inc_q31 < 0) inc_q31 = 0;\n"
                f"    sh_smooth_i32(ctx, &icoeff[slot], inc_q31, 0x003deb7d);\n"
                f"}}\n"
            )
    edit_c_section = ("\n" + "\n".join(edit_c_blocks)) if edit_c_blocks else ""

    extra_helpers_section = (
        f"\n/* Effect-local C helpers (from helpers.h) */\n{extra_helpers_c.rstrip()}\n"
        if extra_helpers_c.strip()
        else ""
    )
    extra_state_field = "\n    sh_extra_state_t extra;" if extra_state_words > 0 else ""

    kernel_c = f"""/* Auto-generated by tools/faust2zd2.py from FAUST DSP specification.
 * Effect: {meta.name} ({meta.filename}.ZD2, ID 0x{meta.effect_id})
 * Target: Zoom MS Plus (TI TMS320C674x bare-metal DSP, 44.1 kHz, 0 CALL, 0 B14)
 * Persistent state: {total_words} words ({total_words * 4} B allocated inside state_bytes={state_bytes})
 */

#include <stdint.h>
#include "sh_params.h"
#ifndef SH_SAMPLE_RATE
#define SH_SAMPLE_RATE 44100.0f
#endif

typedef float FAUSTFLOAT;
{delay_defines}
{C674X_FAUST_HEADER}{extra_helpers_section}

/* Persistent FAUST DSP state mapped directly onto instance[2] (zero stack copy!) */
typedef struct {{
{chr(10).join(f"    {ctype} {vname}" + (f"[{_persisted_words(vname, alen)}];" if _persisted_words(vname, alen) > 1 else ";") for ctype, vname, alen in all_state_vars)}{extra_state_field}
}} faust_zd2_state_t;
typedef char _sh_zd2_state_fit[(sizeof(faust_zd2_state_t) <= 188u) ? 1 : -1];
{edit_c_section}
void SH_AUDIO_FN(void **instance, void **ctx)
{{
    int i0;
    if (!instance || !ctx) return;
    float * restrict eff = (float * restrict)ctx[1];
    if (!eff) return;

    const float * restrict coef = (const float * restrict)instance[1];
{icoef_decl}    faust_zd2_state_t * restrict pstate = (faust_zd2_state_t * restrict)instance[2];

    /* ---- 1. Mandatory fail-closed guard prologue (SAFETY.md) ----------- */
    unsigned ok = (coef != 0 && pstate != 0) ? 1u : 0u;
#ifdef SH_STATE_GUARD
    if (ok && ((const uint32_t *)pstate)[SH_STATE_GUARD_WORD] != SH_STATE_GUARD)
        ok = 0u;
#endif
    float fade = 0.0f;
{fsw_decl}{chr(10).join(raw_decls)}
    if (ok) {{
        fade = coef[SH_COEFF_BYPASS];
{fsw_load}{chr(10).join(raw_loads)}
{chr(10).join("    " + line for line in coef_check_lines)}
    }}
{chr(10).join(sdram_guard_lines)}

    if (!ok) {{
        for (i0 = 0; i0 < SH_FRAMES; i0++) {{
            eff[i0]                  = 0.0f;
            eff[i0 + SH_CH_B_OFFSET] = 0.0f;
        }}
        return;
    }}

    /* ---- 2. Unpack persistent state to registers & scrub NaN / Inf ----- */
{chr(10).join(unpack_lines)}
{chr(10).join(scrub_lines)}
{chr(10).join(sdram_ptr_lines)}

    /* ---- 3. Map normalized Zoom coefficients [0..1] to FAUST sliders --- */
{chr(10).join(slider_map_lines)}

    /* ---- 4. Block-rate parameter smoothing & control setup ------------- */
{chr(10).join(smoo_lines)}
    {pre_loop_clean}

{lfo_loop1_c}

{loop_section_c}

    /* ---- 6. Commit register state back to instance[2] ------------------ */
{chr(10).join(commit_lines)}
}}
"""
    return kernel_c, state_bytes, params


def build_manifest_dict(
    meta: FaustMeta,
    params: List[FaustParam],
    kernel_filename: str,
    state_bytes: int,
) -> dict:
    """Create the `manifest.json` structure for `tools/zd2_make_effect.py`."""
    manifest_params = []
    for p in params:
        if p.time_sync:
            ts = p.time_sync
            steps = (int(ts["max_ms"]) - int(ts["min_ms"])) + len(ts["notes"])
            default_click = max(0, min(steps, int(round(p.init))))
        elif p.lfo_sync:
            ls = p.lfo_sync
            min_dhz = int(ls["min_dhz"])
            max_dhz = int(ls["max_dhz"])
            step_dhz = int(ls.get("step_dhz", 1))
            hz_max_click = (max_dhz - min_dhz) // step_dhz
            steps = hz_max_click + len(ls["notes"])
            init_dhz = int(round(p.init * 10.0))
            if min_dhz <= init_dhz <= max_dhz:
                default_click = (init_dhz - min_dhz) // step_dhz
            else:
                default_click = max(0, min(steps, int(round(p.init))))
        else:
            if p.is_stock_vol and not p.values:
                steps = 100
            else:
                steps = int(round((p.max_val - p.min_val) / p.step)) if p.step > 0 else 100
                if steps < 1 or steps > 255:
                    steps = 100
            if p.scale == "log" and p.min_val > 0.0 and p.max_val > p.min_val and p.init >= p.min_val:
                norm_init = math.log(p.init / p.min_val) / math.log(p.max_val / p.min_val)
            elif p.scale == "exp" and p.max_val > p.min_val and p.init >= p.min_val:
                norm_init = math.sqrt((p.init - p.min_val) / (p.max_val - p.min_val))
            else:
                norm_init = (p.init - p.min_val) / (p.max_val - p.min_val) if p.max_val > p.min_val else 0.0
            default_click = int(round(norm_init * steps))
            default_click = max(0, min(steps, default_click))

        unit_str = f" {p.unit}" if p.unit else ""
        desc = p.explanation or (
            f"{p.label}: {p.min_val:g}..{p.max_val:g}{unit_str} (default {p.init:g}{unit_str})."
        )
        if p.values:
            entry = {
                "name": p.label[:12],
                "values": p.values,
                "default": max(0, min(len(p.values) - 1, default_click)),
                "explanation": desc,
            }
        else:
            entry = {
                "name": p.label[:12],
                "max": steps,
                "default": default_click,
                "explanation": desc,
            }
            if p.is_stock_vol:
                entry["curve"] = "stock_vol"
            if p.time_sync:
                if meta.reads_bpm:
                    entry["bpm_sync"] = True
                entry["time_sync"] = p.time_sync
            if p.lfo_sync:
                entry["bpm_sync"] = True
                entry["lfo_sync"] = p.lfo_sync
            elif p.is_q31_lfo_rate:
                entry["q31_default"] = int(round(p.init * 97391.548)) & 0xFFFFFFFF
        manifest_params.append(entry)

    if meta.footswitch is not None:
        manifest_params.append(
            {
                "name": "ON/OFF",
                "values": ["LATCH", "UNLATCH"],
                "default": meta.footswitch_default,
                "footswitch_toggle": True,
                "trailing": True,
                "explanation": "LATCH: normal toggle. UNLATCH: momentary while held.",
            }
        )

    m = {
        "name": meta.name,
        "filename": meta.filename,
        "id": meta.effect_id,
        "version": meta.version,
        "display": meta.display,
        "badge": meta.badge,
        "description": meta.description,
        "dspload": meta.dspload,
        "kernel": kernel_filename,
        "kernel_section": "text",
        "allow_stack": True,
        "opt_for_space": None,
        "state_bytes": state_bytes,
        "scaffold": "cleanroom",
        "params": manifest_params,
    }
    if meta.footswitch is not None:
        m["footswitch"] = meta.footswitch
    if meta.author:
        m["author"] = meta.author
    if meta.credits:
        m["credits"] = meta.credits
    return m
