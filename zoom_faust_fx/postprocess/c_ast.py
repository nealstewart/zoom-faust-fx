"""
zoom_faust_fx/postprocess/c_ast.py — tree-sitter-c AST/CST utilities, span-based
multi-edit applicator, lightweight C type tracker, and def-use liveness analyzer.
"""

from __future__ import annotations

from dataclasses import dataclass
from typing import Iterable, Iterator, Literal, Optional, Tuple

import tree_sitter_c as tsc
from tree_sitter import Language, Node, Parser, Tree

C_LANGUAGE = Language(tsc.language())
_PARSER = Parser(C_LANGUAGE)


def parse_c(source: str | bytes) -> Tuple[bytes, Tree]:
    """Parse C99 source into UTF-8 bytes and a tree-sitter CST."""
    src_bytes = source.encode("utf-8") if isinstance(source, str) else source
    tree = _PARSER.parse(src_bytes)
    return src_bytes, tree


@dataclass(frozen=True, slots=True)
class Edit:
    """A byte-span replacement on the original C source buffer."""

    start_byte: int
    end_byte: int
    replacement: str


def apply_edits(src_bytes: bytes, edits: Iterable[Edit]) -> str:
    """
    Apply non-overlapping byte-span edits to `src_bytes` and return the decoded string.
    Edits are sorted and applied in reverse byte order so earlier offsets stay valid.
    """
    sorted_edits = sorted(edits, key=lambda e: (e.start_byte, e.end_byte), reverse=True)
    if not sorted_edits:
        return src_bytes.decode("utf-8")

    buf = bytearray(src_bytes)
    prev_start: Optional[int] = None
    for edit in sorted_edits:
        if prev_start is not None and edit.end_byte > prev_start:
            raise ValueError(
                f"Overlapping AST edits: [{edit.start_byte}, {edit.end_byte}) vs [{prev_start}, ...)"
            )
        buf[edit.start_byte : edit.end_byte] = edit.replacement.encode("utf-8")
        prev_start = edit.start_byte
    return bytes(buf).decode("utf-8")


def node_text(node: Node, src_bytes: bytes) -> str:
    """Return the UTF-8 source text of a tree-sitter node."""
    return src_bytes[node.start_byte : node.end_byte].decode("utf-8")


def walk_preorder(node: Node) -> Iterator[Node]:
    """Yield `node` and all descendants in pre-order."""
    stack = [node]
    while stack:
        cur = stack.pop()
        yield cur
        children = cur.children
        for i in range(len(children) - 1, -1, -1):
            stack.append(children[i])


def find_nodes(node: Node, node_types: str | tuple[str, ...]) -> list[Node]:
    """Return all descendant nodes (including `node`) matching `node_types`."""
    if isinstance(node_types, str):
        targets = (node_types,)
    else:
        targets = node_types
    return [n for n in walk_preorder(node) if n.type in targets]


def find_first(node: Node, node_types: str | tuple[str, ...]) -> Optional[Node]:
    """Return the first node in pre-order matching `node_types`, or None."""
    if isinstance(node_types, str):
        targets = (node_types,)
    else:
        targets = node_types
    for n in walk_preorder(node):
        if n.type in targets:
            return n
    return None


def unwrap_parens(node: Node) -> Node:
    """Strip any enclosing `parenthesized_expression` wrappers."""
    cur = node
    while cur.type == "parenthesized_expression":
        named = [c for c in cur.children if c.is_named]
        if len(named) != 1:
            break
        cur = named[0]
    return cur


def strip_leading_cast(node: Node) -> Node:
    """Strip enclosing parentheses and leading C `cast_expression` wrappers."""
    cur = unwrap_parens(node)
    while cur.type == "cast_expression":
        val = cur.child_by_field_name("value")
        if val is None:
            break
        cur = unwrap_parens(val)
    return cur


def dsp_field_access(node: Node, src_bytes: bytes) -> Optional[Tuple[str, Optional[Node]]]:
    """
    If `node` is `dsp-><field>` or `dsp-><field>[<index>]`, return `(field_name, index_node)`.
    Otherwise return None.
    """
    if node.type == "subscript_expression":
        arg = node.child_by_field_name("argument")
        idx = node.child_by_field_name("index")
        if arg is not None and arg.type == "field_expression":
            inner = dsp_field_access(arg, src_bytes)
            if inner is not None and inner[1] is None:
                return (inner[0], idx)
        return None

    if node.type == "field_expression":
        arg = node.child_by_field_name("argument")
        field_node = node.child_by_field_name("field")
        if arg is not None and field_node is not None and arg.type == "identifier":
            if node_text(arg, src_bytes) == "dsp":
                # Verify it's `->` (not `.`)
                op_text = src_bytes[arg.end_byte : field_node.start_byte].decode("utf-8").strip()
                if op_text == "->":
                    return (node_text(field_node, src_bytes), None)
    return None


def normalize_c_type(raw_type: str) -> str:
    """Normalize C type names (`FAUSTFLOAT` -> `float`, collapse whitespace)."""
    t = " ".join(raw_type.split())
    if t == "FAUSTFLOAT":
        return "float"
    if t.startswith("const "):
        t = t[6:].strip()
    if t == "FAUSTFLOAT":
        return "float"
    return t


_FLOAT_RETURNING_FUNCS = frozenset(
    {
        "sinf", "cosf", "tanf", "tanhf", "sinhf", "coshf",
        "asinf", "acosf", "atanf", "atan2f",
        "expf", "exp2f", "logf", "log2f", "log10f",
        "sqrtf", "fabsf", "floorf", "ceilf", "roundf", "fmodf", "powf",
        "fminf", "fmaxf", "copysignf", "truncf",
        "sh_rcp", "sh_rcp_pos", "sh_fdiv", "sh_fabsf", "sh_floorf", "sh_fmodf",
        "sh_sqrtf", "sh_sinf", "sh_cosf", "sh_tanf", "sh_tanhf", "sh_expf",
        "sh_exp2f", "sh_floor_log2f", "sh_exp2_floor_log2f", "sh_logf", "sh_powf",
        "sh_minf", "sh_maxf", "sh_clipf", "sh_ceilf", "sh_roundf", "sh_signf",
        "sh_atanf", "sh_atan2f", "sh_asinf", "sh_acosf", "sh_sinhf", "sh_coshf",
        "sh_log2f", "sh_log10f", "sh_dread_3", "sh_dread_2", "sh_dread_1",
        "sh_dread_1_fast", "sh_dread_i",
    }
)


class CTypeEnv:
    """Lightweight C type environment for expression type inference."""

    def __init__(
        self,
        vars_map: Optional[dict[str, str]] = None,
        fields_map: Optional[dict[str, str]] = None,
    ) -> None:
        self.vars: dict[str, str] = dict(vars_map or {})
        self.fields: dict[str, str] = dict(fields_map or {})

    def copy(self) -> "CTypeEnv":
        return CTypeEnv(self.vars, self.fields)

    def register_declaration(self, decl_node: Node, src_bytes: bytes) -> None:
        """Record local variable types from a `declaration` CST node."""
        type_node = decl_node.child_by_field_name("type")
        if type_node is None:
            return
        base_type = normalize_c_type(node_text(type_node, src_bytes))
        for child in decl_node.children:
            if not child.is_named:
                continue
            if child.type == "init_declarator":
                d = child.child_by_field_name("declarator")
                if d is not None:
                    name = self._extract_declarator_name(d, src_bytes)
                    if name:
                        self.vars[name] = base_type
            elif child.type in ("identifier", "array_declarator", "pointer_declarator"):
                name = self._extract_declarator_name(child, src_bytes)
                if name:
                    self.vars[name] = base_type

    @staticmethod
    def _extract_declarator_name(node: Node, src_bytes: bytes) -> Optional[str]:
        cur = node
        while cur is not None:
            if cur.type in ("identifier", "field_identifier"):
                return node_text(cur, src_bytes)
            inner = cur.child_by_field_name("declarator")
            if inner is None:
                break
            cur = inner
        return None

    def infer_expr_type(self, node: Node, src_bytes: bytes) -> str:
        """
        Infer C type of an expression node:
        returns one of `"double"`, `"float"`, `"uint32_t"`, `"int"`, or `"unknown"`.
        """
        cur = unwrap_parens(node)
        ntype = cur.type

        if ntype == "number_literal":
            txt = node_text(cur, src_bytes).strip()
            lower = txt.lower()
            is_hex = lower.startswith("0x")
            has_float_marker = ("." in lower) or ((not is_hex) and ("e" in lower)) or (is_hex and ("p" in lower))
            if has_float_marker:
                return "float" if lower.endswith("f") else "double"
            if lower.endswith("u") or lower.endswith("ul") or lower.endswith("ull"):
                return "uint32_t"
            return "int"

        if ntype == "identifier":
            name = node_text(cur, src_bytes)
            if name in self.vars:
                return self.vars[name]
            if name == "SH_SAMPLE_RATE":
                return "float"
            if name.startswith("st_"):
                base = name[3:]
                if base in self.fields:
                    return self.fields[base]
                # Check st_<arr>_<idx>
                parts = base.rsplit("_", 1)
                if len(parts) == 2 and parts[1].isdigit() and parts[0] in self.fields:
                    return self.fields[parts[0]]
                if base.startswith("f"):
                    return "float"
                if base.startswith("i"):
                    return "int"
            if name.startswith(("fSlow", "fTemp", "fConst", "fVec", "fRec", "fHslider", "fVslider", "fEntry", "fButton", "fCheckbox")):
                return "float"
            if name.startswith(("iSlow", "iTemp", "iConst", "iVec", "iRec")):
                return "int"
            return "unknown"

        if ntype == "field_expression":
            acc = dsp_field_access(cur, src_bytes)
            if acc is not None:
                fname, _ = acc
                if fname in self.fields:
                    return self.fields[fname]
                if fname.startswith("f"):
                    return "float"
                if fname.startswith("i"):
                    return "int"
            return "unknown"

        if ntype == "subscript_expression":
            acc = dsp_field_access(cur, src_bytes)
            if acc is not None:
                fname, _ = acc
                if fname in self.fields:
                    return self.fields[fname]
                if fname.startswith("f"):
                    return "float"
                if fname.startswith("i"):
                    return "int"
            arg = cur.child_by_field_name("argument")
            if arg is not None:
                t = self.infer_expr_type(arg, src_bytes)
                if t != "unknown":
                    return t
                arg_txt = node_text(unwrap_parens(arg), src_bytes)
                if arg_txt.startswith("sh_lfo_"):
                    return "float"
                if arg_txt.startswith("st_f"):
                    return "float"
                if arg_txt.startswith("st_i"):
                    return "int"
            return "unknown"

        if ntype == "cast_expression":
            tnode = cur.child_by_field_name("type")
            if tnode is not None:
                return normalize_c_type(node_text(tnode, src_bytes))
            return "unknown"

        if ntype == "call_expression":
            fn_node = cur.child_by_field_name("function")
            if fn_node is not None:
                fn_name = node_text(fn_node, src_bytes)
                if fn_name in _FLOAT_RETURNING_FUNCS or fn_name.startswith(("mydsp_faustpower", "sh_")):
                    return "float"
                if fn_name.startswith("__sh_lfo_"):
                    return "float"
                if fn_name == "abs":
                    return "int"
                if fn_name in ("min", "max"):
                    args_node = cur.child_by_field_name("arguments")
                    if args_node is not None:
                        arg_types = [
                            self.infer_expr_type(c, src_bytes)
                            for c in args_node.children
                            if c.is_named
                        ]
                        return _unify_numeric_types(arg_types)
            return "unknown"

        if ntype == "unary_expression":
            arg = cur.child_by_field_name("argument")
            if arg is not None:
                return self.infer_expr_type(arg, src_bytes)
            return "unknown"

        if ntype == "binary_expression":
            lhs = cur.child_by_field_name("left")
            rhs = cur.child_by_field_name("right")
            op_node = cur.child_by_field_name("operator")
            op = node_text(op_node, src_bytes) if op_node is not None else ""
            if op in ("<", "<=", ">", ">=", "==", "!=", "&&", "||"):
                return "int"
            lt = self.infer_expr_type(lhs, src_bytes) if lhs is not None else "unknown"
            rt = self.infer_expr_type(rhs, src_bytes) if rhs is not None else "unknown"
            return _unify_numeric_types([lt, rt])

        if ntype == "conditional_expression":
            cons = cur.child_by_field_name("consequence")
            alt = cur.child_by_field_name("alternative")
            ct = self.infer_expr_type(cons, src_bytes) if cons is not None else "unknown"
            at = self.infer_expr_type(alt, src_bytes) if alt is not None else "unknown"
            return _unify_numeric_types([ct, at])

        return "unknown"

    def is_float_expr(self, node: Node, src_bytes: bytes) -> bool:
        """Return True if `node` is definitely floating-point (float or double)."""
        return self.infer_expr_type(node, src_bytes) in ("float", "double")


def _unify_numeric_types(types: Iterable[str]) -> str:
    tset = set(types)
    if "double" in tset:
        return "double"
    if "float" in tset:
        return "float"
    if "uint32_t" in tset:
        return "uint32_t"
    if "int" in tset and tset <= {"int", "unknown"}:
        return "int"
    if "int" in tset:
        return "int"
    return "unknown"


# ============================================================================
# Def-Use / Liveness Analysis for Slot-[0] & State Fields
# ============================================================================

_DefState = Literal["DEF", "USE_BEFORE_DEF", "NONE"]


def _is_slot0_access(node: Node, arr_name: str, src_bytes: bytes) -> bool:
    acc = dsp_field_access(node, src_bytes)
    if acc is None:
        return False
    fname, idx_node = acc
    if fname != arr_name or idx_node is None:
        return False
    idx_txt = node_text(unwrap_parens(idx_node), src_bytes).strip()
    return idx_txt == "0"


def _expr_contains_slot0_read(node: Node, arr_name: str, src_bytes: bytes) -> bool:
    """Check if `node` (evaluated as an rvalue/expression) reads `dsp->arr_name[0]`."""
    for sub in walk_preorder(node):
        if sub.type == "subscript_expression" and _is_slot0_access(sub, arr_name, src_bytes):
            return True
    return False


def _analyze_expr_slot0(node: Node, arr_name: str, src_bytes: bytes) -> _DefState:
    cur = unwrap_parens(node)
    if cur.type == "assignment_expression":
        lhs = cur.child_by_field_name("left")
        rhs = cur.child_by_field_name("right")
        op_node = cur.child_by_field_name("operator")
        op = node_text(op_node, src_bytes) if op_node is not None else "="
        if op == "=":
            if rhs is not None:
                rhs_state = _analyze_expr_slot0(rhs, arr_name, src_bytes)
                if rhs_state != "NONE":
                    return rhs_state
            if lhs is not None and lhs.type == "subscript_expression" and _is_slot0_access(lhs, arr_name, src_bytes):
                return "DEF"
            if lhs is not None and _expr_contains_slot0_read(lhs, arr_name, src_bytes):
                return "USE_BEFORE_DEF"
            return "NONE"
        else:
            # Compound assignment (+=, -=, etc.) reads LHS before writing
            if lhs is not None and _expr_contains_slot0_read(lhs, arr_name, src_bytes):
                return "USE_BEFORE_DEF"
            if rhs is not None and _expr_contains_slot0_read(rhs, arr_name, src_bytes):
                return "USE_BEFORE_DEF"
            return "NONE"

    if cur.type == "comma_expression":
        for child in cur.children:
            if not child.is_named:
                continue
            st = _analyze_expr_slot0(child, arr_name, src_bytes)
            if st != "NONE":
                return st
        return "NONE"

    if _expr_contains_slot0_read(cur, arr_name, src_bytes):
        return "USE_BEFORE_DEF"
    return "NONE"


def _analyze_stmt_slot0(node: Node, arr_name: str, src_bytes: bytes) -> _DefState:
    ntype = node.type

    if ntype in ("compound_statement", "translation_unit"):
        for child in node.children:
            if not child.is_named:
                continue
            st = _analyze_stmt_slot0(child, arr_name, src_bytes)
            if st != "NONE":
                return st
        return "NONE"

    if ntype == "expression_statement":
        for child in node.children:
            if child.is_named:
                return _analyze_expr_slot0(child, arr_name, src_bytes)
        return "NONE"

    if ntype == "declaration":
        for child in node.children:
            if child.type == "init_declarator":
                val = child.child_by_field_name("value")
                if val is not None:
                    st = _analyze_expr_slot0(val, arr_name, src_bytes)
                    if st != "NONE":
                        return st
        return "NONE"

    if ntype == "if_statement":
        cond = node.child_by_field_name("condition")
        if cond is not None and _expr_contains_slot0_read(cond, arr_name, src_bytes):
            return "USE_BEFORE_DEF"
        cons = node.child_by_field_name("consequence")
        alt = node.child_by_field_name("alternative")
        c_st = _analyze_stmt_slot0(cons, arr_name, src_bytes) if cons is not None else "NONE"
        if c_st == "USE_BEFORE_DEF":
            return "USE_BEFORE_DEF"
        if alt is not None:
            # tree-sitter-c wraps `else ...` in an `else_clause` node
            alt_inner = alt
            if alt.type == "else_clause":
                named = [c for c in alt.children if c.is_named]
                alt_inner = named[0] if named else alt
            a_st = _analyze_stmt_slot0(alt_inner, arr_name, src_bytes)
            if a_st == "USE_BEFORE_DEF":
                return "USE_BEFORE_DEF"
            if c_st == "DEF" and a_st == "DEF":
                return "DEF"
        return "NONE"

    if ntype in ("for_statement", "while_statement", "do_statement"):
        if _expr_contains_slot0_read(node, arr_name, src_bytes):
            return "USE_BEFORE_DEF"
        return "NONE"

    if ntype == "return_statement":
        for child in node.children:
            if child.is_named and _expr_contains_slot0_read(child, arr_name, src_bytes):
                return "USE_BEFORE_DEF"
        return "NONE"

    if _expr_contains_slot0_read(node, arr_name, src_bytes):
        return "USE_BEFORE_DEF"
    return "NONE"


def analyze_slot0_liveness(
    loop_body_node: Node,
    candidate_arrays: Iterable[str],
    src_bytes: bytes,
) -> set[str]:
    """
    Return the subset of `candidate_arrays` for which `dsp->arr[0]` is definitely
    written before any read on every control-flow path from the entry of `loop_body_node`.
    """
    # Any array accessed with a non-constant index (dynamic aliasing) can never elide slot 0.
    dyn_indexed: set[str] = set()
    for sub in find_nodes(loop_body_node, "subscript_expression"):
        acc = dsp_field_access(sub, src_bytes)
        if acc is None or acc[1] is None:
            continue
        idx_txt = node_text(unwrap_parens(acc[1]), src_bytes).strip()
        if not idx_txt.isdigit():
            dyn_indexed.add(acc[0])

    ephemeral: set[str] = set()
    for arr in candidate_arrays:
        if arr in dyn_indexed:
            continue
        if _analyze_stmt_slot0(loop_body_node, arr, src_bytes) == "DEF":
            ephemeral.add(arr)
    return ephemeral


def collect_dsp_accesses(node: Node, src_bytes: bytes) -> Tuple[set[str], set[str]]:
    """
    Collect `(reads, writes)` of `dsp-><field>` names within `node`.
    """
    reads: set[str] = set()
    writes: set[str] = set()

    def _visit(n: Node, is_write_target: bool = False) -> None:
        if n.type == "assignment_expression":
            lhs = n.child_by_field_name("left")
            rhs = n.child_by_field_name("right")
            op_node = n.child_by_field_name("operator")
            op = node_text(op_node, src_bytes) if op_node is not None else "="
            if rhs is not None:
                _visit(rhs, False)
            if lhs is not None:
                acc = dsp_field_access(unwrap_parens(lhs), src_bytes)
                if acc is not None:
                    fname, idx_node = acc
                    writes.add(fname)
                    if op != "=":
                        reads.add(fname)
                    if idx_node is not None:
                        _visit(idx_node, False)
                else:
                    _visit(lhs, False)
            return

        if n.type == "update_expression":
            arg = n.child_by_field_name("argument")
            if arg is not None:
                acc = dsp_field_access(unwrap_parens(arg), src_bytes)
                if acc is not None:
                    fname, idx_node = acc
                    reads.add(fname)
                    writes.add(fname)
                    if idx_node is not None:
                        _visit(idx_node, False)
                    return

        acc = dsp_field_access(n, src_bytes)
        if acc is not None:
            fname, idx_node = acc
            if is_write_target:
                writes.add(fname)
            else:
                reads.add(fname)
            if idx_node is not None:
                _visit(idx_node, False)
            return

        for child in n.children:
            _visit(child, False)

    _visit(node, False)
    return reads, writes
