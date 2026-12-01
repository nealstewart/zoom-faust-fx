/**
 * web/studio/report-parser.js — Parses REPORT.md + build stage telemetry into
 * structured visual cards (SW-Pipelined green ✓ vs Scalar-VLIW/Flat yellow ✓,
 * DSP load gauge, safety/container checks, and parameter table).
 */

function esc(s) {
  return String(s ?? "")
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;");
}

export function parseBuildReport(job) {
  const report = job?.report_text || "";
  const stages = job?.stages || [];

  // 1. Parse benchmark stage for loop_type, VLIW cycles, dspload, gain staging
  let loopType = null;
  let vliwCycles = null;
  let gainSummary = null;
  const benchStage = stages.find((s) => s.stage === "benchmark" && s.status === "completed");
  if (benchStage && benchStage.message) {
    const msg = benchStage.message;
    const mLoop = msg.match(/^(SW-Pipelined|SPLOOP\([^)]+\)|Scalar-VLIW|Flat):\s*(\d+)\s*VLIW\s*cyc/i);
    if (mLoop) {
      loopType = mLoop[1];
      vliwCycles = parseInt(mLoop[2], 10);
    }
    const mGs = msg.match(/\|\s*(gain=.*)$/);
    if (mGs) gainSummary = mGs[1].trim();
  }

  // 2. Parse REPORT.md bullet lines
  let title = "";
  let cleanroom = false;
  let relocs = "";
  let textSize = "";
  let kernelLine = "";
  let stripped = "";
  let crc = "";
  let envelopeOk = false;
  let dsploadLine = "";
  const params = [];

  const lines = report.split(/\r?\n/);
  let inParamTable = false;
  for (const raw of lines) {
    const line = raw.trim();
    if (line.startsWith("# Build report:")) {
      title = line.replace(/^# Build report:\s*/, "");
    } else if (line.includes("CLEAN-ROOM")) {
      cleanroom = true;
    } else if (line.startsWith("- relocs:")) {
      relocs = line.replace(/^- relocs:\s*/, "");
    } else if (line.startsWith("- sections:")) {
      const m = line.match(/\.text\s+(\d+\s*B)/);
      if (m) textSize = m[1];
    } else if (line.startsWith("- kernel:")) {
      kernelLine = line.replace(/^- kernel:\s*/, "");
    } else if (line.startsWith("- blob stripped")) {
      stripped = line.replace(/^- blob stripped[^:]*:\s*/, "");
    } else if (line.startsWith("- container INFO dspload")) {
      dsploadLine = line.replace(/^- container INFO dspload\s*/, "");
    } else if (line.startsWith("- container:")) {
      const mCrc = line.match(/CRC\s+(0x[0-9a-fA-F]+)/);
      if (mCrc) crc = mCrc[1];
      if (line.includes("envelope invariants OK")) envelopeOk = true;
    }

    if (line === "## Parameters") {
      inParamTable = true;
      continue;
    }
    if (inParamTable) {
      if (line.startsWith("## ") || (line === "" && params.length > 0)) {
        inParamTable = false;
      } else if (line.startsWith("|") && !line.startsWith("| #") && !line.startsWith("|---")) {
        const cols = line.split("|").map((c) => c.trim()).filter(Boolean);
        if (cols.length >= 6) {
          params.push({
            idx: cols[0],
            name: cols[1],
            range: cols[2],
            def: cols[3],
            slot: cols[4],
            handler: cols[5],
          });
        }
      }
    }
  }

  return {
    title,
    loopType,
    vliwCycles,
    gainSummary,
    cleanroom,
    relocs,
    textSize,
    kernelLine,
    stripped,
    crc,
    envelopeOk,
    dsploadLine,
    dspload: Number(job?.dspload),
    params,
    safetyChecks: job?.safety_checks || [],
    safetyErrors: job?.safety_errors || [],
    rawReport: report,
  };
}

export function renderParsedReportHtml(job) {
  if (!job || (!job.report_text && !job.error && (!job.stages || job.stages.length === 0))) {
    return '<div class="muted" style="font-size:12px;">Click <strong>⚙ Build .ZD2 / .ZIC</strong> to compile with TI C6000 CGT and inspect the parsed build report.</div>';
  }

  if (job.error && !job.report_text) {
    return `<div class="test-check-card fail"><div class="test-check-title"><span>Build Error</span><span>FAIL</span></div><div class="test-check-detail mono">${esc(job.error)}</div></div>`;
  }

  const p = parseBuildReport(job);
  const badges = [];

  // Loop pipeline badge: SW-Pipelined / SPLOOP -> green ✓, Scalar-VLIW / Flat -> yellow ✓
  if (p.loopType) {
    const isPipelined = /^SW-Pipelined|^SPLOOP/i.test(p.loopType);
    const cls = isPipelined ? "ok" : "warn";
    const cycPart = p.vliwCycles ? ` · ${p.vliwCycles} cyc` : "";
    badges.push(
      `<span class="report-badge ${cls}" title="${isPipelined ? "Software-pipelined C674x VLIW loop" : "Valid C674x loop (not software-pipelined)"}">✓ ${esc(p.loopType)}${cycPart}</span>`
    );
  }

  // DSP load badge
  if (Number.isFinite(p.dspload) && p.dspload > 0) {
    const pct = (p.dspload / 270) * 100;
    const cls = pct > 80 ? "fail" : pct > 50 ? "warn" : "ok";
    badges.push(`<span class="report-badge ${cls}">DSP ${pct.toFixed(1)}% (${p.dspload.toFixed(1)}/270)</span>`);
  }

  // SAFE-DSP & Stack usage badges
  if (p.kernelLine) {
    const isRelaxed = /relaxed|allow_stack/i.test(p.kernelLine);
    badges.push(`<span class="report-badge ok" title="${esc(p.kernelLine)}">✓ SAFE-DSP</span>`);
    badges.push(
      isRelaxed
        ? `<span class="report-badge warn" title="Register pressure caused cl6x to spill temporaries to stack (B15). Safe to install; minor cycle overhead.">✓ Stack used</span>`
        : `<span class="report-badge ok" title="Zero stack spills — all state and temporaries fit in C674x registers.">✓ Registers only</span>`
    );
  }

  if (p.cleanroom) {
    badges.push('<span class="report-badge ok">✓ CLEAN-ROOM</span>');
  }
  if (p.envelopeOk) {
    badges.push(`<span class="report-badge ok">✓ Envelope &amp; CRC ${esc(p.crc)}</span>`);
  }

  // Compact key-value rows
  const facts = [];
  if (p.textSize) facts.push(["Code (.text)", p.textSize]);
  if (p.stripped) facts.push(["Stripped Blob", p.stripped]);
  if (p.relocs) facts.push(["Relocations", p.relocs]);
  if (p.gainSummary) facts.push(["Gain Staging", p.gainSummary]);

  const factsHtml = facts.length
    ? `<div class="report-facts mono">${facts
        .map(([k, v]) => `<div class="report-fact"><span class="muted">${esc(k)}:</span> <span>${esc(v)}</span></div>`)
        .join("")}</div>`
    : "";

  const errorsHtml = p.safetyErrors.length
    ? `<div class="test-check-card fail" style="margin-top:6px;"><div class="test-check-title"><span>Safety Gate Errors</span><span>FAIL</span></div><div class="test-check-detail mono">${p.safetyErrors.map(esc).join("<br/>")}</div></div>`
    : "";

  const paramsHtml = p.params.length
    ? `<table class="report-param-table mono">
        <thead><tr><th>#</th><th>Param</th><th>Range</th><th>Def</th><th>Slot</th></tr></thead>
        <tbody>
          ${p.params
            .map(
              (r) =>
                `<tr><td>${esc(r.idx)}</td><td>${esc(r.name)}</td><td>${esc(r.range)}</td><td>${esc(r.def)}</td><td>${esc(r.slot)}</td></tr>`
            )
            .join("")}
        </tbody>
      </table>`
    : "";

  const rawDetails = p.rawReport
    ? `<details class="code-inspect-details" style="margin-top:8px;">
        <summary>Raw REPORT.md</summary>
        <pre class="report-viewer mono" style="max-height:220px;margin-top:6px;">${esc(p.rawReport)}</pre>
      </details>`
    : "";

  return `
    ${p.title ? `<div class="report-title">${esc(p.title)}</div>` : ""}
    <div class="report-badges">${badges.join("")}</div>
    ${factsHtml}
    ${errorsHtml}
    ${paramsHtml}
    ${rawDetails}
  `;
}
