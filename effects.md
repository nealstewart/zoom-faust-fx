# `zoom-faust-fx` Effects Catalog

All `38` custom Faust DSP effects for the Zoom MS Plus series (`MS-70CDR+` / compatible MS Plus pedals), with attributions thanking the original circuit designers, DSP researchers, hardware architects, documentation authors, and artists behind each effect.

---

## Early Digital Audio Artifact Emulators

Effects dedicated purely to simulating vintage digital audio hardware artifacts—ADPCM codecs, sign-magnitude PCM, resistor-ladder crossover distortion, Z80/68k clock jitter, and scratched-CD read errors.

| Effect | Display (`Badge`) | ZD2 File (`ID`) | Knobs | Description | Credits / Thanks |
|---|---|---|---|---|---|
| **[brrdsp](effects/brrdsp/brrdsp.dsp)** | `BRR DSP` (`BR`) | `XXBRRDSP` (`07001260`) | `Model`, `Filter`, `Rate`, `Gauss`, `BrrGrit`, `Drive`, `Level` | **Super Nintendo (SNES)** Sony S-DSP 4-bit BRR ADPCM codec (`F0–F3` predictors), 4-point Gaussian interpolator, 4–32 kHz voice clock, and 4 output models. | Ken Kutaragi (SNES Sony S-DSP chip); Near (byuu) & Shay Green (blargg) (SPC700/BRR & Gaussian ROM documentation) |
| **[cdskip](effects/cdskip/cdskip.dsp)** | `CD SKIP` (`CD`) | `XXCDSKIP` (`070011e0`) | `Slice`, `Skip`, `Error`, `RndMd`, `Click`, `Width`, `LPF`, `Level`, `Mix` | Scratched-CD / failing Discman tracking-skip & CIRC read-error burst looper (`UNLATCH` = retro grab, `LATCH` = auto transient) with laser-hunt, stereo desync, and clean Butterworth LPF. | Markus Popp / Oval (scratched-CD skip & read-error aesthetic) |
| **[rf5ccrsh](effects/rf5ccrsh/rf5ccrsh.dsp)** | `RF5C CSH` (`RC`) | `XXRF5CRS` (`07001290`) | `Mode`, `Time`, `Wrap`, `Bits`, `ClkJit`, `Tone`, `Mix`, `Level` | **Sega CD / Mega-CD** delayed Ricoh RF5C164 sign-magnitude phase-wrap bit-crusher for variable bit-crushed rhythmic accenting. | Charles MacDonald & Genesis Plus GX / MAME contributors (Sega CD Ricoh RF5C164 PCM documentation) |
| **[rf5cfx](effects/rf5cfx/rf5cfx.dsp)** | `RF5C FX` (`RF`) | `XXRF5CFX` (`07001240`) | `Model`, `Rate`, `Bits`, `ClkJit`, `Tone`, `Drive`, `Level` | **Sega CD / Mega-CD** Ricoh RF5C164 8-bit sign-magnitude PCM lo-fi processor with 4–32.55 kHz clock, random S&H clock jitter, and 4 output stages. | Charles MacDonald & Genesis Plus GX / MAME contributors (Sega CD Ricoh RF5C164 PCM documentation) |
| **[xaspu](effects/xaspu/xaspu.dsp)** | `XA SPU` (`XA`) | `XXXASPU` (`070011a0`) | `Rate`, `ADPCM`, `Pred`, `Gauss`, `Width`, `Level` | **Sony PlayStation 1 (PS1)** CXD2922Q SPU 4-bit XA ADPCM codec and 4-point Gaussian DAC interpolator lo-fi processor. | Ken Kutaragi (PS1 CXD2922Q SPU XA-ADPCM & Gaussian DAC); Martin Korth (nocash) & Neill Corlett (PS1 SPU documentation) |
| **[ym2612](effects/ym2612/ym2612.dsp)** | `YM2612` (`YM`) | `XXYM2612` (`07001210`) | `Model`, `Rate`, `Bits`, `Ladder`, `DMAJit`, `Drive`, `Level` | **Sega Genesis / Mega Drive** YM2612 9-bit ladder DAC, Z80 PCM rate/jitter, and analog output stage emulator. | Nemesis & Alexey Khokholov (Nuke.YKT) (Sega Genesis YM2612 ladder DAC & silicon reverse-engineering) |

---

## Drive, Distortion, Dynamics & Tape Saturation

| Effect | Display (`Badge`) | ZD2 File (`ID`) | Knobs | Description | Credits / Thanks |
|---|---|---|---|---|---|
| **[busglue](effects/busglue/busglue.dsp)** | `BUS GLUE` (`BG`) | `XXBUSGLU` (`01001350`) | `Thresh`, `Ratio`, `Attack`, `Release`, `SC HPF`, `Makeup`, `Mix` | Transparent feed-forward stereo VCA mix-bus glue compressor with 2nd-order SC HPF, 4 dB soft knee, dual-stage auto-release, subtle VCA trim drift, and parallel mix. | Colin Sanders & Alan Smart (SSL 4000 G-series VCA mix-bus compressor) |
| **[bussat](effects/bussat/bussat.dsp)** | `BUS SAT` (`BS`) | `XXBUSSAT` (`01001360`) | `Thresh`, `Ratio`, `Drive`, `Makeup`, `Attack`, `SC HPF`, `Tone`, `Mix` | High-fidelity stereo VCA bus compressor with 4x oversampled polyphase anti-aliased analog transformer saturation, tone tilt, and phase-aligned parallel mix. | Colin Sanders & Alan Smart (SSL 4000 G-series VCA mix-bus compressor) |
| **[datdesk](effects/datdesk/datdesk.dsp)** | `DAT DESK` (`DT`) | `XXDATDSK` (`070012c0`) | `Trim`, `Low`, `Mid`, `High`, `DAT`, `Mix`, `Level` | Inspired by the 1990s Detroit live-to-DAT mixer-overdrive workflow: Tascam 424/M-series channel strip into a 1990s DAT front-end (op-amp buffer, steep AA filter, and hard 0 dBFS 16-bit ADC ceiling). |  |
| **[deskdrv](effects/deskdrv/deskdrv.dsp)** | `DESK DRV` (`DK`) | `XXDESKDR` (`07001130`) | `Gain`, `Low`, `Mid`, `High`, `Mix`, `Level` | Overdriven compact analog console channel-strip preamp with soft clipping and 3-band EQ. | Greg Mackie (Mackie 1202/CR-1604 console preamp circuit) |
| **[disruptor](effects/disruptor/disruptor.dsp)** | `DISRUPTOR` (`DR`) | `XXDISRPT` (`07001370`) | `Shape`, `Rate`, `Sens`, `Depth`, `Recov`, `Bleed` | Envelope-driven unipolar AM contact disruptor with 110 Hz sub anchor, bistable contact latch, squared RC recovery, and oxide-diode air-gap bleed. |  |
| **[gnaw](effects/gnaw/gnaw.dsp)** | `GNAW` (`GN`) | `XXGNAW` (`07001120`) | `Dist`, `Fltr`, `Tight`, `Mix`, `Level` | 4x oversampled ProCo RAT-style LM308 op-amp slew-rate limiter, silicon diode clipper, thermal sag, and backwards tone filter. | Scott Burnham & Steve Kiraly (ProCo RAT LM308/diode circuit) |
| **[luxtape](effects/luxtape/luxtape.dsp)** | `LUX TAPE` (`LT`) | `XXLUXTAP` (`070012d0`) | `Format`, `Drive`, `Bias`, `Tone`, `Bump`, `Flutter`, `Hiss`, `Mix`, `Level` | 6-format 4x-oversampled stereo tape saturation (`30IPS`, `REEL`, `7.5IPS`, `CRO2`, `FERRIC`, `VHS`) with CHOW Jiles-Atherton hysteresis, FET bloom, capstan drag, Brownian drift, FM-to-AM dropouts, modulation noise, and Strymon Deco-inspired parallel mix bloom. | Jatin Chowdhury (CHOW Tape Jiles-Atherton hysteresis model) |
| **[octring](effects/octring/octring.dsp)** | `OCT RING` (`SH`) | `XXOCTRG` (`07001150`) | `Fuzz`, `Oct`, `Ring`, `Freq`, `Mix`, `Level` | Hellektro octave/ring-mod fuzz: full-wave rectifier octave gnarl, internal carrier ring modulator, and 4x oversampled gated velcro fuzz. | Roger Mayer (Octavia full-wave rectifier octave-fuzz circuit) |
| **[peaklim](effects/peaklim/peaklim.dsp)** | `PEAK LIM` (`PL`) | `XXPEAKLM` (`01001380`) | `Gain`, `Ceil`, `Rel`, `Soft` | Transparent stereo lookahead brickwall output limiter (`1.45 ms` lookahead, ISP detector, `2 ms` peak hold, dual-stage `AUTO` release, optional soft knee, and hard DAC safety ceiling). |  |
| **[swedsaw](effects/swedsaw/swedsaw.dsp)** | `SWED SAW` (`SW`) | `XXSWDSAW` (`07001140`) | `Dist`, `Col L`, `Col H`, `Mix`, `Level` | High-gain Swedish chainsaw distortion with dual-band resonant mid/high gyrator EQ. | Yoshinori Ikegami (Boss HM-2 Heavy Metal gyrator-EQ distortion circuit) |
| **[wavefold](effects/wavefold/wavefold.dsp)** | `WAVEFLD` (`WF`) | `XXWVFLD` (`070012e0`) | `Mode`, `Fold`, `Sym`, `PreLP`, `Tone`, `Mix`, `Level` | 4x-oversampled ADAA West-Coast analog wavefolder (Buchla/Lockhart/Serge/Clip) with symmetry bias, pre-fold smoothing LPF, and post-fold tone. | Fabian Esqueda, Julian Parker & Vesa Valimaki (ADAA wavefolding); Don Buchla (Buchla 259 timbre wavefolder); Bryan Lockhart (Lockhart BJT wavefolder); Serge Tcherepnin (Serge Wave Multiplier) |

---

## Filters & Vocal Front-End

| Effect | Display (`Badge`) | ZD2 File (`ID`) | Knobs | Description | Credits / Thanks |
|---|---|---|---|---|---|
| **[svfflt](effects/svfflt/svfflt.dsp)** | `SVF FLT` (`SF`) | `XXSVFFLT` (`02001160`) | `Model`, `Mode`, `Drive`, `Freq`, `Res`, `Level` | 2x-oversampled 6-type ZDF analog filter (`CLEAN` SVF, Korg35 MS-20, Moog 24 dB Ladder, TB-303 Diode Ladder, Wasp CMOS, Sherman) with LP/BP/HP modes. | Vadim Zavalishin (TPT/ZDF filter theory); Will Pirkle (Korg35 & diode-ladder ZDF models); Andy Simper (Cytomic SVF); Lorenzo Della Cioppa (ZDF ladder feedback correction); Bob Moog (24 dB transistor ladder); Fumio Mieda (Korg35 MS-20); Tadao Kikumoto (TB-303 diode ladder); Chris Huggett (EDP Wasp CMOS filter); Herman Gillis (Sherman Filterbank) |
| **[vocalfe](effects/vocalfe/vocalfe.dsp)** | `VOCAL FE` (`VF`) | `XXVOCLFE` (`01001180`) | `HPF`, `Gate`, `Floor`, `DeEss`, `Drive`, `Level` | True-stereo all-in-one vocal front-end: dual 2-pole Butterworth HPF, stereo-linked smart gate with hold and floor clamp, 5.2 kHz LR2 relative split-band de-esser, and Padé `tanh` peak catcher. |  |

---

## Modulation & Pitch

| Effect | Display (`Badge`) | ZD2 File (`ID`) | Knobs | Description | Credits / Thanks |
|---|---|---|---|---|---|
| **[junochr](effects/junochr/junochr.dsp)** | `JUNO CHR` (`JN`) | `XXJNOCHR` (`06001310`) | `Mode`, `Rate`, `Depth`, `Tone`, `Noise`, `Mix`, `Level` | **Roland Juno-60 / 106 / Alpha Juno** analog MN3009 BBD stereo chorus (`I`, `II`, `I+II` 9.75 Hz rotary, and variable `ALPHA` rate) with 12 dB/oct BBD warmth and optional vintage hiss. | Hideki Izuchi, Kazuhisa Takahashi & Akira Matsui (Roland Juno-60/106 BBD chorus); Freek Sangster (Bucket-Brigade Device invention) |
| **[rackptch](effects/rackptch/rackptch.dsp)** | `RACK PTC` (`RP`) | `XXRCKPTC` (`06001110`) | `V1 St`, `V1 Lv`, `V2 St`, `V2 Lv`, `V3 St`, `V3 Lv`, `Dry`, `Fdbk`, `Sprd`, `Level` | Boss SE-50 Alg.12-inspired 3-voice dual-tap stereo micro-pitch shifter with 32 kHz / 12-bit rack DAC character and feedback. |  |
| **[solina](effects/solina/solina.dsp)** | `SOLINA` (`SO`) | `XXSOLINA` (`06001340`) | `Mode`, `Rate`, `Depth`, `Shimm`, `Tone`, `Mix`, `Level` | **ARP / Eminent Solina**-inspired 3-phase dual-LFO (`0.6 Hz` + `6 Hz`) triple-BBD string ensemble (`SOLNA`, `VP330`, `WIDE`, `MONO`) with 1970s BBD warmth. | Freek Sangster (Bucket-Brigade Device invention); Jürgen Haible (Solina Triple Chorus analysis & stereo expansion) |
| **[symph90](effects/symph90/symph90.dsp)** | `SYMPH 90` (`S9`) | `XXSYMP90` (`06001320`) | `Mode`, `Rate`, `Depth`, `Delay`, `Tone`, `Mix`, `Level` | **Yamaha SPX90** Preset #15 Symphonic-inspired 31.25 kHz 3-voice digital chorus (`SYMPH`, `DEEP` with cross-feedback, `DUAL`) with 12 kHz rack LPF and 16-bit character. |  |
| **[tzflng](effects/tzflng/tzflng.dsp)** | `TZ FLNG` (`TZ`) | `XXTZFLNG` (`06001190`) | `ManMs`, `Env`, `Drift`, `Fdbk`, `Depth`, `Wide`, `Level` | Through-zero stereo vocal & tape flanger with external SDRAM delay lines and all-pass feedback dispersion. | Richard Factor & Tony Agnello (Eventide Instant Flanger / H910); Geordie Walker / Killing Joke (post-punk comb-flange sound) |
| **[xachr](effects/xachr/xachr.dsp)** | `XA CHR` (`XA`) | `XXXACHR` (`06001200`) | `Mode`, `Rate`, `Depth`, `Delay`, `Tone`, `Mix`, `Level` | **Sony PlayStation 1 (PS1)** 22.05 kHz 3-voice stereo modulation chorus (`DUAL`, `TRIO`, `NEGV`) with 16-bit saturation and warm low-pass rolloff. | Ken Kutaragi (PS1 CXD2922Q SPU architecture); Martin Korth (nocash) & Neill Corlett (PS1 SPU documentation) |

---

## Delays, Granular & Stutter

| Effect | Display (`Badge`) | ZD2 File (`ID`) | Knobs | Description | Credits / Thanks |
|---|---|---|---|---|---|
| **[burrowdly](effects/burrowdly/burrowdly.dsp)** | `BURROW DL` (`BW`) | `XXBRWDLY` (`080012f0`) | `Voice`, `Route`, `Time`, `Sub`, `Fdbk`, `Tone`, `D2 Lv`, `Mix`, `Level`, `ON/OFF` | True-stereo dual digital delay inspired by the Strymon DIG: 24/96, ADM, and 12-bit voicings; Series, Ping-Pong, and Parallel routings; Golden Ratio & musical subdivisions; and bipolar repeat tone. |  |
| **[firecho](effects/firecho/firecho.dsp)** | `FIR ECHO` (`FE`) | `XXFIRECH` (`08001250`) | `FIR`, `Time`, `Fdbk`, `SatWrap`, `HPF`, `Attack`, `Mix`, `Level` | **Super Nintendo (SNES)** Sony S-DSP 32 kHz stereo echo with 8-tap signed 1.7 fixed-point FIR filter (`RAW`, `WARM`, `METAL`, `CAVE`), beat-sync, feedback HPF, BBD attack softening, and 16-bit sat/wrap. | Ken Kutaragi (SNES Sony S-DSP 8-tap FIR echo); Near (byuu) & Shay Green (blargg) (S-DSP echo documentation) |
| **[graindly](effects/graindly/graindly.dsp)** | `GRAINDLY` (`GD`) | `XXGRNDLY` (`080012b0`) | `Time`, `Size`, `Pitch`, `Mix`, `Spray`, `Fdbk`, `Tone`, `Attack`, `Level`, `ON/OFF` | Stereo 4-voice granular delay: 1.48 s shared SDRAM buffer, stepped pitch / reverse grains, spray clouds, and toned DC-safe regenerative feedback. | Curtis Roads (microsound & granular synthesis theory); Barry Truax (real-time granular synthesis) |
| **[luxadly](effects/luxadly/luxadly.dsp)** | `LUXA DLY` (`LX`) | `XXLUXADL` (`08001300`) | `Route`, `Time`, `Sub`, `Fdbk`, `SPU`, `Gauss`, `D2 Lv`, `Mix`, `Level`, `ON/OFF` | **Sony PlayStation 1 (PS1)** SPU dual digital delay (Strymon DIG-inspired Burrower engine): 4-bit XA ADPCM + inverse sample clock macro, bipolar 4-point Gaussian/ZOH+HPF DAC, Golden Ratio & rhythmic subdivisions, and Series/Ping-Pong/Parallel routing. | Ken Kutaragi (PS1 CXD2922Q SPU); Martin Korth (nocash) & Neill Corlett (PS1 SPU/XA-ADPCM docs) |
| **[rf5cdly](effects/rf5cdly/rf5cdly.dsp)** | `RF5C DLY` (`RF`) | `XXRF5CDL` (`08001230`) | `Mode`, `Time`, `Fdbk`, `Rate`, `Bits`, `Tone`, `Attack`, `Mix`, `Level` | **Sega CD / Mega-CD** Ricoh RF5C164 8-bit sign-magnitude PCM stereo ping-pong delay (up to 740 ms) with 4–32.55 kHz clock (lower clocks add random S&H clock jitter), and BBD attack softening. | Charles MacDonald & Genesis Plus GX / MAME contributors (Sega CD Ricoh RF5C164 PCM documentation) |
| **[stutrtch](effects/stutrtch/stutrtch.dsp)** | `STUT RTCH` (`SR`) | `XXSTUTRT` (`070011d0`) | `Slice`, `Ratch`, `RndMd`, `SRR`, `BRR`, `LPF`, `HPF`, `Level`, `Mix` | 3s SDRAM stutter & random ratchet looper (`UNLATCH` = retro grab, `LATCH` = auto transient) with random SRR/BRR, driven analog LPF, and clean HPF. |  |
| **[wtdelay](effects/wtdelay/wtdelay.dsp)** | `WT DELAY` (`WT`) | `XXWTDLY` (`08001270`) | `Rate`, `Pitch`, `Time`, `Depth`, `Mode`, `Decay`, `Tone`, `Attack`, `Mix`, `Level` | Live wavetable-capture stereo delay with gated 64-frame FIFO, ZOH playback, BPM-synced delayed echo trails, BBD attack softening, and dry/wet mix. | Wolfgang Palm (PPG wavetable synthesis) |
| **[xadly](effects/xadly/xadly.dsp)** | `XA DLY` (`XA`) | `XXXADLY` (`080011f0`) | `Mode`, `Time`, `Fdbk`, `Tone`, `Mod`, `Grit`, `Attack`, `Mix`, `Level` | **Sony PlayStation 1 (PS1)** 22.05 kHz half-rate SPU / BBD hybrid stereo echo with 4 modes (`ECHO`, `PING`, `TAPE`, `DARK`), beat-synced subdivisions, and BBD attack softening. | Ken Kutaragi (PS1 CXD2922Q SPU architecture); Martin Korth (nocash) & Neill Corlett (PS1 SPU documentation) |

---

## Reverbs

| Effect | Display (`Badge`) | ZD2 File (`ID`) | Knobs | Description | Credits / Thanks |
|---|---|---|---|---|---|
| **[luxhall](effects/luxhall/luxhall.dsp)** | `LUX HALL` (`LX`) | `XXLUXRVB` (`090012a0`) | `Decay`, `PreD`, `Damp`, `Mix`, `Size`, `Mod`, `Freeze`, `Level` | Full-SDRAM 8x8 modulated Hadamard FDN hall reverb with 8-stage diffusion, 370 ms pre-delay, and infinite freeze. | Manfred Schroeder (all-pass diffuser & comb reverberator); Michael Gerzon (unitary FDN reverb); Jean-Marc Jot (T60-matched FDN damping) |
| **[midivb2](effects/midivb2/midivb2.dsp)** | `MV2 RVB` (`MV`) | `XXMV2RVB` (`09001330`) | `Mode`, `Decay`, `PreDly`, `Mod`, `Tone`, `Mix`, `Level` | **Alesis MidiVerb II** 15 kHz / 16-bit Keith Barr reverb & multi-FX (`HALL` #01–29, `BLOOM` #45/#49 swell, `GATE` #30–39, `CHOR` #60–69). | Keith Barr (Alesis MidiVerb II DSP architecture & reverb algorithms) |
| **[scsprvb](effects/scsprvb/scsprvb.dsp)** | `SCSP RVB` (`SC`) | `XXSCSPRV` (`09001220`) | `Mode`, `Decay`, `PreD`, `Damp`, `Pack`, `Mix`, `Level` | **Sega Saturn** Yamaha YMF292 SCSP 44.1 kHz programmable DSP reverb with `PACK`/`UNPACK` floating-point delay RAM compression, Hadamard FDN tank, and 5 presets. | R. Belmont, ElSemi & Kingshriek (Sega Saturn YMF292 SCSP DSP documentation); Manfred Schroeder (all-pass diffusers); Michael Gerzon (Hadamard FDN reverb) |
| **[xarvb](effects/xarvb/xarvb.dsp)** | `XA RVB` (`XA`) | `XXXARVB` (`090011b0`) | `Mode`, `Decay`, `PreD`, `Damp`, `Early`, `Mix`, `Level` | **Sony PlayStation 1 (PS1)** CXD2922Q SPU 22.05 kHz half-rate 16-bit hardware reverb with 5 space presets (`ROOM`, `STDO`, `HALL`, `SPCE`, `PIPE`) and momentary footswitch. | Ken Kutaragi (PS1 CXD2922Q SPU hardware reverb engine); Martin Korth (nocash) & Neill Corlett (PS1 SPU reverb documentation) |

---

## Physical Modeling / Resynthesis

| Effect | Display (`Badge`) | ZD2 File (`ID`) | Knobs | Description | Credits / Thanks |
|---|---|---|---|---|---|
| **[sophwg](effects/sophwg/sophwg.dsp)** | `SOPH WG` (`SW`) | `XXSOPHWG` (`070011c0`) | `Matrl`, `Pitch`, `P.Env`, `Decay`, `Bite`, `Mix`, `Level` | SOPHIE-style 4-point morphing Karplus-Strong + comb + triggered pitch-envelope vocal synthesizer (`Rubber`, `Bubble`, `Squeaky Plastic`, `Inharmonic Metal`). | SOPHIE (hyper-tactile rubber/bubble/plastic/metal sound design); Kevin Karplus & Alex Strong (Karplus-Strong plucked-string synthesis) |
