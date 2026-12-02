# `zoom-faust-fx` Effects Catalog

All `26` custom Faust DSP effects for the Zoom MS Plus series (`MS-70CDR+` / compatible MS Plus pedals). Every effect listed below has been compiled to `.ZD2`/`.ZIC` and hardware-verified (see [docs/hardware-testing-checklist.md](docs/hardware-testing-checklist.md)).

---

## Early Digital Audio Artifact Emulators

Effects dedicated purely to simulating vintage digital audio hardware artifacts—ADPCM codecs, sign-magnitude PCM, resistor-ladder crossover distortion, Z80/68k clock jitter, and scratched-CD read errors.

| Effect | Display (`Badge`) | ZD2 File (`ID`) | Knobs | Description |
|---|---|---|---|---|
| **[brrdsp](effects/brrdsp/brrdsp.dsp)** | `BRR DSP` (`BR`) | `XXBRRDSP` (`07001260`) | `Model`, `Filter`, `Rate`, `Gauss`, `BrrGrit`, `Drive`, `Level` | **Super Nintendo (SNES)** Sony S-DSP 4-bit BRR ADPCM codec (`F0–F3` predictors), 4-point Gaussian interpolator, 4–32 kHz voice clock, and 4 output models. |
| **[cdskip](effects/cdskip/cdskip.dsp)** | `CD SKIP` (`CD`) | `XXCDSKIP` (`070011e0`) | `Slice`, `Skip`, `Error`, `RndMd`, `Click`, `Width`, `LPF`, `Level`, `Mix` | Scratched-CD / failing Discman tracking-skip & CIRC read-error burst looper (`UNLATCH` = retro grab, `LATCH` = auto transient) with laser-hunt, stereo desync, and clean Butterworth LPF. |
| **[rf5ccrsh](effects/rf5ccrsh/rf5ccrsh.dsp)** | `RF5C CSH` (`RC`) | `XXRF5CRS` (`07001290`) | `Mode`, `Time`, `Wrap`, `Bits`, `ClkJit`, `Tone`, `Mix`, `Level` | **Sega CD / Mega-CD** delayed Ricoh RF5C164 sign-magnitude phase-wrap bit-crusher for variable bit-crushed rhythmic accenting. |
| **[rf5cfx](effects/rf5cfx/rf5cfx.dsp)** | `RF5C FX` (`RF`) | `XXRF5CFX` (`07001240`) | `Model`, `Rate`, `Bits`, `ClkJit`, `Tone`, `Drive`, `Level` | **Sega CD / Mega-CD** Ricoh RF5C164 8-bit sign-magnitude PCM lo-fi processor with 4–32.55 kHz clock, random S&H clock jitter, and 4 output stages. |
| **[xaspu](effects/xaspu/xaspu.dsp)** | `XA SPU` (`XA`) | `XXXASPU` (`070011a0`) | `Rate`, `ADPCM`, `Pred`, `Gauss`, `Width`, `Level` | **Sony PlayStation 1 (PS1)** CXD2922Q SPU 4-bit XA ADPCM codec and 4-point Gaussian DAC interpolator lo-fi processor. |
| **[ym2612](effects/ym2612/ym2612.dsp)** | `YM2612` (`YM`) | `XXYM2612` (`07001210`) | `Model`, `Rate`, `Bits`, `Ladder`, `DMAJit`, `Drive`, `Level` | **Sega Genesis / Mega Drive** YM2612 9-bit ladder DAC, Z80 PCM rate/jitter, and analog output stage emulator. |

---

## Drive, Distortion & Tape Saturation

| Effect | Display (`Badge`) | ZD2 File (`ID`) | Knobs | Description |
|---|---|---|---|---|
| **[anlgdrv](effects/anlgdrv/anlgdrv.dsp)** | `ANLG DRV` (`AD`) | `XXANLGDR` (`07001170`) | `Dist`, `Fltr`, `Tight`, `Mix`, `Level` | Analog-modeled op-amp slew distortion with diode clipping and passive low-pass filter. |
| **[deskdrv](effects/deskdrv/deskdrv.dsp)** | `DESK DRV` (`DK`) | `XXDESKDR` (`07001130`) | `Gain`, `Low`, `Mid`, `High`, `Mix`, `Level` | Overdriven compact analog console channel-strip preamp with soft clipping and 3-band EQ. |
| **[octring](effects/octring/octring.dsp)** | `OCT RING` (`SH`) | `XXOCTRG` (`07001150`) | `Fuzz`, `Oct`, `Ring`, `Freq`, `Mix`, `Level` | Hellektro octave/ring-mod fuzz: full-wave rectifier octave gnarl, internal carrier ring modulator, and 4x oversampled gated velcro fuzz. |
| **[slewdrv](effects/slewdrv/slewdrv.dsp)** | `SLEW DRV` (`SL`) | `XXSLEWDR` (`07001120`) | `Dist`, `Fltr`, `Tight`, `Mix`, `Level` | 4x oversampled op-amp slew-rate limiter, hard diode clipper, thermal sag, and tone filter. |
| **[swedsaw](effects/swedsaw/swedsaw.dsp)** | `SWED SAW` (`SW`) | `XXSWDSAW` (`07001140`) | `Dist`, `Col L`, `Col H`, `Mix`, `Level` | High-gain Swedish chainsaw distortion with dual-band resonant mid/high gyrator EQ. |
| **[luxtape](effects/luxtape/luxtape.dsp)** | `LUX TAPE` (`LT`) | `XXLUXTAP` (`070012d0`) | `Format`, `Drive`, `Bias`, `Tone`, `Bump`, `Flutter`, `Hiss`, `Mix`, `Level` | 6-format 4x-oversampled stereo tape saturation (`30IPS`, `REEL`, `7.5IPS`, `CRO2`, `FERRIC`, `VHS`) with CHOW Jiles-Atherton hysteresis, FET bloom, capstan drag, Brownian drift, FM-to-AM dropouts, modulation noise, and parallel mix. |

---

## Filters & Vocal Front-End

| Effect | Display (`Badge`) | ZD2 File (`ID`) | Knobs | Description |
|---|---|---|---|---|
| **[svfflt](effects/svfflt/svfflt.dsp)** | `SVF FLT` (`SF`) | `XXSVFFLT` (`07001160`) | `Drive`, `Freq`, `Res`, `Level` | Resonant 2-pole SVF synth filter + `tanh` saturator for Zoom MS Plus. |
| **[vocalfe](effects/vocalfe/vocalfe.dsp)** | `VOCAL FE` (`VF`) | `XXVOCLFE` (`07001180`) | `HPF`, `Gate`, `Floor`, `DeEss`, `Drive`, `Level` | All-in-one vocal front-end: 2-pole Butterworth HPF, sidechain-filtered smart gate with hold and floor clamp, zero-latency relative split-band de-esser, and Padé `tanh` peak catcher. |

---

## Modulation & Pitch

| Effect | Display (`Badge`) | ZD2 File (`ID`) | Knobs | Description |
|---|---|---|---|---|
| **[rackptch](effects/rackptch/rackptch.dsp)** | `RACK PTC` (`RP`) | `XXRCKPTC` (`07001110`) | `V1 St`, `V1 Lv`, `V2 St`, `V2 Lv`, `V3 St`, `V3 Lv`, `Dry`, `Fdbk`, `Sprd`, `Level` | 3-voice dual-tap stereo micro-pitch shifter with 32 kHz / 12-bit rack DAC character and feedback. |
| **[tzflng](effects/tzflng/tzflng.dsp)** | `TZ FLNG` (`TZ`) | `XXTZFLNG` (`07001190`) | `ManMs`, `Env`, `Drift`, `Fdbk`, `Depth`, `Wide`, `Level` | Through-zero stereo vocal & tape flanger with external SDRAM delay lines and all-pass feedback dispersion. |
| **[xachr](effects/xachr/xachr.dsp)** | `XA CHR` (`XA`) | `XXXACHR` (`07001200`) | `Mode`, `Rate`, `Depth`, `Delay`, `Tone`, `Mix`, `Level` | **Sony PlayStation 1 (PS1)** 22.05 kHz 3-voice stereo modulation chorus (`DUAL`, `TRIO`, `NEGV`) with 16-bit saturation and warm low-pass rolloff. |

---

## Delays & Stutter

| Effect | Display (`Badge`) | ZD2 File (`ID`) | Knobs | Description |
|---|---|---|---|---|
| **[firecho](effects/firecho/firecho.dsp)** | `FIR ECHO` (`FE`) | `XXFIRECH` (`07001250`) | `FIR`, `Time`, `Fdbk`, `SatWrap`, `HPF`, `Attack`, `Mix`, `Level` | **Super Nintendo (SNES)** Sony S-DSP 32 kHz stereo echo with 8-tap signed 1.7 fixed-point FIR filter (`RAW`, `WARM`, `METAL`, `CAVE`), beat-sync, feedback HPF, BBD attack softening, and 16-bit sat/wrap. |
| **[rf5cdly](effects/rf5cdly/rf5cdly.dsp)** | `RF5C DLY` (`RF`) | `XXRF5CDL` (`07001230`) | `Mode`, `Time`, `Fdbk`, `Rate`, `Bits`, `Tone`, `Attack`, `Mix`, `Level` | **Sega CD / Mega-CD** Ricoh RF5C164 8-bit sign-magnitude PCM stereo ping-pong delay (up to 740 ms) with 4–32.55 kHz clock (lower clocks add random S&H clock jitter), and BBD attack softening. |
| **[stutrtch](effects/stutrtch/stutrtch.dsp)** | `STUT RTCH` (`SR`) | `XXSTUTRT` (`070011d0`) | `Slice`, `Ratch`, `RndMd`, `SRR`, `BRR`, `LPF`, `HPF`, `Level`, `Mix` | 3s SDRAM stutter & random ratchet looper (`UNLATCH` = retro grab, `LATCH` = auto transient) with random SRR/BRR, driven analog LPF, and clean HPF. |
| **[wtdelay](effects/wtdelay/wtdelay.dsp)** | `WT DELAY` (`WT`) | `XXWTDLY` (`07001270`) | `Rate`, `Pitch`, `Time`, `Depth`, `Mode`, `Decay`, `Tone`, `Attack`, `Mix`, `Level` | Live wavetable-capture stereo delay with gated 64-frame FIFO, ZOH playback, BPM-synced delayed echo trails, BBD attack softening, and dry/wet mix. |
| **[xadly](effects/xadly/xadly.dsp)** | `XA DLY` (`XA`) | `XXXADLY` (`070011f0`) | `Mode`, `Time`, `Fdbk`, `Tone`, `Mod`, `Grit`, `Attack`, `Mix`, `Level` | **Sony PlayStation 1 (PS1)** 22.05 kHz half-rate SPU / BBD hybrid stereo echo with 4 modes (`ECHO`, `PING`, `TAPE`, `DARK`), beat-synced subdivisions, and BBD attack softening. |

---

## Reverbs

| Effect | Display (`Badge`) | ZD2 File (`ID`) | Knobs | Description |
|---|---|---|---|---|
| **[luxhall](effects/luxhall/luxhall.dsp)** | `LUX HALL` (`LX`) | `XXLUXRVB` (`070012a0`) | `Decay`, `PreD`, `Damp`, `Mix`, `Size`, `Mod`, `Freeze`, `Level` | Full-SDRAM 8x8 modulated Hadamard FDN hall reverb with 8-stage diffusion, 370 ms pre-delay, and infinite freeze. |
| **[scsprvb](effects/scsprvb/scsprvb.dsp)** | `SCSP RVB` (`SC`) | `XXSCSPRV` (`07001220`) | `Mode`, `Decay`, `PreD`, `Damp`, `Pack`, `Mix`, `Level` | **Sega Saturn** Yamaha YMF292 SCSP 44.1 kHz programmable DSP reverb with `PACK`/`UNPACK` floating-point delay RAM compression, Hadamard FDN tank, and 5 presets. |
| **[xarvb](effects/xarvb/xarvb.dsp)** | `XA RVB` (`XA`) | `XXXARVB` (`070011b0`) | `Mode`, `Decay`, `PreD`, `Damp`, `Early`, `Mix`, `Level` | **Sony PlayStation 1 (PS1)** CXD2922Q SPU 22.05 kHz half-rate 16-bit hardware reverb with 5 space presets (`ROOM`, `STDO`, `HALL`, `SPCE`, `PIPE`) and momentary footswitch. |

---

## Physical Modeling / Resynthesis

| Effect | Display (`Badge`) | ZD2 File (`ID`) | Knobs | Description |
|---|---|---|---|---|
| **[sophwg](effects/sophwg/sophwg.dsp)** | `SOPH WG` (`SW`) | `XXSOPHWG` (`070011c0`) | `Matrl`, `Pitch`, `P.Env`, `Decay`, `Bite`, `Mix`, `Level` | SOPHIE-style 4-point morphing Karplus-Strong + comb + triggered pitch-envelope vocal synthesizer (`Rubber`, `Bubble`, `Squeaky Plastic`, `Inharmonic Metal`). |
