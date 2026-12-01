/**
 * web/studio/highlighter.js — Zero-dependency single-pass syntax highlighters
 * for Faust DSP, C99/C674x kernels, and JSON manifests.
 */

function escHtml(s) {
  return s
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;");
}

const FAUST_KW = new Set([
  "import", "declare", "process", "with", "letrec", "where",
  "par", "seq", "sum", "prod", "environment", "library", "component",
  "case", "route", "waveform", "soundfile", "ffunction", "fvariable", "fconstant",
]);

const FAUST_UI = new Set([
  "hslider", "vslider", "nentry", "checkbox", "button",
  "hgroup", "vgroup", "tgroup", "hbargraph", "vbargraph",
]);

const FAUST_TOKEN_RE =
  /(\/\*[\s\S]*?\*\/|\/\/[^\n]*)|("(?:\\.|[^"\\])*")|\b([a-z]{2})\.([A-Za-z_][A-Za-z0-9_]*)\b|\b(0x[0-9a-fA-F]+|\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)\b|\b([A-Za-z_][A-Za-z0-9_]*)\b|(<:|:>|~)/g;

export function highlightFaust(code) {
  let out = "";
  let last = 0;
  FAUST_TOKEN_RE.lastIndex = 0;
  let m;
  while ((m = FAUST_TOKEN_RE.exec(code)) !== null) {
    if (m.index > last) out += escHtml(code.slice(last, m.index));
    if (m[1]) {
      out += `<span class="hl-cmt">${escHtml(m[1])}</span>`;
    } else if (m[2]) {
      out += `<span class="hl-str">${escHtml(m[2])}</span>`;
    } else if (m[3] && m[4]) {
      out += `<span class="hl-ns">${escHtml(m[3])}</span>.<span class="hl-fn">${escHtml(m[4])}</span>`;
    } else if (m[5]) {
      out += `<span class="hl-num">${escHtml(m[5])}</span>`;
    } else if (m[6]) {
      const id = m[6];
      if (FAUST_KW.has(id)) out += `<span class="hl-kw">${escHtml(id)}</span>`;
      else if (FAUST_UI.has(id)) out += `<span class="hl-ui">${escHtml(id)}</span>`;
      else out += escHtml(id);
    } else if (m[7]) {
      out += `<span class="hl-op">${escHtml(m[7])}</span>`;
    }
    last = FAUST_TOKEN_RE.lastIndex;
  }
  if (last < code.length) out += escHtml(code.slice(last));
  // Ensure trailing newline renders so overlay height matches textarea
  if (code.endsWith("\n")) out += " ";
  return out;
}

const C_KW = new Set([
  "void", "float", "double", "int", "char", "short", "long", "unsigned", "signed",
  "const", "static", "inline", "restrict", "extern", "volatile", "typedef", "struct",
  "enum", "union", "for", "while", "do", "if", "else", "switch", "case", "default",
  "break", "continue", "return", "sizeof",
]);

const C_TYPES = new Set([
  "uint8_t", "uint16_t", "uint32_t", "uint64_t",
  "int8_t", "int16_t", "int32_t", "int64_t",
  "size_t", "uintptr_t", "FAUSTFLOAT", "faust_zd2_state_t",
]);

const C_TOKEN_RE =
  /(\/\*[\s\S]*?\*\/|\/\/[^\n]*)|(^[ \t]*#[A-Za-z_][A-Za-z0-9_]*[^\n]*)|("(?:\\.|[^"\\])*")|\b(0x[0-9a-fA-F]+[uUlL]*|\d+(?:\.\d+)?(?:[eE][+-]?\d+)?[fFuUlL]*)\b|\b([A-Za-z_][A-Za-z0-9_]*)\b/gm;

export function highlightC(code) {
  let out = "";
  let last = 0;
  C_TOKEN_RE.lastIndex = 0;
  let m;
  while ((m = C_TOKEN_RE.exec(code)) !== null) {
    if (m.index > last) out += escHtml(code.slice(last, m.index));
    if (m[1]) {
      out += `<span class="hl-cmt">${escHtml(m[1])}</span>`;
    } else if (m[2]) {
      out += `<span class="hl-pp">${escHtml(m[2])}</span>`;
    } else if (m[3]) {
      out += `<span class="hl-str">${escHtml(m[3])}</span>`;
    } else if (m[4]) {
      out += `<span class="hl-num">${escHtml(m[4])}</span>`;
    } else if (m[5]) {
      const id = m[5];
      if (C_KW.has(id)) out += `<span class="hl-kw">${escHtml(id)}</span>`;
      else if (C_TYPES.has(id)) out += `<span class="hl-type">${escHtml(id)}</span>`;
      else if (id.startsWith("SH_") || id.startsWith("Fx_SFX_")) out += `<span class="hl-macro">${escHtml(id)}</span>`;
      else if (id.startsWith("sh_") || id.startsWith("faust")) out += `<span class="hl-fn">${escHtml(id)}</span>`;
      else out += escHtml(id);
    }
    last = C_TOKEN_RE.lastIndex;
  }
  if (last < code.length) out += escHtml(code.slice(last));
  return out;
}

const JSON_TOKEN_RE =
  /("(?:\\.|[^"\\])*")(\s*:)?|\b(true|false|null)\b|(-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)/g;

export function highlightJson(code) {
  let out = "";
  let last = 0;
  JSON_TOKEN_RE.lastIndex = 0;
  let m;
  while ((m = JSON_TOKEN_RE.exec(code)) !== null) {
    if (m.index > last) out += escHtml(code.slice(last, m.index));
    if (m[1]) {
      if (m[2]) {
        out += `<span class="hl-key">${escHtml(m[1])}</span>${escHtml(m[2])}`;
      } else {
        out += `<span class="hl-str">${escHtml(m[1])}</span>`;
      }
    } else if (m[3]) {
      out += `<span class="hl-kw">${escHtml(m[3])}</span>`;
    } else if (m[4]) {
      out += `<span class="hl-num">${escHtml(m[4])}</span>`;
    }
    last = JSON_TOKEN_RE.lastIndex;
  }
  if (last < code.length) out += escHtml(code.slice(last));
  return out;
}

const ASM_TOKEN_RE =
  /(;[^\n]*)|(^[0-9a-fA-F]{8}\s+[0-9a-fA-F]{4,8}\b)|(^[A-Za-z0-9_.$]+:)|(\|\|\^?)|(\[\s*!?[AB]\d+\s*\])|(\.[LSMD][12][XT]?)|\b(CALLP|SPLOOPD?|SPKERNELR?|BNOP|NOP)\b|\b(B15|SP)\b|\b([AB](?:[0-9]|[12][0-9]|3[01])|ILC|RLC|DP|FP)\b|\b(0x[0-9a-fA-F]+|-?\d+)\b/gm;

export function highlightC674xAsm(code) {
  let out = "";
  let last = 0;
  ASM_TOKEN_RE.lastIndex = 0;
  let m;
  while ((m = ASM_TOKEN_RE.exec(code)) !== null) {
    if (m.index > last) out += escHtml(code.slice(last, m.index));
    if (m[1]) {
      out += `<span class="hl-cmt">${escHtml(m[1])}</span>`;
    } else if (m[2]) {
      out += `<span class="hl-cmt">${escHtml(m[2])}</span>`;
    } else if (m[3]) {
      out += `<span class="hl-fn">${escHtml(m[3])}</span>`;
    } else if (m[4]) {
      out += `<span class="hl-op">${escHtml(m[4])}</span>`;
    } else if (m[5]) {
      out += `<span class="hl-ui">${escHtml(m[5])}</span>`;
    } else if (m[6]) {
      out += `<span class="hl-ns">${escHtml(m[6])}</span>`;
    } else if (m[7]) {
      const cls = m[7] === "CALLP" ? "hl-macro" : "hl-kw";
      out += `<span class="${cls}">${escHtml(m[7])}</span>`;
    } else if (m[8]) {
      out += `<span class="hl-macro">${escHtml(m[8])}</span>`;
    } else if (m[9]) {
      out += `<span class="hl-type">${escHtml(m[9])}</span>`;
    } else if (m[10]) {
      out += `<span class="hl-num">${escHtml(m[10])}</span>`;
    }
    last = ASM_TOKEN_RE.lastIndex;
  }
  if (last < code.length) out += escHtml(code.slice(last));
  return out;
}
