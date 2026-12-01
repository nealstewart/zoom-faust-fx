/**
 * web/studio.js — Zoom Faust FX Studio orchestrator.
 * Delegates icon editing, kernel-exact WASM audio, multi-source bench, and pedal
 * management to focused ES modules under ./studio/.
 */

import { createIconEditor } from "./studio/icon-editor.js";
import { createAudioEngine, paramClickToCoeff } from "./studio/audio-engine.js";
import { initAudioSources } from "./studio/audio-sources.js";
import { createPedalManager } from "./studio/pedal-manager.js";
import { highlightFaust, highlightC, highlightJson, highlightC674xAsm } from "./studio/highlighter.js";
import { renderParsedReportHtml } from "./studio/report-parser.js";

const DEFAULT_DSP = `declare name "MyGain";
declare filename "XXMYGAIN";
declare description "Clean stereo gain stage";

import("stdfaust.lib");

gain = hslider("Gain", 50, 0, 100, 1) : /(50.0) : si.smoo;
process = *(gain), *(gain);
`;

const DRAFT_STORAGE_KEY = "zoom_faust_studio_draft_v2";

let currentSlug = "";
let currentBuild = null;
let lastCompiledPreview = null;
let currentDiagLine = null;
let templatesCache = [];
const paramClickValues = new Map();

const els = {
  capBadge: document.getElementById("capBadge"),
  effectSelect: document.getElementById("effectSelect"),
  templateSelect: document.getElementById("templateSelect"),
  saveProjectBtn: document.getElementById("saveProjectBtn"),
  saveAsProjectBtn: document.getElementById("saveAsProjectBtn"),
  draftStateBadge: document.getElementById("draftStateBadge"),

  dspEditor: document.getElementById("dspEditor"),
  dspHighlight: document.getElementById("dspHighlight"),
  editorGutter: document.getElementById("editorGutter"),
  diagBanner: document.getElementById("diagBanner"),
  diagStage: document.getElementById("diagStage"),
  diagJumpBtn: document.getElementById("diagJumpBtn"),
  diagMessage: document.getElementById("diagMessage"),
  diagSuggestion: document.getElementById("diagSuggestion"),

  wasmPreviewBtn: document.getElementById("wasmPreviewBtn"),
  wasmStopBtn: document.getElementById("wasmStopBtn"),
  runTestsBtn: document.getElementById("runTestsBtn"),
  wasmStatus: document.getElementById("wasmStatus"),
  faustKnobsContainer: document.getElementById("faustKnobsContainer"),
  faustKnobCount: document.getElementById("faustKnobCount"),
  resetKnobsBtn: document.getElementById("resetKnobsBtn"),
  randKnobsBtn: document.getElementById("randKnobsBtn"),
  kernelMetaSummary: document.getElementById("kernelMetaSummary"),
  generatedCViewer: document.getElementById("generatedCViewer"),
  cViewerGutter: document.getElementById("cViewerGutter"),
  asmMetaSummary: document.getElementById("asmMetaSummary"),
  generatedAsmViewer: document.getElementById("generatedAsmViewer"),
  asmViewerGutter: document.getElementById("asmViewerGutter"),
  generatedManifestViewer: document.getElementById("generatedManifestViewer"),
  copyCompiledCBtn: document.getElementById("copyCompiledCBtn"),

  fxName: document.getElementById("fxName"),
  fxFilename: document.getElementById("fxFilename"),
  fxId: document.getElementById("fxId"),
  nextIdBtn: document.getElementById("nextIdBtn"),
  fxVersion: document.getElementById("fxVersion"),
  fxDesc: document.getElementById("fxDesc"),

  iconCanvas: document.getElementById("iconCanvas"),
  iconPreviewCanvas: document.getElementById("iconPreviewCanvas"),
  iconDrawBtn: document.getElementById("iconDrawBtn"),
  iconEraseBtn: document.getElementById("iconEraseBtn"),
  iconFillBtn: document.getElementById("iconFillBtn"),
  iconSquareBtn: document.getElementById("iconSquareBtn"),
  iconCircleBtn: document.getElementById("iconCircleBtn"),
  iconSineBtn: document.getElementById("iconSineBtn"),
  iconSqWaveBtn: document.getElementById("iconSqWaveBtn"),
  iconUndoBtn: document.getElementById("iconUndoBtn"),
  iconRedoBtn: document.getElementById("iconRedoBtn"),
  iconInvertBtn: document.getElementById("iconInvertBtn"),
  iconClearBtn: document.getElementById("iconClearBtn"),
  iconImportInput: document.getElementById("iconImportInput"),

  testSuiteBadge: document.getElementById("testSuiteBadge"),
  testMetricsRow: document.getElementById("testMetricsRow"),
  testChecksList: document.getElementById("testChecksList"),

  buildBtn: document.getElementById("buildBtn"),
  buildGateBadge: document.getElementById("buildGateBadge"),
  stageList: document.getElementById("stageList"),
  artifactLinks: document.getElementById("artifactLinks"),
  reportViewer: document.getElementById("reportViewer"),

  autosaveBadge: document.getElementById("autosaveBadge"),
  midiTransportSelect: document.getElementById("midiTransportSelect"),
  midiPortBadge: document.getElementById("midiPortBadge"),
  webMidiBtn: document.getElementById("webMidiBtn"),
  safeConnectBtn: document.getElementById("safeConnectBtn"),
  backupBtn: document.getElementById("backupBtn"),
  installBtn: document.getElementById("installBtn"),
  uninstallBtn: document.getElementById("uninstallBtn"),
  rescueBtn: document.getElementById("rescueBtn"),
  pedalLog: document.getElementById("pedalLog"),

  rescueBanner: document.getElementById("rescueBanner"),
  rescueBannerReason: document.getElementById("rescueBannerReason"),
  bannerRescueBtn: document.getElementById("bannerRescueBtn"),
  confirmModal: document.getElementById("confirmModal"),
  modalTitle: document.getElementById("modalTitle"),
  modalDetails: document.getElementById("modalDetails"),
  modalCancelBtn: document.getElementById("modalCancelBtn"),
  modalConfirmBtn: document.getElementById("modalConfirmBtn"),
  chkAutosave: document.getElementById("chkAutosave"),
  chkBackup: document.getElementById("chkBackup"),
  chkUnsaved: document.getElementById("chkUnsaved"),
  chkNoPower: document.getElementById("chkNoPower"),

  scopeBox: document.getElementById("scopeBox"),
  scopeCanvas: document.getElementById("scopeCanvas"),
  scopeModeLabel: document.getElementById("scopeModeLabel"),
  meterInL: document.getElementById("meterInL"),
  meterInR: document.getElementById("meterInR"),
  meterOutL: document.getElementById("meterOutL"),
  meterOutR: document.getElementById("meterOutR"),
  inGainSlider: document.getElementById("inGainSlider"),
  masterMixSlider: document.getElementById("masterMixSlider"),
  outGainSlider: document.getElementById("outGainSlider"),
  healthLatchBtn: document.getElementById("healthLatchBtn"),
  abBypassBtn: document.getElementById("abBypassBtn"),
  panicBtn: document.getElementById("panicBtn"),

  autoRiffBtn: document.getElementById("autoRiffBtn"),
  acidRandBtn: document.getElementById("acidRandBtn"),
  synthVoiceSelect: document.getElementById("synthVoiceSelect"),
  acidPatternSelect: document.getElementById("acidPatternSelect"),
  acidCutoffSlider: document.getElementById("acidCutoffSlider"),
  acidResSlider: document.getElementById("acidResSlider"),
  miniKeyboard: document.getElementById("miniKeyboard"),

  drumToggleBtn: document.getElementById("drumToggleBtn"),
  drumPatternSelect: document.getElementById("drumPatternSelect"),
  drumBpmSlider: document.getElementById("drumBpmSlider"),
  drumBpmVal: document.getElementById("drumBpmVal"),

  sampleSelect: document.getElementById("sampleSelect"),
  samplePlayBtn: document.getElementById("samplePlayBtn"),
  sampleLoopChk: document.getElementById("sampleLoopChk"),
  sampleFileInput: document.getElementById("sampleFileInput"),
  sampleStatus: document.getElementById("sampleStatus"),

  micToggleBtn: document.getElementById("micToggleBtn"),
  micStatus: document.getElementById("micStatus"),

  sigImpulseBtn: document.getElementById("sigImpulseBtn"),
  sigSweepBtn: document.getElementById("sigSweepBtn"),
  sigChordBtn: document.getElementById("sigChordBtn"),
  sigNoiseBtn: document.getElementById("sigNoiseBtn"),
  sigStopBtn: document.getElementById("sigStopBtn"),

  studioBenchBar: document.getElementById("studioBenchBar"),
  stepBadgeDraft: document.getElementById("stepBadge-draft"),
  stepBadgeTest: document.getElementById("stepBadge-test"),
  stepBadgePackage: document.getElementById("stepBadge-package"),
  stepBadgeDeploy: document.getElementById("stepBadge-deploy"),
  viewAsmShortcutBtn: document.getElementById("viewAsmShortcutBtn"),
};

// ---- 4-Step Non-Linear Stepper Navigation ----
function setActiveStep(stepName) {
  document.querySelectorAll(".step-pill").forEach((pill) => {
    pill.classList.toggle("active", pill.dataset.step === stepName);
  });
  document.querySelectorAll(".step-view").forEach((view) => {
    view.classList.toggle("active", view.id === `step-${stepName}`);
  });
  // Show full audio source panels in Draft & Test; keep slim master/bypass bar in Package & Deploy
  if (els.studioBenchBar) {
    els.studioBenchBar.classList.toggle("compact", stepName === "package" || stepName === "deploy");
  }
}

function setStepBadge(el, text, cls = "") {
  if (!el) return;
  el.textContent = text;
  el.className = `step-badge mono${cls ? ` ${cls}` : ""}`;
}

document.querySelectorAll(".step-pill").forEach((pill) => {
  pill.addEventListener("click", () => setActiveStep(pill.dataset.step));
});
document.querySelectorAll("[data-goto-step]").forEach((btn) => {
  btn.addEventListener("click", () => setActiveStep(btn.dataset.gotoStep));
});
els.viewAsmShortcutBtn?.addEventListener("click", () => {
  setActiveStep("draft");
  setActiveEditorTab("asm");
});

// ---- Diagnostics & Editor Helpers ----
function updateEditorGutter() {
  const code = els.dspEditor.value;
  const lines = code.split("\n").length;
  let txt = "";
  for (let i = 1; i <= lines; i++) txt += i + (i < lines ? "\n" : "");
  els.editorGutter.textContent = txt;
  if (els.dspHighlight) {
    els.dspHighlight.innerHTML = highlightFaust(code);
  }
}

function setDirty(dirty, label = null) {
  if (label) {
    els.draftStateBadge.textContent = label;
  } else if (currentSlug) {
    els.draftStateBadge.textContent = dirty ? `${currentSlug} • unsaved` : `${currentSlug} ✓`;
  } else {
    els.draftStateBadge.textContent = dirty ? "Draft • unsaved" : "Draft";
  }
  els.draftStateBadge.className = dirty ? "status-pill warn" : "status-pill ok";
}

function showDiagnostic({ stage, message, line, column, suggestion }) {
  currentDiagLine = typeof line === "number" && line > 0 ? line : null;
  els.diagStage.textContent = `[${stage || "error"}]${currentDiagLine ? ` Line ${currentDiagLine}${column ? `:${column}` : ""}` : ""}`;
  els.diagMessage.textContent = message || "Unknown error";
  if (suggestion) {
    els.diagSuggestion.textContent = `Tip: ${suggestion}`;
    els.diagSuggestion.classList.remove("hidden");
  } else {
    els.diagSuggestion.classList.add("hidden");
  }
  els.diagJumpBtn.classList.toggle("hidden", !currentDiagLine);
  els.diagBanner.classList.remove("hidden");
}

function clearDiagnostic() {
  currentDiagLine = null;
  els.diagBanner.classList.add("hidden");
}

// ---- Editor Tabs (Faust DSP / Compiled C / C674x Asm / Manifest JSON) ----
let lastAsmText = "";
let lastKernelCText = "";

function updateCopyBtnVisibility(tabName) {
  const hasC = tabName === "c" && Boolean(lastKernelCText);
  const hasAsm = tabName === "asm" && Boolean(lastAsmText);
  els.copyCompiledCBtn?.classList.toggle("hidden", !(hasC || hasAsm));
  if (els.copyCompiledCBtn) {
    els.copyCompiledCBtn.textContent = hasAsm ? "Copy Asm" : "Copy C";
  }
}

function setActiveEditorTab(tabName) {
  document.querySelectorAll(".editor-tab-btn").forEach((b) => {
    b.classList.toggle("active", b.dataset.editorTab === tabName);
  });
  document.querySelectorAll(".editor-tab-pane").forEach((p) => {
    p.classList.toggle("active", p.id === `editorPane-${tabName}`);
  });
  updateCopyBtnVisibility(tabName);
}

document.querySelectorAll(".editor-tab-btn").forEach((btn) => {
  btn.addEventListener("click", () => setActiveEditorTab(btn.dataset.editorTab));
});

els.generatedCViewer?.addEventListener("scroll", () => {
  if (els.cViewerGutter) els.cViewerGutter.scrollTop = els.generatedCViewer.scrollTop;
});

els.generatedAsmViewer?.addEventListener("scroll", () => {
  if (els.asmViewerGutter) els.asmViewerGutter.scrollTop = els.generatedAsmViewer.scrollTop;
});

els.copyCompiledCBtn?.addEventListener("click", async () => {
  const activeTab = document.querySelector(".editor-tab-btn.active")?.dataset.editorTab;
  const code = activeTab === "asm" ? lastAsmText : lastKernelCText;
  if (!code) return;
  try {
    await navigator.clipboard.writeText(code);
    els.copyCompiledCBtn.textContent = "Copied ✓";
    setTimeout(() => updateCopyBtnVisibility(activeTab), 1200);
  } catch {}
});

function buildLineGutter(text) {
  const n = (text || "").split("\n").length;
  let g = "";
  for (let i = 1; i <= n; i++) g += i + (i < n ? "\n" : "");
  return g;
}

function updateCompiledCView(kernelC, manifestObj, metaText) {
  lastKernelCText = kernelC || "";
  els.kernelMetaSummary.textContent = metaText || "";
  els.generatedCViewer.innerHTML = kernelC ? highlightC(kernelC) : "";
  if (els.cViewerGutter) els.cViewerGutter.textContent = buildLineGutter(kernelC);
  if (els.generatedManifestViewer && manifestObj) {
    els.generatedManifestViewer.innerHTML = highlightJson(JSON.stringify(manifestObj, null, 2));
  }
  const activeTab = document.querySelector(".editor-tab-btn.active")?.dataset.editorTab;
  updateCopyBtnVisibility(activeTab);
}

function updateAsmView(asmText, metaText) {
  lastAsmText = asmText || "";
  if (els.asmMetaSummary) els.asmMetaSummary.textContent = metaText || "";
  if (els.generatedAsmViewer) {
    els.generatedAsmViewer.innerHTML = asmText
      ? highlightC674xAsm(asmText)
      : "Run ⚙ Build .ZD2 / .ZIC to inspect the compiled TI C674x VLIW disassembly (*.audio.dis).";
  }
  if (els.asmViewerGutter) els.asmViewerGutter.textContent = buildLineGutter(asmText || "1");
  const activeTab = document.querySelector(".editor-tab-btn.active")?.dataset.editorTab;
  updateCopyBtnVisibility(activeTab);
}

function jumpToEditorLine(lineNum) {
  setActiveEditorTab("dsp");
  if (!lineNum || lineNum < 1) return;
  const lines = els.dspEditor.value.split("\n");
  const idx = Math.min(lines.length - 1, lineNum - 1);
  let start = 0;
  for (let i = 0; i < idx; i++) start += lines[i].length + 1;
  els.dspEditor.focus();
  els.dspEditor.setSelectionRange(start, start + lines[idx].length);
  els.dspEditor.scrollTop = Math.max(0, idx * 18.125 - 80);
  els.editorGutter.scrollTop = els.dspEditor.scrollTop;
  if (els.dspHighlight) els.dspHighlight.scrollTop = els.dspEditor.scrollTop;
}

// ---- Initialize Sub-Modules ----
const iconEditor = createIconEditor(els, { onChange: () => saveDraftToLocalStorage() });
const audioEngine = createAudioEngine(els, {
  onSlotError: (err) => showDiagnostic({ stage: "worklet", message: `WASM Worklet error: ${err}` }),
});
initAudioSources(els, audioEngine);
const pedalManager = createPedalManager(els, {
  getCurrentBuild: () => currentBuild,
  onIdAssigned: (id) => { els.fxId.value = id; },
});

// ---- Draft LocalStorage Persistence ----
function saveDraftToLocalStorage() {
  try {
    localStorage.setItem(
      DRAFT_STORAGE_KEY,
      JSON.stringify({
        slug: currentSlug,
        dsp: els.dspEditor.value,
        name: els.fxName.value,
        filename: els.fxFilename.value,
        id: els.fxId.value,
        version: els.fxVersion.value,
        desc: els.fxDesc.value,
        iconBitmap: iconEditor.getBitmap(),
      })
    );
  } catch {}
}

function restoreDraftFromLocalStorage() {
  try {
    const raw = localStorage.getItem(DRAFT_STORAGE_KEY);
    if (!raw) { els.dspEditor.value = DEFAULT_DSP; return; }
    const d = JSON.parse(raw);
    currentSlug = d.slug || "";
    els.dspEditor.value = typeof d.dsp === "string" && d.dsp.trim() ? d.dsp : DEFAULT_DSP;
    if (d.name) els.fxName.value = d.name;
    if (d.filename) els.fxFilename.value = d.filename;
    if (d.id) els.fxId.value = d.id;
    if (d.version) els.fxVersion.value = d.version;
    if (typeof d.desc === "string") els.fxDesc.value = d.desc;
    if (d.iconBitmap) iconEditor.setBitmap(d.iconBitmap);
    setDirty(false, currentSlug ? `${currentSlug} (restored)` : "Draft (restored)");
  } catch {
    els.dspEditor.value = DEFAULT_DSP;
  }
}

function buildManifestOverride() {
  const fxIdVal = (els.fxId.value.trim() || "07001000").replace(/^0x/i, "");
  return {
    name: els.fxName.value.trim() || "MyGain",
    filename: els.fxFilename.value.trim() || "XXMYGAIN",
    id: fxIdVal,
    author: "waveformer",
    version: els.fxVersion.value.trim() || "1.00",
    description: els.fxDesc.value.trim() || "",
  };
}

// ---- Kernel Parameter Knobs ----
function renderKernelKnobs(params) {
  els.faustKnobsContainer.innerHTML = "";
  const list = Array.isArray(params) ? params : [];
  els.faustKnobCount.textContent = `${list.length} ${list.length === 1 ? "knob" : "knobs"}`;
  if (list.length === 0) {
    const empty = document.createElement("div");
    empty.className = "muted";
    empty.style.fontSize = "12px";
    empty.textContent = "Compile Preview to bind kernel parameters.";
    els.faustKnobsContainer.appendChild(empty);
    return;
  }

  for (const p of list) {
    const cur = paramClickValues.has(p.name) ? paramClickValues.get(p.name) : p.default;
    paramClickValues.set(p.name, cur);

    const card = document.createElement("div");
    card.className = "faust-knob-card";

    const top = document.createElement("div");
    top.className = "faust-knob-top";
    const nameEl = document.createElement("span");
    nameEl.className = "faust-knob-name";
    nameEl.title = `${p.name} (slot ${p.slot}, curve=${p.curve || "linear"})`;
    nameEl.textContent = p.name;
    const valEl = document.createElement("span");
    valEl.className = "faust-knob-val mono";
    const fmtVal = (v) => (Array.isArray(p.values) && p.values[v] !== undefined ? String(p.values[v]) : String(v));
    valEl.textContent = fmtVal(cur);
    top.appendChild(nameEl);
    top.appendChild(valEl);
    card.appendChild(top);

    if (Array.isArray(p.values) && p.values.length > 0) {
      const sel = document.createElement("select");
      sel.className = "select-input";
      sel.style.fontSize = "11px";
      sel.style.padding = "2px 4px";
      p.values.forEach((lbl, idx) => {
        const opt = document.createElement("option");
        opt.value = String(idx);
        opt.textContent = String(lbl);
        if (idx === cur) opt.selected = true;
        sel.appendChild(opt);
      });
      sel.addEventListener("change", () => {
        const v = parseInt(sel.value, 10);
        paramClickValues.set(p.name, v);
        valEl.textContent = fmtVal(v);
        audioEngine.setParam(p, v);
      });
      card.appendChild(sel);
    } else {
      const slider = document.createElement("input");
      slider.type = "range";
      slider.min = String(p.min ?? 0);
      slider.max = String(p.max ?? 100);
      slider.step = "1";
      slider.value = String(cur);
      slider.addEventListener("input", () => {
        const v = parseFloat(slider.value);
        paramClickValues.set(p.name, v);
        valEl.textContent = fmtVal(v);
        audioEngine.setParam(p, v);
      });
      card.appendChild(slider);
    }
    els.faustKnobsContainer.appendChild(card);
  }
}

els.resetKnobsBtn?.addEventListener("click", () => {
  if (!lastCompiledPreview) return;
  for (const p of lastCompiledPreview.params || []) {
    paramClickValues.set(p.name, p.default);
    audioEngine.setParam(p, p.default);
  }
  renderKernelKnobs(lastCompiledPreview.params);
});

els.randKnobsBtn?.addEventListener("click", () => {
  if (!lastCompiledPreview) return;
  for (const p of lastCompiledPreview.params || []) {
    const min = p.min ?? 0;
    const max = p.max ?? 100;
    const v = Math.floor(min + Math.random() * (max - min + 1));
    paramClickValues.set(p.name, v);
    audioEngine.setParam(p, v);
  }
  renderKernelKnobs(lastCompiledPreview.params);
});

// ---- Compile & Hot-Swap Kernel-Exact WASM Preview ----
function base64ToUint8Array(b64) {
  const bin = atob(b64);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

async function compileAndLoadWasmPreview() {
  clearDiagnostic();
  els.wasmPreviewBtn.disabled = true;
  els.wasmStatus.textContent = "Compiling Faust → C674x kernel → Zig wasm32…";
  try {
    await audioEngine.ensureAudio();
    const resp = await fetch("/api/preview/wasm", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        dsp_code: els.dspEditor.value,
        name: els.fxName.value.trim() || "MyGain",
        manifest: buildManifestOverride(),
      }),
    });
    const data = await resp.json();
    if (!resp.ok || !data.ok) {
      showDiagnostic(data.ok === false ? data : { stage: "preview", message: data.detail || "Preview compile failed" });
      els.wasmStatus.textContent = `Compile failed at [${data.stage || "error"}]. See diagnostic banner above.`;
      setStepBadge(els.stepBadgeDraft, "Error", "fail");
      return;
    }

    lastCompiledPreview = data;
    const wasmBytes = base64ToUint8Array(data.wasm_base64);
    const paramsPayload = (data.params || []).map((p) => {
      const click = paramClickValues.has(p.name) ? paramClickValues.get(p.name) : p.default;
      paramClickValues.set(p.name, click);
      return { slot: p.slot, coeff: paramClickToCoeff(p, click) };
    });

    audioEngine.loadWasmSlot(wasmBytes.buffer, { slug: currentSlug || "draft", params: paramsPayload });
    els.wasmStopBtn.disabled = false;
    renderKernelKnobs(data.params);

    const kb = (data.wasm_size_bytes / 1024).toFixed(1);
    updateCompiledCView(
      data.kernel_c || "",
      data.manifest,
      `(${data.state_bytes} B${data.needs_sdram ? " · SDRAM" : ""})`
    );
    els.wasmStatus.textContent = `Active (${data.compile_ms} ms${data.cached ? " cached" : ""} · ${data.state_bytes} B state · ${kb} KB WASM). Play any source above to audition.`;
    setStepBadge(els.stepBadgeDraft, "Live ✓", "ok");
  } catch (err) {
    showDiagnostic({ stage: "network", message: String(err.message || err) });
    els.wasmStatus.textContent = `Preview error: ${err.message}`;
  } finally {
    els.wasmPreviewBtn.disabled = false;
  }
}

els.wasmPreviewBtn.addEventListener("click", compileAndLoadWasmPreview);
els.wasmStopBtn.addEventListener("click", () => {
  audioEngine.stopPreview();
  els.wasmStopBtn.disabled = true;
  els.wasmStatus.textContent = "Preview stopped (audio sources pass dry to output).";
});

// ---- Automated Native Kernel Test Suite ----
async function runNativeTestSuite() {
  clearDiagnostic();
  els.runTestsBtn.disabled = true;
  els.testSuiteBadge.textContent = "Running…";
  els.testSuiteBadge.className = "status-pill";
  els.testChecksList.innerHTML = '<div class="muted" style="font-size:12px;">Compiling native C kernel DLL &amp; running 4 automated DSP tests…</div>';
  els.testMetricsRow.innerHTML = "";

  try {
    const resp = await fetch("/api/debug/test", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        dsp_code: els.dspEditor.value,
        name: els.fxName.value.trim() || "MyGain",
        manifest: buildManifestOverride(),
      }),
    });
    const data = await resp.json();
    if (!resp.ok || !data.ok) {
      showDiagnostic(data.ok === false ? data : { stage: "test", message: data.detail || "Test run failed" });
      els.testSuiteBadge.textContent = "ERROR";
      els.testSuiteBadge.className = "status-pill fail";
      els.testChecksList.innerHTML = `<div class="test-check-card fail"><div class="test-check-title"><span>Compilation / Harness Error</span><span>FAIL</span></div><div class="test-check-detail mono">${data.message || data.detail || "Error"}</div></div>`;
      return;
    }

    els.testSuiteBadge.textContent = `${data.summary} (${data.duration_ms} ms)`;
    const testCls = data.passed ? (data.summary.includes("warn") ? "warn" : "ok") : "fail";
    els.testSuiteBadge.className = `status-pill ${testCls}`;
    setStepBadge(els.stepBadgeTest, data.passed ? (testCls === "warn" ? "Warn" : "PASS ✓") : "FAIL", testCls);

    const gs = data.gain_staging || {};
    const chips = [
      `Gain: ${gs.gain_db >= 0 ? "+" : ""}${gs.gain_db} dB`,
      `Peak: ${gs.peak_out}`,
      `Clip: ${gs.dac_clip_pct}%`,
      `DC: ${gs.dc_offset}`,
      `Byp: ${gs.bypass_gain_db >= 0 ? "+" : ""}${gs.bypass_gain_db} dB`,
      `State: ${data.state_bytes} B`,
    ];
    els.testMetricsRow.innerHTML = chips.map((c) => `<span class="metric-chip">${c}</span>`).join("");

    els.testChecksList.innerHTML = "";
    for (const chk of data.checks || []) {
      const card = document.createElement("div");
      card.className = `test-check-card ${chk.status}`;
      card.innerHTML = `
        <div class="test-check-title">
          <span>${chk.name}</span>
          <span class="mono">${chk.status.toUpperCase()}</span>
        </div>
        <div class="test-check-detail mono">${chk.detail}</div>
      `;
      els.testChecksList.appendChild(card);
    }
  } catch (err) {
    els.testSuiteBadge.textContent = "ERROR";
    els.testSuiteBadge.className = "status-pill fail";
    els.testChecksList.textContent = String(err.message || err);
  } finally {
    els.runTestsBtn.disabled = false;
  }
}

els.runTestsBtn.addEventListener("click", runNativeTestSuite);

// ---- Project Load / Save / Templates ----
async function refreshEffectsList() {
  try {
    const resp = await fetch("/api/effects");
    if (!resp.ok) return;
    const data = await resp.json();
    els.effectSelect.innerHTML = '<option value="">Load Effect…</option>';
    for (const eff of data.effects || []) {
      const opt = document.createElement("option");
      opt.value = eff.slug;
      opt.textContent = `${eff.name} (${eff.slug})${eff.has_dsp ? "" : " [C only]"}`;
      opt.disabled = !eff.has_dsp;
      els.effectSelect.appendChild(opt);
    }
  } catch {}
}

async function refreshTemplatesList() {
  try {
    const resp = await fetch("/api/templates");
    if (!resp.ok) return;
    const data = await resp.json();
    templatesCache = data.templates || [];
    els.templateSelect.innerHTML = '<option value="">Templates…</option>';
    for (const t of templatesCache) {
      const opt = document.createElement("option");
      opt.value = t.id;
      opt.textContent = t.name;
      els.templateSelect.appendChild(opt);
    }
  } catch {}
}

async function refreshSamplesList() {
  try {
    const resp = await fetch("/api/samples");
    if (!resp.ok) return;
    const data = await resp.json();
    els.sampleSelect.innerHTML = "";
    for (const s of data.samples || []) {
      const opt = document.createElement("option");
      opt.value = s.url;
      opt.textContent = s.label;
      els.sampleSelect.appendChild(opt);
    }
    if (els.sampleSelect.options.length === 0) {
      els.sampleSelect.innerHTML = '<option value="">No dry samples found</option>';
    }
  } catch {}
}

async function saveCurrentProject(forcePromptSlug = false) {
  let slug = currentSlug;
  if (!slug || forcePromptSlug) {
    const suggested = (els.fxName.value.trim() || "custom_fx").toLowerCase().replace(/[^a-z0-9_-]+/g, "");
    const entered = window.prompt("Save effect under folder slug (effects/<slug>/):", suggested);
    if (!entered) return;
    slug = entered.trim().toLowerCase().replace(/[^a-z0-9_-]+/g, "");
    if (!slug) return;
  }
  try {
    const resp = await fetch(`/api/effects/${encodeURIComponent(slug)}/save`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        dsp_code: els.dspEditor.value,
        manifest: buildManifestOverride(),
        icon_bitmap: iconEditor.getBitmap(),
      }),
    });
    const data = await resp.json();
    if (!resp.ok) throw new Error(data.detail || "Save failed");
    currentSlug = data.slug;
    setDirty(false, `Saved effects/${data.slug}/`);
    saveDraftToLocalStorage();
    await refreshEffectsList();
    els.effectSelect.value = currentSlug;
  } catch (err) {
    showDiagnostic({ stage: "save", message: String(err.message || err) });
  }
}

els.effectSelect.addEventListener("change", async () => {
  const slug = els.effectSelect.value;
  if (!slug) return;
  try {
    const resp = await fetch(`/api/effects/${encodeURIComponent(slug)}`);
    const data = await resp.json();
    if (!resp.ok) throw new Error(data.detail || "Failed to load effect");
    currentSlug = data.slug;
    els.dspEditor.value = data.dsp_code || "";
    const m = data.manifest || {};
    els.fxName.value = m.name || slug;
    els.fxFilename.value = m.filename || `XX${slug.toUpperCase().slice(0, 6)}`;
    if (m.id) els.fxId.value = String(m.id).replace(/^0x/i, "");
    if (m.version) els.fxVersion.value = m.version;
    els.fxDesc.value = m.description || "";
    if (data.icon_bitmap) iconEditor.setBitmap(data.icon_bitmap);
    paramClickValues.clear();
    updateEditorGutter();
    clearDiagnostic();
    setDirty(false);
    saveDraftToLocalStorage();
    if (audioEngine.isPreviewActive()) await compileAndLoadWasmPreview();
  } catch (err) {
    showDiagnostic({ stage: "load", message: String(err.message || err) });
  }
});

els.templateSelect.addEventListener("change", async () => {
  const tid = els.templateSelect.value;
  if (!tid) return;
  const tpl = templatesCache.find((t) => t.id === tid);
  if (!tpl) return;
  currentSlug = "";
  els.dspEditor.value = tpl.dsp_code;
  els.fxName.value = tpl.name.replace(/\s+/g, "").slice(0, 12);
  els.fxFilename.value = tpl.filename;
  els.fxDesc.value = tpl.description;
  paramClickValues.clear();
  updateEditorGutter();
  clearDiagnostic();
  setDirty(true, `Template: ${tpl.name}`);
  saveDraftToLocalStorage();
  els.templateSelect.value = "";
  if (audioEngine.isPreviewActive()) await compileAndLoadWasmPreview();
});

els.saveProjectBtn.addEventListener("click", () => saveCurrentProject(false));
els.saveAsProjectBtn.addEventListener("click", () => saveCurrentProject(true));
els.diagJumpBtn.addEventListener("click", () => jumpToEditorLine(currentDiagLine));
els.dspEditor.addEventListener("scroll", () => {
  els.editorGutter.scrollTop = els.dspEditor.scrollTop;
  if (els.dspHighlight) {
    els.dspHighlight.scrollTop = els.dspEditor.scrollTop;
    els.dspHighlight.scrollLeft = els.dspEditor.scrollLeft;
  }
});

els.dspEditor.addEventListener("keydown", (e) => {
  if (e.key === "Tab") {
    e.preventDefault();
    const s = els.dspEditor.selectionStart;
    const end = els.dspEditor.selectionEnd;
    els.dspEditor.value = els.dspEditor.value.substring(0, s) + "  " + els.dspEditor.value.substring(end);
    els.dspEditor.selectionStart = els.dspEditor.selectionEnd = s + 2;
    updateEditorGutter();
    setDirty(true);
    saveDraftToLocalStorage();
  } else if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === "s") {
    e.preventDefault();
    if (e.shiftKey) saveCurrentProject(false);
    else compileAndLoadWasmPreview();
  } else if ((e.ctrlKey || e.metaKey) && e.key === "Enter") {
    e.preventDefault();
    compileAndLoadWasmPreview();
  }
});

[els.dspEditor, els.fxName, els.fxFilename, els.fxId, els.fxVersion, els.fxDesc].forEach((el) => {
  el.addEventListener("input", () => {
    if (el === els.dspEditor) updateEditorGutter();
    if (el === els.fxFilename) setStepBadge(els.stepBadgePackage, els.fxFilename.value.trim() || "—");
    setDirty(true);
    saveDraftToLocalStorage();
  });
});

// ---- Server C674x Build & REPORT.md Gate ----
function renderBuildState(job) {
  currentBuild = job;
  els.stageList.innerHTML = "";
  for (const st of job.stages || []) {
    const row = document.createElement("div");
    row.textContent = `[${st.stage}] ${st.status}: ${st.message}`;
    els.stageList.appendChild(row);
  }
  els.artifactLinks.innerHTML = "";
  for (const fname of job.artifacts || []) {
    const a = document.createElement("a");
    a.href = `/api/build/${job.build_id}/artifacts/${encodeURIComponent(fname)}`;
    a.className = "btn btn-ghost btn-sm";
    a.textContent = `⬇ ${fname}`;
    a.download = fname;
    els.artifactLinks.appendChild(a);
  }
  els.reportViewer.innerHTML = renderParsedReportHtml(job);
  if (job.audio_dis_text) {
    const dl = Number(job.dspload);
    const meta = Number.isFinite(dl) && dl > 0 ? `(DSP ${((dl / 270) * 100).toFixed(1)}%)` : "";
    updateAsmView(job.audio_dis_text, meta);
  }
  if (job.kernel_c_text && !lastKernelCText) {
    updateCompiledCView(job.kernel_c_text, null, "(from build)");
  }
  if (job.installable) {
    const dl = Number(job.dspload);
    const dlText = Number.isFinite(dl) && dl > 0 ? `${((dl / 270) * 100).toFixed(1)}% (${dl} / 270)` : "?";
    els.buildGateBadge.textContent = `PASS (installable · DSP ${dlText})`;
    els.buildGateBadge.className = "status-pill ok";
    setStepBadge(els.stepBadgeDeploy, Number.isFinite(dl) && dl > 0 ? `DSP ${((dl / 270) * 100).toFixed(0)}% ✓` : "PASS ✓", "ok");
  } else if (job.status === "running" || job.status === "queued") {
    els.buildGateBadge.textContent = "Building…";
    els.buildGateBadge.className = "status-pill";
    setStepBadge(els.stepBadgeDeploy, "Building…");
  } else {
    els.buildGateBadge.textContent = "FAIL (non-installable)";
    els.buildGateBadge.className = "status-pill fail";
    setStepBadge(els.stepBadgeDeploy, "FAIL", "fail");
  }
  pedalManager.updateButtons();
}

els.buildBtn.addEventListener("click", async () => {
  const fxIdVal = (els.fxId.value.trim() || "07001000").replace(/^0x/i, "");
  if (!/^[0-9a-fA-F]{8}$/.test(fxIdVal)) {
    els.buildGateBadge.textContent = "Invalid ID";
    els.buildGateBadge.className = "status-pill fail";
    els.reportViewer.textContent = `DIY Effect ID '${els.fxId.value.trim()}' must be 8 hex digits (e.g. 07001000). Click "Next Free".`;
    return;
  }
  els.buildBtn.disabled = true;
  els.stageList.innerHTML = "<div>Starting isolated C674x build…</div>";
  try {
    const resp = await fetch("/api/build", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        dsp_code: els.dspEditor.value,
        name: els.fxName.value.trim() || "MyGain",
        manifest: buildManifestOverride(),
        icon_bitmap: iconEditor.getBitmap(),
        run_benchmark: true,
        async_mode: true,
      }),
    });
    const job = await resp.json();
    if (!resp.ok) throw new Error(job.detail || "Build start failed");
    renderBuildState(job);

    const es = new EventSource(`/api/build/${job.build_id}/events`);
    es.onmessage = (evt) => {
      const payload = JSON.parse(evt.data);
      if (payload.type === "done" && payload.job) {
        renderBuildState(payload.job);
        es.close();
        els.buildBtn.disabled = false;
      } else if (payload.stage) {
        const row = document.createElement("div");
        row.textContent = `[${payload.stage}] ${payload.status}: ${payload.message}`;
        els.stageList.appendChild(row);
        els.stageList.scrollTop = els.stageList.scrollHeight;
      }
    };
    es.onerror = () => {
      es.close();
      els.buildBtn.disabled = false;
    };
  } catch (err) {
    els.buildGateBadge.textContent = "Error";
    els.buildGateBadge.className = "status-pill fail";
    els.reportViewer.textContent = String(err.message || err);
    els.buildBtn.disabled = false;
  }
});

// ---- Init ----
restoreDraftFromLocalStorage();
updateEditorGutter();
setStepBadge(els.stepBadgePackage, els.fxFilename.value.trim() || "XXMYGAIN");

(async () => {
  try {
    const [capResp] = await Promise.all([
      fetch("/api/capabilities"),
      refreshEffectsList(),
      refreshTemplatesList(),
      refreshSamplesList(),
    ]);
    const caps = await capResp.json();
    const parts = [
      caps.faust_available ? "Faust ✓" : "Faust ✗",
      caps.zig_available ? "Zig ✓" : "Zig ✗",
      caps.ti_cgt_available ? "TI CGT ✓" : "TI CGT ✗",
    ];
    els.capBadge.textContent = parts.join(" · ");
    els.capBadge.className = caps.faust_available && caps.zig_available ? "status-pill ok" : "status-pill warn";

    const mp = caps.midi_ports || {};
    if (mp.zoom_inputs && mp.zoom_inputs.length > 0) {
      els.midiPortBadge.textContent = `USB: ${mp.zoom_inputs[0]}`;
      els.midiPortBadge.className = "status-pill ok";
    } else if (mp.available) {
      els.midiPortBadge.textContent = `Direct MIDI OK (${(mp.inputs || []).length} ports)`;
      els.midiPortBadge.className = "status-pill";
    } else {
      els.midiPortBadge.textContent = "Web MIDI only";
      els.midiPortBadge.className = "status-pill";
    }

    pedalManager.applyInitialState(caps.pedal);
    await pedalManager.allocateNextFreeId({ fromDevice: false });
  } catch {
    els.capBadge.textContent = "Server Offline — run `pixi run studio`";
    els.capBadge.className = "status-pill fail";
  }
})();
