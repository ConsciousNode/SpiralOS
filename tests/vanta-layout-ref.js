// ============================================================================
// SpiralOS 1.9 — Independent Vanta Layout Reference & Headless Vanta Harness
// (tests/vanta-layout-ref.js) · Studio: ConsciousNode SoftWorks · Licence: MIT
//
// Loads unmodified vanta/index.html headlessly via globalScope.vanta._internals.
// Independent normal-flow layout reference from SPEC-1.9 §6 rules and SpiralOS
// bitmap font metrics (font-size < 16 -> 8x8 cw=8 lh=10; >= 16 -> 8x16 lh=16).
// Shares zero code with os/apps/app_browser.sp.
// ============================================================================
"use strict";

const fs = require("fs");
const vm = require("vm");

function loadVantaOracle(vantaHtmlPath) {
  const html = fs.readFileSync(vantaHtmlPath, "utf8");
  const scripts = [...html.matchAll(/<script[^>]*>([\s\S]*?)<\/script>/gi)].map(m => m[1]);
  const mainScript = scripts.reduce((a, b) => (b.length > a.length ? b : a), "");
  // Omit `document` so vanta/index.html skips initWorkbenchUI() and exports globalScope.vanta cleanly
  const sandbox = {
    console, Math, Date, Number, String, Array, Object, Set, Map, RegExp, Error, JSON,
    parseInt, parseFloat, isNaN, isFinite, Uint8Array, Int32Array, Float32Array
  };
  sandbox.globalThis = sandbox;
  vm.runInNewContext(mainScript, sandbox);
  if (!sandbox.vanta || !sandbox.vanta._internals) {
    throw new Error("vanta/index.html did not export globalScope.vanta._internals");
  }
  return sandbox.vanta._internals;
}

function serializeDomCanonical(node) {
  if (!node) return "";
  if (node.type === "document" || node.nodeType === 9) {
    return (node.children || []).map(serializeDomCanonical).join("");
  }
  if (node.type === "text" || node.nodeType === 3) {
    const t = (node.data || "").replace(/\s+/g, " ");
    return t.trim() ? `#text(${t.trim()})` : "";
  }
  if (node.type === "element" || node.nodeType === 1) {
    const tag = (node.tagName || "").toLowerCase();
    const kids = (node.children || []).map(serializeDomCanonical).filter(Boolean).join("");
    return `<${tag}>${kids}</${tag}>`;
  }
  return "";
}

function computeBitmapLayoutRef(rootNode, styleMap, viewportWidth = 224) {
  const boxes = [];
  const walk = (node, cx, cy, cw, liNum) => {
    if (!node) return cy;
    const st = styleMap.get(node) || {};
    const isText = (node.type === "text" || node.nodeType === 3);
    const isElem = (node.type === "element" || node.nodeType === 1);
    if (!isText && !isElem) return cy;
    const disp = st.display || (isText ? "inline" : "block");
    if (isElem && disp === "none") return cy;
    const fsize = st.fontSize || 12;
    const lh = st.lineHeight || (fsize >= 16 ? 16 : 10);

    if (isText) {
      const text = node.data || "";
      const isPre = st.whiteSpace === "pre";
      const maxCols = Math.max(1, Math.floor(cw / 8));
      let pos = 0, y = cy;
      while (pos < text.length) {
        if (!isPre) { while (pos < text.length && /\s/.test(text[pos])) pos++; }
        if (pos >= text.length) break;
        const start = pos;
        let lastSp = -1, col = 0;
        while (pos < text.length && col < maxCols) {
          if (text[pos] === "\n" && isPre) break;
          if (/\s/.test(text[pos])) lastSp = pos;
          pos++; col++;
        }
        let end = pos;
        if (pos < text.length && !isPre && text[pos] !== "\n" && lastSp > start) {
          end = lastSp; pos = lastSp + 1;
        } else if (pos < text.length && text[pos] === "\n") {
          pos++;
        }
        const len = end - start;
        if (len > 0) {
          let lx = cx;
          if (st.textAlign === "center" && len * 8 < cw) lx = cx + Math.trunc((cw - len * 8) / 2);
          else if (st.textAlign === "right" && len * 8 < cw) lx = cx + (cw - len * 8);
          boxes.push({ kind: "line", x: lx, y, w: len * 8, h: lh, text: text.slice(start, end) });
          y += lh;
        }
      }
      return y;
    }

    const tag = (node.tagName || "").toLowerCase();
    if (tag === "br") return cy + lh;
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
      boxes.push({ kind: "line", x: bx, y: iy, w: 12, h: lh, text: st.listStyleType === "decimal" ? String(liNum) : "*" });
      ix += 12; iw -= 12;
    }
    let idx = 1;
    for (const ch of (node.children || [])) {
      iy = walk(ch, ix, iy, iw, idx);
      const cst = styleMap.get(ch) || {};
      if (cst.display === "list-item") idx++;
    }
    let bh = (iy + pb + bw) - by;
    if (st.height > bh) bh = st.height;
    if (tag === "hr" && bh < 2) bh = 2;
    rec.h = bh;
    return by + bh + mb;
  };
  const docH = walk(rootNode, 4, 4, viewportWidth - 8, 1);
  return { boxes, docH };
}

module.exports = { loadVantaOracle, serializeDomCanonical, computeBitmapLayoutRef };
