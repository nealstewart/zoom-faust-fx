"""Project store for loading/saving effects, starter templates, and dry samples."""

from __future__ import annotations

import json
import re
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parent.parent.parent
DEFAULT_EFFECTS_DIR = ROOT / "effects"
DEFAULT_SAMPLES_DIR = ROOT / "samples"

ICON_SIZE = 32

TEMPLATES: list[dict[str, Any]] = [
    {
        "id": "clean_gain",
        "name": "Clean Gain",
        "filename": "XXMYGAIN",
        "description": "Simple stereo gain stage with smooth parameter control",
        "dsp_code": """declare name "MyGain";
declare filename "XXMYGAIN";
declare description "Clean stereo gain stage";

import("stdfaust.lib");

gain = hslider("Gain", 50, 0, 100, 1) : /(50.0) : si.smoo;
process = *(gain), *(gain);
""",
    },
    {
        "id": "soft_overdrive",
        "name": "Soft Overdrive",
        "filename": "XXODRIVE",
        "description": "Warm cubic soft-clipping overdrive with tone & level",
        "dsp_code": """declare name "SoftDrive";
declare filename "XXODRIVE";
declare description "Warm cubic soft-clipping overdrive with tone and level";

import("stdfaust.lib");

drive = hslider("Drive", 45, 0, 100, 1) : /(100.0) : si.smoo;
tone  = hslider("Tone", 65, 0, 100, 1) : /(100.0) : si.smoo;
level = hslider("Level", 70, 0, 100, 1) : /(100.0) : si.smoo;

cutoff = 700.0 + tone * 5800.0;
pre = 1.0 + drive * 9.0;
chan = *(pre) : ef.cubicnl_nodc(0.5, 0.0) : fi.lowpass(1, cutoff) : *(level * 1.1);

process = chan, chan;
""",
    },
    {
        "id": "svf_filter",
        "name": "Resonant SVF",
        "filename": "XXSVFFLT",
        "description": "Stereo resonant lowpass state-variable filter with wet/dry mix",
        "dsp_code": """declare name "ResoSVF";
declare filename "XXSVFFLT";
declare description "Stereo resonant lowpass state-variable filter";

import("stdfaust.lib");

freq = hslider("Cutoff", 55, 0, 100, 1) : /(100.0) : si.smoo;
reso = hslider("Reso", 40, 0, 100, 1) : /(100.0) : si.smoo;
mix  = hslider("Mix", 100, 0, 100, 1) : /(100.0) : si.smoo;

fc = 120.0 * pow(2.0, freq * 6.2);
q  = 0.707 + reso * 6.5;

flt = fi.svf.lp(fc, q);
process = ef.dryWetMixer(mix, (flt, flt));
""",
    },
    {
        "id": "stereo_delay",
        "name": "Stereo Delay",
        "filename": "XXSTDLY",
        "description": "Power-of-two stereo feedback delay with tone damping",
        "dsp_code": """declare name "StereoDly";
declare filename "XXSTDLY";
declare description "Stereo feedback delay with high-cut damping";

import("stdfaust.lib");

time_p = hslider("Time", 35, 1, 100, 1) : /(100.0) : si.smoo;
fb     = hslider("Feedback", 42, 0, 92, 1) : /(100.0) : si.smoo;
tone   = hslider("Tone", 60, 0, 100, 1) : /(100.0) : si.smoo;
mix    = hslider("Mix", 40, 0, 100, 1) : /(100.0) : si.smoo;

maxDel = 32768; // power-of-two required on C674x
dL = 1200.0 + time_p * 26000.0;
dR = 1200.0 + time_p * 21000.0;
lpCut = 900.0 + tone * 7500.0;

delayLine(d) = (+ : de.fdelay(maxDel, d) : fi.lowpass(1, lpCut)) ~ *(fb);
process = ef.dryWetMixer(mix, (delayLine(dL), delayLine(dR)));
""",
    },
    {
        "id": "hall_reverb",
        "name": "Zoom Freeverb",
        "filename": "XXZVERB",
        "description": "Stereo Freeverb using C674x-safe zm_freeverb from zoom.lib",
        "dsp_code": """declare name "ZoomVerb";
declare filename "XXZVERB";
declare description "Stereo Freeverb using zoom.lib";

import("stdfaust.lib");
import("zoom.lib");

room  = hslider("Room", 60, 0, 100, 1) : /(100.0) : si.smoo;
damp  = hslider("Damp", 45, 0, 100, 1) : /(100.0) : si.smoo;
width = hslider("Width", 80, 0, 100, 1) : /(100.0) : si.smoo;
mix   = hslider("Mix", 45, 0, 100, 1) : /(100.0) : si.smoo;

process = ef.dryWetMixer(mix, zm_freeverb(room, damp, width));
""",
    },
    {
        "id": "stereo_chorus",
        "name": "Stereo Chorus",
        "filename": "XXCHORUS",
        "description": "Lush quadrature-LFO stereo chorus with power-of-two delay",
        "dsp_code": """declare name "StChorus";
declare filename "XXCHORUS";
declare description "Quadrature-LFO stereo chorus";

import("stdfaust.lib");

rate  = hslider("Rate", 30, 0, 100, 1) : /(100.0) : si.smoo;
depth = hslider("Depth", 55, 0, 100, 1) : /(100.0) : si.smoo;
mix   = hslider("Mix", 50, 0, 100, 1) : /(100.0) : si.smoo;

lfoHz = 0.15 + rate * 4.5;
lfoL  = 0.5 * (1.0 + os.osc(lfoHz));
lfoR  = 0.5 * (1.0 + os.osccos(lfoHz));

baseDel = 320.0;
modAmp  = depth * 220.0;

chL = de.fdelay(1024, baseDel + lfoL * modAmp);
chR = de.fdelay(1024, baseDel + lfoR * modAmp);

process = ef.dryWetMixer(mix, (chL, chR));
""",
    },
]


def _safe_slug(slug: str) -> str:
    cleaned = re.sub(r"[^a-zA-Z0-9_-]+", "", slug.strip()).lower()
    if not cleaned or cleaned in (".", ".."):
        raise ValueError(f"Invalid effect slug: {slug!r}")
    return cleaned


def _default_icon_bitmap() -> list[list[int]]:
    bmp = [[0] * ICON_SIZE for _ in range(ICON_SIZE)]
    for i in range(4, 28):
        bmp[4][i] = 1
        bmp[27][i] = 1
        bmp[i][4] = 1
        bmp[i][27] = 1
    return bmp


def _png_to_bitmap(png_path: Path) -> list[list[int]] | None:
    if not png_path.is_file():
        return None
    try:
        from PIL import Image
    except ImportError:
        return None
    try:
        img = Image.open(png_path).convert("L").resize((ICON_SIZE, ICON_SIZE))
        return [
            [1 if img.getpixel((x, y)) >= 128 else 0 for x in range(ICON_SIZE)]
            for y in range(ICON_SIZE)
        ]
    except Exception:
        return None


def _bitmap_to_png(bitmap: list[list[int]], out_path: Path) -> bool:
    try:
        from PIL import Image
    except ImportError:
        return False
    h = len(bitmap)
    w = len(bitmap[0]) if h > 0 else 0
    if w <= 0 or h <= 0:
        return False
    img = Image.new("1", (w, h), 0)
    for y, row in enumerate(bitmap):
        for x, val in enumerate(row[:w]):
            img.putpixel((x, y), 1 if val else 0)
    img.save(out_path)
    return True


def _find_effect_files(eff_dir: Path, slug: str) -> tuple[Path | None, Path | None, Path | None]:
    dsp_path = eff_dir / f"{slug}.dsp"
    if not dsp_path.is_file():
        dsps = sorted(eff_dir.glob("*.dsp"))
        dsp_path = dsps[0] if dsps else None

    manifest_path = None
    for cand in (eff_dir / "manifest.json", eff_dir / "gen" / "manifest.json"):
        if cand.is_file():
            manifest_path = cand
            break

    icon_path = None
    for cand in (
        eff_dir / "icon.png",
        eff_dir / "gen" / "icon_0.png",
        ROOT / "web" / "dist" / "icons" / f"{slug}.png",
    ):
        if cand.is_file():
            icon_path = cand
            break

    return dsp_path, manifest_path, icon_path


def list_effects(effects_dir: Path | None = None) -> list[dict[str, Any]]:
    base = effects_dir or DEFAULT_EFFECTS_DIR
    if not base.is_dir():
        return []
    items: list[dict[str, Any]] = []
    for d in sorted(base.iterdir()):
        if not d.is_dir() or d.name.startswith("."):
            continue
        slug = d.name
        dsp_path, manifest_path, icon_path = _find_effect_files(d, slug)
        if dsp_path is None and manifest_path is None:
            continue
        meta: dict[str, Any] = {}
        if manifest_path is not None:
            try:
                meta = json.loads(manifest_path.read_text(encoding="utf-8-sig"))
            except Exception:
                meta = {}
        items.append(
            {
                "slug": slug,
                "name": meta.get("name") or slug,
                "filename": meta.get("filename") or "",
                "id": meta.get("id") or "",
                "description": meta.get("description") or "",
                "has_dsp": dsp_path is not None,
                "has_manifest": manifest_path is not None,
                "has_icon": icon_path is not None,
            }
        )
    return items


def load_effect(slug: str, effects_dir: Path | None = None) -> dict[str, Any]:
    safe = _safe_slug(slug)
    base = effects_dir or DEFAULT_EFFECTS_DIR
    eff_dir = base / safe
    if not eff_dir.is_dir():
        raise FileNotFoundError(f"Effect directory not found: {safe}")

    dsp_path, manifest_path, icon_path = _find_effect_files(eff_dir, safe)
    dsp_code = dsp_path.read_text(encoding="utf-8") if dsp_path is not None else ""
    manifest: dict[str, Any] = {}
    if manifest_path is not None:
        try:
            manifest = json.loads(manifest_path.read_text(encoding="utf-8-sig"))
        except Exception:
            manifest = {}

    icon_bitmap = _png_to_bitmap(icon_path) if icon_path is not None else None
    if icon_bitmap is None:
        icon_bitmap = _default_icon_bitmap()

    return {
        "slug": safe,
        "dsp_code": dsp_code,
        "manifest": manifest,
        "icon_bitmap": icon_bitmap,
        "has_dsp": dsp_path is not None,
    }


def save_effect(
    slug: str,
    *,
    dsp_code: str,
    manifest: dict[str, Any] | None = None,
    icon_bitmap: list[list[int]] | None = None,
    effects_dir: Path | None = None,
) -> dict[str, Any]:
    safe = _safe_slug(slug)
    base = effects_dir or DEFAULT_EFFECTS_DIR
    eff_dir = base / safe
    eff_dir.mkdir(parents=True, exist_ok=True)

    dsp_path = eff_dir / f"{safe}.dsp"
    dsp_path.write_text(dsp_code, encoding="utf-8")

    saved_files = [dsp_path.name]

    if manifest:
        clean_manifest = dict(manifest)
        if isinstance(clean_manifest.get("id"), str) and clean_manifest["id"].lower().startswith("0x"):
            clean_manifest["id"] = clean_manifest["id"][2:]
        m_path = eff_dir / "manifest.json"
        # Preserve existing fields if manifest.json already exists in effect root
        if m_path.is_file():
            try:
                existing = json.loads(m_path.read_text(encoding="utf-8-sig"))
                existing.update(clean_manifest)
                clean_manifest = existing
            except Exception:
                pass
        m_path.write_text(json.dumps(clean_manifest, indent=2) + "\n", encoding="utf-8")
        saved_files.append(m_path.name)

    if icon_bitmap:
        icon_path = eff_dir / "icon.png"
        if _bitmap_to_png(icon_bitmap, icon_path):
            saved_files.append(icon_path.name)

    return {
        "slug": safe,
        "dir": str(eff_dir),
        "saved_files": saved_files,
    }


def list_templates() -> list[dict[str, Any]]:
    return [dict(t) for t in TEMPLATES]


def list_samples(samples_dir: Path | None = None) -> list[dict[str, Any]]:
    base = samples_dir or DEFAULT_SAMPLES_DIR
    if not base.is_dir():
        return []
    labels = {
        "ebm_0_dry_synth.wav": "EBM Bass Synth (Dry)",
        "ps1_0_dry_detuned_pad.wav": "Detuned Pad (Dry)",
        "vocals_ps1_0_dry.wav": "Dry Vocals",
        "formant_blips_0_dry.wav": "Formant Blips (Dry)",
        "formant_rubs_0_dry.wav": "Formant Rubs (Dry)",
    }
    out: list[dict[str, Any]] = []
    for p in sorted(base.glob("*.wav")):
        out.append(
            {
                "filename": p.name,
                "label": labels.get(p.name, p.stem.replace("_", " ").title()),
                "url": f"/samples/{p.name}",
                "size_bytes": p.stat().st_size,
            }
        )
    return out
