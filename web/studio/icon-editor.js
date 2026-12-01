/**
 * web/studio/icon-editor.js — 32x32 1-bit OLED icon editor with undo/redo & PNG import.
 */

export const ICON_SIZE = 32;
const ICON_SCALE = 10;

export function makeDefaultBitmap() {
  const bmp = Array.from({ length: ICON_SIZE }, () => Array(ICON_SIZE).fill(0));
  for (let i = 4; i < 28; i++) {
    bmp[4][i] = 1;
    bmp[27][i] = 1;
    bmp[i][4] = 1;
    bmp[i][27] = 1;
  }
  return bmp;
}

function cloneBitmap(src) {
  return src.map((row) => row.slice());
}

function setBitmapPixel(bitmap, x, y, val = 1) {
  if (x >= 0 && x < ICON_SIZE && y >= 0 && y < ICON_SIZE) {
    bitmap[y][x] = val ? 1 : 0;
  }
}

function drawLineOnBitmap(bitmap, x0, y0, x1, y1, val = 1) {
  let dx = Math.abs(x1 - x0);
  let dy = Math.abs(y1 - y0);
  const sx = x0 < x1 ? 1 : -1;
  const sy = y0 < y1 ? 1 : -1;
  let err = dx - dy;
  let cx = x0;
  let cy = y0;
  while (true) {
    setBitmapPixel(bitmap, cx, cy, val);
    if (cx === x1 && cy === y1) break;
    const e2 = 2 * err;
    if (e2 > -dy) { err -= dy; cx += sx; }
    if (e2 < dx) { err += dx; cy += sy; }
  }
}

function drawSquareOnBitmap(bitmap, x0, y0, x1, y1, val = 1) {
  const side = Math.max(Math.abs(x1 - x0), Math.abs(y1 - y0));
  const ex = x0 + (x1 >= x0 ? 1 : -1) * side;
  const ey = y0 + (y1 >= y0 ? 1 : -1) * side;
  const minX = Math.min(x0, ex), maxX = Math.max(x0, ex);
  const minY = Math.min(y0, ey), maxY = Math.max(y0, ey);
  for (let x = minX; x <= maxX; x++) {
    setBitmapPixel(bitmap, x, minY, val);
    setBitmapPixel(bitmap, x, maxY, val);
  }
  for (let y = minY; y <= maxY; y++) {
    setBitmapPixel(bitmap, minX, y, val);
    setBitmapPixel(bitmap, maxX, y, val);
  }
}

function drawCircleOnBitmap(bitmap, cx, cy, x1, y1, val = 1) {
  const r = Math.round(Math.hypot(x1 - cx, y1 - cy));
  if (r <= 0) { setBitmapPixel(bitmap, cx, cy, val); return; }
  let x = r, y = 0, err = 1 - x;
  while (x >= y) {
    setBitmapPixel(bitmap, cx + x, cy + y, val);
    setBitmapPixel(bitmap, cx + y, cy + x, val);
    setBitmapPixel(bitmap, cx - y, cy + x, val);
    setBitmapPixel(bitmap, cx - x, cy + y, val);
    setBitmapPixel(bitmap, cx - x, cy - y, val);
    setBitmapPixel(bitmap, cx - y, cy - x, val);
    setBitmapPixel(bitmap, cx + y, cy - x, val);
    setBitmapPixel(bitmap, cx + x, cy - y, val);
    y++;
    if (err < 0) err += 2 * y + 1;
    else { x--; err += 2 * (y - x) + 1; }
  }
}

function drawSineWaveOnBitmap(bitmap, x0, y0, x1, y1, val = 1) {
  const minX = Math.min(x0, x1), maxX = Math.max(x0, x1);
  const span = Math.max(1, maxX - minX);
  const amp = Math.max(2, Math.abs(y1 - y0));
  const cycles = Math.max(1, Math.round(span / 12));
  let prevY = null;
  for (let x = minX; x <= maxX; x++) {
    const t = (x - minX) / span;
    const y = Math.round(y0 - Math.sin(t * cycles * Math.PI * 2) * amp);
    if (prevY !== null && Math.abs(y - prevY) > 1) drawLineOnBitmap(bitmap, x - 1, prevY, x, y, val);
    else setBitmapPixel(bitmap, x, y, val);
    prevY = y;
  }
}

function drawSquareWaveOnBitmap(bitmap, x0, y0, x1, y1, val = 1) {
  const minX = Math.min(x0, x1), maxX = Math.max(x0, x1);
  const span = Math.max(1, maxX - minX);
  const amp = Math.max(2, Math.abs(y1 - y0));
  const cycles = Math.max(1, Math.round(span / 12));
  let prevY = null;
  for (let x = minX; x <= maxX; x++) {
    const t = (x - minX) / span;
    const y = ((t * cycles) % 1) < 0.5 ? y0 - amp : y0 + amp;
    if (prevY !== null && prevY !== y) drawLineOnBitmap(bitmap, x, prevY, x, y, val);
    setBitmapPixel(bitmap, x, y, val);
    prevY = y;
  }
}

function floodFillBitmap(bitmap, startX, startY) {
  if (startX < 0 || startX >= ICON_SIZE || startY < 0 || startY >= ICON_SIZE) return;
  const target = bitmap[startY][startX];
  const replacement = target ? 0 : 1;
  const queue = [[startX, startY]];
  const visited = new Set([`${startX},${startY}`]);
  while (queue.length > 0) {
    const [x, y] = queue.shift();
    bitmap[y][x] = replacement;
    for (const [nx, ny] of [[x + 1, y], [x - 1, y], [x, y + 1], [x, y - 1]]) {
      if (nx < 0 || nx >= ICON_SIZE || ny < 0 || ny >= ICON_SIZE) continue;
      const key = `${nx},${ny}`;
      if (!visited.has(key) && bitmap[ny][nx] === target) {
        visited.add(key);
        queue.push([nx, ny]);
      }
    }
  }
}

export function createIconEditor(els, { onChange = () => {} } = {}) {
  let bitmap = makeDefaultBitmap();
  const undoStack = [];
  const redoStack = [];
  let tool = "draw";
  let isDrawing = false;
  let dragStart = null;
  let dragSnapshot = null;

  function pushUndo() {
    undoStack.push(cloneBitmap(bitmap));
    if (undoStack.length > 40) undoStack.shift();
    redoStack.length = 0;
  }

  function render(src = bitmap) {
    const ctx = els.iconCanvas.getContext("2d");
    ctx.fillStyle = "#080a0f";
    ctx.fillRect(0, 0, ICON_SIZE * ICON_SCALE, ICON_SIZE * ICON_SCALE);
    for (let y = 0; y < ICON_SIZE; y++) {
      for (let x = 0; x < ICON_SIZE; x++) {
        ctx.fillStyle = src[y][x] ? "#7ee2a8" : "#111622";
        ctx.fillRect(x * ICON_SCALE, y * ICON_SCALE, ICON_SCALE - 1, ICON_SCALE - 1);
      }
    }
    if (els.iconPreviewCanvas) {
      const pctx = els.iconPreviewCanvas.getContext("2d");
      pctx.fillStyle = "#05070b";
      pctx.fillRect(0, 0, ICON_SIZE, ICON_SIZE);
      pctx.fillStyle = "#d9f5ff";
      for (let y = 0; y < ICON_SIZE; y++) {
        for (let x = 0; x < ICON_SIZE; x++) {
          if (src[y][x]) pctx.fillRect(x, y, 1, 1);
        }
      }
    }
  }

  function canvasCoords(evt) {
    const rect = els.iconCanvas.getBoundingClientRect();
    return {
      x: Math.max(0, Math.min(ICON_SIZE - 1, Math.floor(((evt.clientX - rect.left) / rect.width) * ICON_SIZE))),
      y: Math.max(0, Math.min(ICON_SIZE - 1, Math.floor(((evt.clientY - rect.top) / rect.height) * ICON_SIZE))),
    };
  }

  function applyShape(target, start, end) {
    if (tool === "square") drawSquareOnBitmap(target, start.x, start.y, end.x, end.y, 1);
    else if (tool === "circle") drawCircleOnBitmap(target, start.x, start.y, end.x, end.y, 1);
    else if (tool === "sine") drawSineWaveOnBitmap(target, start.x, start.y, end.x, end.y, 1);
    else if (tool === "sqwave") drawSquareWaveOnBitmap(target, start.x, start.y, end.x, end.y, 1);
  }

  const toolButtons = [
    els.iconDrawBtn, els.iconEraseBtn, els.iconFillBtn,
    els.iconSquareBtn, els.iconCircleBtn, els.iconSineBtn, els.iconSqWaveBtn,
  ];
  function setTool(next) {
    tool = next;
    for (const btn of toolButtons) {
      if (btn) btn.classList.toggle("active", btn.dataset.tool === next);
    }
  }

  els.iconCanvas.addEventListener("mousedown", (e) => {
    const pt = canvasCoords(e);
    pushUndo();
    if (tool === "fill") {
      floodFillBitmap(bitmap, pt.x, pt.y);
      render();
      onChange();
      return;
    }
    isDrawing = true;
    dragStart = pt;
    if (tool === "draw" || tool === "erase") {
      setBitmapPixel(bitmap, pt.x, pt.y, tool === "draw" ? 1 : 0);
      render();
    } else {
      dragSnapshot = cloneBitmap(bitmap);
      const preview = cloneBitmap(dragSnapshot);
      applyShape(preview, dragStart, pt);
      render(preview);
    }
  });

  window.addEventListener("mouseup", (e) => {
    if (!isDrawing) return;
    if (dragSnapshot && dragStart) {
      applyShape(bitmap, dragStart, canvasCoords(e));
      render();
    }
    isDrawing = false;
    dragStart = null;
    dragSnapshot = null;
    onChange();
  });

  els.iconCanvas.addEventListener("mousemove", (e) => {
    if (!isDrawing) return;
    const pt = canvasCoords(e);
    if (tool === "draw" || tool === "erase") {
      setBitmapPixel(bitmap, pt.x, pt.y, tool === "draw" ? 1 : 0);
      render();
    } else if (dragSnapshot && dragStart) {
      const preview = cloneBitmap(dragSnapshot);
      applyShape(preview, dragStart, pt);
      render(preview);
    }
  });

  toolButtons.forEach((btn) => btn?.addEventListener("click", () => setTool(btn.dataset.tool)));

  els.iconUndoBtn?.addEventListener("click", () => {
    if (undoStack.length === 0) return;
    redoStack.push(cloneBitmap(bitmap));
    bitmap = undoStack.pop();
    render();
    onChange();
  });

  els.iconRedoBtn?.addEventListener("click", () => {
    if (redoStack.length === 0) return;
    undoStack.push(cloneBitmap(bitmap));
    bitmap = redoStack.pop();
    render();
    onChange();
  });

  els.iconInvertBtn?.addEventListener("click", () => {
    pushUndo();
    for (let y = 0; y < ICON_SIZE; y++) {
      for (let x = 0; x < ICON_SIZE; x++) bitmap[y][x] = bitmap[y][x] ? 0 : 1;
    }
    render();
    onChange();
  });

  els.iconClearBtn?.addEventListener("click", () => {
    pushUndo();
    for (let y = 0; y < ICON_SIZE; y++) bitmap[y].fill(0);
    render();
    onChange();
  });

  els.iconImportInput?.addEventListener("change", (e) => {
    const file = e.target.files?.[0];
    if (!file) return;
    const img = new Image();
    img.onload = () => {
      pushUndo();
      const tmp = document.createElement("canvas");
      tmp.width = ICON_SIZE;
      tmp.height = ICON_SIZE;
      const tctx = tmp.getContext("2d");
      tctx.fillStyle = "#000";
      tctx.fillRect(0, 0, ICON_SIZE, ICON_SIZE);
      tctx.drawImage(img, 0, 0, ICON_SIZE, ICON_SIZE);
      const data = tctx.getImageData(0, 0, ICON_SIZE, ICON_SIZE).data;
      for (let y = 0; y < ICON_SIZE; y++) {
        for (let x = 0; x < ICON_SIZE; x++) {
          const idx = (y * ICON_SIZE + x) * 4;
          const lum = 0.299 * data[idx] + 0.587 * data[idx + 1] + 0.114 * data[idx + 2];
          const alpha = data[idx + 3] / 255;
          bitmap[y][x] = lum * alpha >= 110 ? 1 : 0;
        }
      }
      render();
      onChange();
      URL.revokeObjectURL(img.src);
    };
    img.src = URL.createObjectURL(file);
    e.target.value = "";
  });

  render();

  return {
    getBitmap: () => bitmap,
    setBitmap(next) {
      if (Array.isArray(next) && next.length === ICON_SIZE) {
        bitmap = cloneBitmap(next);
        render();
      }
    },
    render,
  };
}
