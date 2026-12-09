# `zoom-faust-fx` CLI Reference

`zoom-faust-fx` is the unified command-line interface for building, benchmarking, calibrating, aliasing-testing, verifying, and installing Faust DSP effects for Zoom MS Plus pedals (such as the MS-70CDR+).

```bash
zoom-faust-fx [--version] [--stomphacks-dir PATH] <command> [options]
# or without installing the console script:
python -m zoom_faust_fx.cli <command> [options]
```

## Global Options

| Option | Description |
|---|---|
| `--version` | Print `zoom-faust-fx <version>` and exit. |
| `--stomphacks-dir PATH` | Path to a checked-out `stomphacks` repository. Overrides `STOMPHACKS_DIR` and automatic sibling/vendor detection. |

---

## Subcommands

### 1. `build` — Compile a `.dsp` or Effect Directory into `.ZD2` + `.ZIC`

```bash
zoom-faust-fx build <target> [--out DIR] [--manifest FILE] [--icon FILE] [--no-strip] [--no-benchmark] [--json]
```

**Arguments & Options**

| Argument / Flag | Default | Description |
|---|---|---|
| `target` | *(required)* | Path to a `.dsp` file (e.g. `effects/sickrat/sickrat.dsp`) or an effect directory (e.g. `effects/sickrat`). |
| `--out DIR` | `<effect>/build/` | Override output directory for `.ZD2`, `.ZIC`, `REPORT.md`, and build artifacts. |
| `--manifest FILE` | auto-generated | Supply or override `manifest.json`. |
| `--icon FILE` | auto-generated | Optional PNG or `.ZIC` icon override. |
| `--no-strip` | `false` | Preserve DWARF debug info and symbol table in the embedded ELF blob. |
| `--no-benchmark` | `false` | Skip the C674x VLIW cycle/memory benchmark step. |
| `--json` | `false` | Emit a machine-readable JSON summary instead of stage-by-stage progress lines. |

**Text Output**

Prints one line per pipeline stage (`faust_codegen`, `postprocess`, `compile`, `assemble`, `link`, `benchmark`, `pack`, `verify`):

```text
[faust_codegen] completed: Generated kernel via external faust CLI (...)
[postprocess] completed: Wrote sickrat.c (176 B state) and manifest.json
[compile] completed: Compiled C kernel with TI cl6x
[assemble] completed: Assembled clean-room scaffold with asm6x
[link] completed: Linked dynamic shared ELF with lnk6x
[benchmark] completed: Scalar-VLIW: 11577 VLIW cyc, dspload=48.55 (18.0%), gain=-1.3 dB pk=0.39 hot_pk=0.45 [OK]
[pack] completed: Packaged XXSICKRT.ZD2 (20516 bytes)
[verify] completed: PASS (6 checks): XXSICKRT.ZD2
```

**JSON Output (`--json`)**

```json
{
  "zd2": "effects/sickrat/build/XXSICKRT.ZD2",
  "zic": "effects/sickrat/build/XXSICKRT.ZIC",
  "report": "effects/sickrat/build/REPORT.md",
  "manifest": "effects/sickrat/gen/manifest.json",
  "build_dir": "effects/sickrat/build",
  "report_passed": true,
  "report_summary": "PASS (6 checks): XXSICKRT.ZD2",
  "dspload": 48.55,
  "gain_staging": { "...": "..." }
}
```

**Exit Codes:** `0` if `REPORT.md` verification passed; `1` on build or verification failure.

---

### 2. `check` — Offline `.ZD2` Safety & Integrity Verification

```bash
zoom-faust-fx check <zd2> [--json]
```

Runs offline checks on a packaged `.ZD2` module: CRC32 integrity, round-trip parsing, container envelope limits, stock catalog ID collision checks, `.ZIC` icon validation, and `REPORT.md` verification.

**Arguments & Options**

| Argument / Flag | Default | Description |
|---|---|---|
| `zd2` | *(required)* | Path to a `.ZD2` file (e.g. `effects/svfflt/build/XXSVFFLT.ZD2`). |
| `--json` | `false` | Emit machine-readable JSON (`passed`, `summary`, `checks`, `errors`). |

**Text Output**

```text
PASS (6 checks): XXSVFFLT.ZD2
  OK   CRC32 valid
  OK   Round-trip parse matches
  OK   Envelope within MS Plus limits
  ...
```

**Exit Codes:** `0` if all checks pass; `1` if any check fails.

---

### 3. `benchmark` — C674x VLIW Cycle, Memory-Hierarchy & Gain-Staging Analysis

```bash
zoom-faust-fx benchmark <target> [--json]
```

**Arguments & Options**

| Argument / Flag | Default | Description |
|---|---|---|
| `target` | *(required)* | Path to a `.dsp`, `.audio.dis`, single effect directory, or the entire `effects/` directory. |
| `--json` | `false` | Emit a JSON array of per-effect benchmark & gain-staging objects. |

**Text Output**

- **Single effect**: Prints a one-line summary with loop classification (`SW-Pipelined` / `Scalar-VLIW`), VLIW cycles, estimated total cycles (including SDRAM stall model), `dspload` estimate & percentage of the C6745 budget, host ns/block, and nominal gain-staging status:
  ```text
  Summary: sickrat | Scalar-VLIW | VLIW=11577 cyc | EstTotal=... cyc | dspload=48.55 (18.0%) | gain=-1.3 dB pk=0.39 hot_pk=0.45 dc=0.0001 byp=+0.00 dB [OK]
  ```
- **Multiple effects** (e.g. `effects/`): Prints a `Gain Staging Summary` table (`Effect`, `Gain(dB)`, `PkOut`, `HotPk`, `Clip%`, `DC`, `L/R(dB)`, `Byp(dB)`, `Status`, `Notes`) measured at `0.24 RMS / -12.4 dBFS` nominal Zoom bus level.

**Exit Codes:** `0` on completion.

---

### 4. `calibrate` — Native C-Kernel Signal Calibration Audit

```bash
zoom-faust-fx calibrate [--guitar] [--electronic | --808] [--all] [--no-aliasing] [effects...]
```

Compiles each effect's generated C kernel (`effects/<slug>/gen/<slug>.c`) into a native host DLL via `tests/c_harness.py` and runs manifest-aware signal sweeps (properly encoding `lfo_sync` Q31 phase increments, `stock_vol` curves, discrete `values` selectors, and continuous sliders).

**Arguments & Options**

| Argument / Flag | Default | Description |
|---|---|---|
| `effects` | profile defaults | Zero or more effect slugs or paths (`sickrat`, `effects/sickrat`, `effects/sickrat/sickrat.dsp`). Cannot be combined with `--all`. |
| `--guitar` | both profiles if neither flag given | Electric guitar profile: Quiet/Nom/Loud `0.05 / 0.15 / 0.35 RMS`, `330 Hz` THD/transfer, `82..3500 Hz` EQ, `1318.5 / 2637 Hz` FFT sweep. |
| `--electronic`, `--808` | both profiles if neither flag given | 808 + 909 + 303 line/bus profile: Quiet/Nom/Loud `0.10 / 0.25 / 0.55 RMS`, `110 Hz` THD/transfer, `55..12000 Hz` EQ, 808/909 drum sweeps, per-drum knob exploration, `2637 / 4186 Hz` FFT sweep. |
| `--all` | `false` | Analyze every effect with a generated C kernel under `effects/*/gen/`. |
| `--no-aliasing` | `false` | Skip the built-in single-tone FFT aliasing checks (faster when using `zoom-faust-fx aliasing` for 1x-vs-8x checks). |

**Output Sections (per effect & profile)**

1. **Defaults transfer curve**: Gain (dB) and THD (%) at Quiet / Nom / Loud input RMS, plus `DynComp = Gain(Quiet) - Gain(Loud)`.
2. **Primary drive/comp sweep**: `0 / 25 / 50 / 75 / 100` sweep of `Sust`, `Gain`, `Dist`, `Drive`, `Fuzz`, `Trim`, `Fold`, or `Comp` (reporting THD%, Gain dB, and `outRMS`).
3. **Small-signal EQ**: Frequency response (dB) across the profile's 7 test bands (at low drive for drive pedals).
4. **Effect-specific checks**: `Tilt` EQ sweep (`0/50/65/100`) when a `Tilt` knob is present; `harmtrm` band-correlation & `BIAS` bloom / `OPTO` depth checks.
5. **808/909 Drum Tone & Decay Sweeps** (`--electronic` / `--808`): Peak gain, RMS gain, crest delta, and tail retention (dB) across 12 synthesized drum hits (3 variants each of 808 BD, 909 BD, 808/909 SD, and 808/909 HH).
6. **Per-Drum Knob Exploration** (`--electronic` / `--808`): RMS dB at `0 → 50 → 100` plus `[span]` for every non-level/mix knob across the 4 canonical drums (`808BD`, `909BD`, `SD`, `HH`).
7. **Single-tone FFT aliasing** (unless `--no-aliasing`): Total & worst-bin non-harmonic energy (dBc) at default and `100%` drive.

**Exit Codes:** `0` if all requested effects ran without error; `1` if any kernel failed to load or execute.

---

### 5. `aliasing` — 1x-vs-8x Oversampled Chirp Aliasing & 1x-vs-2x SR-Drift Check

```bash
zoom-faust-fx aliasing [--heavy] [--intentional] [--threshold DB] [--min-intentional-alias DB] [--max-sr-drift DB] [--no-sr-drift] [slugs...]
```

Compiles each Faust `.dsp` directly via `faust -lang c` against multi-rate test overrides into a native DLL and runs two reference checks:

1. **1x-vs-2x Sample-Rate Invariance (`1x/2x Drift`)**: Compares steady-state `40..4000 Hz` spectra of a `180 Hz + 430 Hz` two-tone at `44.1 kHz` vs sinc-decimated `88.2 kHz`, catching unscaled sample-rate-dependent constants.
2. **1x-vs-8x Oversampled Chirp Aliasing (`Mean` / `Peak`)**: Sweeps a `1.5 s` sine chirp (`1 kHz → 8 kHz`) at `44.1 kHz` vs `352.8 kHz` (filtered by a 1025-tap Blackman-Harris sinc LPF at `20 kHz` and decimated 8:1), isolating true Nyquist-folded energy `max(0, P_1x - P_8x)` without false-flagging modulation sidebands.

**Arguments & Options**

| Argument / Flag | Default | Description |
|---|---|---|
| `slugs` | all Faust effects | Zero or more effect slugs or paths (`sickrat`, `effects/sickrat`, `effects/sickrat/sickrat.dsp`). |
| `--heavy` | `false` | Also evaluate with the primary drive knob (`Dist`, `Drive`, `Gain`, `Fuzz`, `Fold`, `Trim`, `Sat`, `Crush`) set to `85%`. |
| `--intentional` | `false` | Treat all tested effects as intentional-aliasing for this run (overrides `.dsp` declaration). |
| `--threshold DB` | `-40.0` | Maximum allowed mean 1x-vs-8x aliasing (dB) for clean effects. |
| `--min-intentional-alias DB` | `-40.0` | Minimum required mean 1x-vs-8x aliasing (dB) for effects declaring `declare zd2_intentional_aliasing "true";` (or when `--intentional` is passed). |
| `--max-sr-drift DB` | `-20.0` | Maximum allowed 1x-vs-2x spectral drift (dB) for clean effects. |
| `--no-sr-drift` | `false` | Still report `SR_DRIFT` in the status column without failing the exit code. |

**Declaring Intentional Aliasing in a `.dsp` File**

To mark a lo-fi, bitcrusher, vintage DAC, pitch-shifter, or glitch effect as intentionally aliasing, add this Faust declaration to `<slug>.dsp`:

```faust
declare zd2_intentional_aliasing "true";
```

When present, `zoom-faust-fx aliasing` asserts that the effect actually produces at least `--min-intentional-alias` dB of aliasing (flagging `TOO_CLEAN` if it drops below the floor) instead of requiring it to stay below `--threshold`.

**Output Table & Status Badges**

```text
Effect      | 1x/2x Drift | Mean (1x-8x) |      Peak (1x-8x) | Mean (85%) |        Peak (85%) | Status
------------------------------------------------------------------------------------------------------
sickrat     |    -40.0 dB |     -53.6 dB |  -40.7 dB @ 7.6k |   -44.3 dB |  -30.8 dB @ 7.1k | CLEAN
datdesk     |    -60.3 dB |     -34.2 dB |  -26.0 dB @ 6.5k |   -21.2 dB |  -14.3 dB @ 6.5k | INTENTIONAL
```

| Status Badge | Meaning |
|---|---|
| `CLEAN` | Clean effect passed `worst_mean <= --threshold`. |
| `WARN` | Clean effect exceeded `--threshold` by `<= 5.0 dB` (fails exit code). |
| `ALIAS` | Clean effect exceeded `--threshold + 5.0 dB` (fails exit code). |
| `SR_DRIFT` | Clean effect exceeded `--max-sr-drift` (fails exit code unless `--no-sr-drift`). |
| `INTENTIONAL` | Intentional lo-fi/DAC/glitch effect passed `worst_mean >= --min-intentional-alias`. |
| `TOO_CLEAN` | Intentional lo-fi/DAC/glitch effect fell below `--min-intentional-alias` (fails exit code). |

**Exit Codes:** `0` if all effects pass; `1` if any `ALIAS`/`WARN`, `TOO_CLEAN`, or `SR_DRIFT` failure occurs.

---

### 6. `install` — Safely Install a `.ZD2` onto a Connected Pedal

```bash
zoom-faust-fx install <zd2> [--dry-run] [--free-margin-kb KB]
```

Delegates to `stomphacks/tools-pedal/pedal_diy.py` with pre-flight safety checks.

| Argument / Flag | Default | Description |
|---|---|---|
| `zd2` | *(required)* | Path to the `.ZD2` file to install. |
| `--dry-run` | `false` | Run all pre-flight checks without writing to the pedal. |
| `--free-margin-kb KB` | pedal default | Override minimum required free flash space margin (KB). |

**Exit Codes:** Mirrors `pedal_diy.py` (`0` on success, non-zero on error/aborted pre-flight).

---

### 7. `studio` — Launch Zoom Faust FX Studio Web IDE

```bash
zoom-faust-fx studio [--host HOST] [--port PORT] [--open]
```

Starts the local FastAPI/Uvicorn backend (`zoom_faust_fx.server.app:app`) serving the interactive browser IDE and live auditioner at `http://<host>:<port>/studio.html`.

| Flag | Default | Description |
|---|---|---|
| `--host HOST` | `127.0.0.1` | Bind address. |
| `--port PORT` | `8000` | Bind port. |
| `--open` | `false` | Automatically open `studio.html` in the default browser after startup. |
