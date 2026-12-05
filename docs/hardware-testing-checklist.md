# Custom `zoom-faust-fx` Hardware Testing Checklist

Hardware verification log on a Zoom MS-70CDR+ (firmware `1.20`), following the safety rules in [`vendor/stomphacks/SAFETY.md`](../vendor/stomphacks/SAFETY.md) and [`vendor/stomphacks/tools-pedal/README.md`](../vendor/stomphacks/tools-pedal/README.md).

## Session Baseline (2026-12-05 — Automated SysEx + LiveTrak L6 QA)
- [x] **MIDI Port Check:** `ZOOM MS Plus Series` ports free (no WebMIDI or competing app).
- [x] **Session Opener (`safe_connect.py`):** Firmware `1.20`, Autosave **OFF** confirmed by pedal ACK (`64 20 01 64 0F 00`), current patch (`EMPTY`) verified stock-only.
- [x] **Starting Flash State:** All 100 patch slots wiped to `EMPTY`; `FLST_SEQ.ZT2` had `44` entries (`43` kept stock effects + built-in `BPM_MDL.ZD2`) and `~4.31 MB` free flash.
- [x] **Ending Flash State:** All `37/37` custom effects installed and byte-verified (`0` `replace_flst()` retries); `FLST_SEQ.ZT2` valid with `81` entries (`44` stock + `37` custom) and `~3.61 MB` free flash; current scratch patch restored to `EMPTY`.

## Automated Per-Effect Testing Protocol
1. **Build & Offline Safety Check:** `zoom-faust-fx build` + `zoom-faust-fx check` (37/37 PASS), `tests.test_all_effects_audio` (37/37 PASS), `tools/check_gen_fresh.py`, `pedal_diy.classify` + `require_clean_envelope` + `require_clean_zic`.
2. **Batch Install & Byte-Verified Readback:** `file_session.install_effect()` uploads each `.ZIC` + `.ZD2`, reads back byte-for-byte, and commits one `flst_check`-validated `replace_flst()` per batch.
3. **Volatile Scratch-Patch SysEx QA (Never Saved):**
   - Insert slot `0` (`64 20 00 64 07 00`), load effect ID (`64 20 00 00 01 <5×7-bit id>`), confirm present via `64 13`.
   - Sweep every discrete mode selector (`0..N-1`) and every continuous knob (`min`, `max`, `default`) over `64 20 00 00 <02..N>`, verifying pedal responsiveness (`64 13`).
   - Run full-duplex audio loopback through LiveTrak L6 (Aux 1 → MS-70CDR+ → Ch 3 L/R) with both a multi-harmonic sine/chord stimulus (at default and high/extreme settings) and a transient-heavy drum pattern (kick/snare/hat bursts), plus bypass (`param 00 = 0`) to prove active, finite, non-latched stereo output (zero `NaN`/`Inf` silence latch, low DC offset).
   - Delete slot `0` (`64 20 00 64 08 00`) and verify `64 13` returns to `EMPTY`.

---

## Effects Status (37 Total — 37/37 PASS)

| # | Slug | Name | ZD2 File | ID | Display | Batch | Built? | Checked? | Installed & Readback? | Automated QA (Sine + Drums + Knobs)? | On Pedal? |
|---|---|---|---|---|---|---|---|---|---|---|---|
| 1 | `brrdsp` | BRR DSP | `XXBRRDSP` | `07001260` | `BRR DSP` | Batch 5 | Yes | [x] | [x] | [x] PASS | Kept |
| 2 | `burrowdly` | BurrowDly | `XXBRWDLY` | `080012f0` | `BURROW DL` | Batch 1 | Yes | [x] | [x] | [x] PASS | Kept |
| 3 | `busglue` | Bus Glue | `XXBUSGLU` | `01001350` | `BUS GLUE` | Batch 1 | Yes | [x] | [x] | [x] PASS | Kept |
| 4 | `bussat` | Bus Sat | `XXBUSSAT` | `01001360` | `BUS SAT` | Batch 1 | Yes | [x] | [x] | [x] PASS | Kept |
| 5 | `cdskip` | CD Skip | `XXCDSKIP` | `070011e0` | `CD SKIP` | Batch 5 | Yes | [x] | [x] | [x] PASS | Kept |
| 6 | `datdesk` | DAT Desk | `XXDATDSK` | `070012c0` | `DAT DESK` | Batch 1 | Yes | [x] | [x] | [x] PASS | Kept |
| 7 | `deskdrv` | Desk Drive | `XXDESKDR` | `07001130` | `DESK DRV` | Batch 3 | Yes | [x] | [x] | [x] PASS | Kept |
| 8 | `disruptor` | Disruptor | `XXDISRPT` | `07001370` | `DISRUPTOR` | Batch 1 | Yes | [x] | [x] | [x] PASS | Kept |
| 9 | `firecho` | FIR Echo | `XXFIRECH` | `08001250` | `FIR ECHO` | Batch 4 | Yes | [x] | [x] | [x] PASS | Kept |
| 10 | `gnaw` | Gnaw | `XXGNAW` | `07001120` | `GNAW` | Merged | Yes | [x] | [x] | [x] PASS | Kept |
| 11 | `graindly` | GrainDelay | `XXGRNDLY` | `080012b0` | `GRAINDLY` | Batch 1 | Yes | [x] | [x] | [x] PASS | Kept |
| 12 | `junochr` | JunoChorus | `XXJNOCHR` | `06001310` | `JUNO CHR` | Batch 1 | Yes | [x] | [x] | [x] PASS | Kept |
| 13 | `luxadly` | LUXADLY | `XXLUXADL` | `08001300` | `LUXA DLY` | Batch 2 | Yes | [x] | [x] | [x] PASS | Kept |
| 14 | `luxhall` | Lux Hall | `XXLUXRVB` | `090012a0` | `LUX HALL` | Batch 4 | Yes | [x] | [x] | [x] PASS | Kept |
| 15 | `luxtape` | Lux Tape | `XXLUXTAP` | `070012d0` | `LUX TAPE` | Batch 2 | Yes | [x] | [x] | [x] PASS | Kept |
| 16 | `midivb2` | MidiVerbII | `XXMV2RVB` | `09001330` | `MV2 RVB` | Batch 2 | Yes | [x] | [x] | [x] PASS | Kept |
| 17 | `octring` | Oct Ring | `XXOCTRG` | `07001150` | `OCT RING` | Batch 3 | Yes | [x] | [x] | [x] PASS | Kept |
| 18 | `rackptch` | Rack Pitch | `XXRCKPTC` | `06001110` | `RACK PTC` | Batch 4 | Yes | [x] | [x] | [x] PASS | Kept |
| 19 | `rf5ccrsh` | RF5C Crush | `XXRF5CRS` | `07001290` | `RF5C CSH` | Batch 5 | Yes | [x] | [x] | [x] PASS | Kept |
| 20 | `rf5cdly` | RF5C Delay | `XXRF5CDL` | `08001230` | `RF5C DLY` | Batch 4 | Yes | [x] | [x] | [x] PASS | Kept |
| 21 | `rf5cfx` | RF5C FX | `XXRF5CFX` | `07001240` | `RF5C FX` | Batch 5 | Yes | [x] | [x] | [x] PASS | Kept |
| 22 | `scsprvb` | SCSP Rvb | `XXSCSPRV` | `09001220` | `SCSP RVB` | Batch 5 | Yes | [x] | [x] | [x] PASS | Kept |
| 23 | `solina` | Solina Ens | `XXSOLINA` | `06001340` | `SOLINA` | Batch 2 | Yes | [x] | [x] | [x] PASS | Kept |
| 24 | `sophwg` | Soph WG | `XXSOPHWG` | `070011c0` | `SOPH WG` | Batch 3 | Yes | [x] | [x] | [x] PASS | Kept |
| 25 | `stutrtch` | Stut Rtch | `XXSTUTRT` | `070011d0` | `STUT RTCH` | Batch 5 | Yes | [x] | [x] | [x] PASS | Kept |
| 26 | `svfflt` | SVF Filter | `XXSVFFLT` | `02001160` | `SVF FLT` | Batch 3 | Yes | [x] | [x] | [x] PASS | Kept |
| 27 | `swedsaw` | Swed Saw | `XXSWDSAW` | `07001140` | `SWED SAW` | Batch 3 | Yes | [x] | [x] | [x] PASS | Kept |
| 28 | `symph90` | Symph 90 | `XXSYMP90` | `06001320` | `SYMPH 90` | Batch 2 | Yes | [x] | [x] | [x] PASS | Kept |
| 29 | `tzflng` | TZ Flanger | `XXTZFLNG` | `06001190` | `TZ FLNG` | Batch 4 | Yes | [x] | [x] | [x] PASS | Kept |
| 30 | `vocalfe` | Vocal FE | `XXVOCLFE` | `01001180` | `VOCAL FE` | Batch 3 | Yes | [x] | [x] | [x] PASS | Kept |
| 31 | `wavefold` | Wave Folde | `XXWVFLD` | `070012e0` | `WAVEFLD` | Batch 2 | Yes | [x] | [x] | [x] PASS | Kept |
| 32 | `wtdelay` | WT Delay | `XXWTDLY` | `08001270` | `WT DELAY` | Batch 4 | Yes | [x] | [x] | [x] PASS | Kept |
| 33 | `xachr` | XA Chorus | `XXXACHR` | `06001200` | `XA CHR` | Batch 4 | Yes | [x] | [x] | [x] PASS | Kept |
| 34 | `xadly` | XA Delay | `XXXADLY` | `080011f0` | `XA DLY` | Batch 4 | Yes | [x] | [x] | [x] PASS | Kept |
| 35 | `xarvb` | XA Reverb | `XXXARVB` | `090011b0` | `XA RVB` | Batch 5 | Yes | [x] | [x] | [x] PASS | Kept |
| 36 | `xaspu` | XA SPU | `XXXASPU` | `070011a0` | `XA SPU` | Batch 5 | Yes | [x] | [x] | [x] PASS | Kept |
| 37 | `ym2612` | YM2612 | `XXYM2612` | `07001210` | `YM2612` | Batch 5 | Yes | [x] | [x] | [x] PASS | Kept |
