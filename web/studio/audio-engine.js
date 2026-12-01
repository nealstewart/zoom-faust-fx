/**
 * web/studio/audio-engine.js — Kernel-exact WASM AudioWorklet host, meters,
 * NaN/clip health latch, oscilloscope/FFT renderer, and master controls.
 */

export function paramClickToCoeff(p, click) {
  if (p.curve === "stock_vol") {
    return click <= 80 ? click / 80.0 : 1.0 + (click - 80.0) / 40.0;
  }
  const max = typeof p.max === "number" && p.max > 0 ? p.max : 100;
  return click / max;
}

export function createAudioEngine(els, { onSlotError = () => {} } = {}) {
  let audioCtx = null;
  let inputBus = null;
  let workletNode = null;
  let analyser = null;
  let previewActive = false;
  let globalBypass = false;
  let scopeMode = "scope"; // scope | fft
  let scopeRafId = null;
  let healthNanLatched = 0;
  let healthClipLatched = 0;

  function updateMeterBar(el, peak) {
    if (!el) return;
    const pct = Math.min(100, Math.max(0, Math.pow(peak || 0, 0.55) * 100));
    el.style.width = `${pct.toFixed(1)}%`;
    el.style.background = peak > 0.95 ? "#ff5c72" : peak > 0.7 ? "#f6c453" : "#3ddc84";
  }

  function updateHealthBadge() {
    if (!els.healthLatchBtn) return;
    if (healthNanLatched > 0) {
      els.healthLatchBtn.textContent = `NaN (${healthNanLatched})`;
      els.healthLatchBtn.className = "status-pill status-pill-btn fail";
    } else if (healthClipLatched > 0) {
      els.healthLatchBtn.textContent = `CLIP (${healthClipLatched})`;
      els.healthLatchBtn.className = "status-pill status-pill-btn warn";
    } else {
      els.healthLatchBtn.textContent = "OK";
      els.healthLatchBtn.className = "status-pill status-pill-btn ok";
    }
  }

  function syncMasterParams() {
    if (!workletNode) return;
    workletNode.port.postMessage({
      type: "setMaster",
      globalBypass,
      inputGain: Number(els.inGainSlider.value) / 100,
      masterMix: Number(els.masterMixSlider.value) / 100,
      outputGain: Number(els.outGainSlider.value) / 100,
    });
  }

  function startScopeLoop() {
    if (scopeRafId || !els.scopeCanvas) return;
    const ctx = els.scopeCanvas.getContext("2d");
    const w = els.scopeCanvas.width;
    const h = els.scopeCanvas.height;
    const buf = new Uint8Array(analyser.frequencyBinCount);

    const draw = () => {
      scopeRafId = requestAnimationFrame(draw);
      ctx.fillStyle = "#080b10";
      ctx.fillRect(0, 0, w, h);
      if (!analyser) return;

      if (scopeMode === "scope") {
        analyser.getByteTimeDomainData(buf);
        ctx.strokeStyle = "#223047";
        ctx.beginPath();
        ctx.moveTo(0, h / 2);
        ctx.lineTo(w, h / 2);
        ctx.stroke();

        ctx.strokeStyle = globalBypass ? "#7d8da6" : "#56d6ff";
        ctx.lineWidth = 1.4;
        ctx.beginPath();
        const step = w / buf.length;
        for (let i = 0; i < buf.length; i++) {
          const y = (buf[i] / 255) * h;
          if (i === 0) ctx.moveTo(0, y);
          else ctx.lineTo(i * step, y);
        }
        ctx.stroke();
      } else {
        analyser.getByteFrequencyData(buf);
        const bars = 48;
        const binStep = Math.floor(buf.length / bars);
        const bw = w / bars;
        for (let i = 0; i < bars; i++) {
          const v = buf[i * binStep] / 255;
          const bh = v * h;
          ctx.fillStyle = v > 0.85 ? "#ff6b7d" : "#7ee2a8";
          ctx.fillRect(i * bw, h - bh, Math.max(1, bw - 1), bh);
        }
      }
    };
    draw();
  }

  async function ensureAudio() {
    if (!audioCtx) {
      audioCtx = new AudioContext({ sampleRate: 44100 });
      inputBus = audioCtx.createGain();
      inputBus.gain.value = 1.0;

      analyser = audioCtx.createAnalyser();
      analyser.fftSize = 1024;
      analyser.smoothingTimeConstant = 0.78;

      await audioCtx.audioWorklet.addModule("worklet-processor.js?v=4");
      workletNode = new AudioWorkletNode(audioCtx, "stomphacks-processor", {
        numberOfInputs: 1,
        numberOfOutputs: 1,
        outputChannelCount: [2],
      });

      workletNode.port.onmessage = (ev) => {
        const m = ev.data;
        if (!m) return;
        if (m.type === "meters") {
          updateMeterBar(els.meterInL, m.inL);
          updateMeterBar(els.meterInR, m.inR);
          updateMeterBar(els.meterOutL, m.outL);
          updateMeterBar(els.meterOutR, m.outR);
          if (m.nanCount > 0 || m.clipCount > 0) {
            healthNanLatched += m.nanCount || 0;
            healthClipLatched += m.clipCount || 0;
            updateHealthBadge();
          }
        } else if (m.type === "slotError") {
          onSlotError(m.error);
        }
      };

      inputBus.connect(workletNode);
      workletNode.connect(analyser);
      analyser.connect(audioCtx.destination);
      syncMasterParams();
      startScopeLoop();
    }
    if (audioCtx.state === "suspended") {
      await audioCtx.resume();
    }
    return { audioCtx, inputBus };
  }

  function toggleBypass() {
    globalBypass = !globalBypass;
    els.abBypassBtn.classList.toggle("bypassed", globalBypass);
    els.abBypassBtn.innerHTML = globalBypass
      ? '<span class="led"></span> BYPASS'
      : '<span class="led"></span> ACTIVE';
    syncMasterParams();
  }

  els.healthLatchBtn?.addEventListener("click", () => {
    healthNanLatched = 0;
    healthClipLatched = 0;
    updateHealthBadge();
  });
  els.inGainSlider?.addEventListener("input", syncMasterParams);
  els.masterMixSlider?.addEventListener("input", syncMasterParams);
  els.outGainSlider?.addEventListener("input", syncMasterParams);
  els.abBypassBtn?.addEventListener("click", toggleBypass);
  els.panicBtn?.addEventListener("click", () => {
    if (workletNode) workletNode.port.postMessage({ type: "resetAllAudio" });
    healthNanLatched = 0;
    healthClipLatched = 0;
    updateHealthBadge();
  });
  els.scopeBox?.addEventListener("click", () => {
    scopeMode = scopeMode === "scope" ? "fft" : "scope";
    if (els.scopeModeLabel) els.scopeModeLabel.textContent = scopeMode.toUpperCase();
  });

  return {
    ensureAudio,
    toggleBypass,
    isPreviewActive: () => previewActive,
    loadWasmSlot(wasmBuffer, { slug = "draft", params = [] } = {}) {
      if (!workletNode) return;
      workletNode.port.postMessage({ type: "clearSlots" });
      workletNode.port.postMessage({
        type: "addSlot",
        slotId: "studio-draft",
        slug,
        wasmBytes: wasmBuffer,
        params,
        bypassed: false,
      });
      previewActive = true;
    },
    stopPreview() {
      if (workletNode) workletNode.port.postMessage({ type: "clearSlots" });
      previewActive = false;
    },
    setParam(p, click) {
      if (!workletNode || !previewActive) return;
      workletNode.port.postMessage({
        type: "setParam",
        slotId: "studio-draft",
        coeffSlot: p.slot,
        coeff: paramClickToCoeff(p, click),
      });
    },
  };
}
