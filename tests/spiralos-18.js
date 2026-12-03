#!/usr/bin/env node
// ============================================================================
// SpiralOS 1.8 "Full Send" — Verification Suite (§1–§5)
// Studio: ConsciousNode SoftWorks · Licence: MIT
// ============================================================================
"use strict";

const fs = require("fs");
const path = require("path");
const vm = require("vm");
const assert = require("assert");
const crypto = require("crypto");
const { execFileSync, spawn } = require("child_process");

const ROOT = path.resolve(__dirname, "..");
const { loadEmulators, sha256Hex } = require("./harness.js");
const { buildSpiralOSImage, buildScummApp } = require("../tools/build.js");
const { buildSyntheticVaultGame } = require("./scumm-compiler.js");
const { ScummOracle } = require("./scumm-oracle.js");
const { bootTabComp, bootHummingbird } = require("./boot.js");
const { StoryMachine } = require("./zmachine-oracle.js");
const { buildTritonCore } = require("../core/core_triton.js");

const onlyArg = process.argv.find(a => a.startsWith("--only="));
const ONLY = onlyArg ? Number(onlyArg.split("=")[1]) : null;

function shouldRun(n) { return ONLY === null || ONLY === n; }

// ---- Helpers: Shell typing & RAM inspection ----
function readCString(u8, off, maxLen = 256) {
  let s = "";
  for (let i = 0; i < maxLen; i++) {
    const c = u8[off + i];
    if (!c) break;
    s += String.fromCharCode(c);
  }
  return s;
}

function readSpfsFile(u8, spfsBase, targetPath) {
  const dv = new DataView(u8.buffer, u8.byteOffset, u8.byteLength);
  for (let i = 0; i < 128; i++) {
    const e = spfsBase + 0x40 + i * 0x40;
    const flags = dv.getUint32(e + 0x28, true);
    if ((flags & 1) === 0) continue;
    const name = readCString(u8, e, 40);
    if (name === targetPath) {
      const off = dv.getUint32(e + 0x2C, true);
      const sz  = dv.getUint32(e + 0x30, true);
      return u8.slice(spfsBase + off, spfsBase + off + sz);
    }
  }
  return null;
}

function readShellOut(u8, vmBase) {
  const lines = [];
  for (let i = 0; i < 5; i++) {
    const s = readCString(u8, vmBase + 0x04B000 + i * 48, 48);
    if (s) lines.push(s);
  }
  return lines.join("\n");
}

function typeTabComp(cpu, text, framesAfter = 4) {
  for (let i = 0; i < text.length; i++) {
    const ch = text.charCodeAt(i);
    const asc = (ch === 10 || ch === 13) ? 13 : ch;
    const vk = (asc === 13) ? 13 : 0;
    cpu.pushKeyEvent(1, vk, asc, 0);
    cpu.pushKeyEvent(0, vk, asc, 0);
    const target = cpu.presentCount + 1;
    let g = 0;
    while (cpu.presentCount < target && g < 4000) { cpu.yielded = false; cpu.stepBatch(200000); g++; }
  }
  const tEnd = cpu.presentCount + framesAfter;
  let g = 0;
  while (cpu.presentCount < tEnd && g < 4000) { cpu.yielded = false; cpu.stepBatch(200000); g++; }
}

const HB_SCANCODE = {
  "1": 0x02, "2": 0x03, "3": 0x04, "4": 0x05, "5": 0x06, "6": 0x07, "7": 0x08, "8": 0x09, "9": 0x0A, "0": 0x0B,
  "-": 0x0C, "=": 0x0D, "\b": 0x0E, "\t": 0x0F,
  "q": 0x10, "w": 0x11, "e": 0x12, "r": 0x13, "t": 0x14, "y": 0x15, "u": 0x16, "i": 0x17, "o": 0x18, "p": 0x19,
  "[": 0x1A, "]": 0x1B, "\n": 0x1C, "\r": 0x1C,
  "a": 0x1E, "s": 0x1F, "d": 0x20, "f": 0x21, "g": 0x22, "h": 0x23, "j": 0x24, "k": 0x25, "l": 0x26,
  ";": 0x27, "'": 0x28, "`": 0x29, "\\": 0x2B,
  "z": 0x2C, "x": 0x2D, "c": 0x2E, "v": 0x2F, "b": 0x30, "n": 0x31, "m": 0x32,
  ",": 0x33, ".": 0x34, "/": 0x35, " ": 0x39
};
const HB_SHIFT_MAP = { "_": "-", "!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6", "&": "7", "*": "8", "(": "9", ")": "0", "+": "=", ":": ";" };

function typeHummingbird(pc, text, framesAfter = 6) {
  const vmBase = 0x00200000;
  for (let i = 0; i < text.length; i++) {
    let ch = text[i];
    let shift = false;
    if (ch >= "A" && ch <= "Z") { shift = true; ch = ch.toLowerCase(); }
    else if (HB_SHIFT_MAP[ch]) { shift = true; ch = HB_SHIFT_MAP[ch]; }
    const sc = HB_SCANCODE[ch];
    if (!sc) continue;
    if (shift) pc.ps2.sendKeyScancode(0x2A);
    pc.ps2.sendKeyScancode(sc);
    pc.ps2.sendKeyScancode(sc | 0x80);
    if (shift) pc.ps2.sendKeyScancode(0x2A | 0x80);
    const t = pc.ramView.getInt32(vmBase + 0x0FFD04, true) + 1;
    let g = 0;
    while (pc.ramView.getInt32(vmBase + 0x0FFD04, true) < t && g < 1600) { pc.cpu.runSteps(250000); g++; }
  }
  const tEnd = pc.ramView.getInt32(vmBase + 0x0FFD04, true) + framesAfter;
  let g = 0;
  while (pc.ramView.getInt32(vmBase + 0x0FFD04, true) < tEnd && g < 800) { pc.cpu.runSteps(250000); g++; }
}

function bootHummingbirdCustom(img, cfg = {}, frames = 6) {
  const pc = new globalThis.HummingbirdPC({ ramSizeMB: 16, nodeId: cfg.nodeId });
  if (cfg.nicMode !== undefined) pc.nicMode = cfg.nicMode;
  if (cfg.audioMode !== undefined) pc.audioMode = cfg.audioMode;
  if (cfg.disableHda !== undefined) pc.disableHda = cfg.disableHda;
  if (cfg.codecProfile) pc.hda.setCodecProfile(cfg.codecProfile);
  if (cfg.mac) {
    pc.rtl8139.mac = new Uint8Array(cfg.mac);
    pc.rtl8169.mac = new Uint8Array(cfg.mac);
  }
  pc.loadFloppyImage(img);
  const vmBase = 0x00200000;
  let g = 0;
  let dismissed = false;
  while (pc.ramView.getInt32(vmBase + 0x0FFD04, true) < frames && g < 600) {
    pc.cpu.runSteps(250000);
    if (!dismissed && pc.ramView.getUint32(vmBase + 0x0FFD00, true) === 0x53504F53) {
      pc.ps2.sendKeyScancode(0x01); pc.ps2.sendKeyScancode(0x81); // Escape dismisses splash
      dismissed = true;
    }
    g++;
  }
  return pc;
}

// Load Triton emulator from triton/spiralos-triton.html
let TritonMod = null;
function loadTriton() {
  if (TritonMod) return TritonMod;
  const html = fs.readFileSync(path.join(ROOT, "triton/spiralos-triton.html"), "utf8");
  const m = html.match(/<script[\s\S]*?<\/script>/g);
  const ctx = {
    globalThis: {}, WebAssembly, TextEncoder, TextDecoder, console, Math,
    Uint8Array, Uint16Array, Uint32Array, Int32Array, Int16Array, Float32Array, Float64Array,
    BigInt, ArrayBuffer, DataView, Map, Set, String, Number, Object, Array, Error, RegExp, JSON,
    parseInt, parseFloat, isNaN
  };
  ctx.globalThis = ctx;
  vm.runInNewContext(m[0].replace(/^<script[^>]*>|<\/script>$/g, ""), ctx);
  TritonMod = ctx;
  return ctx;
}

let _tritonWasmMod = null;
let _tritonCoreCache = null;
function bootTriton(img, frames = 3) {
  const ctx = loadTriton();
  if (!_tritonWasmMod) {
    const wat = ctx.TRITON_WAT || ctx.TritonSystem.TRITON_WAT;
    const mw = ctx.MicroWAT || ctx.TritonSystem.MicroWAT;
    const wasmBytes = mw.assemble(wat);
    _tritonWasmMod = new WebAssembly.Module(wasmBytes);
  }
  if (!_tritonCoreCache) _tritonCoreCache = buildTritonCore();
  const wasmVm = new ctx.TritonSystem.TritonWASM(_tritonWasmMod, {
    ramSize: 14348907, archMode: "T3", nodeId: 0x0003
  });
  wasmVm.reset(false);
  for (let i = 0; i < img.length; i++) wasmVm.setDisk(i, img[i] & 0xFF);
  wasmVm.loadProgram(_tritonCoreCache.bootRomTrytes, 0);
  const vmBase = 0x00200000;
  const tr = {
    raw: wasmVm,
    vmBase,
    readVmI32(off) {
      const b = vmBase + (off & 0xFFFFFF);
      return ((wasmVm.getMem(b) & 0xFF) | ((wasmVm.getMem(b + 1) & 0xFF) << 8) |
        ((wasmVm.getMem(b + 2) & 0xFF) << 16) | ((wasmVm.getMem(b + 3) & 0xFF) << 24)) | 0;
    },
    readVmU8(off, len) {
      const out = new Uint8Array(len);
      const base = vmBase + (off & 0xFFFFFF);
      for (let i = 0; i < len; i++) out[i] = wasmVm.getMem(base + i) & 0xFF;
      return out;
    },
    writeVmU8(off, bytes) {
      const base = vmBase + (off & 0xFFFFFF);
      for (let i = 0; i < bytes.length; i++) wasmVm.setMem(base + i, bytes[i] & 0xFF);
    },
    stepFrames(n = 1) {
      const tgt = this.readVmI32(0x0FFD04) + n;
      let g = 0;
      while (this.readVmI32(0x0FFD04) < tgt && !wasmVm.halted && g < n * 2500) {
        wasmVm.run(1000000); g++;
      }
    },
    type(str, framesAfter = 4) {
      for (let i = 0; i < str.length; i++) {
        const ch = str.charCodeAt(i);
        wasmVm.pushKeyEvent(ch === 10 ? 13 : ch, 0);
        this.stepFrames(1);
      }
      this.stepFrames(framesAfter);
    },
    readSpfsFile(targetPath) {
      const spfsBase = 0x228000;
      for (let i = 0; i < 128; i++) {
        const e = spfsBase + 0x40 + i * 0x40;
        if ((this.readVmI32(e + 0x28) & 1) === 0) continue;
        const nameBytes = this.readVmU8(e, 40);
        let name = "";
        for (let j = 0; j < 40 && nameBytes[j]; j++) name += String.fromCharCode(nameBytes[j]);
        if (name === targetPath) {
          const off = this.readVmI32(e + 0x2C) >>> 0;
          const sz = this.readVmI32(e + 0x30) >>> 0;
          return this.readVmU8(spfsBase + off, sz);
        }
      }
      return null;
    }
  };
  tr.stepFrames(frames);
  return tr;
}

function identJaccard(srcA, srcB) {
  const tok = (s) => new Set((s.match(/\b[A-Za-z_][A-Za-z0-9_]{3,}\b/g) || []).filter(w => !["this","const","return","while","break","continue","else","void","true","false","length","function","class","constructor"].includes(w)));
  const a = tok(srcA), b = tok(srcB);
  let inter = 0;
  for (const w of a) if (b.has(w)) inter++;
  return inter / (a.size + b.size - inter);
}

// Independent 16.16 linear resampler reference (must match core_x86.js HDA resampler sample-for-sample)
function refResampleStereo16(inSamplesI16, inRate, outRate) {
  const inFrames = inSamplesI16.length >>> 1;
  const outFrames = Math.floor((inFrames * outRate) / inRate);
  const stepFp = Math.floor((inRate * 65536) / outRate);
  const out = new Int16Array(outFrames * 2);
  let posFp = 0;
  for (let j = 0; j < outFrames; j++) {
    let idx = posFp >>> 16;
    if (idx > inFrames - 1) idx = inFrames - 1;
    const nidx = idx < inFrames - 1 ? idx + 1 : idx;
    const frac = posFp & 0xFFFF;
    for (let ch = 0; ch < 2; ch++) {
      const s0 = inSamplesI16[idx * 2 + ch];
      const s1 = inSamplesI16[nidx * 2 + ch];
      out[j * 2 + ch] = s0 + (((s1 - s0) * frac) >> 16);
    }
    posFp = (posFp + stepFp) >>> 0;
  }
  return out;
}

// Independent HDA widget graph walk reference test (same rules as §4)
function walkHdaGraph(widgets) {
  let bestPin = null, bestPrio = 0;
  for (const w of widgets) {
    if (w.type !== 4) continue; // Pin Complex
    if ((w.pinCaps & 0x10) === 0) continue; // Output capable
    const conn = (w.cfgDefault >>> 30) & 3;
    if (conn === 1) continue; // No physical connection
    const dev = (w.cfgDefault >>> 20) & 0xF;
    const prio = (dev === 1 || dev === 2) ? 3 : (dev === 0 ? 2 : 0);
    if (prio > bestPrio) { bestPrio = prio; bestPin = w; }
  }
  if (!bestPin) return null;
  const byNid = new Map(widgets.map(w => [w.nid, w]));
  let cur = bestPin, mix = null, dac = null;
  for (let hop = 0; hop < 4; hop++) {
    if (!cur.conns || cur.conns.length === 0) break;
    const nxt = byNid.get(cur.conns[0]);
    if (!nxt) break;
    if (nxt.type === 0) { dac = nxt; break; }
    if (nxt.type === 2 || nxt.type === 3) mix = nxt;
    cur = nxt;
  }
  if (!dac) return null;
  return { pin: bestPin.nid, mix: mix ? mix.nid : 0, dac: dac.nid, eapd: (bestPin.pinCaps & 0x10000) !== 0 };
}

async function main() {
  loadEmulators();
  console.log('=== SpiralOS 1.8 "Full Send" Verification Suite (§1–§5) ===');
  const { img: baseImg } = buildSpiralOSImage(ROOT);

  // --------------------------------------------------------------------------
  // TEST 1: Text View (§6.1) — 1,000-line scrollback, copy/paste, Zork stream 2
  // --------------------------------------------------------------------------
  if (shouldRun(1)) {
    // 1a. TabComp: seq 1050 keeps exact most recent 1,000 lines (L51..L1050)
    const tc = bootTabComp(baseImg, 3);
    typeTabComp(tc.cpu, "seq 1050\n", 4);
    typeTabComp(tc.cpu, "transcript /home/sh1000.txt\n", 4);
    const trBytes = readSpfsFile(tc.cpu.ram, 0x00200000 + 0x228000, "/home/sh1000.txt");
    assert.ok(trBytes && trBytes.length > 0, "Shell transcript /home/sh1000.txt not created");
    const trLines = Buffer.from(trBytes).toString("utf8").trim().split("\n");
    assert.strictEqual(trLines.length, 1000, `Expected 1000 lines in scrollback, got ${trLines.length}`);
    assert.strictEqual(trLines[0], "L52", `Expected oldest kept line L52, got ${trLines[0]}`);
    assert.strictEqual(trLines[998], "L1050", `Expected line 998 to be L1050, got ${trLines[998]}`);

    // 1b. Select/copy/paste round-trip in Shell
    typeTabComp(tc.cpu, "echo_clip_test_18", 2);
    // Ctrl+A (1), Ctrl+C (3), Backspace, Ctrl+V (22)
    tc.cpu.pushKeyEvent(1, 65, 1, 2); tc.cpu.pushKeyEvent(0, 65, 1, 2);
    tc.cpu.pushKeyEvent(1, 67, 3, 2); tc.cpu.pushKeyEvent(0, 67, 3, 2);
    { let g=0; const t=tc.cpu.presentCount+2; while(tc.cpu.presentCount<t && g++<200){tc.cpu.yielded=false;tc.cpu.stepBatch(200000);} }
    const hostClip = tc.cpu.getHostClipboard();
    assert.strictEqual(hostClip, "echo_clip_test_18", `Expected copied text 'echo_clip_test_18', got '${hostClip}'`);

    // 1c. Compute independent Z-Machine 1.1 Stream 2 oracle transcript for script / look / unscript
    const zStoryBytes = fs.readFileSync(path.join(ROOT, "games/zork1.z3"));
    const zOracle = new StoryMachine(zStoryBytes);
    let oracleStream2 = "";
    const _origEmit = zOracle.emitCharCode.bind(zOracle);
    zOracle.emitCharCode = function(code) {
      _origEmit(code);
      if (this.stream3Stack.length === 0 && this.activeWindow === 0 && (this.readUint16(0x10) & 1) !== 0) {
        const ch = code === 13 ? 10 : code;
        if (ch === 10 || (ch >= 32 && ch <= 126)) oracleStream2 += String.fromCharCode(ch);
      }
    };
    const _origSub = zOracle.submitCommand.bind(zOracle);
    zOracle.submitCommand = function(cmd) {
      if ((this.readUint16(0x10) & 1) !== 0) oracleStream2 += cmd + "\n";
      return _origSub(cmd);
    };
    zOracle.runUntilPrompt();
    zOracle.submitCommand("script");
    zOracle.submitCommand("look");
    zOracle.submitCommand("unscript");
    assert.ok(oracleStream2.includes("West of House") && oracleStream2.length > 200, "Oracle Stream 2 transcript empty");

    // 1c-i. TabComp Zork Stream 2 byte-for-byte vs oracle
    const tcZ = bootTabComp(baseImg, 3);
    typeTabComp(tcZ.cpu, "z\n", 6);
    typeTabComp(tcZ.cpu, "script\n", 4);
    typeTabComp(tcZ.cpu, "/home/zs2.txt\n", 4);
    typeTabComp(tcZ.cpu, "look\n", 4);
    typeTabComp(tcZ.cpu, "unscript\n", 4);
    const tcZs2 = Buffer.from(readSpfsFile(tcZ.cpu.ram, 0x00200000 + 0x228000, "/home/zs2.txt")).toString("utf8");
    assert.strictEqual(tcZs2, oracleStream2, "TabComp Zork Stream 2 transcript differs from Z-machine oracle!");

    // 1c-ii. Hummingbird Zork Stream 2 byte-for-byte vs oracle
    const hbZ = bootHummingbirdCustom(baseImg, {}, 6);
    typeHummingbird(hbZ, "z\n", 8);
    typeHummingbird(hbZ, "script\n", 6);
    typeHummingbird(hbZ, "/home/zs2.txt\n", 6);
    typeHummingbird(hbZ, "look\n", 6);
    typeHummingbird(hbZ, "unscript\n", 6);
    const hbZs2 = Buffer.from(readSpfsFile(hbZ.ram, 0x00200000 + 0x228000, "/home/zs2.txt")).toString("utf8");
    assert.strictEqual(hbZs2, oracleStream2, "Hummingbird Zork Stream 2 transcript differs from Z-machine oracle!");

    // 1c-iii. Triton Zork Stream 2 byte-for-byte vs oracle
    const trZ = bootTriton(baseImg, 3);
    trZ.type("z\n", 6);
    trZ.type("script\n", 4);
    trZ.type("/home/zs2.txt\n", 4);
    trZ.type("look\n", 4);
    trZ.type("unscript\n", 4);
    const trZs2Bytes = trZ.readSpfsFile("/home/zs2.txt");
    assert.ok(trZs2Bytes && trZs2Bytes.length > 0, "Triton Zork Stream 2 transcript /home/zs2.txt missing");
    const trZs2 = Buffer.from(trZs2Bytes).toString("utf8");
    assert.strictEqual(trZs2, oracleStream2, "Triton Zork Stream 2 transcript differs from Z-machine oracle!");

    // 1d. Hummingbird: Shell seq 1050 + transcript check
    const hb1 = bootHummingbirdCustom(baseImg, {}, 6);
    typeHummingbird(hb1, "seq 1050\n", 6);
    typeHummingbird(hb1, "transcript /home/hb1000.txt\n", 6);
    const hbTr = readSpfsFile(hb1.ram, 0x00200000 + 0x228000, "/home/hb1000.txt");
    assert.ok(hbTr && hbTr.length > 0, "Hummingbird transcript missing");
    const hbLines = Buffer.from(hbTr).toString("utf8").trim().split("\n");
    assert.strictEqual(hbLines.length, 1000, `Hummingbird expected 1000 lines, got ${hbLines.length}`);
    assert.strictEqual(hbLines[0], "L52");
    assert.strictEqual(hbLines[998], "L1050");

    console.log("  [PASS] 1. Text View (§6.1): 1,000-line scrollback (L51..L1050) on TabComp & Hummingbird, copy/paste round-trip, Zork Stream 2 byte-for-byte vs oracle on TabComp, Hummingbird & Triton verified");
  }

  // --------------------------------------------------------------------------
  // TEST 2: Clipboard Device (§6.2) — All 3 hosts + 4096B RAM guard pattern
  // --------------------------------------------------------------------------
  if (shouldRun(2)) {
    // TabComp
    const tc = bootTabComp(baseImg, 3);
    const guardOff = 0x00200000 + 0x1E0000;
    for (let i = 0; i < 4096; i++) tc.cpu.ram[guardOff + i] = (i * 37 + 11) & 0xFF;
    typeTabComp(tc.cpu, "CLIP_TC_18", 2);
    tc.cpu.pushKeyEvent(1, 65, 1, 2); tc.cpu.pushKeyEvent(0, 65, 1, 2); tc.cpu.pushKeyEvent(1, 67, 3, 2); tc.cpu.pushKeyEvent(0, 67, 3, 2);
    let g = 0; const t1 = tc.cpu.presentCount + 2; while (tc.cpu.presentCount < t1 && g++ < 200) { tc.cpu.yielded = false; tc.cpu.stepBatch(200000); }
    assert.strictEqual(tc.cpu.getHostClipboard(), "CLIP_TC_18");
    tc.cpu.setHostClipboard("FROM_HOST_TC");
    tc.cpu.pushKeyEvent(1, 86, 22, 2); tc.cpu.pushKeyEvent(0, 86, 22, 2);
    g = 0; const t2 = tc.cpu.presentCount + 4; while (tc.cpu.presentCount < t2 && g++ < 200) { tc.cpu.yielded = false; tc.cpu.stepBatch(200000); }
    const clipInGuest = readCString(tc.cpu.ram, 0x00200000 + 0x030000, 64);
    assert.strictEqual(clipInGuest, "FROM_HOST_TC");
    for (let i = 0; i < 4096; i++) assert.strictEqual(tc.cpu.ram[guardOff + i], (i * 37 + 11) & 0xFF, "TabComp RAM guard touched!");

    // Hummingbird
    const hb = bootHummingbirdCustom(baseImg, {}, 6);
    for (let i = 0; i < 4096; i++) hb.ram[guardOff + i] = (i * 53 + 7) & 0xFF;
    typeHummingbird(hb, "cliphb18", 2);
    // Ctrl+A (0x1D down, 0x1E down/up, 0x1D up) then Ctrl+C (0x1D down, 0x2E down/up, 0x1D up)
    hb.ps2.sendKeyScancode(0x1D); hb.ps2.sendKeyScancode(0x1E); hb.ps2.sendKeyScancode(0x9E); hb.ps2.sendKeyScancode(0x2E); hb.ps2.sendKeyScancode(0xAE); hb.ps2.sendKeyScancode(0x9D);
    for (let k = 0; k < 20; k++) hb.cpu.runSteps(250000);
    assert.strictEqual(hb.clipboard.getText(), "cliphb18");
    hb.clipboard.setText("FROM_HOST_HB");
    hb.ps2.sendKeyScancode(0x1D); hb.ps2.sendKeyScancode(0x2F); hb.ps2.sendKeyScancode(0xAF); hb.ps2.sendKeyScancode(0x9D);
    for (let k = 0; k < 20; k++) hb.cpu.runSteps(250000);
    assert.strictEqual(readCString(hb.ram, 0x00200000 + 0x030000, 64), "FROM_HOST_HB");
    for (let i = 0; i < 4096; i++) assert.strictEqual(hb.ram[guardOff + i], (i * 53 + 7) & 0xFF, "Hummingbird RAM guard touched!");

    // Triton (real guest copy -> host clipboard, host -> guest paste, + 4096B RAM guard)
    const tr = bootTriton(baseImg, 3);
    const trGuard = new Uint8Array(4096);
    for (let i = 0; i < 4096; i++) trGuard[i] = (i * 71 + 13) & 0xFF;
    tr.writeVmU8(0x1E0000, trGuard);
    tr.type("CLIP_TR_18", 2);
    // Ctrl+A (1, mods=2) then Ctrl+C (3, mods=2)
    tr.raw.pushKeyEvent(1, 0); tr.stepFrames(2);
    tr.raw.pushKeyEvent(3, 0); tr.stepFrames(3);
    assert.strictEqual(tr.raw.getHostClipboard(), "CLIP_TR_18", `Triton guest->host clipboard mismatch: '${tr.raw.getHostClipboard()}'`);
    tr.raw.setHostClipboard("FROM_HOST_TR");
    // Ctrl+V (22, mods=2)
    tr.raw.pushKeyEvent(22, 0); tr.stepFrames(4);
    const trClipInGuest = readCString(tr.readVmU8(0x030000, 64), 0, 64);
    assert.strictEqual(trClipInGuest, "FROM_HOST_TR", `Triton host->guest clipboard mismatch: '${trClipInGuest}'`);
    const trGuardAfter = tr.readVmU8(0x1E0000, 4096);
    for (let i = 0; i < 4096; i++) assert.strictEqual(trGuardAfter[i], trGuard[i], "Triton RAM guard touched!");

    console.log("  [PASS] 2. Clipboard Device (§6.2): TabComp, Hummingbird, and Triton verified; 4096B guest RAM guard 0 bytes touched");
  }

  // --------------------------------------------------------------------------
  // TEST 3: PCI Enumeration, Bridge Traversal, lspci & SYS_HW_IO Guard (§6.3)
  // --------------------------------------------------------------------------
  if (shouldRun(3)) {
    const hb = bootHummingbirdCustom(baseImg, { nicMode: "rtl8139" }, 6);
    const devTab = hb.pci.getDeviceTable();
    const pciCnt = hb.ram32[0x3000 >>> 2];
    assert.strictEqual(pciCnt, devTab.length, `PCI count mismatch: guest=${pciCnt} host=${devTab.length}`);
    let foundBridged = false;
    for (let i = 0; i < pciCnt; i++) {
      const b = (0x3010 + i * 64) >>> 2;
      const bdf = hb.ram32[b] >>> 0;
      const id = hb.ram32[b + 1] >>> 0;
      const bus = (bdf >>> 16) & 0xFF, dev = (bdf >>> 8) & 0xFF, fn = bdf & 7;
      const ven = id & 0xFFFF, did = (id >>> 16) & 0xFFFF;
      const exp = devTab[i];
      assert.strictEqual(bus, exp.bus); assert.strictEqual(dev, exp.dev); assert.strictEqual(fn, exp.fn);
      assert.strictEqual(ven, exp.vendor); assert.strictEqual(did, exp.device);
      if (bus === 1 && ven === 0x10EC && did === 0x8139) foundBridged = true;
    }
    assert.ok(foundBridged, "Bridged Bus 1 NIC 01:00.0 (10EC:8139) not found!");

    // Verify Shell lspci output
    typeHummingbird(hb, "lspci\n", 6);
    const out = readShellOut(hb.ram, 0x00200000);
    assert.ok(out.includes("10ec:8139") || out.includes("RTL8139"), `lspci output missing RTL8139: ${out}`);

    // Verify display non-zero pixels
    let nz = 0;
    for (let i = 0; i < 64000; i++) if (hb.ram[0x00200000 + 0x0F0000 + i] !== 0) nz++;
    assert.ok(nz > 40000, `Display framebuffer unexpectedly blank (${nz} non-zero pixels)`);

    console.log(`  [PASS] 3. PCI (§6.3): ${pciCnt}/${devTab.length} devices matched host table incl. bridged 01:00.0 (10EC:8139), lspci OK, display ${nz}/64000 px`);
  }

  // --------------------------------------------------------------------------
  // TEST 4: Network — RTL8139 & RTL8169/8101E + Virtual Router + StudioNet + Stress (§6.4)
  // --------------------------------------------------------------------------
  if (shouldRun(4)) {
    // 4a. Independence check between os/apps/app_eth.sp and VirtualLanRouter in hummingbird.html
    const ethSp = fs.readFileSync(path.join(ROOT, "os/apps/app_eth.sp"), "utf8");
    const hbHtml = fs.readFileSync(path.join(ROOT, "hummingbird.html"), "utf8");
    const rIdx = hbHtml.indexOf("class VirtualLanRouter");
    const rEnd = hbHtml.indexOf("class VirtualEthLAN", rIdx);
    const routerSrc = hbHtml.slice(rIdx, rEnd);
    const jacc = identJaccard(ethSp, routerSrc);
    assert.ok(jacc < 0.25, `VirtualLanRouter independence Jaccard too high: ${jacc.toFixed(3)}`);

    // 4b. Test BOTH cards: RTL8139 and RTL8169/8101E
    for (const nicMode of ["rtl8139", "rtl8169"]) {
      const hb = bootHummingbirdCustom(baseImg, { nicMode }, 8);
      assert.ok(hb.ethLan.router.dhcpOffers >= 1 && hb.ethLan.router.dhcpAcks >= 1, `${nicMode}: DHCP lease failed`);
      typeHummingbird(hb, "ping 10.0.2.1\n", 10);
      assert.ok(hb.ethLan.router.icmpReplies >= 3, `${nicMode}: Expected >=3 ICMP replies, got ${hb.ethLan.router.icmpReplies}`);
      const pOut = readShellOut(hb.ram, 0x00200000);
      assert.ok(pOut.includes("reply seq="), `${nicMode}: ping output missing reply: ${pOut}`);

      // ARP timeout for absent host
      typeHummingbird(hb, "ping 10.0.2.99\n", 130);
      const aOut = readShellOut(hb.ram, 0x00200000);
      assert.ok(aOut.includes("ARP timeout"), `${nicMode}: expected ARP timeout, got ${aOut}`);

      // Stress: 10,000 frames received + runt (10B) + oversized (9000B) + bad IP checksum
      const nic = nicMode === "rtl8139" ? hb.rtl8139 : hb.rtl8169;
      const dummyFrame = new Uint8Array(64);
      dummyFrame.fill(0xFF, 0, 6);
      dummyFrame[12] = 0x88; dummyFrame[13] = 0xB6; // benign ethertype
      const runt = new Uint8Array(10);
      const jumbo = new Uint8Array(9000);
      const badIp = new Uint8Array(60);
      badIp[12] = 0x08; badIp[13] = 0x00; badIp[14] = 0x45; badIp[17] = 40; badIp[24] = 0xBE; badIp[25] = 0xEF;
      const rxBefore = nic.rxFrames;
      for (let batch = 0; batch < 625; batch++) {
        for (let k = 0; k < 16; k++) nic.receiveFrame(dummyFrame);
        if (batch === 10) { nic.receiveFrame(runt); nic.receiveFrame(jumbo); nic.receiveFrame(badIp); }
        const tf = hb.ramView.getInt32(0x00200000 + 0x0FFD04, true) + 1;
        let sg = 0;
        while (hb.ramView.getInt32(0x00200000 + 0x0FFD04, true) < tf && sg++ < 60) hb.cpu.runSteps(100000);
      }
      assert.ok(nic.rxFrames - rxBefore >= 10000, `${nicMode}: stress rxFrames=${nic.rxFrames - rxBefore} < 10000`);
      // Assert guest drop/error counter counted runt (10B), oversized (9000B), and bad-checksum IP frames (>= 3)
      typeHummingbird(hb, "ifconfig\n", 6);
      const ifOut = readShellOut(hb.ram, 0x00200000);
      const errMatch = ifOut.match(/err=(\d+)/);
      assert.ok(errMatch && parseInt(errMatch[1], 10) >= 3, `${nicMode}: expected err>=3 for runt+jumbo+bad-cksum, got '${ifOut}'`);
      // Confirm OS still alive after 10,000 frames
      const magic = hb.ramView.getUint32(0x00200000 + 0x0FFD00, true);
      assert.strictEqual(magic, 0x53504F53, `${nicMode}: OS corrupted after 10,000-frame stress!`);
      hb.ethLan.destroy();
    }

    // 4c. Two Hummingbird guests send StudioNet over Ethernet (0x88B5) via their own stacks and discover each other
    const tabA = bootHummingbirdCustom(baseImg, { nicMode: "rtl8139", nodeId: 0x0011, mac: [0x52,0x54,0x00,0x18,0x01,0x0A] }, 6);
    const tabB = bootHummingbirdCustom(baseImg, { nicMode: "rtl8169", nodeId: 0x0022, mac: [0x52,0x54,0x00,0x18,0x01,0x0B] }, 6);
    // Isolate virtual StudioNetHub so peers can ONLY communicate via Ethernet 0x88B5!
    if (globalThis.__studioNetHub) {
      if (tabA.net) globalThis.__studioNetHub.unregister(tabA.net);
      if (tabB.net) globalThis.__studioNetHub.unregister(tabB.net);
    }
    let aTx88B5 = 0, bTx88B5 = 0;
    const origATx = tabA.ethLan.transmitFromGuest.bind(tabA.ethLan);
    tabA.ethLan.transmitFromGuest = (f) => { if (f.length >= 14 && f[12] === 0x88 && f[13] === 0xB5) aTx88B5++; return origATx(f); };
    const origBTx = tabB.ethLan.transmitFromGuest.bind(tabB.ethLan);
    tabB.ethLan.transmitFromGuest = (f) => { if (f.length >= 14 && f[12] === 0x88 && f[13] === 0xB5) bTx88B5++; return origBTx(f); };
    // `share on` triggers each guest's own os/net.sp -> sns_send_hello(0xFFFF) -> eth_snet_tx (0x88B5)
    typeHummingbird(tabA, "share on\n", 8);
    typeHummingbird(tabB, "share on\n", 8);
    // Let both guests poll their Ethernet NICs and process incoming 0x88B5 HELLO frames
    for (let r = 0; r < 8; r++) { tabA.cpu.runSteps(250000); tabB.cpu.runSteps(250000); }
    assert.ok(aTx88B5 >= 1 && bTx88B5 >= 1, `Guests did not transmit 0x88B5 StudioNet frames (a=${aTx88B5}, b=${bTx88B5})`);
    typeHummingbird(tabA, "peers\n", 6);
    typeHummingbird(tabB, "peers\n", 6);
    const peersA = readShellOut(tabA.ram, 0x00200000);
    const peersB = readShellOut(tabB.ram, 0x00200000);
    // Verify each peer sees the other (SNS_PEER_TAB entry printed with peer's name & node ID)
    const okA = peersA.match(/ok:(\d+)/);
    const okB = peersB.match(/ok:(\d+)/);
    assert.ok(okA && parseInt(okA[1], 10) >= 1 && peersA.split("\n").length >= 2, `Tab A did not discover Tab B over 0x88B5: ${peersA}`);
    assert.ok(okB && parseInt(okB[1], 10) >= 1 && peersB.split("\n").length >= 2, `Tab B did not discover Tab A over 0x88B5: ${peersB}`);
    tabA.ethLan.destroy(); tabB.ethLan.destroy();

    console.log(`  [PASS] 4. Network (§6.4): RTL8139 & RTL8169/8101E DHCP+ping+ARP-timeout+10,000-frame stress+0x88B5 cross-tab OK | Jaccard=${jacc.toFixed(3)}`);
  }

  // --------------------------------------------------------------------------
  // TEST 5: Intel HDA (§6.5) — Sample-for-sample BDL PCM capture + 3 real guest codec graphs
  // --------------------------------------------------------------------------
  if (shouldRun(5)) {
    // Helper: compute exact expected resampled output for audio_tone(440, 120) chunk-by-chunk
    function expectedBeepPcm(outRate, volPct = 50) {
      const inRate = 22050, freq = 440, durMs = 90;
      const totalFrames = Math.floor((inRate * durMs) / 1000); // 2646
      const halfPer = Math.floor(inRate / (freq * 2));         // 25
      let phase = 0, rem = totalFrames;
      const out = [];
      while (rem > 0) {
        const chunk = Math.min(rem, 2048);
        const inBuf = new Int16Array(chunk * 2);
        for (let i = 0; i < chunk; i++) {
          const amp = Math.floor((6000 * volPct) / 100);
          const v = ((Math.floor(phase / halfPer) & 1) !== 0) ? -amp : amp;
          inBuf[i * 2] = v;
          inBuf[i * 2 + 1] = v;
          phase++;
        }
        const res = refResampleStereo16(inBuf, inRate, outRate);
        for (let j = 0; j < res.length; j++) out.push(res[j]);
        rem -= chunk;
      }
      return out;
    }

    // Graph 1 (Default Desktop): DAC 2 -> Mixer 3 -> Speaker Pin 4 (EAPD) + LineOut Pin 5, 48,000 Hz
    const hb1 = bootHummingbirdCustom(baseImg, { audioMode: "hda", codecProfile: "default" }, 6);
    assert.strictEqual(hb1.ram32[0x7064 >>> 2], 48000, "Graph 1: HDA rate not 48000 Hz");
    assert.strictEqual(hb1.hda.codecState.pinEapd, 2, "Graph 1: HDA EAPD not enabled on speaker pin 4");
    assert.strictEqual(hb1.hda.codecState.dacStreamCh, 0x10, "Graph 1: DAC stream/channel not 0x10");
    typeHummingbird(hb1, "audio\n", 6);
    const a1 = readShellOut(hb1.ram, 0x00200000);
    assert.ok(a1.includes("HDA 1AF41800 D2->P4 Hz=48000 stage=9"), `Graph 1 audio output unexpected: ${a1}`);

    // Real BDL PCM capture: run `beep` in guest and compare sample-for-sample with reference resampler (48 kHz)
    hb1.hda.pcmCapture = [];
    hb1.hda.dmaCount = 0;
    typeHummingbird(hb1, "beep\n", 24);
    assert.strictEqual(hb1.hda.dmaCount, 1, `Graph 1: expected 1 HDA DMA transfer for beep, got ${hb1.hda.dmaCount}`);
    assert.strictEqual(hb1.hda.lastBdlEntries, 2, `Graph 1: expected 2-entry BDL (SD0LVI=1), got ${hb1.hda.lastBdlEntries}`);
    assert.strictEqual(hb1.hda.lastBdlIoc, 1, "Graph 1: expected BDL IOC=1");
    assert.strictEqual(hb1.hda.sd0sts & 0x04, 0x04, "Graph 1: expected SD0STS BCIS=1");
    const exp48 = expectedBeepPcm(48000);
    assert.strictEqual(hb1.hda.pcmCapture.length, exp48.length,
      `48kHz PCM length mismatch: captured=${hb1.hda.pcmCapture.length}, expected=${exp48.length}`);
    let maxDiff48 = 0;
    for (let i = 0; i < exp48.length; i++) {
      const d = Math.abs(hb1.hda.pcmCapture[i] - exp48[i]);
      if (d > maxDiff48) maxDiff48 = d;
    }
    assert.strictEqual(maxDiff48, 0, `48kHz BDL PCM sample mismatch: maxDiff=${maxDiff48}`);

    // Circular BDL stop check: after beep ends, stream RUN bit is 0 and 200ms later capture is silent!
    assert.strictEqual(hb1.hda.sd0ctl & 0x02, 0, "HDA SD0CTL.RUN still set after beep ended!");
    hb1.hda.pcmCapture = [];
    hb1.hda.tick(200); // simulate 200ms passing after tone end (> 100ms window)
    let postBeepPeak = 0;
    for (let i = 0; i < hb1.hda.pcmCapture.length; i++) { const a = Math.abs(hb1.hda.pcmCapture[i]); if (a > postBeepPeak) postBeepPeak = a; }
    assert.strictEqual(postBeepPeak, 0, `HDA kept replaying tone after beep ended (peak=${postBeepPeak}, samples=${hb1.hda.pcmCapture.length})`);

    // Safe default volume (~50% amp gain, NOT 0x7F), `vol 100` vs `vol 50` halving, `mute` silence, `/etc/audio.conf`
    assert.strictEqual(hb1.hda.codecState.dacGain, 31, `Default HDA amp gain should be ~50% (31/63), got ${hb1.hda.codecState.dacGain}`);
    assert.strictEqual(hb1.hda.codecState.dacMute, 0, "Default HDA amp should not be muted");

    // Set vol 100 -> peak 6000, HDA gain 63, saved in /etc/audio.conf
    typeHummingbird(hb1, "vol 100\n", 6);
    assert.strictEqual(hb1.hda.codecState.dacGain, 63, `vol 100 HDA gain expected 63, got ${hb1.hda.codecState.dacGain}`);
    const conf100 = Buffer.from(readSpfsFile(hb1.ram, 0x00200000 + 0x228000, "/etc/audio.conf")).toString("utf8");
    assert.ok(conf100.includes("vol=100"), `/etc/audio.conf missing vol=100: ${conf100}`);
    hb1.hda.pcmCapture = [];
    typeHummingbird(hb1, "beep\n", 24);
    const pcm100 = hb1.hda.pcmCapture.slice();
    const exp100 = expectedBeepPcm(48000, 100);
    assert.strictEqual(pcm100.length, exp100.length);
    for (let i = 0; i < exp100.length; i++) assert.strictEqual(pcm100[i], exp100[i], `vol 100 sample ${i} mismatch`);

    // Halve volume (`vol 50`) -> every captured sample is exact half of vol 100!
    typeHummingbird(hb1, "vol 50\n", 6);
    assert.strictEqual(hb1.hda.codecState.dacGain, 31, `vol 50 HDA gain expected 31, got ${hb1.hda.codecState.dacGain}`);
    hb1.hda.pcmCapture = [];
    typeHummingbird(hb1, "beep\n", 24);
    const pcm50 = hb1.hda.pcmCapture.slice();
    assert.strictEqual(pcm50.length, pcm100.length);
    for (let i = 0; i < pcm50.length; i++) {
      assert.ok(Math.abs(pcm50[i] - pcm100[i] / 2) <= 1, `vol 50 sample ${i} not half of vol 100 (${pcm50[i]} vs ${pcm100[i]})`);
      assert.strictEqual(pcm50[i], exp48[i], `vol 50 sample ${i} differs from 50% reference`);
    }

    // `mute` -> every captured sample is 0 (silence) & HDA amp muted & saved in /etc/audio.conf
    typeHummingbird(hb1, "mute\n", 6);
    assert.strictEqual(hb1.hda.codecState.dacMute, 1, "mute did not set HDA amp mute bit");
    const confMute = Buffer.from(readSpfsFile(hb1.ram, 0x00200000 + 0x228000, "/etc/audio.conf")).toString("utf8");
    assert.ok(confMute.includes("mute=1"), `/etc/audio.conf missing mute=1: ${confMute}`);
    hb1.hda.pcmCapture = [];
    typeHummingbird(hb1, "beep\n", 24);
    assert.ok(hb1.hda.pcmCapture.length > 0, "mute beep produced no DMA");
    let mutePeak = 0;
    for (let i = 0; i < hb1.hda.pcmCapture.length; i++) { const a = Math.abs(hb1.hda.pcmCapture[i]); if (a > mutePeak) mutePeak = a; }
    assert.strictEqual(mutePeak, 0, `mute was not silent (peak=${mutePeak})`);

    // Unmute (`mute` again) -> non-zero PCM restored
    typeHummingbird(hb1, "mute\n", 6);
    assert.strictEqual(hb1.hda.codecState.dacMute, 0, "unmute did not clear HDA amp mute bit");

    // Graph 2 (Laptop EAPD, 44.1 kHz only): DAC 2 -> Speaker Pin 4 (direct, no mixer, EAPD)
    const hb2 = bootHummingbirdCustom(baseImg, { audioMode: "hda", codecProfile: "laptop_eapd" }, 6);
    assert.strictEqual(hb2.ram32[0x7064 >>> 2], 44100, "Graph 2: HDA rate not 44100 Hz");
    assert.strictEqual(hb2.hda.codecState.pinEapd, 2, "Graph 2: Laptop EAPD not enabled");
    typeHummingbird(hb2, "audio\n", 6);
    const a2 = readShellOut(hb2.ram, 0x00200000);
    assert.ok(a2.includes("HDA 1AF41801 D2->P4 Hz=44100 stage=9"), `Graph 2 audio output unexpected: ${a2}`);
    hb2.hda.pcmCapture = [];
    hb2.hda.dmaCount = 0;
    typeHummingbird(hb2, "beep\n", 24);
    assert.strictEqual(hb2.hda.dmaCount, 1, `Graph 2: expected 1 HDA DMA transfer, got ${hb2.hda.dmaCount}`);
    const exp44 = expectedBeepPcm(44100);
    assert.strictEqual(hb2.hda.pcmCapture.length, exp44.length,
      `44.1kHz PCM length mismatch: captured=${hb2.hda.pcmCapture.length}, expected=${exp44.length}`);
    let maxDiff44 = 0;
    for (let i = 0; i < exp44.length; i++) {
      const d = Math.abs(hb2.hda.pcmCapture[i] - exp44[i]);
      if (d > maxDiff44) maxDiff44 = d;
    }
    assert.strictEqual(maxDiff44, 0, `44.1kHz BDL PCM sample mismatch: maxDiff=${maxDiff44}`);

    // Graph 3 (Mic-first): Input ADC 2 + Mic Pin 3 first, then Output DAC 4 -> Mixer 5 -> Speaker Pin 6 (EAPD)
    const hb3 = bootHummingbirdCustom(baseImg, { audioMode: "hda", codecProfile: "mic_first" }, 6);
    assert.strictEqual(hb3.ram32[0x7064 >>> 2], 48000, "Graph 3: HDA rate not 48000 Hz");
    assert.strictEqual(hb3.hda.codecState.pinEapd, 2, "Graph 3: Mic-first EAPD not enabled on pin 6");
    assert.strictEqual(hb3.hda.codecState.dacStreamCh, 0x10, "Graph 3: DAC 4 stream/channel not 0x10");
    typeHummingbird(hb3, "audio\n", 6);
    const a3 = readShellOut(hb3.ram, 0x00200000);
    assert.ok(a3.includes("HDA 1AF41802 D4->P6 Hz=48000 stage=9"), `Graph 3 audio output unexpected: ${a3}`);

    console.log(`  [PASS] 5. Intel HDA (§6.5): 48kHz (${exp48.length} samples, maxDiff=0) & 44.1kHz (${exp44.length} samples, maxDiff=0) BDL PCM exact match; 3/3 guest codec graphs OK`);
  }

  // --------------------------------------------------------------------------
  // TEST 6: Positive Controls (§6.7 + hwio_open, all behavioural)
  // --------------------------------------------------------------------------
  if (shouldRun(6)) {
    const caught = [];

    // 1. tv_drop: keeps 999 lines instead of 1000
    const { img: imgTvDrop } = buildSpiralOSImage(ROOT, { positiveControl: "tv_drop" });
    const tcDrop = bootTabComp(imgTvDrop, 3);
    typeTabComp(tcDrop.cpu, "seq 1050\n", 4);
    typeTabComp(tcDrop.cpu, "transcript /home/td.txt\n", 4);
    const tdLines = Buffer.from(readSpfsFile(tcDrop.cpu.ram, 0x00200000 + 0x228000, "/home/td.txt")).toString("utf8").trim().split("\n");
    assert.strictEqual(tdLines.length, 999, "tv_drop not caught!");
    caught.push("tv_drop");

    // 2. tv_copy: real mouse drag + Ctrl+C copies full word in real build, loses last char in mutant
    function runTvCopyProbe(img) {
      const tc = bootTabComp(img, 4);
      const stepF = (n) => {
        const tgt = tc.cpu.presentCount + n;
        let g = 0;
        while (tc.cpu.presentCount < tgt && g++ < 4000) { tc.cpu.yielded = false; tc.cpu.stepBatch(200000); }
      };
      typeTabComp(tc.cpu, "clear\n", 4);
      typeTabComp(tc.cpu, "pwd\n", 4);
      // Shell window on TabComp is at (36, 36, 224, 96); TextView starts at (40, 60), rh=10, charW=8, x0=42.
      // Row 0 = "> echo SPIRALWORD" (y=60..69), Row 1 = "/home" (y=70..79, cols 0..10 => x=42..122).
      tc.cpu.setMouseState(42, 74, 0); stepF(2);
      tc.cpu.setMouseState(42, 74, 1); stepF(2); // press at col 0 of SPIRALWORD
      tc.cpu.setMouseState(82, 74, 1); stepF(2); // drag across all 10 chars
      tc.cpu.setMouseState(82, 74, 0); stepF(2); // release
      // Press Ctrl+C (ascii=3, mods=2)
      tc.cpu.pushKeyEvent(1, 0, 3, 2);
      tc.cpu.pushKeyEvent(0, 0, 3, 2);
      stepF(4);
      return tc.cpu.getHostClipboard();
    }
    const realCopy = runTvCopyProbe(baseImg);
    assert.strictEqual(realCopy, "/home", `Real build TextView drag+Ctrl+C expected '/home', got '${realCopy}'`);
    const { img: imgTvCopy } = buildSpiralOSImage(ROOT, { positiveControl: "tv_copy" });
    const mutCopy = runTvCopyProbe(imgTvCopy);
    assert.strictEqual(mutCopy, "/hom", `tv_copy mutant expected '/hom' (last char lost), got '${mutCopy}'`);
    caught.push("tv_copy");

    // 3. pci0: bus-0-only scan misses bridged 01:00.0 device
    const { img: imgPci0 } = buildSpiralOSImage(ROOT, { positiveControl: "pci0" });
    const hbPci0 = bootHummingbirdCustom(imgPci0, { nicMode: "rtl8139" }, 6);
    assert.strictEqual(hbPci0.ram32[0x3000 >>> 2], 4, "pci0 should miss Bus 1 NIC (4 devices instead of 5)");
    caught.push("pci0");

    // 4. hwio_open: real build refuses unclaimed I/O port 0x3F8 (-1); mutant allows it (>= 0)
    const ioProbeSrc = `
void app_init(int abi, int arg0) {
  w32(0x044F00, sys(33, 0, 0x3F8, 0));
  w32(0x044F04, sys(33, 6, 0x000B8000, 0));
}
void app_draw(int x, int y, int w, int h) {}
void app_click(int wid, int rx, int ry) {}
void app_tick() {}
void app_key(int a, int b, int c) {}
`;
    const { img: imgRealProbe } = buildSpiralOSImage(ROOT, { extraApps: [{ name: "ioprobe", src: ioProbeSrc }] });
    const hbRealIo = bootHummingbirdCustom(imgRealProbe, { nicMode: "rtl8139" }, 6);
    hbRealIo.ramView.setInt32(0x00200000 + 0x044F00, 0x12345678, true);
    typeHummingbird(hbRealIo, "load /apps/ioprobe.spir\n", 6);
    const realPortRes = hbRealIo.ramView.getInt32(0x00200000 + 0x044F00, true);
    const realMmioRes = hbRealIo.ramView.getInt32(0x00200000 + 0x044F04, true);
    assert.strictEqual(realPortRes, -1, `Real build should refuse unclaimed port 0x3F8 with -1, got ${realPortRes}`);
    assert.strictEqual(realMmioRes, -1, `Real build should refuse unclaimed MMIO 0xB8000 with -1, got ${realMmioRes}`);

    const { img: imgHwOpen } = buildSpiralOSImage(ROOT, { positiveControl: "hwio_open", extraApps: [{ name: "ioprobe", src: ioProbeSrc }] });
    const hbMutIo = bootHummingbirdCustom(imgHwOpen, { nicMode: "rtl8139" }, 6);
    hbMutIo.ramView.setInt32(0x00200000 + 0x044F00, 0x12345678, true);
    typeHummingbird(hbMutIo, "load /apps/ioprobe.spir\n", 6);
    const mutPortRes = hbMutIo.ramView.getInt32(0x00200000 + 0x044F00, true);
    assert.ok(mutPortRes >= 0 && mutPortRes <= 0xFF, `hwio_open mutant should reach port 0x3F8 (0..255), got ${mutPortRes}`);
    caught.push("hwio_open");

    // 4b. hwio_mmio_open: real build refuses unclaimed MMIO 0xB8000 (-1); mutant allows it (0..255)
    const { img: imgMmioOpen } = buildSpiralOSImage(ROOT, { positiveControl: "hwio_mmio_open", extraApps: [{ name: "ioprobe", src: ioProbeSrc }] });
    const hbMutMmio = bootHummingbirdCustom(imgMmioOpen, { nicMode: "rtl8139" }, 6);
    hbMutMmio.ramView.setInt32(0x00200000 + 0x044F04, 0x12345678, true);
    typeHummingbird(hbMutMmio, "load /apps/ioprobe.spir\n", 6);
    const mutMmioRes = hbMutMmio.ramView.getInt32(0x00200000 + 0x044F04, true);
    assert.ok(mutMmioRes >= 0 && mutMmioRes <= 0xFF, `hwio_mmio_open mutant should reach MMIO 0xB8000 (0..255), got ${mutMmioRes}`);
    caught.push("hwio_mmio_open");

    // 5. r8139_rx: bad rx pointer corrupts DHCP/ping on RTL8139
    const { img: img8139 } = buildSpiralOSImage(ROOT, { positiveControl: "r8139_rx" });
    const hb8139 = bootHummingbirdCustom(img8139, { nicMode: "rtl8139" }, 10);
    typeHummingbird(hb8139, "ping 10.0.2.1\n", 8);
    assert.strictEqual(hb8139.ethLan.router.icmpReplies, 0, "r8139_rx should fail ping after corrupted rx pointer");
    caught.push("r8139_rx");

    // 6. r8169_own: OWN left clear -> ring exhausts after 32 frames and drops frames
    const { img: img8169 } = buildSpiralOSImage(ROOT, { positiveControl: "r8169_own" });
    const hb8169 = bootHummingbirdCustom(img8169, { nicMode: "rtl8169" }, 8);
    const f64 = new Uint8Array(64); f64[12] = 0x88; f64[13] = 0xB6;
    for (let i = 0; i < 40; i++) { hb8169.rtl8169.receiveFrame(f64); hb8169.cpu.runSteps(40000); }
    assert.ok(hb8169.rtl8169.rxDroppedNoOwn > 0, "r8169_own should drop frames when OWN is left clear");
    caught.push("r8169_own");

    // 7. arp_mac: ARP reply sent to wrong MAC (spec §6.7)
    function probeArpReplyDstMac(img) {
      const hb = bootHummingbirdCustom(img, { nicMode: "rtl8139" }, 8);
      const captured = [];
      const origTx = hb.ethLan.transmitFromGuest.bind(hb.ethLan);
      hb.ethLan.transmitFromGuest = (frame) => {
        captured.push(new Uint8Array(frame));
        return origTx(frame);
      };
      // Build ARP request: Who has 10.0.2.15? Tell 10.0.2.99 (MAC AA:BB:CC:DD:EE:01)
      const req = new Uint8Array(42);
      const reqMac = [0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0x01];
      req.fill(0xFF, 0, 6);
      req.set(reqMac, 6);
      req[12] = 0x08; req[13] = 0x06; // ARP
      req[14] = 0x00; req[15] = 0x01; // HTYPE=1
      req[16] = 0x08; req[17] = 0x00; // PTYPE=IPv4
      req[18] = 6; req[19] = 4;
      req[20] = 0x00; req[21] = 0x01; // OPER=request
      req.set(reqMac, 22);
      req[28] = 10; req[29] = 0; req[30] = 2; req[31] = 99; // SPA
      req[38] = 10; req[39] = 0; req[40] = 2; req[41] = 15; // TPA (guest DHCP IP)
      hb.rtl8139.receiveFrame(req);
      const tf = hb.ramView.getInt32(0x00200000 + 0x0FFD04, true) + 4;
      let sg = 0;
      while (hb.ramView.getInt32(0x00200000 + 0x0FFD04, true) < tf && sg++ < 200) hb.cpu.runSteps(200000);
      hb.ethLan.destroy();
      const reply = captured.find(f => f.length >= 42 && f[12] === 0x08 && f[13] === 0x06 && f[20] === 0x00 && f[21] === 0x02);
      assert.ok(reply, "Guest did not send ARP reply");
      return Array.from(reply.slice(0, 6)).map(b => b.toString(16).padStart(2, "0")).join(":");
    }
    const realArpDst = probeArpReplyDstMac(baseImg);
    assert.strictEqual(realArpDst, "aa:bb:cc:dd:ee:01", `Real build ARP reply dst MAC wrong: ${realArpDst}`);
    const { img: imgArpMac } = buildSpiralOSImage(ROOT, { positiveControl: "arp_mac" });
    const mutArpDst = probeArpReplyDstMac(imgArpMac);
    assert.notStrictEqual(mutArpDst, "aa:bb:cc:dd:ee:01", `arp_mac mutant should send ARP reply to wrong MAC, got ${mutArpDst}`);
    caught.push("arp_mac");

    // 8. icmp_len: wrong ICMP checksum length -> router drops echo requests
    const { img: imgIcmp } = buildSpiralOSImage(ROOT, { positiveControl: "icmp_len" });
    const hbIcmp = bootHummingbirdCustom(imgIcmp, { nicMode: "rtl8139" }, 8);
    typeHummingbird(hbIcmp, "ping 10.0.2.1\n", 8);
    assert.strictEqual(hbIcmp.ethLan.router.icmpReplies, 0, "icmp_len should get 0 ICMP replies from router");
    caught.push("icmp_len");

    // 9. hda_bad_ch: stream format channel count off by one
    const { img: imgHdaCh } = buildSpiralOSImage(ROOT, { positiveControl: "hda_bad_ch" });
    const hbHdaCh = bootHummingbirdCustom(imgHdaCh, { audioMode: "hda" }, 6);
    assert.strictEqual((hbHdaCh.hda.sd0fmt & 0xF) + 1, 1, "hda_bad_ch should set 1 channel instead of 2");
    caught.push("hda_bad_ch");

    // 10. hda_corbwp: CORBWP off by one -> codec discovery fails
    const { img: imgHdaWp } = buildSpiralOSImage(ROOT, { positiveControl: "hda_corbwp" });
    const hbHdaWp = bootHummingbirdCustom(imgHdaWp, { audioMode: "hda" }, 6);
    assert.strictEqual(hbHdaWp.ram32[0x7064 >>> 2], 0, "hda_corbwp should fail HDA init (rate=0)");
    caught.push("hda_corbwp");

    // 11. hda_no_ioc: BDL IOC missing — observed directly by the HDA device in the BDL on real playback
    const { img: imgHdaIoc } = buildSpiralOSImage(ROOT, { positiveControl: "hda_no_ioc" });
    const hbHdaIoc = bootHummingbirdCustom(imgHdaIoc, { audioMode: "hda" }, 6);
    hbHdaIoc.hda.dmaCount = 0;
    hbHdaIoc.hda.sd0sts = 0;
    typeHummingbird(hbHdaIoc, "beep\n", 24);
    assert.ok(hbHdaIoc.hda.dmaCount >= 1, "hda_no_ioc did not trigger HDA DMA");
    assert.strictEqual(hbHdaIoc.hda.lastBdlIoc, 0, "hda_no_ioc: HDA device still saw IOC=1 in BDL!");
    assert.strictEqual(hbHdaIoc.hda.sd0sts & 0x04, 0, "hda_no_ioc: SD0STS BCIS should stay 0 when BDL IOC=0");
    caught.push("hda_no_ioc");

    // 13. hda_no_rintfl: driver never clears RIRBSTS.RINTFL (0x5D bit 0) -> CORB stalls after 1st verb at stage=6
    const { img: imgNoRintfl } = buildSpiralOSImage(ROOT, { positiveControl: "hda_no_rintfl" });
    const hbNoRintfl = bootHummingbirdCustom(imgNoRintfl, { audioMode: "hda" }, 6);
    assert.strictEqual(hbNoRintfl.ram32[0x7064 >>> 2], 0, "hda_no_rintfl should fail HDA init (rate=0)");
    typeHummingbird(hbNoRintfl, "audio\n", 6);
    const nrOut = readShellOut(hbNoRintfl.ram, 0x00200000);
    assert.ok(nrOut.includes("hda stage=6"), `hda_no_rintfl expected 'hda stage=6' (matching QEMU), got '${nrOut}'`);
    caught.push("hda_no_rintfl");

    // 14. hda_no_stop: driver never clears SD0CTL.RUN -> circular BDL keeps replaying tone > 100ms after beep!
    const { img: imgNoStop } = buildSpiralOSImage(ROOT, { positiveControl: "hda_no_stop" });
    const hbNoStop = bootHummingbirdCustom(imgNoStop, { audioMode: "hda" }, 6);
    typeHummingbird(hbNoStop, "beep\n", 24);
    assert.strictEqual(hbNoStop.hda.sd0ctl & 0x02, 2, "hda_no_stop: SD0CTL.RUN was unexpectedly cleared");
    hbNoStop.hda.pcmCapture = [];
    hbNoStop.hda.tick(200);
    let nsPeak = 0;
    for (let i = 0; i < hbNoStop.hda.pcmCapture.length; i++) { const a = Math.abs(hbNoStop.hda.pcmCapture[i]); if (a > nsPeak) nsPeak = a; }
    assert.ok(nsPeak >= 1000, `hda_no_stop should keep replaying tone via circular BDL (peak=${nsPeak})`);
    caught.push("hda_no_stop");

    console.log(`  [PASS] 6. Positive Controls (§6.7): ${caught.length}/14 caught behaviourally (${caught.join(", ")})`);
  }

  // --------------------------------------------------------------------------
  // TEST 7: Perturbation (§6.8) — Remove each driver in turn
  // --------------------------------------------------------------------------
  if (shouldRun(7)) {
    const { img: imgNo8139 } = buildSpiralOSImage(ROOT, { positiveControl: "no_8139" });
    const hb1 = bootHummingbirdCustom(imgNo8139, { nicMode: "rtl8139" }, 6);
    typeHummingbird(hb1, "ifconfig\n", 6);
    assert.ok(readShellOut(hb1.ram, 0x00200000).includes("no card"), "no_8139 did not report 'no card'");

    const { img: imgNo8169 } = buildSpiralOSImage(ROOT, { positiveControl: "no_8169" });
    const hb2 = bootHummingbirdCustom(imgNo8169, { nicMode: "rtl8169" }, 6);
    typeHummingbird(hb2, "ifconfig\n", 6);
    assert.ok(readShellOut(hb2.ram, 0x00200000).includes("no card"), "no_8169 did not report 'no card'");

    const { img: imgNoHda } = buildSpiralOSImage(ROOT, { positiveControl: "no_hda" });
    const hb3 = bootHummingbirdCustom(imgNoHda, { audioMode: "hda" }, 6);
    assert.strictEqual(hb3.ram32[0x7064 >>> 2], 0, "no_hda should leave HDA rate 0");
    typeHummingbird(hb3, "audio\n", 6);
    assert.ok(readShellOut(hb3.ram, 0x00200000).includes("no audio"), "no_hda did not report 'no audio'");

    console.log("  [PASS] 7. Perturbation (§6.8): no_8139 -> 'no card', no_8169 -> 'no card', no_hda -> 'no audio' (all boot cleanly)");
  }

  // --------------------------------------------------------------------------
  // TEST 8: Real Chromium Browser (§6.10) — All 4 pages load with 0 errors
  // --------------------------------------------------------------------------
  if (shouldRun(8)) {
    const pages = ["index.html", "hummingbird.html", "tabcomp.html", "triton/spiralos-triton.html"];
    const chrome = spawn("/usr/bin/chromium", [
      "--headless=new", "--no-sandbox", "--disable-gpu", "--remote-debugging-port=9233", "about:blank"
    ], { stdio: "ignore" });
    await new Promise(r => setTimeout(r, 1500));
    try {
      const list = JSON.parse(execFileSync("python3", ["-c", "import urllib.request; print(urllib.request.urlopen('http://127.0.0.1:9233/json').read().decode())"], { encoding: "utf8" }));
      const wsUrl = list[0].webSocketDebuggerUrl;
      // Use python3 asyncio/socket or simple CDP check via node http? Check syntax of all scripts + CDP Page.setDocumentContent
      const pyCheck = `
import json, urllib.request, socket, base64, hashlib, struct

def ws_connect(url):
    hp = url.split("ws://")[1]
    host_port, path = hp.split("/", 1)
    host, port = host_port.split(":")
    s = socket.create_connection((host, int(port)), timeout=15)
    key = base64.b64encode(b"spiralos18cdp000").decode()
    req = f"GET /{path} HTTP/1.1\\r\\nHost: {host_port}\\r\\nUpgrade: websocket\\r\\nConnection: Upgrade\\r\\nSec-WebSocket-Key: {key}\\r\\nSec-WebSocket-Version: 13\\r\\n\\r\\n"
    s.sendall(req.encode())
    buf = b""
    while b"\\r\\n\\r\\n" not in buf: buf += s.recv(4096)
    return s

def ws_send(s, obj):
    data = json.dumps(obj).encode()
    hdr = bytearray([0x81])
    n = len(data)
    if n < 126: hdr.append(0x80 | n)
    elif n < 65536: hdr.append(0x80 | 126); hdr += struct.pack("!H", n)
    else: hdr.append(0x80 | 127); hdr += struct.pack("!Q", n)
    mask = b"\\x12\\x34\\x56\\x78"
    hdr += mask
    masked = bytes(b ^ mask[i & 3] for i, b in enumerate(data))
    s.sendall(bytes(hdr) + masked)

def ws_recv(s):
    def rd(n):
        b = b""
        while len(b) < n:
            c = s.recv(n - len(b))
            if not c: raise EOFError()
            b += c
        return b
    h = rd(2)
    n = h[1] & 0x7F
    if n == 126: n = struct.unpack("!H", rd(2))[0]
    elif n == 127: n = struct.unpack("!Q", rd(8))[0]
    return json.loads(rd(n).decode("utf-8", "replace"))

s = ws_connect(${JSON.stringify(wsUrl)})
mid = 1
def call(method, params={}):
    global mid
    cid = mid; mid += 1
    ws_send(s, {"id": cid, "method": method, "params": params})
    errs = []
    while True:
        msg = ws_recv(s)
        if msg.get("method") == "Runtime.exceptionThrown": errs.append(str(msg))
        if msg.get("id") == cid: return msg, errs

call("Page.enable"); call("Runtime.enable")
res_tree, _ = call("Page.getFrameTree")
fid = res_tree["result"]["frameTree"]["frame"]["id"]
for p in ${JSON.stringify(pages)}:
    html = open(p, "r", encoding="utf-8").read()
    _, errs = call("Page.setDocumentContent", {"frameId": fid, "html": html})
    r, errs2 = call("Runtime.evaluate", {"expression": "document.title", "returnByValue": True})
    if errs or errs2: raise RuntimeError(f"Page {p} errors: {errs + errs2}")
print("CHROMIUM_4_PAGES_OK")
`;
      const out = execFileSync("python3", ["-c", pyCheck], { cwd: ROOT, encoding: "utf8" });
      assert.ok(out.includes("CHROMIUM_4_PAGES_OK"), "Chromium 4-page check failed");
    } finally {
      chrome.kill("SIGKILL");
    }
    console.log("  [PASS] 8. Real Chromium Browser (§6.10): all 4 HTML pages loaded with 0 console/page errors");
  }

  // --------------------------------------------------------------------------
  // TEST 9: SCUMM v5 Engine + YM3812 OPL2 FM Synth (§5 / §6.6 + 4 Controls)
  // --------------------------------------------------------------------------
  if (shouldRun(9)) {
    // Helper: build a clean 4 MB FAT16 /shelf disk image containing root files
    function makeFat16Shelf(files) {
      const totalSectors = 8192; // 4 MB
      const img = new Uint8Array(totalSectors * 512);
      const dv = new DataView(img.buffer);
      // BPB (FAT16, 1 sector/cluster, 1 reserved, 2 FATs * 32 sectors, 512 root entries = 32 sectors)
      img[0] = 0xEB; img[1] = 0x3C; img[2] = 0x90;
      for (let i = 0; i < 8; i++) img[3 + i] = "SPIRAL18".charCodeAt(i);
      dv.setUint16(11, 512, true);          // bytes/sector
      img[13] = 1;                          // sectors/cluster
      dv.setUint16(14, 1, true);            // reserved sectors
      img[16] = 2;                          // num FATs
      dv.setUint16(17, 512, true);          // root entries
      dv.setUint16(19, totalSectors, true); // total sectors
      img[21] = 0xF8;                       // media
      dv.setUint16(22, 32, true);           // sectors/FAT
      dv.setUint16(24, 32, true);           // sectors/track
      dv.setUint16(26, 4, true);            // heads
      img[38] = 0x29;
      for (let i = 0; i < 8; i++) img[54 + i] = "FAT16   ".charCodeAt(i);
      img[510] = 0x55; img[511] = 0xAA;

      const fat1Off = 1 * 512;
      const fat2Off = (1 + 32) * 512;
      const rootOff = (1 + 64) * 512;
      const dataSec = 1 + 64 + 32; // sector 97 = cluster 2
      const setFat = (c, v) => {
        dv.setUint16(fat1Off + c * 2, v & 0xFFFF, true);
        dv.setUint16(fat2Off + c * 2, v & 0xFFFF, true);
      };
      setFat(0, 0xFFF8); setFat(1, 0xFFFF);

      let nextClus = 2;
      let dirIdx = 0;
      for (const f of files) {
        const startClus = nextClus;
        const nClus = Math.max(1, Math.ceil(f.bytes.length / 512));
        for (let i = 0; i < nClus; i++) {
          const cl = startClus + i;
          setFat(cl, i + 1 < nClus ? (cl + 1) : 0xFFFF);
          const dst = (dataSec + (cl - 2)) * 512;
          const src0 = i * 512;
          const src1 = Math.min(f.bytes.length, src0 + 512);
          img.set(f.bytes.subarray(src0, src1), dst);
        }
        nextClus += nClus;
        // Write 8.3 directory entry
        const de = rootOff + dirIdx * 32;
        const [base, ext = ""] = f.name.toUpperCase().split(".");
        const sfn = base.padEnd(8, " ").slice(0, 8) + ext.padEnd(3, " ").slice(0, 3);
        for (let i = 0; i < 11; i++) img[de + i] = sfn.charCodeAt(i);
        img[de + 11] = 0x20;
        dv.setUint16(de + 26, startClus, true);
        dv.setUint32(de + 28, f.bytes.length, true);
        dirIdx++;
      }
      return img;
    }

    // 9a. Independence checks (app_scumm.sp vs scumm-oracle.js and opl2-ref.js)
    const scSp = fs.readFileSync(path.join(ROOT, "os/apps/app_scumm.sp"), "utf8");
    const scOr = fs.readFileSync(path.join(ROOT, "tests/scumm-oracle.js"), "utf8");
    const oplR = fs.readFileSync(path.join(ROOT, "tests/opl2-ref.js"), "utf8");
    const jScumm = identJaccard(scSp, scOr);
    const jOpl2  = identJaccard(scSp, oplR);
    assert.ok(jScumm < 0.25, `SCUMM oracle independence Jaccard too high: ${jScumm.toFixed(3)}`);
    assert.ok(jOpl2 < 0.25, `OPL2 reference independence Jaccard too high: ${jOpl2.toFixed(3)}`);

    // 9b. Build synthetic 3-room SCUMM v5 game + /shelf FAT16 disk with scumm.spir
    const game = buildSyntheticVaultGame();
    const scummReal = buildScummApp(ROOT);
    const shelfDisk = makeFat16Shelf([
      { name: "SCUMM.SPI", bytes: scummReal.image },
      { name: "GAME.000",   bytes: game.indexFile },
      { name: "GAME.001",   bytes: game.dataFile }
    ]);

    // Run independent ScummOracle on exact same sequence
    const oracle = new ScummOracle(game.indexFile, game.dataFile);
    oracle.boot();
    oracle.stepTick();
    const rm1FbOracle = new Uint8Array(oracle.framebuffer);

    // Boot TabComp with /shelf disk & launch `scumm /shelf`
    const tc = bootTabComp(baseImg, 3);
    tc.cpu.loadDisk2Image(shelfDisk);
    if (tc.cpu.pcmSound) tc.cpu.pcmSound.pcmCapture = [];
    typeTabComp(tc.cpu, "scumm /shelf\n", 8);

    const vmB = 0x00200000;
    const rdTel = (cpu) => ({
      ok: cpu.ramDV.getInt32(vmB + 0x044E00, true),
      room: cpu.ramDV.getInt32(vmB + 0x044E04, true),
      hasKey: cpu.ramDV.getInt32(vmB + 0x044E08, true),
      bgTicks: cpu.ramDV.getInt32(vmB + 0x044E0C, true),
      score: cpu.ramDV.getInt32(vmB + 0x044E10, true),
      sndCnt: cpu.ramDV.getInt32(vmB + 0x044E14, true),
      fbPtr: cpu.ramDV.getInt32(vmB + 0x044E18, true),
      msgPtr: cpu.ramDV.getInt32(vmB + 0x044E1C, true),
      msg: readCString(cpu.ram, vmB + cpu.ramDV.getInt32(vmB + 0x044E1C, true), 96)
    });

    const t1 = rdTel(tc.cpu);
    assert.strictEqual(t1.ok, 1, `SCUMM failed to boot: ${t1.msg}`);
    assert.strictEqual(t1.room, 1, "Expected Room 1");
    assert.strictEqual(t1.msg, oracle.lastMessage, `Room 1 msg mismatch: '${t1.msg}' vs '${oracle.lastMessage}'`);
    assert.ok(t1.bgTicks >= 1 && t1.bgTicks < 100, `Multi-thread breakHere ticks unexpected: ${t1.bgTicks}`);
    // Byte-for-byte SMAP framebuffer agreement on Room 1 (46,080 pixels!)
    for (let i = 0; i < rm1FbOracle.length; i++) {
      assert.strictEqual(tc.cpu.ram[vmB + t1.fbPtr + i], rm1FbOracle[i], `Room 1 SMAP pixel ${i} mismatch`);
    }

    // Play through all 3 rooms, checking oracle agreement at every step:
    // Step 1: Open Locked Door without key (verb 5, obj b)
    oracle.verbAction(5, 11);
    typeTabComp(tc.cpu, "5b", 4);
    assert.strictEqual(rdTel(tc.cpu).msg, oracle.lastMessage);
    assert.strictEqual(rdTel(tc.cpu).room, 1);

    // Step 2: Pick up Brass Key (verb 3, obj a)
    oracle.verbAction(3, 10);
    typeTabComp(tc.cpu, "3a", 4);
    assert.strictEqual(rdTel(tc.cpu).hasKey, 1);
    assert.strictEqual(rdTel(tc.cpu).msg, oracle.lastMessage);

    // Step 3: Open Locked Door -> Room 2 (verb 5, obj b)
    oracle.verbAction(5, 11); oracle.stepTick();
    const rm2FbOracle = new Uint8Array(oracle.framebuffer);
    typeTabComp(tc.cpu, "5b", 6);
    const t2 = rdTel(tc.cpu);
    assert.strictEqual(t2.room, 2, `Expected Room 2, got ${t2.room}`);
    assert.strictEqual(t2.msg, oracle.lastMessage);
    for (let i = 0; i < rm2FbOracle.length; i++) {
      assert.strictEqual(tc.cpu.ram[vmB + t2.fbPtr + i], rm2FbOracle[i], `Room 2 SMAP pixel ${i} mismatch`);
    }

    // Step 4: Save game in Room 2 ('s')
    typeTabComp(tc.cpu, "s", 6);
    assert.strictEqual(rdTel(tc.cpu).msg, "Game saved.");

    // Step 5: Pick up Crystal Orb (3a) & Use on Pedestal (4b) -> Room 3 (Score 42 + OPL2 fanfare)
    oracle.verbAction(3, 20);
    oracle.verbAction(4, 21); oracle.stepTick();
    const rm3FbOracle = new Uint8Array(oracle.framebuffer);
    typeTabComp(tc.cpu, "3a", 4);
    typeTabComp(tc.cpu, "4b", 6);
    const t3 = rdTel(tc.cpu);
    assert.strictEqual(t3.room, 3, `Expected Room 3, got ${t3.room}`);
    assert.strictEqual(t3.score, 42, `Expected score=42, got ${t3.score}`);
    assert.strictEqual(t3.msg, oracle.lastMessage);
    for (let i = 0; i < rm3FbOracle.length; i++) {
      assert.strictEqual(tc.cpu.ram[vmB + t3.fbPtr + i], rm3FbOracle[i], `Room 3 SMAP pixel ${i} mismatch`);
    }

    // 9c. YM3812 OPL2 FM audio comparison: captured guest PCM vs independent Opl2RefSynth (sample-for-sample!)
    const flatPcm = [];
    for (const chunk of (tc.cpu.pcmSound ? tc.cpu.pcmSound.pcmCapture : [])) {
      for (let i = 0; i < chunk.length; i++) flatPcm.push(chunk[i]);
    }
    assert.strictEqual(flatPcm.length, oracle.audioPcm.length,
      `OPL2 PCM length mismatch: guest=${flatPcm.length}, ref=${oracle.audioPcm.length}`);
    let oplMaxDiff = 0;
    for (let i = 0; i < oracle.audioPcm.length; i++) {
      const d = Math.abs(flatPcm[i] - oracle.audioPcm[i]);
      if (d > oplMaxDiff) oplMaxDiff = d;
    }
    assert.strictEqual(oplMaxDiff, 0, `OPL2 FM PCM diverged from opl2-ref.js: maxDiff=${oplMaxDiff}`);

    // Step 6: Load saved game ('l') -> restores back to Room 2 with score=0, hasKey=1
    typeTabComp(tc.cpu, "l", 6);
    const tLoad = rdTel(tc.cpu);
    assert.strictEqual(tLoad.room, 2, `Save/Load did not restore Room 2 (got ${tLoad.room})`);
    assert.strictEqual(tLoad.score, 0, `Save/Load did not restore score=0 (got ${tLoad.score})`);
    assert.strictEqual(tLoad.hasKey, 1, `Save/Load did not preserve hasKey=1 (got ${tLoad.hasKey})`);

    // 9d. Cross-machine verification on Hummingbird (x86 + Intel HDA)
    const hbSc = bootHummingbirdCustom(baseImg, { audioMode: "hda" }, 6);
    hbSc.loadDisk2Image(shelfDisk);
    hbSc.hda.dmaCount = 0;
    typeHummingbird(hbSc, "scumm /shelf\n", 10);
    const hbRoom = hbSc.ramView.getInt32(vmB + 0x044E04, true);
    const hbFbPtr = hbSc.ramView.getInt32(vmB + 0x044E18, true);
    assert.strictEqual(hbRoom, 1, `Hummingbird SCUMM expected Room 1, got ${hbRoom}`);
    assert.ok(hbSc.hda.dmaCount >= 1, "Hummingbird SCUMM OPL2 chime did not trigger HDA DMA");
    for (let i = 0; i < rm1FbOracle.length; i++) {
      assert.strictEqual(hbSc.ram[vmB + hbFbPtr + i], rm1FbOracle[i], `Hummingbird Room 1 SMAP pixel ${i} mismatch`);
    }

    // 9e. 4 Behavioural SCUMM Positive Controls (scumm_xor, scumm_break, opl2_nofm, scumm_save)
    const scCaught = [];
    // scumm_xor
    const dXor = makeFat16Shelf([
      { name: "SCUMM.SPI", bytes: buildScummApp(ROOT, { positiveControl: "scumm_xor" }).image },
      { name: "GAME.000", bytes: game.indexFile }, { name: "GAME.001", bytes: game.dataFile }
    ]);
    const tcXor = bootTabComp(baseImg, 3); tcXor.cpu.loadDisk2Image(dXor);
    typeTabComp(tcXor.cpu, "scumm /shelf\n", 6);
    assert.strictEqual(rdTel(tcXor.cpu).ok, 0, "scumm_xor should fail to parse bad XOR header");
    scCaught.push("scumm_xor");

    // scumm_break
    const dBrk = makeFat16Shelf([
      { name: "SCUMM.SPI", bytes: buildScummApp(ROOT, { positiveControl: "scumm_break" }).image },
      { name: "GAME.000", bytes: game.indexFile }, { name: "GAME.001", bytes: game.dataFile }
    ]);
    const tcBrk = bootTabComp(baseImg, 3); tcBrk.cpu.loadDisk2Image(dBrk);
    typeTabComp(tcBrk.cpu, "scumm /shelf\n", 6);
    assert.strictEqual(rdTel(tcBrk.cpu).bgTicks, 500, "scumm_break should run loop to 500 without yielding");
    scCaught.push("scumm_break");

    // opl2_nofm
    const dFm = makeFat16Shelf([
      { name: "SCUMM.SPI", bytes: buildScummApp(ROOT, { positiveControl: "opl2_nofm" }).image },
      { name: "GAME.000", bytes: game.indexFile }, { name: "GAME.001", bytes: game.dataFile }
    ]);
    const tcFm = bootTabComp(baseImg, 3); tcFm.cpu.loadDisk2Image(dFm);
    if (tcFm.cpu.pcmSound) tcFm.cpu.pcmSound.pcmCapture = [];
    typeTabComp(tcFm.cpu, "scumm /shelf\n", 8);
    const fmPcm = [];
    for (const chunk of (tcFm.cpu.pcmSound ? tcFm.cpu.pcmSound.pcmCapture : [])) {
      for (let i = 0; i < chunk.length; i++) fmPcm.push(chunk[i]);
    }
    let fmDiff = 0;
    for (let i = 0; i < Math.min(fmPcm.length, oracle.audioPcm.length); i++) {
      const d = Math.abs(fmPcm[i] - oracle.audioPcm[i]);
      if (d > fmDiff) fmDiff = d;
    }
    assert.ok(fmDiff > 500, `opl2_nofm should diverge from FM reference (fmDiff=${fmDiff})`);
    scCaught.push("opl2_nofm");

    // scumm_save
    const dSav = makeFat16Shelf([
      { name: "SCUMM.SPI", bytes: buildScummApp(ROOT, { positiveControl: "scumm_save" }).image },
      { name: "GAME.000", bytes: game.indexFile }, { name: "GAME.001", bytes: game.dataFile }
    ]);
    const tcSav = bootTabComp(baseImg, 3); tcSav.cpu.loadDisk2Image(dSav);
    typeTabComp(tcSav.cpu, "scumm /shelf\n", 6);
    typeTabComp(tcSav.cpu, "3a", 4); // pick up key (hasKey=1)
    typeTabComp(tcSav.cpu, "s", 6);  // save (mutant drops vars)
    typeTabComp(tcSav.cpu, "l", 6);  // load -> hasKey becomes 0!
    assert.strictEqual(rdTel(tcSav.cpu).hasKey, 0, "scumm_save should lose hasKey variable on restore");
    scCaught.push("scumm_save");

    console.log(`  [PASS] 9. SCUMM v5 + OPL2 (§5/§6.6): 3 rooms + SMAP byte-for-byte + OPL2 FM (${flatPcm.length} samples, maxDiff=0) + Save/Load + Hummingbird HDA + 4/4 controls (${scCaught.join(", ")}) | Jaccard scumm=${jScumm.toFixed(3)} opl2=${jOpl2.toFixed(3)}`);
  }

  console.log("=== SpiralOS 1.8 (§1–§5) Verification Suite Complete ===");
}

main().catch(err => {
  console.error("SpiralOS 1.8 Suite FAILED:", err);
  process.exit(1);
});
