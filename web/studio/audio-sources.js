/**
 * web/studio/audio-sources.js — Multi-source audition rack:
 * Test Synth (303 Saw/Sqr, Pluck, Pad), 808/909 Beat, Dry Samples / File upload,
 * Live Mic/Guitar input, and Diagnostic Test Signals.
 */

const KEYBOARD_NOTES = [
  { note: "C3", key: "a", freq: 130.81, black: false },
  { note: "C#3", key: "w", freq: 138.59, black: true },
  { note: "D3", key: "s", freq: 146.83, black: false },
  { note: "D#3", key: "e", freq: 155.56, black: true },
  { note: "E3", key: "d", freq: 164.81, black: false },
  { note: "F3", key: "f", freq: 174.61, black: false },
  { note: "F#3", key: "t", freq: 185.0, black: true },
  { note: "G3", key: "g", freq: 196.0, black: false },
  { note: "G#3", key: "y", freq: 207.65, black: true },
  { note: "A3", key: "h", freq: 220.0, black: false },
  { note: "A#3", key: "u", freq: 233.08, black: true },
  { note: "B3", key: "j", freq: 246.94, black: false },
  { note: "C4", key: "k", freq: 261.63, black: false },
];

const ACID_PATTERNS = {
  acid1: [
    { n: 36, a: 1, s: 0 }, { n: 36, a: 0, s: 0 }, { n: 48, a: 0, s: 1 }, { n: 36, a: 0, s: 0 },
    { n: 39, a: 1, s: 0 }, { n: 43, a: 0, s: 1 }, { n: 36, a: 0, s: 0 }, { n: null, a: 0, s: 0 },
    { n: 36, a: 1, s: 0 }, { n: 46, a: 0, s: 1 }, { n: 48, a: 1, s: 0 }, { n: 43, a: 0, s: 0 },
    { n: 39, a: 0, s: 1 }, { n: 36, a: 0, s: 0 }, { n: 41, a: 1, s: 0 }, { n: 43, a: 0, s: 1 },
  ],
  acid2: [
    { n: 36, a: 1, s: 0 }, { n: null, a: 0, s: 0 }, { n: 36, a: 0, s: 0 }, { n: 48, a: 1, s: 1 },
    { n: 43, a: 0, s: 0 }, { n: 36, a: 0, s: 0 }, { n: 37, a: 1, s: 1 }, { n: 36, a: 0, s: 0 },
    { n: 39, a: 0, s: 0 }, { n: 43, a: 1, s: 0 }, { n: 48, a: 0, s: 1 }, { n: 51, a: 1, s: 0 },
    { n: 48, a: 0, s: 1 }, { n: 43, a: 0, s: 0 }, { n: 39, a: 1, s: 0 }, { n: 36, a: 0, s: 0 },
  ],
  ebm: [
    { n: 36, a: 1, s: 0 }, { n: 48, a: 0, s: 0 }, { n: 36, a: 0, s: 0 }, { n: 48, a: 1, s: 0 },
    { n: 36, a: 0, s: 0 }, { n: 48, a: 0, s: 0 }, { n: 39, a: 1, s: 0 }, { n: 51, a: 0, s: 0 },
    { n: 36, a: 1, s: 0 }, { n: 48, a: 0, s: 0 }, { n: 36, a: 0, s: 0 }, { n: 48, a: 1, s: 0 },
    { n: 43, a: 1, s: 0 }, { n: 41, a: 0, s: 0 }, { n: 39, a: 1, s: 1 }, { n: 36, a: 0, s: 0 },
  ],
  minimal: [
    { n: 36, a: 1, s: 0 }, { n: null, a: 0, s: 0 }, { n: null, a: 0, s: 0 }, { n: 36, a: 0, s: 0 },
    { n: null, a: 0, s: 0 }, { n: 43, a: 0, s: 1 }, { n: 36, a: 0, s: 0 }, { n: null, a: 0, s: 0 },
    { n: 37, a: 1, s: 0 }, { n: null, a: 0, s: 0 }, { n: 36, a: 0, s: 0 }, { n: null, a: 0, s: 0 },
    { n: 48, a: 1, s: 1 }, { n: 43, a: 0, s: 0 }, { n: null, a: 0, s: 0 }, { n: 39, a: 0, s: 0 },
  ],
  dreamy_pad: [
    { n: 48, a: 0, s: 0 }, { n: null, a: 0, s: 0 }, { n: null, a: 0, s: 0 }, { n: null, a: 0, s: 0 },
    { n: 55, a: 0, s: 1 }, { n: null, a: 0, s: 0 }, { n: null, a: 0, s: 0 }, { n: null, a: 0, s: 0 },
    { n: 51, a: 0, s: 1 }, { n: null, a: 0, s: 0 }, { n: null, a: 0, s: 0 }, { n: null, a: 0, s: 0 },
    { n: 53, a: 0, s: 1 }, { n: null, a: 0, s: 0 }, { n: null, a: 0, s: 0 }, { n: null, a: 0, s: 0 },
  ],
};

const DRUM_PATTERNS = {
  four_floor: { k: [1,0,0,0, 1,0,0,0, 1,0,0,0, 1,0,0,0], s: [0,0,0,0, 1,0,0,0, 0,0,0,0, 1,0,0,0], h: [1,0,1,0, 1,0,1,0, 1,0,1,0, 1,0,1,1] },
  breakbeat:  { k: [1,0,0,0, 0,0,1,0, 0,0,1,0, 0,0,0,0], s: [0,0,0,0, 1,0,0,0, 0,0,0,0, 1,0,0,1], h: [1,1,1,1, 1,1,1,1, 1,1,1,1, 1,1,1,1] },
  electro:    { k: [1,0,0,1, 0,0,1,0, 0,0,1,0, 0,1,0,0], s: [0,0,0,0, 1,0,0,0, 0,0,0,0, 1,0,0,0], h: [1,0,1,1, 1,0,1,0, 1,1,1,0, 1,0,1,1] },
};

function midiToHz(m) {
  return 440 * Math.pow(2, (m - 69) / 12);
}

export function initAudioSources(els, audioEngine) {
  // Source tab switching
  document.querySelectorAll(".source-tabs .tab-btn").forEach((btn) => {
    btn.addEventListener("click", () => {
      document.querySelectorAll(".source-tabs .tab-btn").forEach((b) => b.classList.remove("active"));
      document.querySelectorAll(".source-panel").forEach((p) => p.classList.remove("active"));
      btn.classList.add("active");
      const panel = document.getElementById(`panel-${btn.dataset.source}`);
      if (panel) panel.classList.add("active");
    });
  });

  // ---- Source 1: Test Synth ----
  let synthVoice = null;
  let synthTimer = null;
  let synthStep = 0;
  let synthNextTime = 0;
  let currentPattern = [...ACID_PATTERNS.acid1];

  function ensureSynthVoice(audioCtx, inputBus) {
    if (synthVoice) return synthVoice;
    const osc = audioCtx.createOscillator();
    const osc2 = audioCtx.createOscillator();
    osc.type = "sawtooth";
    osc2.type = "triangle";
    const mix2 = audioCtx.createGain();
    mix2.gain.value = 0.0;
    const f1 = audioCtx.createBiquadFilter();
    const f2 = audioCtx.createBiquadFilter();
    f1.type = "lowpass";
    f2.type = "lowpass";
    const vca = audioCtx.createGain();
    vca.gain.value = 0.0;
    osc.connect(f1);
    osc2.connect(mix2);
    mix2.connect(f1);
    f1.connect(f2);
    f2.connect(vca);
    vca.connect(inputBus);
    osc.start();
    osc2.start();
    synthVoice = { osc, osc2, mix2, f1, f2, vca, lastFreq: 65.41 };
    return synthVoice;
  }

  function scheduleSynthStep(audioCtx, inputBus, freq, when, stepDur, accent, slide) {
    const v = ensureSynthVoice(audioCtx, inputBus);
    const mode = els.synthVoiceSelect?.value || "acid_saw";
    const cutNorm = Number(els.acidCutoffSlider?.value ?? 38) / 100;
    const resNorm = Number(els.acidResSlider?.value ?? 72) / 100;

    if (mode === "pad") {
      v.osc.type = "sawtooth";
      v.osc2.type = "sawtooth";
      v.mix2.gain.setValueAtTime(0.45, when);
      v.osc.frequency.setValueAtTime(freq, when);
      v.osc2.frequency.setValueAtTime(freq * 1.006, when);
      const cut = 320 + cutNorm * 2800;
      v.f1.Q.setValueAtTime(1.2 + resNorm * 3.0, when);
      v.f2.Q.setValueAtTime(0.8, when);
      v.f1.frequency.setTargetAtTime(cut, when, 0.12);
      v.f2.frequency.setTargetAtTime(cut * 1.2, when, 0.12);
      v.vca.gain.cancelScheduledValues(when);
      v.vca.gain.setTargetAtTime(0.28, when, 0.12);
      v.vca.gain.setTargetAtTime(0.0001, when + stepDur * 3.4, 0.25);
      return;
    }

    if (mode === "pluck") {
      v.osc.type = "triangle";
      v.osc2.type = "sawtooth";
      v.mix2.gain.setValueAtTime(0.35, when);
      v.osc.frequency.setValueAtTime(freq * 2, when);
      v.osc2.frequency.setValueAtTime(freq * 2, when);
      const cut = 400 + cutNorm * 4500;
      v.f1.Q.setValueAtTime(1.0 + resNorm * 5.0, when);
      v.f2.Q.setValueAtTime(0.7, when);
      v.f1.frequency.setValueAtTime(Math.min(12000, cut * 4), when);
      v.f1.frequency.exponentialRampToValueAtTime(Math.max(120, cut * 0.4), when + 0.14);
      v.f2.frequency.setValueAtTime(Math.min(12000, cut * 4), when);
      v.vca.gain.cancelScheduledValues(when);
      v.vca.gain.setValueAtTime(0.001, when);
      v.vca.gain.linearRampToValueAtTime(0.42, when + 0.003);
      v.vca.gain.exponentialRampToValueAtTime(0.0008, when + 0.22);
      return;
    }

    v.osc.type = mode === "acid_sqr" ? "square" : "sawtooth";
    v.mix2.gain.setValueAtTime(0.0, when);
    const baseCut = 90 * Math.pow(31, cutNorm);
    const peakCut = Math.min(11000, baseCut * (accent ? 7.8 : 4.2));
    const q1 = 1.0 + resNorm * 14.5 + (accent ? 2.5 : 0);
    const q2 = 0.8 + resNorm * 7.5;
    const dec = accent ? 0.14 : 0.21;
    const gate = slide ? stepDur * 1.05 : stepDur * 0.62;

    v.f1.Q.setValueAtTime(q1, when);
    v.f2.Q.setValueAtTime(q2, when);
    v.osc.frequency.cancelScheduledValues(when);
    if (slide) {
      v.osc.frequency.setValueAtTime(v.lastFreq, when);
      v.osc.frequency.exponentialRampToValueAtTime(freq, when + Math.min(0.065, stepDur * 0.5));
    } else {
      v.osc.frequency.setValueAtTime(freq, when);
    }
    v.lastFreq = freq;

    v.f1.frequency.cancelScheduledValues(when);
    v.f2.frequency.cancelScheduledValues(when);
    if (!slide) {
      v.f1.frequency.setValueAtTime(baseCut, when);
      v.f1.frequency.linearRampToValueAtTime(peakCut, when + 0.004);
      v.f1.frequency.exponentialRampToValueAtTime(Math.max(70, baseCut), when + dec);
      v.f2.frequency.setValueAtTime(baseCut * 1.15, when);
      v.f2.frequency.linearRampToValueAtTime(Math.min(12000, peakCut * 1.15), when + 0.004);
      v.f2.frequency.exponentialRampToValueAtTime(Math.max(80, baseCut * 1.15), when + dec);
    }

    const peakAmp = accent ? 0.52 : 0.36;
    v.vca.gain.cancelScheduledValues(when);
    if (!slide) {
      v.vca.gain.setValueAtTime(0.001, when);
      v.vca.gain.linearRampToValueAtTime(peakAmp, when + 0.004);
      v.vca.gain.setTargetAtTime(0.0001, when + gate, 0.018);
    } else {
      v.vca.gain.linearRampToValueAtTime(peakAmp, when + 0.015);
      v.vca.gain.setTargetAtTime(0.0001, when + gate, 0.025);
    }
  }

  async function playNote(freq) {
    const { audioCtx, inputBus } = await audioEngine.ensureAudio();
    scheduleSynthStep(audioCtx, inputBus, freq, audioCtx.currentTime, 0.25, true, false);
  }

  els.autoRiffBtn?.addEventListener("click", async () => {
    if (synthTimer) {
      clearInterval(synthTimer);
      synthTimer = null;
      const { audioCtx } = await audioEngine.ensureAudio();
      if (synthVoice) synthVoice.vca.gain.setTargetAtTime(0.0, audioCtx.currentTime, 0.02);
      els.autoRiffBtn.textContent = "▶ Synth Loop";
      els.autoRiffBtn.classList.remove("btn-toggle", "active");
      els.autoRiffBtn.classList.add("btn-primary");
      return;
    }
    const { audioCtx, inputBus } = await audioEngine.ensureAudio();
    synthStep = 0;
    synthNextTime = audioCtx.currentTime + 0.04;
    els.autoRiffBtn.textContent = "■ Stop Synth";
    els.autoRiffBtn.classList.remove("btn-primary");
    els.autoRiffBtn.classList.add("btn-toggle", "active");
    synthTimer = setInterval(() => {
      const bpm = Number(els.drumBpmSlider?.value || 120);
      const stepDur = 60 / bpm / 4;
      while (synthNextTime < audioCtx.currentTime + 0.1) {
        const st = currentPattern[synthStep % currentPattern.length];
        if (st.n !== null) {
          scheduleSynthStep(audioCtx, inputBus, midiToHz(st.n), synthNextTime, stepDur, !!st.a, !!st.s);
        }
        synthStep++;
        synthNextTime += stepDur;
      }
    }, 25);
  });

  els.acidPatternSelect?.addEventListener("change", () => {
    currentPattern = [...(ACID_PATTERNS[els.acidPatternSelect.value] || ACID_PATTERNS.acid1)];
  });

  els.acidRandBtn?.addEventListener("click", () => {
    const scale = [36, 36, 37, 39, 41, 43, 46, 48, 51];
    currentPattern = Array.from({ length: 16 }, (_, i) => {
      const rest = i !== 0 && Math.random() < 0.22;
      const n = rest ? null : i === 0 ? 36 : scale[Math.floor(Math.random() * scale.length)];
      return { n, a: !rest && (i % 4 === 0 || Math.random() < 0.35) ? 1 : 0, s: !rest && i > 0 && Math.random() < 0.28 ? 1 : 0 };
    });
  });

  if (els.miniKeyboard) {
    for (const k of KEYBOARD_NOTES) {
      const el = document.createElement("button");
      el.type = "button";
      el.className = `key-btn ${k.black ? "black" : "white"}`;
      el.textContent = k.key.toUpperCase();
      el.title = `${k.note} (${k.key.toUpperCase()})`;
      el.addEventListener("mousedown", () => playNote(k.freq));
      els.miniKeyboard.appendChild(el);
    }
  }

  window.addEventListener("keydown", (e) => {
    if (e.repeat) return;
    if (e.target && (e.target.tagName === "TEXTAREA" || e.target.tagName === "INPUT" || e.target.tagName === "SELECT")) return;
    if (e.code === "Space") {
      e.preventDefault();
      audioEngine.toggleBypass();
      return;
    }
    const found = KEYBOARD_NOTES.find((k) => k.key === e.key.toLowerCase());
    if (found) playNote(found.freq);
  });

  // ---- Source 2: 808 / 909 Beat ----
  let drumTimer = null;
  let drumStep = 0;
  let drumNextTime = 0;
  let noiseBufCache = null;

  function getNoiseBuffer(audioCtx) {
    if (noiseBufCache) return noiseBufCache;
    const len = audioCtx.sampleRate;
    const buf = audioCtx.createBuffer(1, len, audioCtx.sampleRate);
    const d = buf.getChannelData(0);
    for (let i = 0; i < len; i++) d[i] = Math.random() * 2 - 1;
    noiseBufCache = buf;
    return buf;
  }

  function triggerDrum(audioCtx, inputBus, type, when) {
    if (type === "k") {
      const osc = audioCtx.createOscillator();
      const g = audioCtx.createGain();
      osc.frequency.setValueAtTime(145, when);
      osc.frequency.exponentialRampToValueAtTime(42, when + 0.09);
      g.gain.setValueAtTime(0.55, when);
      g.gain.exponentialRampToValueAtTime(0.001, when + 0.24);
      osc.connect(g);
      g.connect(inputBus);
      osc.start(when);
      osc.stop(when + 0.25);
    } else if (type === "s") {
      const src = audioCtx.createBufferSource();
      src.buffer = getNoiseBuffer(audioCtx);
      const hp = audioCtx.createBiquadFilter();
      hp.type = "highpass";
      hp.frequency.value = 1100;
      const g = audioCtx.createGain();
      g.gain.setValueAtTime(0.32, when);
      g.gain.exponentialRampToValueAtTime(0.001, when + 0.14);
      src.connect(hp);
      hp.connect(g);
      g.connect(inputBus);
      src.start(when);
      src.stop(when + 0.15);
    } else if (type === "h") {
      const src = audioCtx.createBufferSource();
      src.buffer = getNoiseBuffer(audioCtx);
      const hp = audioCtx.createBiquadFilter();
      hp.type = "highpass";
      hp.frequency.value = 6500;
      const g = audioCtx.createGain();
      g.gain.setValueAtTime(0.16, when);
      g.gain.exponentialRampToValueAtTime(0.001, when + 0.045);
      src.connect(hp);
      hp.connect(g);
      g.connect(inputBus);
      src.start(when);
      src.stop(when + 0.05);
    }
  }

  els.drumBpmSlider?.addEventListener("input", () => {
    if (els.drumBpmVal) els.drumBpmVal.textContent = els.drumBpmSlider.value;
  });

  els.drumToggleBtn?.addEventListener("click", async () => {
    if (drumTimer) {
      clearInterval(drumTimer);
      drumTimer = null;
      els.drumToggleBtn.textContent = "▶ Play Beat";
      els.drumToggleBtn.classList.remove("btn-toggle", "active");
      els.drumToggleBtn.classList.add("btn-primary");
      return;
    }
    const { audioCtx, inputBus } = await audioEngine.ensureAudio();
    drumStep = 0;
    drumNextTime = audioCtx.currentTime + 0.04;
    els.drumToggleBtn.textContent = "■ Stop Beat";
    els.drumToggleBtn.classList.remove("btn-primary");
    els.drumToggleBtn.classList.add("btn-toggle", "active");
    drumTimer = setInterval(() => {
      const bpm = Number(els.drumBpmSlider?.value || 120);
      const stepDur = 60 / bpm / 4;
      const pat = DRUM_PATTERNS[els.drumPatternSelect?.value] || DRUM_PATTERNS.four_floor;
      while (drumNextTime < audioCtx.currentTime + 0.1) {
        const idx = drumStep % 16;
        if (pat.k[idx]) triggerDrum(audioCtx, inputBus, "k", drumNextTime);
        if (pat.s[idx]) triggerDrum(audioCtx, inputBus, "s", drumNextTime);
        if (pat.h[idx]) triggerDrum(audioCtx, inputBus, "h", drumNextTime);
        drumStep++;
        drumNextTime += stepDur;
      }
    }, 25);
  });

  // ---- Source 3: Dry Samples & File Upload ----
  let sampleSourceNode = null;
  let loadedSampleBuffer = null;
  let loadedSampleLabel = "";

  function stopSamplePlayback() {
    if (sampleSourceNode) {
      try { sampleSourceNode.stop(); sampleSourceNode.disconnect(); } catch {}
      sampleSourceNode = null;
    }
    if (els.samplePlayBtn) els.samplePlayBtn.textContent = "▶ Play Sample";
  }

  els.samplePlayBtn?.addEventListener("click", async () => {
    if (sampleSourceNode) { stopSamplePlayback(); return; }
    const { audioCtx, inputBus } = await audioEngine.ensureAudio();
    const url = els.sampleSelect.value;
    if (!loadedSampleBuffer && !url) return;
    try {
      let buf = loadedSampleBuffer;
      if (!buf || loadedSampleLabel !== url) {
        els.sampleStatus.textContent = "Loading…";
        const resp = await fetch(url);
        const arr = await resp.arrayBuffer();
        buf = await audioCtx.decodeAudioData(arr);
        loadedSampleBuffer = buf;
        loadedSampleLabel = url;
      }
      const src = audioCtx.createBufferSource();
      src.buffer = buf;
      src.loop = els.sampleLoopChk.checked;
      src.connect(inputBus);
      src.onended = () => { if (sampleSourceNode === src) stopSamplePlayback(); };
      src.start();
      sampleSourceNode = src;
      els.samplePlayBtn.textContent = "■ Stop Sample";
      els.sampleStatus.textContent = `Playing (${buf.duration.toFixed(1)} s)`;
    } catch (err) {
      els.sampleStatus.textContent = `Error: ${err.message}`;
    }
  });

  els.sampleSelect?.addEventListener("change", () => {
    if (sampleSourceNode) stopSamplePlayback();
    loadedSampleBuffer = null;
    loadedSampleLabel = "";
  });

  els.sampleFileInput?.addEventListener("change", async (e) => {
    const file = e.target.files?.[0];
    if (!file) return;
    const { audioCtx } = await audioEngine.ensureAudio();
    try {
      if (sampleSourceNode) stopSamplePlayback();
      const arr = await file.arrayBuffer();
      loadedSampleBuffer = await audioCtx.decodeAudioData(arr);
      loadedSampleLabel = `file:${file.name}`;
      els.sampleStatus.textContent = `Loaded ${file.name} (${loadedSampleBuffer.duration.toFixed(1)} s)`;
      els.samplePlayBtn.click();
    } catch (err) {
      els.sampleStatus.textContent = `Decode error: ${err.message}`;
    }
    e.target.value = "";
  });

  // ---- Source 4: Live Mic / Guitar ----
  let micStream = null;
  let micNode = null;

  els.micToggleBtn?.addEventListener("click", async () => {
    if (micStream) {
      micStream.getTracks().forEach((t) => t.stop());
      if (micNode) try { micNode.disconnect(); } catch {}
      micStream = null;
      micNode = null;
      els.micToggleBtn.textContent = "🎙 Enable Live Input";
      els.micStatus.textContent = "Live input stopped.";
      return;
    }
    try {
      const { audioCtx, inputBus } = await audioEngine.ensureAudio();
      micStream = await navigator.mediaDevices.getUserMedia({
        audio: { echoCancellation: false, noiseSuppression: false, autoGainControl: false },
      });
      micNode = audioCtx.createMediaStreamSource(micStream);
      micNode.connect(inputBus);
      els.micToggleBtn.textContent = "■ Stop Live Input";
      els.micStatus.textContent = "Live instrument/mic monitoring active.";
    } catch (err) {
      els.micStatus.textContent = `Mic error: ${err.message}`;
    }
  });

  // ---- Source 5: Diagnostic Test Signals ----
  let activeSignalNodes = [];

  function stopDiagnosticSignals() {
    for (const n of activeSignalNodes) {
      try { if (n.stop) n.stop(); n.disconnect(); } catch {}
    }
    activeSignalNodes = [];
  }

  els.sigImpulseBtn?.addEventListener("click", async () => {
    const { audioCtx, inputBus } = await audioEngine.ensureAudio();
    const buf = audioCtx.createBuffer(2, 128, audioCtx.sampleRate);
    buf.getChannelData(0)[0] = 0.9;
    buf.getChannelData(1)[0] = 0.9;
    const src = audioCtx.createBufferSource();
    src.buffer = buf;
    src.connect(inputBus);
    src.start();
  });

  els.sigSweepBtn?.addEventListener("click", async () => {
    const { audioCtx, inputBus } = await audioEngine.ensureAudio();
    stopDiagnosticSignals();
    const now = audioCtx.currentTime;
    const osc = audioCtx.createOscillator();
    const g = audioCtx.createGain();
    osc.type = "sine";
    osc.frequency.setValueAtTime(20, now);
    osc.frequency.exponentialRampToValueAtTime(20000, now + 2.0);
    g.gain.setValueAtTime(0.32, now);
    g.gain.setValueAtTime(0.32, now + 1.95);
    g.gain.linearRampToValueAtTime(0.0001, now + 2.0);
    osc.connect(g);
    g.connect(inputBus);
    osc.start(now);
    osc.stop(now + 2.02);
    activeSignalNodes.push(osc, g);
  });

  els.sigChordBtn?.addEventListener("click", async () => {
    const { audioCtx, inputBus } = await audioEngine.ensureAudio();
    if (activeSignalNodes.length > 0) { stopDiagnosticSignals(); return; }
    const g = audioCtx.createGain();
    g.gain.value = 0.14;
    g.connect(inputBus);
    activeSignalNodes.push(g);
    for (const f of [220.0, 329.63, 554.37]) {
      const o = audioCtx.createOscillator();
      o.type = "sine";
      o.frequency.value = f;
      o.connect(g);
      o.start();
      activeSignalNodes.push(o);
    }
  });

  els.sigNoiseBtn?.addEventListener("click", async () => {
    const { audioCtx, inputBus } = await audioEngine.ensureAudio();
    if (activeSignalNodes.length > 0) { stopDiagnosticSignals(); return; }
    const src = audioCtx.createBufferSource();
    src.buffer = getNoiseBuffer(audioCtx);
    src.loop = true;
    const g = audioCtx.createGain();
    g.gain.value = 0.22;
    src.connect(g);
    g.connect(inputBus);
    src.start();
    activeSignalNodes.push(src, g);
  });

  els.sigStopBtn?.addEventListener("click", stopDiagnosticSignals);
}
