/**
 * web/studio/pedal-manager.js — Zoom MS Plus MIDI transport selector,
 * Web MIDI relay / Direct USB-MIDI, SAFETY.md confirmation modal, and rescue lock.
 */

import { WebMidiRelayClient, isChecklistComplete } from "../webmidi.js";

export function createPedalManager(els, { getCurrentBuild, onIdAssigned = () => {} }) {
  let pedalState = {
    connected: false,
    autosave_off_confirmed: false,
    backup_completed: false,
    rescue_locked: false,
    transport_mode: "auto",
    direct_midi_available: false,
  };

  function appendLog(msg, level = "info") {
    const line = document.createElement("div");
    line.textContent = `[${level}] ${msg}`;
    if (level === "error") line.style.color = "#ff94a0";
    if (level === "warning") line.style.color = "#f6c453";
    els.pedalLog.appendChild(line);
    els.pedalLog.scrollTop = els.pedalLog.scrollHeight;
  }

  function showRescueLock(reason) {
    els.rescueBannerReason.textContent =
      reason || "Transfer failed verification. Keep the pedal powered and run Rescue.";
    els.rescueBanner.classList.remove("hidden");
    updateButtons();
  }

  function clearRescueLock() {
    els.rescueBanner.classList.add("hidden");
  }

  function updateButtons() {
    const currentBuild = getCurrentBuild();
    const ready = pedalState.connected && pedalState.autosave_off_confirmed;
    const locked = pedalState.rescue_locked;
    els.backupBtn.disabled = !ready || locked;
    els.installBtn.disabled = !(
      ready &&
      pedalState.backup_completed &&
      !locked &&
      currentBuild &&
      currentBuild.installable
    );
    els.uninstallBtn.disabled = !(ready && pedalState.backup_completed && !locked && currentBuild);

    const mode = els.midiTransportSelect?.value || pedalState.transport_mode || "auto";
    if (els.webMidiBtn) {
      els.webMidiBtn.style.display = mode === "direct" ? "none" : "";
    }

    if (pedalState.autosave_off_confirmed) {
      els.autosaveBadge.textContent = "Autosave: OFF (ACK)";
      els.autosaveBadge.className = "status-pill ok";
    } else {
      els.autosaveBadge.textContent = "Autosave: Unconfirmed";
      els.autosaveBadge.className = "status-pill";
    }
  }

  const relay = new WebMidiRelayClient({
    onLog: (m) => appendLog(m.message, m.level || "info"),
    onStatus: (st) => {
      pedalState = { ...pedalState, ...st };
      if (st.rescue_locked) showRescueLock(st.rescue_reason);
      else clearRescueLock();
      updateButtons();
    },
    onRescueLock: (reason) => showRescueLock(reason),
  });

  async function allocateNextFreeId({ fromDevice = true } = {}) {
    try {
      const resp = await fetch(`/api/pedal/next-id?group=7&from_device=${fromDevice ? "true" : "false"}`);
      if (!resp.ok) return;
      const data = await resp.json();
      if (data.id) {
        onIdAssigned(data.id);
        appendLog(`Assigned next free DIY ID ${data.id} (checked ${data.source}).`);
      }
    } catch {}
  }

  async function openConfirmationModal({ action, title, detailsText, onConfirm }) {
    const tokenResp = await fetch("/api/pedal/confirm-token", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ action, target: detailsText }),
    });
    const tokenData = await tokenResp.json();
    const token = tokenData.confirmation_token;

    els.modalTitle.textContent = title;
    els.modalDetails.textContent = detailsText;
    const boxes = [els.chkAutosave, els.chkBackup, els.chkUnsaved, els.chkNoPower];
    for (const chk of boxes) chk.checked = false;
    els.modalConfirmBtn.disabled = true;
    els.confirmModal.classList.remove("hidden");

    const getChecklist = () => ({
      autosave_off_confirmed: els.chkAutosave.checked,
      backup_confirmed: els.chkBackup.checked,
      unsaved_patch_only_confirmed: els.chkUnsaved.checked,
      no_power_cycle_confirmed: els.chkNoPower.checked,
    });

    const onCheckChange = () => {
      els.modalConfirmBtn.disabled = !isChecklistComplete(getChecklist());
    };
    boxes.forEach((b) => b.addEventListener("change", onCheckChange));

    const cleanup = () => {
      boxes.forEach((b) => b.removeEventListener("change", onCheckChange));
      els.confirmModal.classList.add("hidden");
      els.modalCancelBtn.onclick = null;
      els.modalConfirmBtn.onclick = null;
    };

    els.modalCancelBtn.onclick = cleanup;
    els.modalConfirmBtn.onclick = async () => {
      const checklist = getChecklist();
      cleanup();
      await onConfirm({ checklist, confirmation_token: token });
    };
  }

  els.midiTransportSelect?.addEventListener("change", async () => {
    const mode = els.midiTransportSelect.value;
    try {
      const resp = await fetch("/api/pedal/transport", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ mode }),
      });
      const data = await resp.json();
      if (resp.ok && data.pedal) {
        pedalState = { ...pedalState, ...data.pedal };
        appendLog(`MIDI transport mode set to: ${mode}`);
        updateButtons();
      }
    } catch (err) {
      appendLog(err.message, "error");
    }
  });

  els.nextIdBtn?.addEventListener("click", () => allocateNextFreeId({ fromDevice: pedalState.connected }));

  els.webMidiBtn?.addEventListener("click", async () => {
    try {
      const ports = await relay.openMidiPorts();
      await relay.connectWebSocket();
      appendLog(`Web MIDI ready: ${ports.inputName}`);
    } catch (err) {
      appendLog(err.message, "error");
    }
  });

  els.safeConnectBtn?.addEventListener("click", async () => {
    try {
      if (!relay.ws || relay.ws.readyState !== WebSocket.OPEN) {
        await relay.connectWebSocket().catch(() => {});
      }
      const resp = await fetch("/api/pedal/connect", { method: "POST" });
      const data = await resp.json();
      if (!resp.ok) throw new Error(data.detail || "Connect failed");
      pedalState.connected = data.connected;
      pedalState.autosave_off_confirmed = data.autosave_off_confirmed;
      appendLog(`Connected: ${data.identity_printable || "Zoom MS+"} (Autosave OFF verified)`);
      updateButtons();
      await allocateNextFreeId({ fromDevice: true });
    } catch (err) {
      appendLog(err.message, "error");
    }
  });

  els.backupBtn?.addEventListener("click", async () => {
    relay.attachUnloadGuard();
    relay.setTransferActive(true);
    try {
      const resp = await fetch("/api/pedal/backup", { method: "POST" });
      const data = await resp.json();
      if (!resp.ok) throw new Error(data.detail || "Backup failed");
      pedalState.backup_completed = true;
      appendLog(`Backup complete (${data.files_count} files).`);
      updateButtons();
    } catch (err) {
      appendLog(err.message, "error");
    } finally {
      relay.setTransferActive(false);
      relay.detachUnloadGuard();
    }
  });

  els.installBtn?.addEventListener("click", async () => {
    const currentBuild = getCurrentBuild();
    if (!currentBuild || !currentBuild.installable) return;
    await openConfirmationModal({
      action: "install",
      title: "Confirm Safe .ZD2 Install",
      detailsText:
        `Build ID: ${currentBuild.build_id}\n` +
        `Effect File: ${currentBuild.zd2_filename}\n` +
        `Icon File: ${currentBuild.zic_filename}\n` +
        `Required Free Margin: >= 100 KB (never < 32 KB)`,
      onConfirm: async ({ checklist, confirmation_token }) => {
        relay.attachUnloadGuard();
        relay.setTransferActive(true);
        try {
          const resp = await fetch("/api/pedal/install", {
            method: "POST",
            headers: { "Content-Type": "application/json" },
            body: JSON.stringify({
              build_id: currentBuild.build_id,
              confirmation_token,
              checklist,
            }),
          });
          const data = await resp.json();
          if (!resp.ok) {
            if (resp.status === 423) showRescueLock(data.detail?.message || data.detail);
            throw new Error(data.detail?.message || data.detail || "Install failed");
          }
          appendLog(`Installed ${data.filename} (${data.effect_id}) & verified!`);
        } catch (err) {
          appendLog(err.message, "error");
        } finally {
          relay.setTransferActive(false);
          relay.detachUnloadGuard();
        }
      },
    });
  });

  els.uninstallBtn?.addEventListener("click", async () => {
    const currentBuild = getCurrentBuild();
    if (!currentBuild) return;
    await openConfirmationModal({
      action: "uninstall",
      title: "Confirm Safe .ZD2 Uninstall",
      detailsText: `Build ID: ${currentBuild.build_id}\nEffect File: ${currentBuild.zd2_filename}`,
      onConfirm: async ({ checklist, confirmation_token }) => {
        relay.attachUnloadGuard();
        relay.setTransferActive(true);
        try {
          const resp = await fetch("/api/pedal/uninstall", {
            method: "POST",
            headers: { "Content-Type": "application/json" },
            body: JSON.stringify({
              build_id: currentBuild.build_id,
              confirmation_token,
              checklist,
            }),
          });
          const data = await resp.json();
          if (!resp.ok) {
            if (resp.status === 423) showRescueLock(data.detail?.message || data.detail);
            throw new Error(data.detail?.message || data.detail || "Uninstall failed");
          }
          appendLog(`Uninstalled ${data.filename} & verified!`);
        } catch (err) {
          appendLog(err.message, "error");
        } finally {
          relay.setTransferActive(false);
          relay.detachUnloadGuard();
        }
      },
    });
  });

  async function runRescue() {
    relay.attachUnloadGuard();
    relay.setTransferActive(true);
    try {
      const resp = await fetch("/api/pedal/rescue", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ write_back: false }),
      });
      const data = await resp.json();
      if (!resp.ok) throw new Error(data.detail?.message || data.detail || "Rescue failed");
      pedalState.rescue_locked = false;
      clearRescueLock();
      appendLog("Rescue succeeded: FLST_SEQ.ZT2 verified intact.");
      updateButtons();
    } catch (err) {
      appendLog(err.message, "error");
    } finally {
      relay.setTransferActive(false);
      relay.detachUnloadGuard();
    }
  }

  els.rescueBtn?.addEventListener("click", runRescue);
  els.bannerRescueBtn?.addEventListener("click", runRescue);

  return {
    applyInitialState(st) {
      if (!st) return;
      pedalState = { ...pedalState, ...st };
      if (st.transport_mode && els.midiTransportSelect) {
        els.midiTransportSelect.value = st.transport_mode;
      }
      if (st.rescue_locked) showRescueLock(st.rescue_reason);
      updateButtons();
    },
    updateButtons,
    allocateNextFreeId,
    appendLog,
  };
}
