# Custom `zoom-faust-fx` Hardware Testing Checklist

In-progress hardware verification log on a Zoom MS-70CDR+ (firmware `1.20`), following the safety rules in [`vendor/stomphacks/SAFETY.md`](../vendor/stomphacks/SAFETY.md) and [`vendor/stomphacks/tools-pedal/README.md`](../vendor/stomphacks/tools-pedal/README.md).

## Session Baseline
- [x] **MIDI Port Check:** `ZOOM MS Plus Series` ports free (no WebMIDI or competing app).
- [x] **Session Opener (`safe_connect.py`):** Firmware `1.20`, Autosave **OFF** confirmed by pedal ACK, current patch (`USER-018`) verified stock-only.
- [x] **Leftover Cleanup:** Prior DIY effects uninstalled; `FLST_SEQ.ZT2` verified valid with `150` stock effects and `0` non-stock effects.

## Per-Effect Testing Protocol
1. **Build (if needed):** `zoom-faust-fx build effects/<slug>`
2. **Offline Safety Check:** `zoom-faust-fx check effects/<slug>/build/<FILE>.ZD2` (CRC32, round-trip, container envelope, stock catalog non-collision, companion `.ZIC`, `REPORT.md`)
3. **Install & Readback:** `pedal_diy.py install <FILE.ZD2>` followed by `readback.py <FILE.ZD2> <out>` byte-for-byte comparison against the exact uploaded build.
4. **Hardware Audition (Unsaved Scratch Patch Only):** Browser live-preview check, icon render, audio & knob sweeps in an unsaved scratch patch (**never press Save**).
5. **Uninstall & Verify Absent:** `pedal_diy.py uninstall <FILE.ZD2>` and confirm `readback.py` reports `ABSENT`.

---

## Effects Status (26 Total)

| # | Slug | Name | ZD2 File | ID | Display | Built? | Checked? | Installed & Readback? | Auditioned? | Uninstalled? |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | `anlgdrv` | Anlg Drive | `XXANLGDR` | `07001170` | `ANLG DRV` | Yes | [x] | [x] | [x] PASS | [x] |
| 2 | `brrdsp` | BRR DSP | `XXBRRDSP` | `07001260` | `BRR DSP` | Yes | [x] | [x] | [!] FAIL (unchanged audio) | [x] |
| 3 | `cdskip` | CD Skip | `XXCDSKIP` | `070011e0` | `CD SKIP` | Yes | [x] | [x] | [x] PASS | [x] |
| 4 | `deskdrv` | Desk Drive | `XXDESKDR` | `07001130` | `DESK DRV` | Yes | [x] | [x] | [x] PASS | [x] |
| 5 | `firecho` | FIR Echo | `XXFIRECH` | `07001250` | `FIR ECHO` | Yes | [x] | [x] | [x] PASS | [x] |
| 6 | `luxhall` | Lux Hall | `XXLUXRVB` | `070012a0` | `LUX HALL` | Yes | [x] | [x] | [x] PASS | [x] |
| 7 | `octring` | Oct Ring | `XXOCTRG` | `07001150` | `OCT RING` | Yes | [x] | [x] | [x] PASS | [x] |
| 8 | `rackptch` | Rack Pitch | `XXRCKPTC` | `07001110` | `RACK PTC` | Yes | [x] | [x] | [x] PASS | [x] |
| 9 | `rf5ccrsh` | RF5C Crush | `XXRF5CRS` | `07001290` | `RF5C CSH` | Yes | [x] | [x] | [x] PASS | [x] |
| 10 | `rf5cdly` | RF5C Delay | `XXRF5CDL` | `07001230` | `RF5C DLY` | Yes | [x] | [x] | [x] PASS | [x] |
| 11 | `rf5cfx` | RF5C FX | `XXRF5CFX` | `07001240` | `RF5C FX` | Yes | [x] | [x] | [x] PASS | [x] |
| 12 | `scsprvb` | SCSP Rvb | `XXSCSPRV` | `07001220` | `SCSP RVB` | Yes | [x] | [x] | [x] PASS | [x] |
| 13 | `slewdrv` | Slew Drive | `XXSLEWDR` | `07001120` | `SLEW DRV` | Yes | [x] | [x] | [x] PASS | [x] |
| 14 | `sophwg` | Soph WG | `XXSOPHWG` | `070011c0` | `SOPH WG` | Yes | [x] | [x] | [x] PASS | [x] |
| 15 | `stutrtch` | Stut Rtch | `XXSTUTRT` | `070011d0` | `STUT RTCH` | Yes | [x] | [x] | [x] PASS | [x] |
| 16 | `svfflt` | SVF Filter | `XXSVFFLT` | `07001160` | `SVF FLT` | Yes | [x] | [x] | [x] PASS | [x] |
| 17 | `swedsaw` | Swed Saw | `XXSWDSAW` | `07001140` | `SWED SAW` | Yes | [x] | [x] | [x] PASS | [x] |
| 18 | `tapesat_hi` | TapeSatHi | `XXTAPEHI` | `07001280` | `TAPE HI` | Yes | [x] | [x] | [x] PASS | [x] |
| 19 | `tzflng` | TZ Flanger | `XXTZFLNG` | `07001190` | `TZ FLNG` | Yes | [x] | [x] | [x] PASS | [x] |
| 20 | `vocalfe` | Vocal FE | `XXVOCLFE` | `07001180` | `VOCAL FE` | Yes | [x] | [x] | [x] PASS | [x] |
| 21 | `wtdelay` | WT Delay | `XXWTDLY` | `07001270` | `WT DELAY` | Yes | [x] | [x] | [x] PASS | [x] |
| 22 | `xachr` | XA Chorus | `XXXACHR` | `07001200` | `XA CHR` | Yes | [x] | [x] | [x] PASS (VBLNK removed) | [x] |
| 23 | `xadly` | XA Delay | `XXXADLY` | `070011f0` | `XA DLY` | Yes | [x] | [x] | [x] PASS | [x] |
| 24 | `xarvb` | XA Reverb | `XXXARVB` | `070011b0` | `XA RVB` | Yes | [x] | [x] | [x] PASS | [x] |
| 25 | `xaspu` | XA SPU | `XXXASPU` | `070011a0` | `XA SPU` | Yes | [x] | [x] | [x] PASS | [x] |
| 26 | `ym2612` | YM2612 | `XXYM2612` | `07001210` | `YM2612` | Yes | [x] | [x] | [x] PASS | [x] |
