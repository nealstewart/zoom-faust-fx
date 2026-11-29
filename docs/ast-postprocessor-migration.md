# Spec: Static-Analysis / AST Migration for `zoom_faust_fx`

## 1. Motivation

The current Faust → Zoom MS Plus C674x post-processor (`zoom_faust_fx/faust_bridge.py` and `zoom_faust_fx/postprocess/`) relies on regular expressions and ad-hoc balanced-parenthesis loops over both `.dsp` source text and `faust -lang c` output.

Concrete failure modes already observed in production:
- **Nested call truncation:** Non-greedy regex `([^;]*?)` broke on `__sh_lfo_osc(4e+01f + ... * mydsp_faustpower2_f(st_fRec18_0), ...)` in `octring.dsp`.
- **Word-boundary mismatch:** `\[0\]\b` silently failed to match `dsp->fRec0[0] =` because `]` is not a word character.
- **Hand-rolled parsers:** Manual parenthesis counters had to be maintained separately for `os.osc(...)`, `faust_wrap_add/sub/mul(...)`, and `__sh_lfo_*(...)`.
- **Fragile liveness heuristics:** Ephemeral slot-`[0]` elimination and `fConst*` hoisting currently rely on regex match offsets rather than real control-flow / def-use analysis.
- **Faust CLI version drift:** Formatting changes across Faust releases (e.g. `faust 2.88+` C99 loop wrappers and `faust_wrap_*` helpers) require brittle regex patches.

---

## 2. Target Architecture

Split the migration into two independent, low-risk parts:

1. **Post-Faust C99 Pipeline → `tree-sitter-c` AST/CST**
   - Add `tree-sitter` and `tree-sitter-c` to `pyproject.toml` (pure prebuilt wheels; no external C preprocessor or system headers required, unlike `pycparser`).
   - Parse `faust -lang c` output once into a concrete syntax tree (CST) with exact byte spans, enabling surgical span-based rewrites without re-printing untouched C code.
2. **Pre-Faust `.dsp` Overrides → Compiler-Shadowed `zoom.lib`**
   - Eliminate text-level `.dsp` regex rewriting in `faust_bridge.py` for `zm_bpm`, `zm_fsw_active`, `zm_is_unlatch`, `zm_bpm_ms`, and `zm_*` Q31 LFO primitives by prepending a build-time `-I` override directory containing a C674x-target `zoom.lib` that includes/re-exports the desktop `zoom.lib` helpers while defining the runtime `hslider("__zm_*__", ...)` and `ffunction(__sh_lfo_*, ...)` hooks natively in Faust.

---

## 3. Module-by-Module Replacement Plan

### 3.1 `zoom_faust_fx/postprocess/c_backend.py`
Replace regex parsing of `faust -lang c` with AST queries over `tree-sitter-c` nodes:

| Current Regex / Manual Loop | AST Replacement |
|---|---|
| `typedef struct { ... } mydsp;` regex + line splitting | `type_definition` → `struct_specifier` → `field_declaration` (exact C type, declarator name, array size; cleanly separates sliders, scalars, on-chip arrays `< 16`, SDRAM arrays `>= 16`). |
| `addHorizontalSlider` / `addButton` regexes | `call_expression` inside `buildUserInterface*` (extracts exact label string, `&dsp->var`, and float literals; detects `__zm_bpm__`, `__zm_fsw_active__`, `__zm_is_unlatch__`). |
| `instanceConstants*` line regex | `assignment_expression` statements inside `instanceConstants*` (collects `fConst*` / `iConst*` definitions with their exact RHS ASTs). |
| `computemydsp` brace-counting + `for (i0 = 0; ...)` regex | `function_definition` (`computemydsp`) → split top-level `pre_loop` statements vs primary `for_statement` (`i0 < count`). |
| `_unwrap_faust_int_ops` manual paren loop | Bottom-up `call_expression` rewrite for `faust_wrap_{add,sub,mul}(a, b)` → `((a) op (b))`. |
| `shift_re` 4+-tap shift-loop unroller | `for_statement` matcher verifying canonical countdown loop `dsp->X[j] = dsp->X[j - 1]`, emitting unrolled assignments. |
| `__sh_lfo_*` marker extractor | `call_expression` matcher for `__sh_lfo_*`, reading `argument_list` children directly (handles arbitrary nesting such as `mydsp_faustpower2_f(...)`). |

### 3.2 `zoom_faust_fx/postprocess/rewriter.py`
Replace string/regex math and division rewrites (`rewrite_c_divisions_and_math`) with AST-based expression rewriting:
- **Float division → `sh_fdiv(lhs, rhs)`:** Match `binary_expression` with operator `/`; use a lightweight C type environment (from struct declarations + local declarations + literal suffixes) to rewrite floating-point divisions while leaving integer divisions untouched and avoiding precedence bugs.
- **Libm elimination (0-CALL invariant):** Match `call_expression` nodes (`sinf`, `cosf`, `tanf`, `tanhf`, `expf`, `exp2f`, `logf`, `log2f`, `sqrtf`, `fabsf`, `floorf`, `ceilf`, `roundf`, `fmodf`, `powf`, `fminf`, `fmaxf`) and rewrite directly to `sh_*` inline helpers (or `sh_rcp` / `sh_exp2f` specializations).
- **Double-literal scrubbing:** Match `number_literal` float tokens lacking `f`/`F` suffix and append `f` (never touching strings, comments, or identifiers).

### 3.3 `zoom_faust_fx/postprocess/emitter.py`
Replace regex liveness and reference rewrites with AST def-use analysis:
- **Def-use / liveness pass on `compute` loop:**
  - **Ephemeral slot-`[0]` elimination:** Prove that for every path from loop entry, `dsp->X[0]` is definitely written before any read (must-def before use), allowing `[0]` to stay a local register and shrinking `faust_zd2_state_t` by 1 word per shift register.
  - **Compile-time `fConst*` / `iConst*` hoisting:** Prove constants initialized in `instanceConstants*` are never written inside `compute` and depend only on literals + `SH_SAMPLE_RATE`, emitting them as block-local `const` declarations (0 B SRAM, constant-folded by `cl6x` and LLVM).
  - **Dead-state pruning:** Detect any `dsp->*` state field never read in `compute` and omit it from `faust_zd2_state_t`.
- **`dsp->` rewriting:** Replace `field_expression` / `subscript_expression` nodes rooted at `dsp` cleanly without regex boundary edge cases.

### 3.4 `zoom_faust_fx/faust_bridge.py`
- Move `zm_bpm`, `zm_bpm_ms`, `zm_fsw_active`, `zm_is_unlatch`, and `zm_*` Q31 LFO overrides into a compiler-side `zoom_faust_fx/lib_c674x/zoom.lib` (prepended via `-I` ahead of `effects/zoom.lib` when invoking `faust`).
- Keep only a tiny fallback rewrite (or Faust library override) for `os.osc` / `os.osccos` wavetable elimination so 0-KB SDRAM sine/cosine LFOs remain automatic.

---

## 4. Non-Negotiable Hardware Invariants

Every migrated pass must continue to enforce:
- **0-CALL / 0-B14:** No external libm calls and no static/global mutable data (`zd2_make_effect.py` verification checks).
- **On-chip SRAM cap:** `faust_zd2_state_t <= 188 B` (47 words in `instance[2]`).
- **SDRAM cap:** Delay buffers `<= 529,200 B` in `instance[3]`.
- **Fail-closed safety:** Mandatory `SH_STATE_GUARD`, coefficient bounds checks, NaN scrubbing on unpacked float state, and `(-8, +8)` output clamp.

---

## 5. Phased Rollout & Verification

1. **Phase 1 — Dependency & Parser Skeleton:**
   - Add `tree-sitter` + `tree-sitter-c` to `pyproject.toml`.
   - Create `zoom_faust_fx/postprocess/c_ast.py` with typed AST helpers (span-based multi-edit applicator, C type tracker, def-use analyzer).
2. **Phase 2 — Migrate `c_backend.py` & `emitter.py` Liveness:**
   - Port struct, UI, `instanceConstants`, `computemydsp`, `faust_wrap_*`, shift-loop unrolling, `__sh_lfo_*`, slot-`[0]` liveness, and `fConst*` hoisting to `c_ast.py`.
   - Run shadow-mode comparison against the existing backend across all 29 effects in `effects/*`: verify identical `state_bytes`, identical `params`, and bit-for-bit or `< 1e-6` RMS audio parity in `tests/c_harness.py` (`KernelHarness`).
3. **Phase 3 — Migrate `rewriter.py`:**
   - Port float division (`sh_fdiv`), libm call rewrites, and `float` literal normalization to AST passes.
   - Re-verify `pytest tests/` + full `zoom-faust-fx build` (6/6 `.ZD2` checks via TI `cl6x`) + `web/build_wasm.py` (all 29 WASM modules).
4. **Phase 4 — Shadow `zoom.lib` in `faust_bridge.py`:**
   - Replace `.dsp` text regexes with the `-I` shadow `zoom.lib`, remove dead regex code, and run full end-to-end test suite (`tests/test_faust_unit.py`, `tests/test_faust_e2e.py`).
