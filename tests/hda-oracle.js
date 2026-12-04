// ============================================================================
// SpiralOS 1.9 — Independent HDA 1.0a Codec Generator, Path Oracle & Dump Rebuilder
// (tests/hda-oracle.js) · Studio: ConsciousNode SoftWorks · Licence: MIT
//
// Written independently from the Intel High Definition Audio Specification 1.0a
// and SPEC-1.9 §4 rules. Shares zero code with os/apps/app_hda.sp.
// ============================================================================
"use strict";

function seededRng(seed) {
  let s = (seed >>> 0) || 0xCAFEBABE;
  return () => {
    s = (Math.imul(s, 1664525) + 1013904223) >>> 0;
    return s;
  };
}

function encodeConnectionWords(nidList, useLongForm, useRanges) {
  const tokens = [];
  let i = 0;
  while (i < nidList.length) {
    const start = nidList[i];
    if (useRanges && i + 2 < nidList.length && nidList[i + 1] === start + 1 && nidList[i + 2] === start + 2) {
      let endIdx = i + 2;
      while (endIdx + 1 < nidList.length && nidList[endIdx + 1] === nidList[endIdx] + 1) endIdx++;
      tokens.push({ val: start, range: false });
      tokens.push({ val: nidList[endIdx], range: true });
      i = endIdx + 1;
    } else {
      tokens.push({ val: start, range: false });
      i++;
    }
  }
  const words = [];
  if (useLongForm) {
    for (let k = 0; k < tokens.length; k += 2) {
      const lo = (tokens[k].val & 0x7FFF) | (tokens[k].range ? 0x8000 : 0);
      const hi = (k + 1 < tokens.length) ? ((tokens[k + 1].val & 0x7FFF) | (tokens[k + 1].range ? 0x8000 : 0)) : 0;
      words.push(((hi << 16) | lo) >>> 0);
    }
  } else {
    for (let k = 0; k < tokens.length; k += 4) {
      let w = 0;
      for (let b = 0; b < 4 && k + b < tokens.length; b++) {
        const entry = (tokens[k + b].val & 0x7F) | (tokens[k + b].range ? 0x80 : 0);
        w |= (entry << (b * 8));
      }
      words.push(w >>> 0);
    }
  }
  const clen = (useLongForm ? 0x80 : 0) | (tokens.length & 0x7F);
  return { clen, connWords: words };
}

function expandConnectionWords(clen, connWords) {
  const isLong = ((clen >>> 7) & 1) !== 0;
  const count = clen & 0x7F;
  const step = isLong ? 2 : 4;
  const result = [];
  let prev = 0;
  for (let off = 0; off < count; off += step) {
    const w = connWords[isLong ? (off >>> 1) : (off >>> 2)] || 0;
    for (let k = 0; k < step && off + k < count; k++) {
      const raw = isLong ? ((w >>> (k * 16)) & 0xFFFF) : ((w >>> (k * 8)) & 0xFF);
      const isRange = isLong ? (((raw >>> 15) & 1) !== 0) : (((raw >>> 7) & 1) !== 0);
      const tgt = isLong ? (raw & 0x7FFF) : (raw & 0x7F);
      if (isRange) {
        if (prev > 0 && tgt >= prev) {
          for (let n = prev + 1; n <= tgt; n++) result.push(n);
        }
      } else if (tgt !== 0) {
        result.push(tgt);
      }
      prev = tgt;
    }
  }
  return result.slice(0, 16);
}

function generateCodecGraph(seed) {
  const next = seededRng(seed);
  const wStart = 2;
  const numDacs = 1 + (next() % 2);
  const numMixers = 1 + (next() % 3);
  const numSelectors = 1 + (next() % 3);
  const numPins = 2 + (next() % 4);
  const total = numDacs + numMixers + numSelectors + numPins;

  const widgets = [];
  const widgetMap = new Map();
  let curNid = wStart;
  const dacNids = [];
  const mixNids = [];
  const selNids = [];

  for (let i = 0; i < numDacs; i++) {
    const nid = curNid++;
    dacNids.push(nid);
    const w = {
      nid,
      cap: 0x0000041D, // DAC + outamp + power
      pcm: 0x00020060,
      fmt: 0x00000001,
      pincap: 0,
      inamp: 0,
      outamp: 0x80033F1F,
      pindef: 0,
      clen: 0,
      connWords: []
    };
    widgets.push(w); widgetMap.set(nid, w);
  }

  for (let i = 0; i < numMixers; i++) {
    const nid = curNid++;
    mixNids.push(nid);
    const pool = [...dacNids, ...mixNids.slice(0, i)];
    const conns = [];
    const want = 1 + (next() % Math.min(3, pool.length));
    for (let k = 0; k < want; k++) {
      const cand = pool[next() % pool.length];
      if (!conns.includes(cand)) conns.push(cand);
    }
    // Occasionally add a cycle back to another mixer
    if (i > 0 && (next() % 4) === 0 && !conns.includes(nid)) conns.push(nid);
    const enc = encodeConnectionWords(conns, (next() & 1) === 1, (next() % 3) === 0);
    const w = {
      nid,
      cap: 0x00200507, // Mixer + inamp + outamp + connlist + power
      pcm: 0, fmt: 0, pincap: 0,
      inamp: 0x80031F0F, outamp: 0x80033F1F, pindef: 0,
      clen: enc.clen, connWords: enc.connWords
    };
    widgets.push(w); widgetMap.set(nid, w);
  }

  for (let i = 0; i < numSelectors; i++) {
    const nid = curNid++;
    selNids.push(nid);
    const pool = [...dacNids, ...mixNids, ...selNids.slice(0, i)];
    const conns = [];
    // Sometimes generate a contiguous run of >=3 nodes so ranges are exercised
    if ((next() % 3) === 0 && pool.length >= 3) {
      conns.push(wStart, wStart + 1, wStart + 2);
    } else {
      const want = 1 + (next() % Math.min(4, pool.length));
      for (let k = 0; k < want; k++) {
        const cand = pool[next() % pool.length];
        if (!conns.includes(cand)) conns.push(cand);
      }
    }
    const enc = encodeConnectionWords(conns, (next() & 1) === 1, true);
    const w = {
      nid,
      cap: 0x00300507, // Selector + inamp + outamp + connlist + power
      pcm: 0, fmt: 0, pincap: 0,
      inamp: 0x80031F0F, outamp: 0x80033F1F, pindef: 0,
      clen: enc.clen, connWords: enc.connWords
    };
    widgets.push(w); widgetMap.set(nid, w);
  }

  const upstream = [...mixNids, ...selNids, ...dacNids];
  const makeUnusable = (seed % 19) === 0; // ~5% graphs have no usable output path!
  for (let i = 0; i < numPins; i++) {
    const nid = curNid++;
    const devChoices = [0, 1, 2, 10]; // LineOut, Speaker, HP, Mic
    const dev = makeUnusable ? 10 : devChoices[next() % devChoices.length];
    const portConn = makeUnusable ? 1 : ((next() % 5 === 0) ? 1 : (dev === 1 ? 2 : 0));
    const hasOut = dev !== 10;
    const hasEapd = (dev === 1 && (next() & 1) === 1);
    const hasPres = (dev === 2 && (next() & 1) === 1);
    const pincap = (hasOut ? 0x10 : 0x20) | (hasEapd ? 0x10000 : 0) | (hasPres ? 0x0C : 0);
    const pindef = ((portConn << 30) | (dev << 20) | 0x00010010) >>> 0;
    const conns = [];
    if (!makeUnusable && hasOut) {
      const want = 1 + (next() % Math.min(2, upstream.length));
      for (let k = 0; k < want; k++) {
        const cand = upstream[next() % upstream.length];
        if (!conns.includes(cand)) conns.push(cand);
      }
    }
    const enc = encodeConnectionWords(conns, (next() & 1) === 1, false);
    const w = {
      nid,
      cap: 0x00400515, // Pin + outamp + connlist + power
      pcm: 0, fmt: 0, pincap, inamp: 0, outamp: 0x80033F1F, pindef,
      clen: enc.clen, connWords: enc.connWords,
      sense: 0
    };
    widgets.push(w); widgetMap.set(nid, w);
  }

  return {
    cad: 0,
    vid: (0x10EC0000 | (seed & 0xFFFF)) >>> 0,
    rev: 0x00100001,
    afgNid: 1,
    wStart,
    fgCap: 0x00010001,
    fgPcm: 0x00020060,
    fgFmt: 0x00000001,
    widgets,
    widgetMap
  };
}

function solveCodecOracle(graph) {
  const rankPin = (pindef) => {
    const conn = (pindef >>> 30) & 3;
    if (conn === 1) return 99;
    const dev = (pindef >>> 20) & 15;
    if (dev === 1) return 0; // Speaker
    if (dev === 2) return 1; // HP
    if (dev === 0) return 2; // Line Out
    return 3;
  };

  const shortestPath = (pinNid) => {
    const visited = new Set([pinNid]);
    const parent = new Map();
    const queue = [pinNid];
    let hitDac = 0;
    while (queue.length > 0 && !hitDac) {
      const cur = queue.shift();
      const rec = graph.widgetMap.get(cur);
      if (!rec) continue;
      const conns = expandConnectionWords(rec.clen, rec.connWords);
      for (const nxt of conns) {
        if (visited.has(nxt)) continue;
        const nrec = graph.widgetMap.get(nxt);
        if (!nrec) continue;
        const wt = (nrec.cap >>> 20) & 15;
        if (wt !== 0 && wt !== 2 && wt !== 3) continue;
        visited.add(nxt);
        parent.set(nxt, cur);
        if (wt === 0) { hitDac = nxt; break; }
        queue.push(nxt);
      }
    }
    if (!hitDac) return null;
    const path = [];
    let node = hitDac;
    while (node !== undefined) {
      path.push(node);
      if (node === pinNid) break;
      node = parent.get(node);
    }
    return path;
  };

  let best = null;
  for (const w of graph.widgets) {
    const wt = (w.cap >>> 20) & 15;
    if (wt !== 4) continue;
    if ((w.pincap & 0x10) === 0) continue;
    const pri = rankPin(w.pindef);
    if (pri >= 99) continue;
    const path = shortestPath(w.nid);
    if (!path) continue;
    if (!best || pri < best.pri || (pri === best.pri && w.nid < best.pinNid)) {
      best = { pri, pinNid: w.nid, dacNid: path[0], path, eapdExpected: (w.pincap & 0x10000) !== 0 };
    }
  }
  return best;
}

function rebuildCodecFromDump(dumpText) {
  const lines = dumpText.split(/\r?\n/).map(l => l.trim()).filter(l => l && !l.startsWith("#"));
  const graph = { cad: 0, vid: 0, rev: 0, afgNid: 1, wStart: 2, fgCap: 0, fgPcm: 0, fgFmt: 0, widgets: [], widgetMap: new Map() };
  const parseKv = (line) => {
    const kv = {};
    for (const tok of line.split(/\s+/)) {
      const eq = tok.indexOf("=");
      if (eq > 0) kv[tok.slice(0, eq)] = tok.slice(eq + 1);
    }
    return kv;
  };
  for (const ln of lines) {
    const kv = parseKv(ln);
    if (ln.startsWith("CODEC ")) {
      graph.cad = parseInt(ln.split(/\s+/)[1], 10);
      graph.vid = parseInt(kv.VID, 16) >>> 0;
      graph.rev = parseInt(kv.REV, 16) >>> 0;
    } else if (ln.startsWith("FG ")) {
      graph.afgNid = parseInt(ln.split(/\s+/)[1], 10);
      graph.fgCap = parseInt(kv.CAP, 16) >>> 0;
      graph.fgPcm = parseInt(kv.PCM, 16) >>> 0;
      graph.fgFmt = parseInt(kv.FMT, 16) >>> 0;
      const nodes = parseInt(kv.NODES, 16) >>> 0;
      graph.wStart = (nodes >>> 16) & 0xFF;
    } else if (ln.startsWith("W ")) {
      const nid = parseInt(ln.split(/\s+/)[1], 10);
      const connWords = kv.CL ? kv.CL.split(",").map(h => parseInt(h, 16) >>> 0) : [];
      const w = {
        nid,
        cap: parseInt(kv.CAP, 16) >>> 0,
        pcm: parseInt(kv.PCM, 16) >>> 0,
        fmt: parseInt(kv.FMT, 16) >>> 0,
        pincap: parseInt(kv.PCAP, 16) >>> 0,
        inamp: parseInt(kv.IN, 16) >>> 0,
        outamp: parseInt(kv.OUT, 16) >>> 0,
        pindef: parseInt(kv.DEF, 16) >>> 0,
        clen: parseInt(kv.CLEN, 16) >>> 0,
        connWords
      };
      graph.widgets.push(w);
      graph.widgetMap.set(nid, w);
    }
  }
  return graph;
}

module.exports = { generateCodecGraph, solveCodecOracle, rebuildCodecFromDump, expandConnectionWords };
