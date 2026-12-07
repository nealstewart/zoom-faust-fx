# MS-70CDR+ Stock Effect Curation Plan

Inventory of all **149 stock effects** backed up from the MS-70CDR+ (`4.14 MB` total across `.ZD2` + `.ZIC` files in `C:\Users\neala\Documents\Zoom-MS-70CDR-Plus-Stock-Backup\files\` and `stomphacks-scratch/backup/files/`), seeded with **measured stereo routing**, community reputation, and synth/DAWless applicability notes to decide which stock effects to **Keep** and which to **Remove** to make room for custom `zoom-faust-fx` effects.

> **Stereo Preservation Reference:** Watch [Zoom MS-70CDR+ Stereo Demo: Every Effect](https://www.youtube.com/watch?v=eXUOL8dCcWo).

### Legend
- **Keep**: `No` (auto-marked for pure `Mono` effects), `Yes` (auto-marked for `High` / `Very High` stereo-capable effects), or `TBD` (to review together).
- **Mono/Stereo**: Measured routing from the MS-70CDR+ stereo routing chart (`Full Stereo`, `Dry Stereo + Wet Stereo Mix`, `Dry Stereo + Wet Mono`, `Wet Stereo Mix`, `Wet (L) + Dry (R)`, `Dry (L) + Wet (R)`, or `Mono`).
- **Size**: Combined `.ZD2` + `.ZIC` flash footprint on the pedal.
- **DSP%**: Stock `INFO` chunk DSP load estimate.
- **Custom Alt**: Existing true-stereo or upgraded custom effects in `zoom-faust-fx/effects/`.

---

## 1. Reverb (33 Effects — 1060 KB)

Zoom's spatial algorithms are widely considered the strongest part of the unit. Most reverbs output a stereo wet signal, though they generally sum the input to mono prior to reverberation.

| Keep | Mono/Stereo | Effect Name | ZD2 File | Size (KB) | DSP% | Reputation | Synth / DAWless Applicability | Custom Alt |
|---|---|---|---|---:|---:|---|---|---|
| Yes | Dry Stereo + Wet Mono | **AirReverb** | `AIR_C.ZD2` | 18.6 | 16.0% | Cult Favorite (Moved to Reverb on +) | High. Short early-reflection room simulator; adds physical depth without eating mix headroom. |  |
| Yes | Dry Stereo + Wet Mono | **Dual Reverb** | `DualRev.ZD2` | 46.0 | 103.1% | Well-Regarded (Eventide Space model) | High. Two layered spaces in one slot, saving DSP slots in complex ambient chains. |  |
| Yes | Dry Stereo + Wet Mono | **GateRevrb** | `GATERV_C.ZD2` | 29.7 | 50.2% | Well-Regarded (80s/Shoegaze staple) | High. Essential for 80s electro/EBM snares. |  |
| Yes | Dry Stereo + Wet Mono | **HD Hall** | `HDHALL_C.ZD2` | 24.0 | 64.8% | Workhorse / Studio Staple | Very High. Clean, dense algorithmic spaces that work well on mixer aux sends without washing out transients. | `luxhall` (True Stereo) |
| Yes | Dry Stereo + Wet Mono | **MangledVerb** | `MangleSp.ZD2` | 49.9 | 105.6% | Cult Classic (Eventide Space model) | Very High. Combines reverb with saturation/grit. Ideal for industrial, EBM, electro snares, and acid lines. |  |
| Yes | Dry Stereo + Wet Mono | **ModReverb** | `MODREV.ZD2` | 24.8 | 40.7% | Well-Regarded | High. Lush chorus-infused decay that pairs naturally with analog-style synth strings. |  |
| Yes | Dry Stereo + Wet Stereo Mix (Mono Off) | **ParticleR** | `PARTCL_C.ZD2` | 40.5 | 94.3% | Highly Regarded (Granular/pitch-mod) | High. Creates icy, shifting, granular tails behind arpeggios and ambient drones. |  |
| Yes | Dry Stereo + Wet Mono | **Plate** | `PLTREV_C.ZD2` | 24.2 | 51.3% | Well-Regarded | High. Smooth, bright tail that sits well on synth leads, vocals, and percussion. | `midivb2`, `scsprvb` |
| Yes | Dry Stereo + Wet Mono | **Reverse Reverb** | `ReversRv.ZD2` | 23.9 | 50.3% | Well-Regarded (Shoegaze / Lexicon RV-7) | High. Essential for psychedelic pad/percussion swells. |  |
| Yes | Dry Stereo + Wet Mono | **Shimmer Reverb** | `Shimmer.ZD2` | 38.4 | 115.6% | Well-Regarded (Strymon blueSky model) | High. Octave-up ambient tails; roll back high damping so bright synth waveforms don't get piercing. |  |
| Yes | Dry Stereo + Wet Mono | **Shimmer2 (Reverb+)** | `SHMR_PLT.ZD2` | 117.4 | 134.3% | Well-Regarded (Updated Shimmer+) | High. Continuously rising octave-up ambient tails (large 117 KB footprint). |  |
| Yes | Dry Stereo + Wet Mono | **SpaceHole** | `SPCHOL_C.ZD2` | 46.5 | 72.8% | Cult Classic (Eventide Blackhole model) | Very High. Massive, modulated decay; turns basic monosynth plucks into huge ambient washes. |  |
| No | Dry Stereo + Wet Stereo Mix (Stereo Depth) | **Tremolo Reverb** | `TremRv.ZD2` | 49.2 | 94.0% | Well-Regarded (Eventide Space TremoloVerb) | Medium-High. Combines rhythmic tremolo on the reverb tail; nice on ambient pads. |  |
| No | Dry Stereo + Wet Mono | **Ambience** | `AMBENC_C.ZD2` | 29.5 | 72.6% | Solid | Medium. Natural room ambience / glue for cohesive submixes. |  |
| No | Dry Stereo + Wet Mono | **Arena** | `Arena.ZD2` | 21.1 | 23.4% | Solid / Standard | Medium-High. Long, lush decays suited for pads and breakdowns, though less dense than HD Hall. |  |
| No | Dry Stereo + Wet Mono | **BrghtHall** | `BRGTHALL.ZD2` | 19.8 | 27.1% | Standard | Medium. Useful bread-and-butter bright hall, though often passed over in favor of HD Hall. |  |
| No | Dry Stereo + Wet Mono | **BrghtRoom** | `BRGTROOM.ZD2` | 19.8 | 24.6% | Solid / Underrated | Medium-High. Great for adding subtle acoustic realism to sterile digital drum machines. |  |
| No | Dry Stereo + Wet Mono | **Cave Reverb** | `CAVE.ZD2` | 27.3 | 56.3% | Niche / Lo-Fi | Low-Medium. Extreme or metallic reflections; mostly useful for experimental sound design. |  |
| No | Dry Stereo + Wet Mono | **Chamber** | `CHAMB_C.ZD2` | 26.7 | 56.6% | Solid | Medium. Good low-footprint glue for cohesive submixes. |  |
| No | Dry Stereo + Wet Mono | **Church** | `CHURCH_C.ZD2` | 31.2 | 73.8% | Solid / Standard | Medium-High. Long, lush decays suited for pads and breakdowns, though less dense than HD Hall. | `luxhall`, `midivb2` |
| No | Dry Stereo + Wet Mono | **Dyna Reverb** | `DynaRev.ZD2` | 33.0 | 62.8% | Solid (TC Nova Reverb ducking) | Medium-High. Dynamic/ducking reverb stays out of the way of busy synth lines. |  |
| No | Dry Stereo + Wet Mono | **EarlyRef** | `ERLREF_C.ZD2` | 22.9 | 25.0% | Niche / Utilitarian | Medium-High. Classic 80s gated/percussive snare and synth-brass thickening without a long tail. |  |
| No | Dry Stereo + Wet Mono (Stereo Out) | **Echo Reverb** | `Echo.ZD2` | 29.4 | 55.3% | Solid / Situational | Medium. Combined echo + reverb texture. |  |
| No | Dry Stereo + Wet Mono | **FD Spring** | `FDSPRING.ZD2` | 25.7 | 61.9% | Mixed (Passable for guitar, artificial) | Low-Medium. '65 Twin spring; rarely desired on synths except for dub/lo-fi percussion accents. |  |
| No | Dry Stereo + Wet Mono | **Hall** | `HALL_C.ZD2` | 21.4 | 27.1% | Standard | Medium. Useful bread-and-butter reverb, though often passed over in favor of HD Hall. | `luxhall`, `midivb2` |
| No | Dry Stereo + Wet Mono | **HoldRevrb** | `HLDVRB1U.ZD2` | 38.7 | 54.1% | Niche / Performance | Medium-High. Footswitch-controlled hold/freeze reverb for live ambient transitions. |  |
| No | Dry Stereo + Wet Mono | **Holy Reverb** | `HolyFLRB.ZD2` | 30.5 | 85.5% | Solid / Situational (EHX Holy Grail FLERB) | Medium-High. Combines reverb + flanger for metallic/psychedelic washes. |  |
| No | Dry Stereo + Wet Mono | **Lo-Fi Reverb** | `LOFI_REV.ZD2` | 32.4 | 77.9% | Solid / Situational (TC HOF Lo-Fi) | Medium-High. Lo-Fi adds gritty texture to clean digital tones. | `xarvb`, `scsprvb` |
| No | Dry Stereo + Wet Mono | **Room** | `ROOM_C.ZD2` | 21.4 | 24.6% | Solid / Underrated | Medium-High. Great for adding subtle acoustic realism to sterile digital drum machines. |  |
| No | Dry Stereo + Wet Mono | **Slap Back Reverb** | `SLAPBACK.ZD2` | 28.3 | 33.7% | Niche / Lo-Fi | Low-Medium. Short slap-back reflections; mostly useful for experimental sound design. |  |
| No | Dry Stereo + Wet Mono | **Spring** | `SPRING_C.ZD2` | 21.5 | 23.2% | Mixed (Passable for guitar, artificial) | Low-Medium. Metallic 'boing' is rarely desired on synths, except for dub/lo-fi percussion accents. |  |
| No | Dry Stereo + Wet Mono | **Spring '63** | `Spring63.ZD2` | 24.9 | 59.8% | Mixed (Passable for guitar, artificial) | Low-Medium. '63 Fender spring; rarely desired on synths except for dub/lo-fi percussion accents. |  |
| No | Dry Stereo + Wet Mono | **TiledRoom** | `TiledRm.ZD2` | 21.2 | 20.4% | Solid / Underrated | Medium-High. Great for adding subtle acoustic realism to sterile digital drum machines. |  |

---

## 2. Delay (29 Effects — 828 KB)

Delays offer up to 4 seconds of delay time and BPM sync (accessible via tap tempo or USB MIDI).

| Keep | Mono/Stereo | Effect Name | ZD2 File | Size (KB) | DSP% | Reputation | Synth / DAWless Applicability | Custom Alt |
|---|---|---|---|---:|---:|---|---|---|
| Yes | Full Stereo | **A-Pan DLY** | `APANDL_C.ZD2` | 29.8 | 25.4% | Solid | High. Bounces repeats across the stereo field without affecting the dry signal's center placement. |  |
| Yes | Dry Stereo + Wet Mono (Stereo Depth) | **DualDelay** | `DUADLY_C.ZD2` | 38.1 | 30.4% | Workhorse / Highly Regarded (TimeFactor) | Very High. Two independent delay lines; excellent for stereo rhythmic interplay across a synth bus. | `burrowdly`, `luxadly` |
| Yes | Dry Stereo + Wet Mono | **FilterDly** | `FLTDLY_C.ZD2` | 23.0 | 20.9% | Well-Regarded | High. Sweeps a resonant filter across the repeats; very musical on acid lines and chord stabs. |  |
| Yes | Dry Stereo + Wet Stereo Mix (Stereo Depth) | **FilterPPD** | `FLTERPPD.ZD2` | 36.4 | 46.2% | Well-Regarded (TimeFactor FilterPong) | High. Resonant filtered ping-pong repeats; very musical on acid lines and chord stabs. |  |
| Yes | Dry Stereo + Wet Mono | **ICE Delay** | `ICEDLY_C.ZD2` | 38.0 | 65.2% | Cult Classic (Strymon TimeLine ICE) | Very High. Slices and pitch-shifts repeats; turns simple synth sequences into complex polyrhythms. |  |
| Yes | Full Stereo | **LoFiDelay** | `LOFIDLY.ZD2` | 44.2 | 58.3% | Cult Classic (Strymon TimeLine) | Very High. Bit-crushed, filtered repeats; staple for dub techno chords and degraded percussion echoes. | `rf5cdly`, `xadly`, `firecho` |
| Yes | Dry Stereo + Wet Mono | **ModDelay** | `MODDLY_C.ZD2` | 21.4 | 19.1% | Well-Regarded | High. Adds lush chorus/vibrato pitch drift to repeats—great for widening dry monosynths. |  |
| Yes | Dry Stereo + Wet Mono | **ModDelay2** | `MODDLY2.ZD2` | 21.6 | 13.8% | Well-Regarded | High. Adjustable modulation depth for lush pitch-drifting repeats. |  |
| Yes | Dry Stereo + Wet Stereo Mix | **P-P Delay** | `PP_DLY_M.ZD2` | 19.2 | 14.2% | Workhorse / Standard | High. Ping-pong stereo widening for arpeggios and leads. |  |
| Yes | Dry Stereo + Wet Mono | **ReverseDL** | `RVRSDL_C.ZD2` | 21.6 | 14.6% | Well-Regarded | High. Turns sharp percussive synth hits and drum transients into backward swells. |  |
| Yes | Full Stereo | **StereoDly** | `STDELAY.ZD2` | 24.0 | 16.6% | Workhorse / Standard | High. True stereo L/R processing; reliable bread-and-butter widening for arpeggios and leads. |  |
| Yes | Dry Stereo + Wet Mono | **TapeEcho** | `TAPECH_C.ZD2` | 21.5 | 17.4% | Highly Regarded | Very High. Warm saturation and high-end roll-off; tames harsh digital oscillators and sits well on bass/leads. | `luxtape`, `xadly` |
| No | Dry Stereo + Wet Stereo Mix (Ping Pong) | **AnalogDly** | `ANDLY_C.ZD2` | 23.0 | 13.7% | Solid (BBD style) | Medium-High. Dark, muddy repeats that stay out of the way of busy synth arrangements. |  |
| No | Full Stereo (Stereo Out) | **DriveEcho** | `DRV_ECO.ZD2` | 37.7 | 105.6% | Niche / Gritty (EP-1 style) | Medium-High. Overdriven repeats; adds nice industrial/electro bite to drum loops (high DSP). |  |
| No | Dry Stereo + Wet Stereo Mix (Ping Pong) | **HoldDelay** | `HLDDLY_M.ZD2` | 36.1 | 14.6% | Niche / Experimental | Medium. Footswitch micro-looping/stutter hold delay for live glitch transitions. | `stutrtch`, `cdskip` |
| No | Dry Stereo + Wet Stereo Mix | **MultiTapD** | `MLTTPDLY.ZD2` | 23.8 | 20.4% | Solid | Medium-High. Complex rhythmic clusters; good for ambient washes or IDM percussion grooves. |  |
| No | Full Stereo (Stereo Out) | **SlapBackD** | `SLPBKD_C.ZD2` | 23.7 | 30.7% | Standard / Utilitarian | Low-Medium. Short rockabilly slapback; easily covered by other delays. |  |
| No | Full Stereo | **TremDelay** | `TREMDLY.ZD2` | 36.1 | 93.0% | Niche (Strymon TimeLine TREM) | Medium. Rhythmic tremolo modulation applied specifically to the echo trail. |  |
| No | Mono | **Ac TpEcho** | `AC_TPECH.ZD2` | 39.1 | 44.1% | Highly Regarded (Acoustic Tape model) | Very High. Warm tape echo with gentle acoustic voicing. |  |
| No | Dry Stereo + Wet Mono | **Delay** | `DELAY_C.ZD2` | 21.7 | 13.7% | Standard / Utilitarian | Low-Medium. Basic digital delay; generally outperformed by Dual, Stereo, or Tape Echo. |  |
| No | Dry Stereo + Wet Mono | **DynaDelay** | `DYNADLY.ZD2` | 22.3 | 18.1% | Solid / Utilitarian | Medium-High. Dynamic ducking delay keeps repeats clean under busy synth sequences. |  |
| No | Dry Stereo + Wet Mono | **PhaseDly** | `PHASDL_C.ZD2` | 28.0 | 29.7% | Niche | Medium. Rhythmic phaser modulation applied specifically to the echo trail. |  |
| No | Dry Stereo + Wet Mono | **Pitch DLY** | `PITDLY_C.ZD2` | 21.2 | 21.5% | Mixed | Medium. Creates arpeggiated pitch-shifted steps, though tracking can sound metallic on polyphonic chords. |  |
| No | Full Stereo / Dry Stereo + Wet Mono | **SlwAtkDly** | `SLATDL_C.ZD2` | 27.6 | 32.0% | Standard / Utilitarian | Low-Medium. Slow-attack swell delay; situational. |  |
| No | Dry Stereo + Wet Mono | **SmoothDly** | `SMS_DLY.ZD2` | 31.5 | 66.9% | Standard / Utilitarian (BOSS DD-20) | Low-Medium. Smooth basic delay; generally outperformed by Dual, Stereo, or Tape Echo. |  |
| No | Dry Stereo + Wet Mono | **SoftEcho** | `SOFTEC_C.ZD2` | 30.1 | 33.9% | Standard / Utilitarian | Low-Medium. Soft-toned basic echo; generally outperformed by Tape Echo or Dual Delay. |  |
| No | Dry Stereo + Wet Mono (Stereo Out) | **StompDly** | `STOMPDLY.ZD2` | 22.2 | 18.6% | Standard / Utilitarian | Low-Medium. Self-oscillating stomp delay; generally outperformed by Tape Echo or Dual Delay. |  |
| No | Mono | **TapeEcho3** | `TPEC3_C.ZD2` | 44.5 | 33.9% | Highly Regarded (Maestro EP-3 model) | Very High. Warm EP-3 tape saturation and high-end roll-off; tames harsh digital oscillators. | `luxtape` |
| No | Dry Stereo + Wet Mono | **TrgHldDly** | `TGHLDDLY.ZD2` | 21.1 | 14.8% | Niche / Experimental | Medium. Triggered sample-and-hold stutter delay for live glitch transitions. | `stutrtch`, `cdskip` |

---

## 3. Modulation (43 Effects — 1493 KB)

**Stereo Note:** Only a handful of modulation effects preserve true stereo input (`TriChorus`, `CoronaCho` / Green Chorus, `StereoCho`, `Detune`, `VinFLNGR`, `BaVinFLNG`, `DuoTrem`). Most classic pedal models sum inputs to mono or split wet/dry L/R.

| Keep | Mono/Stereo | Effect Name | ZD2 File | Size (KB) | DSP% | Reputation | Synth / DAWless Applicability | Custom Alt |
|---|---|---|---|---:|---:|---|---|---|
| Yes | Full Stereo | **CoronaCho** | `CRN_CHO.ZD2` | 82.4 | 27.4% | Well-Regarded (TC Corona / Green Chorus) | High. Transparent, wide stereo chorus that preserves low-end punch better than vintage models (82 KB). |  |
| Yes | Dry Stereo + Wet Mono | **Detune** | `DETUNE_C.ZD2` | 18.4 | 14.8% | Highly Regarded | Very High. Micro-pitch shift without LFO warble; best way to thicken synth basses and leads in stereo. |  |
| Yes | Full Stereo (Stereo Link) | **Duo Phase** | `DUOPHA1U.ZD2` | 22.9 | 24.6% | Highly Regarded | Very High. Dual-LFO phaser (series/parallel); huge liquid movement on pads and acid lines. |  |
| Yes | Dry Stereo + Wet Mono | **Ensemble** | `ENSEMBLE.ZD2` | 63.4 | 18.6% | Solid | High. Classic string-machine ensemble swirl; great on sawtooth pads (63 KB). | `solina` (True Stereo) |
| Yes | Dry Stereo + Wet Mono | **SilkyCho** | `SILKYCHO.ZD2` | 85.8 | 39.7% | Well-Regarded | High. 2-band detune + chorus shimmering texture tailored for lush synth pads (86 KB). |  |
| Yes | Dry Stereo + Wet Mono | **Slicer** | `SLICER_C.ZD2` | 18.6 | 20.7% | Highly Regarded (BOSS SL-20 style) | High. Rhythmic step-sequenced amplitude gate; turns static drone chords into trance/electro rhythms. |  |
| Yes | Dry Stereo + Wet Mono | **StereoCho** | `STCHO_C.ZD2` | 18.0 | 18.7% | Solid (True Stereo) | High. Clear true-stereo chorus; reliable bread-and-butter widening. |  |
| Yes | Full Stereo | **TriChorus** | `CRNTRI_C.ZD2` | 23.8 | 31.3% | Highly Regarded (TC Corona Tri-Chorus) | Very High. Lush, multi-voice rack-style chorus; instant Juno-style width for thin monosynths and strings. | `junochr`, `symph90`, `solina` |
| Yes | Dry Stereo + Wet Mono | **Vibrato** | `VIBRAT_C.ZD2` | 17.8 | 18.5% | Well-Regarded | High. Subtle depth/rate turns sterile digital oscillators into drifting, tape-aged analog tones. |  |
| No | Wet (L) + Dry (R) (Stereo Out) | **AnalogCho** | `ANA234_C.ZD2` | 24.8 | 23.8% | Mixed to Good (Analog Chorus) | Medium. Good vintage character, but sums stereo inputs to mono—use on mono synth voices. |  |
| No | Wet (L) + Dry (R) (Stereo Out) | **CE_Cho5** | `CE_CHO5.ZD2` | 68.5 | 22.9% | Mixed to Good (BOSS CE-5) | Medium. Good vintage character, but sums stereo inputs to mono (69 KB). |  |
| No | Dry Stereo + Wet Stereo Mix | **Chorus** | `CHORUS_C.ZD2` | 17.3 | 16.9% | Mixed to Good | Medium. Sums stereo inputs to mono or splits dry/wet L/R—use on mono synth voices. |  |
| No | Full Stereo (Serial/Stereo Link) | **DuoTrem** | `DUOTREM.ZD2` | 80.4 | 11.6% | Solid (True Stereo) | Medium-High. Complex polyrhythmic volume pulses across the stereo field (80 KB). |  |
| No | Dry (L) + Wet (R) (Stereo Modes) | **GEMINOS** | `GEMINOS.ZD2` | 23.6 | 26.0% | New on + / Mixed | Medium. Real-time double-tracker; useful for widening mono vocal/synth leads. |  |
| No | Dry Stereo + Wet Mono | **Ba AnaOct** | `B_MOCT.ZD2` | 22.7 | 42.0% | Weakest Link | Low-Medium. Modulated analog bass octaver; monophonic. |  |
| No | Dry Stereo + Wet Mono | **Ba Chorus** | `B_CHORUS.ZD2` | 70.2 | 19.7% | Mixed to Good (Bass Chorus) | Medium. Low-cut bass chorus, but sums stereo inputs to mono (70 KB). |  |
| No | Mono | **Ba Detune** | `B_DETUNE.ZD2` | 20.1 | 30.4% | Solid (Bass Detune) | Medium-High. Bass micro-pitch thickening; note Detune is True Stereo whereas Bass Detune sums to mono. |  |
| No | Dry Stereo + Wet Mono | **Ba_Ensmbl** | `B_ENSMBL.ZD2` | 63.6 | 19.2% | Solid | Medium-High. Bass string-ensemble swirl (64 KB). |  |
| No | Dry Stereo + Wet Mono | **BaFlanger** | `B_FLNGR.ZD2` | 77.9 | 16.8% | Solid (ADA Bass Flanger) | Medium. Bass flanger with wet/dry mix (78 KB). |  |
| No | Mono | **BaOctaver** | `B_OCTAVE.ZD2` | 15.0 | 18.7% | Weakest Link | Low-Medium. Bass -1 octave tracker; monophonic. |  |
| No | Mono | **BaVinFLNG** | `B_VFLNG.ZD2` | 20.9 | 18.5% | Solid (True Stereo Bass Flanger) | Medium-High. True-stereo MXR-style flanger with low-cut control. |  |
| No | Dry Stereo + Wet Mono | **BendCho** | `BENDC_C.ZD2` | 16.0 | 21.7% | Niche | Low-Medium. Pitch-bending triggered chorus; quirky on mono synth leads. |  |
| No | Mono | **BF Flanger 2** | `BFFLNGR2.ZD2` | 22.7 | 21.6% | Solid (BOSS BF-2) | Medium-High. Classic metallic flanger sweeps on drums and leads. |  |
| No | Dry Stereo + Wet Mono (Stereo Out) | **ChorusOne** | `SUPERC_C.ZD2` | 20.0 | 21.1% | Mixed to Good (BOSS CH-1) | Medium. Good vintage character, but sums stereo inputs to mono—use on mono synth voices. |  |
| No | Mono | **CloneCho** | `CLONECHO.ZD2` | 17.6 | 25.6% | Mixed to Good (EHX Small Clone) | Medium. Good vintage character, but sums stereo inputs to mono—use on mono synth voices. |  |
| No | Mono | **DynaFLNGR** | `DYNFLNGR.ZD2` | 21.7 | 19.0% | Solid / Niche | Medium. Envelope-controlled dynamic flanger. |  |
| No | Dry Stereo + Wet Mono | **Flanger** | `FLANGER.ZD2` | 20.2 | 15.0% | Solid (ADA Flanger) | Medium-High. Metallic jet-plane sweeps; great on hi-hats, noise sweeps, and EBM basslines. | `tzflng` (True Stereo) |
| No | Dry Stereo + Wet Mono | **HPS** | `HPS_C.ZD2` | 18.7 | 16.6% | Weakest Link | Low-Medium. Intelligent pitch shifter; prone to glitches on complex chords—best for lo-fi grit. |  |
| No | Mono | **Kick FLNG** | `KKFLNG1U.ZD2` | 24.4 | 17.4% | Niche / Performance | Medium. Footswitch-triggered jet flanger sweeps for live builds. |  |
| No | Mono | **MirageCho** | `MIRAGECH.ZD2` | 18.9 | 16.8% | Well-Regarded | High. Shimmering chorus texture tailored for lush synth pads. |  |
| No | Mono | **Octaver** | `OCTAVE_C.ZD2` | 15.6 | 16.8% | Weakest Link | Low-Medium. -1/-2 octave tracking; glitches on chords—best on mono bass/leads or lo-fi grit. |  |
| No | Mono | **ORG Trem** | `TREMOLO.ZD2` | 29.6 | 21.9% | Solid (Orange Tremolo) | Medium. Classic amp-style tremolo. |  |
| No | Mono | **Phaser** | `PHASER_C.ZD2` | 18.8 | 18.7% | Solid / Standard | Medium-High. Classic 4/8-stage sweeps; good for electric piano patches and resonant leads. |  |
| No | Dry Stereo + Wet Mono | **PolyOct** | `PLYOCT.ZD2` | 96.5 | 34.9% | Weakest Link (Improved on +) | Low-Medium. Polyphonic octaver; large footprint (97 KB). |  |
| No | Dry Stereo + Wet Mono | **PolyShift** | `PLYLIGHT.ZD2` | 99.1 | 34.9% | Weakest Link (Improved on +) | Low-Medium. Polyphonic pitch shifter; still slightly metallic on synth chords (99 KB). |  |
| No | Dry Stereo + Wet Mono | **RingMod** | `RINGMOD.ZD2` | 17.0 | 11.9% | Niche / Aggressive | Medium-High. Inharmonic bell/metallic clangs; great for industrial percussion and dissonant FM textures. |  |
| No | Mono | **StonePha** | `STONEPHA.ZD2` | 24.2 | 19.5% | Solid / Classic (EHX Small Stone) | Medium-High. Classic warm OTA phaser sweeps for pads, Rhodes, and acid. |  |
| No | Mono | **SwellVibe** | `SWELLVIB.ZD2` | 19.7 | 24.4% | Well-Regarded | High. Delayed/swell pitch vibrato for expressive analog-style synth leads. |  |
| No | Mono | **TheVibe** | `THEVIB_C.ZD2` | 17.1 | 24.4% | Well-Regarded (Uni-Vibe model) | Medium-High. Throbbing, asymmetrical phase/vibrato; adds organic groove to chords and basses. |  |
| No | Mono | **Tremolo** | `TREM70.ZD2` | 17.8 | 6.9% | Solid | Medium. Basic classic tremolo. |  |
| No | Dry Stereo + Wet Mono | **VinFLNGR** | `VINFLN_C.ZD2` | 19.1 | 14.8% | Solid (MXR M-117R / True Stereo) | Medium-High. True-stereo analog flanger; great on stereo buses, hi-hats, and EBM basslines. | `tzflng` (True Stereo) |
| No | Mono | **VintageCE** | `VTGCE.ZD2` | 64.6 | 19.5% | Mixed to Good (BOSS CE-1) | Medium. Good vintage character, but sums stereo inputs to mono (65 KB). | `junochr` (True Stereo) |
| No | Mono | **WarpPhase** | `WRPPHASE.ZD2` | 17.3 | 22.6% | Solid / Niche | Medium. One-way barberpole-style phaser sweep. |  |

---

## 4. Dynamics (13 Effects — 269 KB)

**Important Caveat:** Every compressor on the MS-70CDR+ sums the input signal to mono. Use them on mono synth voices or early in the chain before stereo effects (or use custom true-stereo `busglue` / `bussat`). Only the Noise Gates (`ZNR`, `NoiseGate`, `Dirty Gate`) preserve true stereo.

| Keep | Mono/Stereo | Effect Name | ZD2 File | Size (KB) | DSP% | Reputation | Synth / DAWless Applicability | Custom Alt |
|---|---|---|---|---:|---:|---|---|---|
| Yes | Full Stereo | **Dirty Gate** | `DirtGate.ZD2` | 13.6 | 6.7% | Well-Regarded (True Stereo) | High. Adds vintage gated-reverb-style abrupt cutoffs in true stereo. |  |
| Yes | Full Stereo | **NoiseGate** | `N_GATE.ZD2` | 26.0 | 17.0% | Well-Regarded (True Stereo) | High. Essential in noisy DAWless rigs; clean stereo noise gate. |  |
| Yes | Full Stereo | **ZNR** | `ZNR.ZD2` | 28.2 | 10.9% | Well-Regarded (True Stereo) | High. Essential in noisy DAWless rigs; transparent noise reduction. |  |
| No | Mono | **160 Comp** | `160_COMP.ZD2` | 18.1 | 31.6% | Highly Regarded (dbx 160A model) | High (Mono). Aggressive transient snap and punch; great on drum machines and punchy synth basses. | `busglue`, `bussat` (True Stereo) |
| No | Mono | **Comp** | `COMP.ZD2` | 15.6 | 13.9% | Guitar-Centric (MXR Dyna Comp) | Low. Colored, squishy guitar-style dynamics that tend to squash synth transients. |  |
| No | Mono | **DualComp** | `DUAL_CMP.ZD2` | 17.5 | 20.3% | Solid / Utilitarian | Medium (Mono). Dual-band low/high leveling (mono only). |  |
| No | Mono | **GrayComp** | `GRAYCOMP.ZD2` | 20.8 | 32.8% | Guitar-Centric (Ross Compressor) | Low. Colored, squishy guitar-style dynamics that tend to squash synth transients. |  |
| No | Mono | **Limiter** | `Limiter.ZD2` | 17.9 | 13.6% | Utilitarian | Medium (Mono). Prevents runaway filter resonance from clipping downstream mixers. |  |
| No | Mono | **MB Comp** | `MB_COMP.ZD2` | 32.4 | 52.1% | Solid / Utilitarian (EBS MultiComp MB) | Medium (Mono). Multiband leveling for dynamic synth voices (mono only). | `busglue`, `bussat` (True Stereo) |
| No | Mono | **OptComp** | `OPTCOMP.ZD2` | 16.6 | 31.8% | Guitar-Centric (Optical Comp) | Low. Colored, squishy guitar-style dynamics that tend to squash synth transients. |  |
| No | Mono | **Orange Limiter** | `OrangLim.ZD2` | 13.6 | 36.2% | Utilitarian (Orange Squeezer) | Low-Medium (Mono). Colored vintage limiter. |  |
| No | Mono | **RackComp** | `RACKCOMP.ZD2` | 19.6 | 18.2% | Solid / Utilitarian | Medium (Mono). Detailed leveling for dynamic resonant filter sweeps (mono only). | `busglue`, `bussat` (True Stereo) |
| No | Mono | **SlowATTCK** | `SLWATK.ZD2` | 28.7 | 13.5% | Niche | Low-Medium. Volume swell envelope; redundant on synths with EGs, though useful on external samples. |  |

---

## 5. Filter & EQ (23 Effects — 422 KB)

**Important Caveat:** Only the two Stereo Graphic EQs (`St Gt GEQ`, `St Ba GEQ`) and `Exciter` process true stereo. All resonant filters and parametric EQs sum to mono.

| Keep | Mono/Stereo | Effect Name | ZD2 File | Size (KB) | DSP% | Reputation | Synth / DAWless Applicability | Custom Alt |
|---|---|---|---|---:|---:|---|---|---|
| Yes | Dry Stereo + Wet Mono | **RndmFLTR** | `RNDMFLTR.ZD2` | 19.0 | 20.5% | Well-Regarded | High (Mono). Sample-and-hold random filter sweeps; great for animating static pads or loops. |  |
| Yes | Full Stereo | **St Ba GEQ** | `STBGEQ1U.ZD2` | 21.8 | 18.4% | Essential / Workhorse | Very High. True stereo 7-band bass-focused EQ; indispensable for sculpting low-end / reverb mud. |  |
| Yes | Full Stereo | **St Gt GEQ** | `STGTGE1U.ZD2` | 19.4 | 26.9% | Essential / Workhorse | Very High. True stereo 6-band EQ; indispensable at end of chain for cutting reverb mud or taming harshness. |  |
| Yes | Full Stereo | **Exciter** | `EXCITER.ZD2` | 15.6 | 21.7% | Solid (True Stereo) | Medium-High. Adds high-frequency harmonic sheen and presence to dull samples or dark analog mixes. |  |
| No | Mono | **A-Filter** | `A_FILTER.ZD2` | 18.5 | 18.0% | Solid (Envelope) | Medium (Mono). Sharp envelope-triggered resonance filter on percussive basses and clavinets. |  |
| No | Mono | **AutoWah** | `AUTOWAH.ZD2` | 18.2 | 17.6% | Guitar-Centric | Low-Medium (Mono). Formant/wah sweeps; occasionally fun on acid lines, otherwise guitar-focused. |  |
| No | Mono | **Bass Cry** | `BA_CRY.ZD2` | 17.4 | 24.2% | Guitar-Centric | Low-Medium (Mono). Bass talking-modulator vocal wah; guitar/bass-focused. |  |
| No | Mono | **BassA-Wah** | `B_ATWAH.ZD2` | 16.0 | 17.7% | Guitar-Centric | Low-Medium (Mono). Bass auto-wah with dry blend; guitar/bass-focused. |  |
| No | Mono | **BassGEQ** | `BA_GEQ1U.ZD2` | 19.4 | 13.5% | Standard / Redundant | Low. Mono 7-band EQ; superseded by Stereo Bass Graphic EQ. |  |
| No | Mono | **BassPEQ** | `BA_PEQ.ZD2` | 16.9 | 10.5% | Mixed (Reduced to 1-band on +) | Low-Medium. Mono-summed 1-band bass PEQ; largely superseded by Stereo Bass Graphic EQ. |  |
| No | Mono | **Bottom B** | `Bottom_B.ZD2` | 15.5 | 14.6% | Utilitarian / Niche | Low-Medium. Loudness-style low/high boost. |  |
| No | Dry Stereo + Wet Mono | **Comb Filter** | `CombFLTR.ZD2` | 19.9 | 11.3% | Solid | Medium-High (Mono). Adds metallic flange-like comb resonance. |  |
| No | Dry Stereo + Wet Mono | **CryFilter** | `CRY.ZD2` | 17.3 | 14.8% | Guitar-Centric | Low-Medium (Mono). Talking-modulator vocal wah; occasionally fun on acid lines. |  |
| No | Mono | **Gt GEQ** | `GT_GEQ1U.ZD2` | 20.5 | 14.8% | Standard / Redundant | Low. Mono 6-band EQ; superseded by Stereo Guitar Graphic EQ. |  |
| No | Mono | **LFO FLTR** | `LFO_FLTR.ZD2` | 18.4 | 21.5% | Solid | Medium-High (Mono). Cyclical LFO filter movement on basic waveforms. |  |
| No | Mono | **LowPassFL** | `LOWPASSF.ZD2` | 19.2 | 20.3% | Solid | Medium-High (Mono). Envelope-controlled low-pass filter. | `svfflt` (True Stereo) |
| No | Mono | **ParaEQ** | `PARAEQ5G.ZD2` | 17.6 | 12.7% | Mixed (Reduced to 1-band on +) | Low-Medium. Mono-summed surgical notch/boost; largely superseded by the Stereo Graphic EQs. |  |
| No | Mono | **Reso FLTR** | `RESONANC.ZD2` | 18.2 | 19.9% | Solid (Envelope) | Medium (Mono). Envelope-triggered resonant sweeps on percussive synth basses. |  |
| No | Mono | **SeqFLTR** | `SEQFLTR.ZD2` | 21.8 | 21.3% | Well-Regarded (Z.Vex Seek-Wah) | High (Mono). Sequenced step-filter sweeps; great for animating static pads or loops. |  |
| No | Mono | **SlowFLTR** | `SlowFLTR.ZD2` | 19.9 | 27.1% | Guitar-Centric | Low-Medium (Mono). Picking-triggered slow filter sweep. |  |
| No | Mono | **Splitter** | `SPLITTER.ZD2` | 17.0 | 13.9% | Utilitarian / Niche | Medium. Splits signal into high/low bands with mix balance. |  |
| No | Mono | **StepFLTR** | `STEP5G.ZD2` | 17.0 | 19.9% | Well-Regarded | High (Mono). Modular-style stepped filter sweeps; great for animating static pads or loops. |  |
| No | Mono | **Z TronFLT** | `Z_TRON.ZD2` | 17.0 | 17.5% | Solid (Q-Tron / Mutron style) | Medium (Mono). Funky envelope-triggered LP sweeps on percussive synth basses. |  |

---

## 6. SFX (8 Effects — 170 KB)

Utility, panning, lo-fi, and novelty effects. `LineSel` and `AutoPan` are true stereo workhorses; `Bomber`, `MonoSynth`, and `Z-Organ` are prime removal candidates.

| Keep | Mono/Stereo | Effect Name | ZD2 File | Size (KB) | DSP% | Reputation | Synth / DAWless Applicability | Custom Alt |
|---|---|---|---|---:|---:|---|---|---|
| Yes | Full Stereo | **AutoPan** | `AUTOPN_C.ZD2` | 17.4 | 10.2% | Solid (True Stereo) | High. Smooth stereo movement for electric pianos, pads, and percussion elements. |  |
| Yes | Full Stereo | **LineSel** | `LINESEL.ZD2` | 11.4 | 10.2% | Essential / Workhorse (True Stereo) | Very High. Master loop bypass inside a 6-effect chain, letting you toggle multiple stacked FX at once live. |  |
| Yes | Wet Stereo Mix | **RtCloset** | `RTCLOSET.ZD2` | 24.9 | 31.2% | Solid (Leslie speaker sim) | Medium. Classic organ/electric piano rotary swirl; works nicely on sustained synth chords. |  |
| No | Mono | **BitCrush** | `BITCRUSH.ZD2` | 15.8 | 7.9% | Solid / Lo-Fi | Medium-High. Classic sample-rate/bit-depth lo-fi crunch (also covered in stereo by custom `zoom-faust-fx` effects). | `rf5cfx`, `rf5ccrsh`, `brrdsp`, `xaspu`, `ym2612` |
| No | Dry Stereo + Wet Mono | **Bomber** | `BOMBER.ZD2` | 32.7 | 21.1% | Gimmicky / Dated | Low. Explosion sound effect; generally avoided in synth setups (33 KB). |  |
| No | Mono | **LoopRoll** | `LOOPROLL.ZD2` | 30.7 | 13.6% | New on + / Mixed | Medium-High. Momentary beat-repeat/stutter effect when holding the footswitch—handy for live transitions. | `stutrtch`, `cdskip` |
| No | Dry Stereo + Wet Mono | **MonoSynth** | `MONOSYN.ZD2` | 17.6 | 9.3% | Gimmicky / Dated | Low. Monophonic guitar-to-synth tracker; redundant/unusable in synth setups. |  |
| No | Mono | **Z-Organ** | `Z_ORGAN.ZD2` | 19.7 | 21.4% | Gimmicky / Dated | Low. Dated organ simulator; generally avoided in synth setups. |  |
