// ============================================================================
// SpiralOS 1.10.2 — Real-Vanta Inline Formatting Context (IFC) Layout Reference
// (tests/vanta-layout-ref-ifc.js) · Studio: ConsciousNode SoftWorks · MIT
//
// Built directly on real Vanta's own `parseHTML`, `resolveDocumentStyles`, and
// `layoutIFC` (loaded headlessly from unmodified vanta/index.html).
// Shares ZERO code with os/apps/app_browser.sp.
//
// Documented Font-Metric Mapping (SPEC-1.9 §6):
//   - Character advance: 8 px per character (`ctx.measureText(t) => t.length * 8`)
//   - Line height: explicit computed `line-height` if set (> 0), otherwise
//     16 px when `font-size >= 16` (8x16 bitmap font) or 10 px when
//     `font-size < 16` (8x8 bitmap font).
// ============================================================================
"use strict";

const fs = require("fs");
const vm = require("vm");

function loadVantaIfcOracle(vantaHtmlPath) {
  const html = fs.readFileSync(vantaHtmlPath, "utf8");
  const scripts = [...html.matchAll(/<script[^>]*>([\s\S]*?)<\/script>/gi)].map(m => m[1]);
  let mainScript = scripts.reduce((a, b) => (b.length > a.length ? b : a), "");
  // Expose Vanta's own layoutIFC alongside _internals in-memory (vanta/index.html is untouched)
  if (!mainScript.includes("resolveDocumentStyles, layoutIFC,")) {
    mainScript = mainScript.replace("resolveDocumentStyles,", "resolveDocumentStyles, layoutIFC,");
  }
  const sandbox = {
    console, Math, Date, Number, String, Array, Object, Set, Map, RegExp, Error, JSON,
    parseInt, parseFloat, isNaN, isFinite, Uint8Array, Int32Array, Float32Array
  };
  sandbox.globalThis = sandbox;
  vm.runInNewContext(mainScript, sandbox);
  if (!sandbox.vanta || !sandbox.vanta._internals || typeof sandbox.vanta._internals.layoutIFC !== "function") {
    throw new Error("vanta/index.html did not export _internals.layoutIFC");
  }
  return sandbox.vanta._internals;
}

function bitmapLineHeight(mappedStyle) {
  if (mappedStyle && mappedStyle.lineHeight > 0) return mappedStyle.lineHeight;
  const fs = (mappedStyle && mappedStyle.fontSize) ? mappedStyle.fontSize : 16;
  return fs >= 16 ? 16 : 10;
}

// Compute BFC + real Vanta IFC layout with SpiralOS 8px bitmap font metrics.
// `vanta`: object returned by loadVantaIfcOracle()
// `rootNode`: Vanta DOM node (typically <body>)
// `styleMap`: Map<VantaNode, mappedStyle> (from mapVantaStyle, same schema as vanta-layout-ref.js)
function computeIfcLayoutRef(vanta, rootNode, styleMap, viewportWidth = 224) {
  const boxes = [];
  const lines = []; // Canonical line boxes: { y, h, x, w, text }
  const bitmapCtx = {
    font: "",
    measureText(text) {
      return { width: (text ? text.length : 0) * 8 };
    }
  };

  const isInlineLike = (node) => {
    if (!node) return false;
    if (node.type === "text" || node.nodeType === 3) return true;
    if (node.type === "element" || node.nodeType === 1) {
      const tag = (node.tagName || "").toLowerCase();
      if (tag === "br") return true;
      if (tag === "img") return false;
      const st = styleMap.get(node);
      if (st && st.display === "none") return false;
      return !st || st.display === "inline";
    }
    return false;
  };

  // Run real Vanta layoutIFC on a contiguous run of inline children inside a block container
  const runVantaIfcRun = (parentNode, inlineSlice, cx, cy, cw) => {
    if (!inlineSlice.length) return cy;
    const pst = styleMap.get(parentNode) || {};
    const pLh = bitmapLineHeight(pst);
    const vantaBox = {
      domNode: parentNode,
      style: parentNode.style || { _numeric: { fontSize: pst.fontSize || 16, lineHeight: pLh }, "text-align": pst.textAlign || "left" },
      contentX: cx,
      contentY: cy,
      contentWidth: cw,
      children: [],
      lineBoxes: []
    };
    vanta.layoutIFC(vantaBox, inlineSlice, cw, cy, 4000, bitmapCtx);
    let y = cy;
    for (const lb of vantaBox.lineBoxes) {
      // Compute bitmap line height from the max font-size/line-height of items on this line
      let lh = pLh;
      for (const it of (lb.items || [])) {
        if (it.domNode) {
          const ist = styleMap.get(it.domNode) || (it.domNode.parent ? styleMap.get(it.domNode.parent) : null);
          const ilh = bitmapLineHeight(ist || pst);
          if (ilh > lh) lh = ilh;
        }
      }
      const text = (lb.items || []).map(it => it.text || "").join("");
      if (text.length > 0) {
        const w = text.length * 8;
        let lx = cx;
        if (pst.textAlign === "center" && w < cw) lx = cx + Math.trunc((cw - w) / 2);
        else if (pst.textAlign === "right" && w < cw) lx = cx + (cw - w);
        lines.push({ y, h: lh, x: lx, w, text });
        boxes.push({ kind: "line", x: lx, y, w, h: lh, text });
      }
      y += lh;
    }
    return y;
  };

  const walkBlock = (node, cx, cy, cw, liNum) => {
    if (!node) return cy;
    const isElem = (node.type === "element" || node.nodeType === 1);
    if (!isElem) return cy;
    const st = styleMap.get(node) || {};
    const disp = st.display || "block";
    if (disp === "none") return cy;
    const tag = (node.tagName || "").toLowerCase();
    const lh = bitmapLineHeight(st);

    if (tag === "img") {
      const iw = st.width > 0 ? st.width : 48;
      const ih = st.height > 0 ? st.height : 24;
      boxes.push({ kind: "img", x: cx, y: cy, w: iw, h: ih });
      return cy + ih + 2;
    }

    const mt = st.mt || 0, mr = st.mr || 0, mb = st.mb || 0, ml = st.ml || 0;
    const pt = st.pt || 0, pr = st.pr || 0, pb = st.pb || 0, pl = st.pl || 0;
    const bw = st.bw || 0;
    const bx = cx + ml, by = cy + mt;
    let boxW = cw - ml - mr;
    if (st.width > 0 && st.width < boxW) boxW = st.width;
    if (st.maxWidth > 0 && st.maxWidth < boxW) boxW = st.maxWidth;
    if (boxW < 16) boxW = 16;

    const rec = { kind: "box", tag, x: bx, y: by, w: boxW, h: 0 };
    boxes.push(rec);
    let iy = by + bw + pt;
    let ix = bx + bw + pl;
    let iw = Math.max(8, boxW - 2 * bw - pl - pr);

    if (disp === "list-item" && st.listStyleType !== "none") {
      const mk = st.listStyleType === "decimal" ? String(liNum) : "*";
      boxes.push({ kind: "line", x: bx, y: iy, w: 12, h: lh, text: mk, isMarker: true });
      ix += 12; iw -= 12;
    }

    let idx = 1;
    let inlineRun = [];
    const flushInline = () => {
      if (inlineRun.length > 0) {
        iy = runVantaIfcRun(node, inlineRun, ix, iy, iw);
        inlineRun = [];
      }
    };

    for (const ch of (node.children || [])) {
      if (ch.type === "comment" || ch.nodeType === 8) continue;
      if (ch.type === "element" || ch.nodeType === 1) {
        const cst = styleMap.get(ch) || {};
        if (cst.display === "none") continue;
      }
      if (isInlineLike(ch)) {
        inlineRun.push(ch);
      } else {
        flushInline();
        iy = walkBlock(ch, ix, iy, iw, idx);
        const cst = styleMap.get(ch) || {};
        if (cst.display === "list-item") idx++;
      }
    }
    flushInline();

    let bh = (iy + pb + bw) - by;
    if (st.height > bh) bh = st.height;
    if (tag === "hr" && bh < 2) bh = 2;
    rec.h = bh;
    return by + bh + mb;
  };

  const docH = walkBlock(rootNode, 4, 4, viewportWidth - 8, 1);
  return { boxes, lines, docH };
}

// Reconstruct canonical line boxes from guest layout fragments (kind===1 text boxes).
// Adjacent fragments on the same `y` are merged with exact pixel-gap spacing:
// a gap of `g` pixels represents `Math.round(g / 8)` spaces (0 for adjacent inlines).
function reconstructGuestLines(guestBoxes) {
  const textBoxes = guestBoxes.filter(b => b.kind === 1 && !(b.w === 12 && (b.text === "*" || /^\d+$/.test(b.text))));
  const byY = new Map();
  for (const b of textBoxes) {
    if (!byY.has(b.y)) byY.set(b.y, []);
    byY.get(b.y).push(b);
  }
  const ys = [...byY.keys()].sort((a, b) => a - b);
  const lines = [];
  for (const y of ys) {
    const row = byY.get(y).sort((a, b) => a.x - b.x);
    let text = "";
    let prevEnd = row[0].x;
    let maxH = 0;
    for (const frag of row) {
      const gap = frag.x - prevEnd;
      if (gap >= 4) text += " ".repeat(Math.max(1, Math.round(gap / 8)));
      text += frag.text;
      prevEnd = frag.x + frag.w;
      if (frag.h > maxH) maxH = frag.h;
    }
    lines.push({
      y,
      h: maxH,
      x: row[0].x,
      w: prevEnd - row[0].x,
      text: text.trimEnd()
    });
  }
  return lines;
}

module.exports = { loadVantaIfcOracle, computeIfcLayoutRef, reconstructGuestLines, bitmapLineHeight };
