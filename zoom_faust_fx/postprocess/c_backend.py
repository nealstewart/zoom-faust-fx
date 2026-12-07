"""
zoom_faust_fx/postprocess/c_backend.py — Mode 1: Parse external `faust -lang c` output
into a bare-metal C674x Zoom MS Plus kernel using `tree-sitter-c` AST/CST queries.
"""

from __future__ import annotations

import math
import re
from typing import List, Optional, Tuple

from tree_sitter import Node

from .c_ast import (
    Edit,
    apply_edits,
    dsp_field_access,
    find_nodes,
    node_text,
    normalize_c_type,
    parse_c,
    strip_leading_cast,
    unwrap_parens,
)
from .emitter import _emit_c674x_kernel_from_parts
from .models import FaustMeta, FaustParam, LfoSpec

_FAUST_WRAP_OPS = {
    "faust_wrap_add": "+",
    "faust_wrap_sub": "-",
    "faust_wrap_mul": "*",
}

_LFO_KINDS = frozenset(
    {
        "sawpos_phase",
        "sawpos",
        "saw",
        "trianglepos",
        "triangle",
        "squarewavepos",
        "squarewave",
        "oscp",
        "osccos",
        "osc",
        "sh",
    }
)

_LFO_SHAPE_MAP = {
    "sawpos_phase": "sawpos",
    "sawpos": "sawpos",
    "saw": "saw",
    "trianglepos": "trianglepos",
    "triangle": "triangle",
    "squarewavepos": "squarewavepos",
    "squarewave": "squarewave",
    "oscp": "sin",
    "osccos": "cos",
    "osc": "sin",
    "sh": "sh",
}

_SIG_HELPER_RE = re.compile(r"\b(?:mydspSIG\d+|(?:new|delete|instanceInit|fill)mydspSIG\d+)\b")
_SLIDER_VAR_RE = re.compile(r"^f(Hslider|Vslider|Entry|Button|Checkbox)\d+$")
_SLOW_SLIDER_VAR_RE = re.compile(r"^f(Hslider|Vslider|Entry)\d+$")
_IO_PTR_RE = re.compile(r"^(?:input|output)\d+$")


def _parse_c_float(node: Node, src_bytes: bytes) -> float:
    inner = strip_leading_cast(node)
    cleaned = node_text(inner, src_bytes).rstrip("fF").strip()
    cleaned = re.sub(r"^\(\s*FAUSTFLOAT\s*\)\s*", "", cleaned)
    return float(cleaned)


def _func_name_from_def(fn_def: Node, src_bytes: bytes) -> Optional[str]:
    decl = fn_def.child_by_field_name("declarator")
    while decl is not None:
        if decl.type == "identifier":
            return node_text(decl, src_bytes)
        inner = decl.child_by_field_name("declarator")
        if inner is None:
            break
        decl = inner
    return None


def _parse_stmt_block(code: str) -> Tuple[bytes, Node, int, int]:
    """
    Wrap `code` in a dummy C function `void _sh_blk(void) {\n<code>\n}` so
    `tree-sitter-c` parses arbitrary statement sequences cleanly.
    Returns `(src_bytes, compound_statement_node, inner_start_byte, inner_end_byte)`.
    """
    prefix = "void _sh_blk(void) {\n"
    suffix = "\n}"
    wrapped = prefix + code + suffix
    src_bytes, tree = parse_c(wrapped)
    fn = tree.root_node.children[0]
    body = fn.child_by_field_name("body")
    assert body is not None
    return src_bytes, body, len(prefix.encode("utf-8")), len(src_bytes) - len(suffix.encode("utf-8"))


def _unwrap_faust_int_ops_ast(code: str) -> str:
    """Bottom-up AST rewrite of `faust_wrap_{add,sub,mul}(a, b)` -> `((a) op (b))`."""
    if "faust_wrap_" not in code:
        return code
    cur = code
    for _ in range(64):
        src_bytes, body, inner_start, inner_end = _parse_stmt_block(cur)
        calls = find_nodes(body, "call_expression")
        edits: list[Edit] = []
        for call in calls:
            fn_node = call.child_by_field_name("function")
            if fn_node is None:
                continue
            fn_name = node_text(fn_node, src_bytes)
            op = _FAUST_WRAP_OPS.get(fn_name)
            if op is None:
                continue
            args_node = call.child_by_field_name("arguments")
            if args_node is None:
                continue
            # Only rewrite leaf calls in this pass so nested calls rewrite bottom-up
            has_nested = any(
                c != call
                and c.child_by_field_name("function") is not None
                and node_text(c.child_by_field_name("function"), src_bytes) in _FAUST_WRAP_OPS  # type: ignore[arg-type]
                for c in find_nodes(args_node, "call_expression")
            )
            if has_nested:
                continue
            named_args = [c for c in args_node.children if c.is_named]
            if len(named_args) != 2:
                continue
            lhs = node_text(named_args[0], src_bytes).strip()
            rhs = node_text(named_args[1], src_bytes).strip()
            edits.append(Edit(call.start_byte, call.end_byte, f"(({lhs}) {op} ({rhs}))"))
        if not edits:
            break
        updated = apply_edits(src_bytes, edits)
        # Strip the dummy function wrapper
        first_nl = updated.find("\n")
        last_nl = updated.rfind("\n}")
        cur = updated[first_nl + 1 : last_nl]
    return cur


def _unroll_shift_loops_ast(loop_inner: str) -> str:
    """
    Match canonical Faust 4+-tap countdown shift loops:
      for (j0 = N; j0 > 0; j0 = j0 - 1) { dsp->X[j0] = dsp->X[j0 - 1]; }
    (including optional C99 `{ int j0; for (...) { ... } }` wrapper) and unroll them.
    """
    if "for" not in loop_inner:
        return loop_inner
    src_bytes, body, _, _ = _parse_stmt_block(loop_inner)
    edits: list[Edit] = []

    for for_node in find_nodes(body, "for_statement"):
        init = for_node.child_by_field_name("initializer")
        cond = for_node.child_by_field_name("condition")
        upd = for_node.child_by_field_name("update")
        fbody = for_node.child_by_field_name("body")
        if init is None or cond is None or upd is None or fbody is None:
            continue

        # 1. Initializer: `j0 = N` or `int j0 = N;`
        jvar: Optional[str] = None
        n_val: Optional[int] = None
        if init.type == "assignment_expression":
            lhs = init.child_by_field_name("left")
            rhs = init.child_by_field_name("right")
            if lhs is not None and rhs is not None and lhs.type == "identifier":
                rhs_u = unwrap_parens(rhs)
                if rhs_u.type == "number_literal" and node_text(rhs_u, src_bytes).isdigit():
                    jvar = node_text(lhs, src_bytes)
                    n_val = int(node_text(rhs_u, src_bytes))
        elif init.type == "declaration":
            for ch in init.children:
                if ch.type == "init_declarator":
                    decl = ch.child_by_field_name("declarator")
                    val = ch.child_by_field_name("value")
                    if decl is not None and val is not None and decl.type == "identifier":
                        val_u = unwrap_parens(val)
                        if val_u.type == "number_literal" and node_text(val_u, src_bytes).isdigit():
                            jvar = node_text(decl, src_bytes)
                            n_val = int(node_text(val_u, src_bytes))
        if jvar is None or n_val is None:
            continue

        # 2. Condition: `j0 > 0`
        cond_u = unwrap_parens(cond)
        if cond_u.type != "binary_expression":
            continue
        c_left = cond_u.child_by_field_name("left")
        c_right = cond_u.child_by_field_name("right")
        c_op = cond_u.child_by_field_name("operator")
        if (
            c_left is None
            or c_right is None
            or c_op is None
            or node_text(c_op, src_bytes) != ">"
            or node_text(unwrap_parens(c_left), src_bytes) != jvar
            or node_text(unwrap_parens(c_right), src_bytes) != "0"
        ):
            continue

        # 3. Update: `j0 = j0 - 1`, `j0 = ((j0) - (1))`, `j0--`, `--j0`
        upd_u = unwrap_parens(upd)
        upd_ok = False
        if upd_u.type == "update_expression":
            arg = upd_u.child_by_field_name("argument")
            if arg is not None and node_text(arg, src_bytes) == jvar and "--" in node_text(upd_u, src_bytes):
                upd_ok = True
        elif upd_u.type == "assignment_expression":
            u_lhs = upd_u.child_by_field_name("left")
            u_rhs = upd_u.child_by_field_name("right")
            if u_lhs is not None and u_rhs is not None and node_text(u_lhs, src_bytes) == jvar:
                u_rhs_u = unwrap_parens(u_rhs)
                if u_rhs_u.type == "binary_expression":
                    ul = u_rhs_u.child_by_field_name("left")
                    ur = u_rhs_u.child_by_field_name("right")
                    uop = u_rhs_u.child_by_field_name("operator")
                    if (
                        ul is not None
                        and ur is not None
                        and uop is not None
                        and node_text(uop, src_bytes) == "-"
                        and node_text(unwrap_parens(ul), src_bytes) == jvar
                        and node_text(unwrap_parens(ur), src_bytes) == "1"
                    ):
                        upd_ok = True
        if not upd_ok:
            continue

        # 4. Body: single assignment `dsp->X[j0] = dsp->X[j0 - 1];`
        stmts = [c for c in fbody.children if c.is_named] if fbody.type == "compound_statement" else [fbody]
        if len(stmts) != 1 or stmts[0].type != "expression_statement":
            continue
        expr = next((c for c in stmts[0].children if c.is_named), None)
        if expr is None or expr.type != "assignment_expression":
            continue
        b_lhs = expr.child_by_field_name("left")
        b_rhs = expr.child_by_field_name("right")
        if b_lhs is None or b_rhs is None:
            continue
        acc_l = dsp_field_access(unwrap_parens(b_lhs), src_bytes)
        acc_r = dsp_field_access(unwrap_parens(b_rhs), src_bytes)
        if acc_l is None or acc_r is None:
            continue
        arr_l, idx_l = acc_l
        arr_r, idx_r = acc_r
        if arr_l != arr_r or idx_l is None or idx_r is None:
            continue
        if node_text(unwrap_parens(idx_l), src_bytes) != jvar:
            continue
        idx_r_u = unwrap_parens(idx_r)
        if idx_r_u.type != "binary_expression":
            continue
        rl = idx_r_u.child_by_field_name("left")
        rr = idx_r_u.child_by_field_name("right")
        rop = idx_r_u.child_by_field_name("operator")
        if (
            rl is None
            or rr is None
            or rop is None
            or node_text(rop, src_bytes) != "-"
            or node_text(unwrap_parens(rl), src_bytes) != jvar
            or node_text(unwrap_parens(rr), src_bytes) != "1"
        ):
            continue

        # If enclosed in `{ int j0; for (...) { ... } }`, replace the enclosing block
        target_node = for_node
        parent = for_node.parent
        if parent is not None and parent.type == "compound_statement" and parent != body:
            p_stmts = [c for c in parent.children if c.is_named and c.type != "comment"]
            if len(p_stmts) == 2 and p_stmts[0].type == "declaration" and p_stmts[1] == for_node:
                target_node = parent

        unrolled = " ".join(f"dsp->{arr_l}[{k}] = dsp->{arr_l}[{k - 1}];" for k in range(n_val, 0, -1))
        edits.append(Edit(target_node.start_byte, target_node.end_byte, unrolled))

    if not edits:
        return loop_inner
    updated = apply_edits(src_bytes, edits)
    first_nl = updated.find("\n")
    last_nl = updated.rfind("\n}")
    return updated[first_nl + 1 : last_nl]


def convert_faust_c_to_zd2_kernel(
    faust_c_source: str,
    meta: FaustMeta,
    dsp_params: List[FaustParam],
    extra_helpers_c: str = "",
) -> Tuple[str, int, List[FaustParam]]:
    """
    Takes the C source produced by `faust -lang c` and transforms it into a
    self-contained, 0-CALL, 0-B14, NaN-scrubbed Zoom MS Plus C674x kernel.
    """
    src_bytes, tree = parse_c(faust_c_source)
    root = tree.root_node

    # 1. Parse `typedef struct { ... } mydsp;`
    struct_spec: Optional[Node] = None
    fallback_spec: Optional[Node] = None
    for tdef in find_nodes(root, "type_definition"):
        spec = tdef.child_by_field_name("type")
        decl = tdef.child_by_field_name("declarator")
        if spec is None or spec.type != "struct_specifier":
            continue
        if fallback_spec is None:
            fallback_spec = spec
        if decl is not None and node_text(decl, src_bytes) == "mydsp":
            struct_spec = spec
            break
    if struct_spec is None:
        struct_spec = fallback_spec
    if struct_spec is None:
        raise ValueError("Could not find FAUST DSP struct (`typedef struct { ... } mydsp;`) in C file.")

    field_list = struct_spec.child_by_field_name("body")
    if field_list is None:
        raise ValueError("Could not find FAUST DSP struct (`typedef struct { ... } mydsp;`) in C file.")

    state_vars: List[Tuple[str, str, int]] = []
    sdram_arrays: List[Tuple[str, str, int]] = []
    slider_vars: List[str] = []

    for fdecl in field_list.children:
        if fdecl.type != "field_declaration":
            continue
        type_node = fdecl.child_by_field_name("type")
        if type_node is None:
            continue
        ctype = normalize_c_type(node_text(type_node, src_bytes))
        if ctype not in ("float", "int", "uint32_t"):
            continue
        for child in fdecl.children:
            if not child.is_named or child == type_node:
                continue
            if child.type == "array_declarator":
                d = child.child_by_field_name("declarator")
                sz = child.child_by_field_name("size")
                if d is not None and sz is not None and d.type == "field_identifier":
                    sz_txt = node_text(sz, src_bytes).strip()
                    if sz_txt.isdigit():
                        vname = node_text(d, src_bytes)
                        alen = int(sz_txt)
                        if alen >= 16:
                            sdram_arrays.append((ctype, vname, alen))
                        else:
                            state_vars.append((ctype, vname, alen))
            elif child.type == "field_identifier":
                vname = node_text(child, src_bytes)
                if vname == "fSampleRate":
                    continue
                if _SLIDER_VAR_RE.match(vname):
                    slider_vars.append(vname)
                else:
                    state_vars.append((ctype, vname, 1))

    # 2. Extract UI controls from `buildUserInterface*` (or whole translation unit)
    ui_fn: Optional[Node] = None
    const_fn: Optional[Node] = None
    comp_fn: Optional[Node] = None
    for fn_def in find_nodes(root, "function_definition"):
        fname = _func_name_from_def(fn_def, src_bytes)
        if not fname:
            continue
        if fname.startswith("buildUserInterface") and ui_fn is None:
            ui_fn = fn_def
        elif fname.startswith("instanceConstants") and const_fn is None:
            const_fn = fn_def
        elif fname.startswith("compute") and comp_fn is None:
            comp_fn = fn_def

    c_params_with_pos: list[tuple[int, FaustParam]] = []
    bpm_var_name: str | None = None
    fsw_active_var_name: str | None = None
    is_unlatch_var_name: str | None = None

    ui_search_root = ui_fn if ui_fn is not None else root
    for call in find_nodes(ui_search_root, "call_expression"):
        fn_node = call.child_by_field_name("function")
        args_node = call.child_by_field_name("arguments")
        if fn_node is None or args_node is None:
            continue
        if fn_node.type == "field_expression":
            fld = fn_node.child_by_field_name("field")
            method_name = node_text(fld, src_bytes) if fld is not None else ""
        else:
            method_name = node_text(fn_node, src_bytes)

        named_args = [c for c in args_node.children if c.is_named]
        if method_name in ("addHorizontalSlider", "addVerticalSlider", "addNumEntry") and len(named_args) == 7:
            lbl_node = named_args[1]
            var_node = named_args[2]
            if lbl_node.type != "string_literal":
                continue
            label = node_text(lbl_node, src_bytes)[1:-1].strip()
            # &dsp->var
            if var_node.type != "pointer_expression":
                continue
            inner_var = var_node.child_by_field_name("argument")
            acc = dsp_field_access(inner_var, src_bytes) if inner_var is not None else None
            if acc is None or acc[1] is not None:
                continue
            vname = acc[0]

            if label == "__zm_bpm__":
                bpm_var_name = vname
                meta.reads_bpm = True
                continue
            if label == "__zm_fsw_active__":
                fsw_active_var_name = vname
                continue
            if label == "__zm_is_unlatch__":
                is_unlatch_var_name = vname
                continue

            init_v = _parse_c_float(named_args[3], src_bytes)
            min_v = _parse_c_float(named_args[4], src_bytes)
            max_v = _parse_c_float(named_args[5], src_bytes)
            step_v = _parse_c_float(named_args[6], src_bytes)
            matched = next((p for p in dsp_params if p.label == label[:12]), None)
            c_params_with_pos.append(
                (
                    call.start_byte,
                    FaustParam(
                        label=label[:12],
                        var_name=vname,
                        init=init_v,
                        min_val=min_v,
                        max_val=max_v,
                        step=step_v,
                        curve=matched.curve if matched else None,
                        explanation=matched.explanation if matched else None,
                        unit=matched.unit if matched else "",
                        values=matched.values if matched else None,
                        time_sync=matched.time_sync if matched else None,
                        lfo_sync=matched.lfo_sync if matched else None,
                        is_q31_lfo_rate=matched.is_q31_lfo_rate if matched else False,
                        order=matched.order if matched else len(c_params_with_pos),
                    ),
                )
            )
        elif method_name in ("addButton", "addCheckButton") and len(named_args) == 3:
            lbl_node = named_args[1]
            var_node = named_args[2]
            if lbl_node.type != "string_literal":
                continue
            label = node_text(lbl_node, src_bytes)[1:-1].strip()
            if var_node.type != "pointer_expression":
                continue
            inner_var = var_node.child_by_field_name("argument")
            acc = dsp_field_access(inner_var, src_bytes) if inner_var is not None else None
            if acc is None or acc[1] is not None:
                continue
            vname = acc[0]
            matched = next((p for p in dsp_params if p.label == label[:12]), None)
            c_params_with_pos.append(
                (
                    call.start_byte,
                    FaustParam(
                        label=label[:12],
                        var_name=vname,
                        init=0.0,
                        min_val=0.0,
                        max_val=1.0,
                        step=1.0,
                        curve=matched.curve if matched else None,
                        explanation=matched.explanation if matched else None,
                        unit=matched.unit if matched else "",
                        values=matched.values if matched else None,
                        time_sync=matched.time_sync if matched else None,
                        lfo_sync=matched.lfo_sync if matched else None,
                        is_q31_lfo_rate=matched.is_q31_lfo_rate if matched else False,
                        order=matched.order if matched else len(c_params_with_pos),
                    ),
                )
            )

    c_params = [p for _, p in sorted(c_params_with_pos, key=lambda item: item[0])]
    if c_params:
        c_params.sort(key=lambda p: p.order)
        params = c_params
    else:
        params = dsp_params

    # 3. Split `computemydsp` into `pre_loop` and `loop_inner`
    if comp_fn is None:
        raise ValueError("Could not find `computemydsp` function in FAUST C output.")
    comp_body = comp_fn.child_by_field_name("body")
    if comp_body is None:
        raise ValueError("Could not find `computemydsp` function in FAUST C output.")

    primary_for: Optional[Node] = None
    for fnode in find_nodes(comp_body, "for_statement"):
        cond = fnode.child_by_field_name("condition")
        if cond is None:
            continue
        cond_u = unwrap_parens(cond)
        if cond_u.type == "binary_expression":
            cl = cond_u.child_by_field_name("left")
            cr = cond_u.child_by_field_name("right")
            cop = cond_u.child_by_field_name("operator")
            if (
                cl is not None
                and cr is not None
                and cop is not None
                and node_text(cop, src_bytes) == "<"
                and node_text(unwrap_parens(cl), src_bytes) == "i0"
                and node_text(unwrap_parens(cr), src_bytes) == "count"
            ):
                primary_for = fnode
                break

    if primary_for is None:
        raise ValueError("Could not locate `for (int i0 = 0; i0 < count; ...)` inside computemydsp.")

    loop_body_node = primary_for.child_by_field_name("body")
    if loop_body_node is None:
        raise ValueError("Could not locate `for (int i0 = 0; i0 < count; ...)` inside computemydsp.")
    if loop_body_node.type == "compound_statement":
        loop_inner = src_bytes[loop_body_node.start_byte + 1 : loop_body_node.end_byte - 1].decode("utf-8").strip()
    else:
        loop_inner = node_text(loop_body_node, src_bytes).strip()

    # Determine where the loop (or its `{ int i0; for ... }` C99 wrapper) begins inside `comp_body`
    loop_top_node = primary_for
    if primary_for.parent is not None and primary_for.parent != comp_body and primary_for.parent.type == "compound_statement":
        p_stmts = [c for c in primary_for.parent.children if c.is_named and c.type != "comment"]
        if len(p_stmts) == 2 and p_stmts[0].type == "declaration" and p_stmts[1] == primary_for:
            loop_top_node = primary_for.parent

    pre_loop_chunks: list[str] = []
    for child in comp_body.children:
        if not child.is_named or child.type == "comment":
            continue
        if child.start_byte >= loop_top_node.start_byte:
            break
        # Skip `FAUSTFLOAT* input0 = inputs[0];` / `FAUSTFLOAT* output0 = outputs[0];`
        if child.type == "declaration":
            skip_io = False
            for sub in child.children:
                if sub.type == "init_declarator":
                    d = sub.child_by_field_name("declarator")
                    while d is not None and d.type == "pointer_declarator":
                        d = d.child_by_field_name("declarator")
                    if d is not None and _IO_PTR_RE.match(node_text(d, src_bytes)):
                        skip_io = True
                        break
            if skip_io:
                continue
        pre_loop_chunks.append(node_text(child, src_bytes))
    pre_loop = "\n".join(pre_loop_chunks).strip()

    pre_loop = _unwrap_faust_int_ops_ast(pre_loop)
    loop_inner = _unwrap_faust_int_ops_ast(loop_inner)
    loop_inner = _unroll_shift_loops_ast(loop_inner)

    # 4. Extract sample-rate constant initialization from `instanceConstants*`
    init_const_lines: List[str] = []
    if const_fn is not None:
        const_body = const_fn.child_by_field_name("body")
        if const_body is not None:
            for stmt in const_body.children:
                if not stmt.is_named or stmt.type == "comment":
                    continue
                stmt_txt = node_text(stmt, src_bytes).strip()
                if not stmt_txt or _SIG_HELPER_RE.search(stmt_txt):
                    continue
                # Skip `dsp->fSampleRate = ...;`
                if stmt.type == "expression_statement":
                    expr = next((c for c in stmt.children if c.is_named), None)
                    if expr is not None and expr.type == "assignment_expression":
                        lhs = expr.child_by_field_name("left")
                        if lhs is not None:
                            acc = dsp_field_access(unwrap_parens(lhs), src_bytes)
                            if acc is not None and acc[0] == "fSampleRate" and acc[1] is None:
                                continue
                # Replace `dsp->fSampleRate` and `sample_rate` with `SH_SAMPLE_RATE`
                sr_edits: list[Edit] = []
                for sub in find_nodes(stmt, ("field_expression", "identifier")):
                    if sub.type == "field_expression":
                        acc = dsp_field_access(sub, src_bytes)
                        if acc is not None and acc[0] == "fSampleRate" and acc[1] is None:
                            sr_edits.append(Edit(sub.start_byte, sub.end_byte, "SH_SAMPLE_RATE"))
                    elif sub.type == "identifier" and node_text(sub, src_bytes) == "sample_rate":
                        sr_edits.append(Edit(sub.start_byte, sub.end_byte, "SH_SAMPLE_RATE"))
                if sr_edits:
                    # Shift byte offsets relative to `stmt.start_byte`
                    stmt_bytes = src_bytes[stmt.start_byte : stmt.end_byte]
                    rel_edits = [
                        Edit(e.start_byte - stmt.start_byte, e.end_byte - stmt.start_byte, e.replacement)
                        for e in sr_edits
                    ]
                    stmt_txt = apply_edits(stmt_bytes, rel_edits).strip()
                init_const_lines.append(stmt_txt)

    # 5. Extract `__sh_lfo_*` foreign-function markers via AST `call_expression` nodes
    slow_to_slider: dict[str, str] = {}
    if pre_loop:
        pre_bytes, pre_body, _, _ = _parse_stmt_block(pre_loop)
        for decl in find_nodes(pre_body, "declaration"):
            for ch in decl.children:
                if ch.type != "init_declarator":
                    continue
                d = ch.child_by_field_name("declarator")
                v = ch.child_by_field_name("value")
                if d is None or v is None or d.type != "identifier":
                    continue
                d_name = node_text(d, pre_bytes)
                if not d_name.startswith("fSlow"):
                    continue
                acc = dsp_field_access(strip_leading_cast(v), pre_bytes)
                if acc is not None and acc[1] is None and _SLOW_SLIDER_VAR_RE.match(acc[0]):
                    slow_to_slider[d_name] = acc[0]

    lfo_specs: List[LfoSpec] = []
    lfo_groups: dict[tuple[int | None, str | None], int] = {}

    if "__sh_lfo_" in loop_inner:
        loop_bytes, loop_ast, _, _ = _parse_stmt_block(loop_inner)
        lfo_edits: list[Edit] = []

        # Collect inner-loop Faust CSE temporaries (`fTempN` / `iTempN`) so hoisted
        # Q31 LFO rate/phase expressions never reference out-of-scope loop locals.
        loop_temps: dict[str, str] = {}
        for decl in find_nodes(loop_ast, "declaration"):
            for ch in decl.children:
                if ch.type != "init_declarator":
                    continue
                d = ch.child_by_field_name("declarator")
                v = ch.child_by_field_name("value")
                if d is None or v is None or d.type != "identifier":
                    continue
                d_name = node_text(d, loop_bytes)
                if not re.match(r"^[fi]Temp\d+$", d_name):
                    continue
                v_txt = node_text(v, loop_bytes).strip()
                if re.search(r"\b(input\d+|in\d+|__sh_lfo_)\b", v_txt):
                    continue
                loop_temps[d_name] = v_txt

        def _inline_loop_temps(expr: str) -> str:
            cur = expr
            for _ in range(8):
                nxt = re.sub(
                    r"\b([fi]Temp\d+)\b",
                    lambda m: f"({loop_temps[m.group(1)]})" if m.group(1) in loop_temps else m.group(0),
                    cur,
                )
                if nxt == cur:
                    break
                cur = nxt
            m_bad = re.search(r"\b([fi]Temp\d+|input\d+|in0|in1)\b", cur)
            if m_bad:
                raise ValueError(
                    f"Hoisted Q31 LFO (zm_osc / zm_lf_*) rate/phase expression cannot depend directly "
                    f"on audio-rate signal '{m_bad.group(1)}'. Drive LFO modulation from a slider or "
                    f"an envelope follower (e.g., an.amp_follower_ud) instead."
                )
            return cur

        for call in find_nodes(loop_ast, "call_expression"):
            fn_node = call.child_by_field_name("function")
            args_node = call.child_by_field_name("arguments")
            if fn_node is None or args_node is None or fn_node.type != "identifier":
                continue
            fn_name = node_text(fn_node, loop_bytes)
            if not fn_name.startswith("__sh_lfo_"):
                continue
            kind = fn_name[len("__sh_lfo_") :]
            if kind not in _LFO_KINDS:
                continue

            raw_arg_nodes = [c for c in args_node.children if c.is_named]
            if raw_arg_nodes:
                freq_node = strip_leading_cast(raw_arg_nodes[0])
                cleaned = node_text(freq_node, loop_bytes).strip()
            else:
                cleaned = "1.0f"
            cleaned = _inline_loop_temps(cleaned)
            cleaned = slow_to_slider.get(cleaned, cleaned)

            rate_param_idx = None
            rate_expr = cleaned
            for idx, p in enumerate(params):
                if cleaned in (p.var_name, f"dsp->{p.var_name}"):
                    rate_param_idx = idx
                    rate_expr = None
                    p.is_q31_lfo_rate = True
                    break

            shape = _LFO_SHAPE_MAP[kind]
            phase_offset_u32 = 0
            phase_expr = None
            phase_is_radians = kind == "oscp"
            if kind in ("sawpos_phase", "oscp") and len(raw_arg_nodes) >= 3:
                p_node = strip_leading_cast(raw_arg_nodes[1])
                p_raw = node_text(p_node, loop_bytes).rstrip("fF ").strip()
                try:
                    pv = float(p_raw)
                    if phase_is_radians:
                        phase_offset_u32 = int(round((pv / (2.0 * math.pi)) * 4294967296.0)) & 0xFFFFFFFF
                    else:
                        phase_offset_u32 = int(round(pv * 4294967296.0)) & 0xFFFFFFFF
                except ValueError:
                    phase_expr = _inline_loop_temps(node_text(raw_arg_nodes[1], loop_bytes).strip())

            gkey = (rate_param_idx, rate_expr)
            if gkey in lfo_groups:
                gid = lfo_groups[gkey]
            else:
                gid = len(lfo_groups)
                lfo_groups[gkey] = gid

            lid = len(lfo_specs)
            buf_name = f"sh_lfo_{lid}"
            lfo_specs.append(
                LfoSpec(
                    lfo_id=lid,
                    phase_group_id=gid,
                    shape=shape,
                    buf_name=buf_name,
                    rate_param_idx=rate_param_idx,
                    rate_expr=rate_expr,
                    phase_offset_u32=phase_offset_u32,
                    phase_expr=phase_expr,
                    phase_is_radians=phase_is_radians,
                )
            )
            lfo_edits.append(Edit(call.start_byte, call.end_byte, f"{buf_name}[i0]"))

        if lfo_edits:
            updated = apply_edits(loop_bytes, lfo_edits)
            first_nl = updated.find("\n")
            last_nl = updated.rfind("\n}")
            loop_inner = updated[first_nl + 1 : last_nl]

    return _emit_c674x_kernel_from_parts(
        meta,
        params,
        state_vars,
        [],
        pre_loop,
        loop_inner,
        sdram_arrays=sdram_arrays,
        init_const_lines=init_const_lines,
        bpm_var_name=bpm_var_name,
        fsw_active_var_name=fsw_active_var_name,
        is_unlatch_var_name=is_unlatch_var_name,
        lfo_specs=lfo_specs,
        extra_helpers_c=extra_helpers_c,
    )
