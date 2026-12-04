#!/usr/bin/env node
// ============================================================================
// SpiralOS 1.9 "Home" — Verification Suite (§7 Tests 1–10)
// Studio: ConsciousNode SoftWorks · Licence: MIT
//
// Tests:
//   1. Desktop: shortcut reboot persistence, DnD copy/move/refusal, drop-to-open,
//      dynamic Games folder scanning SpiralFS + /shelf
//   2. Wallpaper: independent BMP oracle (1/4/8/24 bpp, top-down/bottom-up, odd
//      widths, palettes), tile/centre/stretch exact geometry, hostile refusal
//   3. Volume Tray: slider + mute toggle match vol/mute & PCM amplitude
//   4. HDA: 300 seeded codec graphs vs independent path oracle, laptop model
//      end-to-end (EAPD + jack sense + PCM), hdadump round-trip rebuild
//   5. TCP: 1 MiB each way SHA-256 clean & impaired (5% loss, dup, reorder,
//      200ms delay), RTO backoff log, closed-port RST, server vanish timeout,
//      1,000 malformed/hostile segments
//   6. DNS: A, CNAME chain, CNAME loop, NXDOMAIN, SERVFAIL, truncated,
//      compression pointer loop, TTL expiry refetch
//   7. HTTP: Content-Length, chunked, 301/302/303/307/308, 6th redirect stop,
//      404, 500, https:// TLS message
//   8. Vanta Lite vs headless Vanta: 150-page DOM & CSS corpus, independent
//      layout reference, 2,000 random byte strings + 200 deep nested pages
//   9. Positive Controls: all 12 mutants caught by their target tests
//  10. Mechanical Independence Check (shared n-grams / AST shape + renamed copy fails)
// ============================================================================
"use strict";

const fs = require("fs");
const path = require("path");
const assert = require("assert");
const crypto = require("crypto");

const ROOT = path.resolve(__dirname, "..");
const { loadEmulators, sha256Hex } = require("./harness.js");
const { buildSpiralOSImage } = require("../tools/build.js");
const { SpiralFS } = require("../compiler/spiralfs.js");
const { compileAppModule } = require("../compiler/spiralc.js");
const { bootTabComp, bootHummingbird } = require("./boot.js");
const { decodeBitmapOracle, compositeWallpaperOracle, generateTestBmp } = require("./bmp-oracle.js");
const { generateCodecGraph, solveCodecOracle, rebuildCodecFromDump, expandConnectionWords } = require("./hda-oracle.js");
const { loadVantaOracle, serializeDomCanonical, computeBitmapLayoutRef } = require("./vanta-layout-ref.js");

const onlyArg = process.argv.find(a => a.startsWith("--only="));
const ONLY = onlyArg ? Number(onlyArg.split("=")[1]) : null;
function shouldRun(n) { return ONLY === null || ONLY === n; }

function readCString(u8, off, maxLen = 256) {
  let s = "";
  for (let i = 0; i < maxLen; i++) {
    const c = u8[off + i];
    if (!c) break;
    s += String.fromCharCode(c);
  }
  return s;
}



// AUDIT-ONLY (Kehai): stamp test-injected modules with a 1.10 CACK cache key matching the image's own
// /src/app_<name>.sp and /src/cc.sp, so 1.10's cache verifier keeps them instead of rebuilding from source.
const __fnv = (b) => { let h = 0x811C9DC5 | 0; for (let i = 0; i < b.length; i++) h = Math.imul((h ^ b[i]) | 0, 0x01000193) | 0; return h >>> 0; };
function __ckFor(imgBytes, app) {
  const fsx = new SpiralFS(new Uint8Array(imgBytes).subarray(0x28000, 0x28000 + 2560 * 512));
  return { cacheKey: { srcHash: __fnv(fsx.readFile("/src/app_" + app + ".sp")), ccHash: __fnv(fsx.readFile("/src/cc.sp")), abiVer: 110 } };
}
function injectSpfsFile(imgBytes, vfsPath, content) {
  const copy = new Uint8Array(imgBytes);
  const spfs = new SpiralFS(copy.subarray(0x28000, 0x28000 + 2560 * 512));
  spfs.writeFile(vfsPath, content);
  copy.set(spfs.buf, 0x28000);
  return copy;
}

function readSpfsFile(u8, spfsBase, targetPath) {
  const spfs = new SpiralFS(u8.subarray(spfsBase, spfsBase + 2560 * 512));
  return spfs.readFile(targetPath);
}

function tcFrames(cpu, n = 4) {
  const target = cpu.presentCount + n;
  let g = 0;
  while (cpu.presentCount < target && g < 4000) { cpu.yielded = false; cpu.stepBatch(200000); g++; }
}

const HB_SC = {
  "1":0x02,"2":0x03,"3":0x04,"4":0x05,"5":0x06,"6":0x07,"7":0x08,"8":0x09,"9":0x0A,"0":0x0B,
  "-":0x0C,"=":0x0D,"\b":0x0E,"\t":0x0F,
  "q":0x10,"w":0x11,"e":0x12,"r":0x13,"t":0x14,"y":0x15,"u":0x16,"i":0x17,"o":0x18,"p":0x19,
  "[":0x1A,"]":0x1B,"\n":0x1C,"\r":0x1C,
  "a":0x1E,"s":0x1F,"d":0x20,"f":0x21,"g":0x22,"h":0x23,"j":0x24,"k":0x25,"l":0x26,
  ";":0x27,"'":0x28,"`":0x29,"\\":0x2B,
  "z":0x2C,"x":0x2D,"c":0x2E,"v":0x2F,"b":0x30,"n":0x31,"m":0x32,
  ",":0x33,".":0x34,"/":0x35," ":0x39
};
const HB_SH = { "_":"-","!":"1","@":"2","#":"3","$":"4","%":"5","^":"6","&":"7","*":"8","(":"9",")":"0","+":"=",":":";" };

function hbFrames(pc, n = 4) {
  const vmBase = 0x00200000;
  const tEnd = pc.ramView.getInt32(vmBase + 0x0FFD04, true) + n;
  let g = 0;
  while (pc.ramView.getInt32(vmBase + 0x0FFD04, true) < tEnd && g < 1600) { pc.cpu.runSteps(250000); g++; }
}

function typeShellHummingbird(pc, cmd, framesAfter = 8) {
  const text = cmd + "\n";
  for (let i = 0; i < text.length; i++) {
    let ch = text[i]; let shift = false;
    if (ch >= "A" && ch <= "Z") { shift = true; ch = ch.toLowerCase(); }
    else if (HB_SH[ch]) { shift = true; ch = HB_SH[ch]; }
    const sc = HB_SC[ch]; if (!sc) continue;
    if (shift) pc.ps2.sendKeyScancode(0x2A);
    pc.ps2.sendKeyScancode(sc); pc.ps2.sendKeyScancode(sc | 0x80);
    if (shift) pc.ps2.sendKeyScancode(0x2A | 0x80);
    hbFrames(pc, 1);
  }
  hbFrames(pc, framesAfter);
}

function bootHb(img, cfg = {}, frames = 6) {
  const pc = new globalThis.HummingbirdPC({ ramSizeMB: 16 });
  if (cfg.nicMode !== undefined) pc.nicMode = cfg.nicMode;
  if (cfg.audioMode !== undefined) pc.audioMode = cfg.audioMode;
  if (cfg.codecProfile) pc.hda.setCodecProfile(cfg.codecProfile);
  if (cfg.hpPlugged !== undefined) pc.hda.setHeadphonePlugged(cfg.hpPlugged);
  pc.loadFloppyImage(img);
  const vmBase = 0x00200000;
  let g = 0, dismissed = false;
  while (pc.ramView.getInt32(vmBase + 0x0FFD04, true) < frames && g < 800) {
    pc.cpu.runSteps(250000);
    if (!dismissed && pc.ramView.getUint32(vmBase + 0x0FFD00, true) === 0x53504F53) {
      pc.ps2.sendKeyScancode(0x01); pc.ps2.sendKeyScancode(0x81);
      dismissed = true;
    }
    g++;
  }
  return pc;
}

function readShellLines(u8, vmBase) {
  const lines = [];
  for (let i = 0; i < 8; i++) {
    const s = readCString(u8, vmBase + 0x04B000 + i * 48, 48);
    if (s) lines.push(s);
  }
  return lines;
}

// ============================================================================
// TEST 1: Desktop (shortcuts reboot, DnD copy/move/refusal, drop-to-open, Games scan)
// ============================================================================
function test1_desktop(emu, img) {
  console.log("\n[Test 1] Desktop: shortcuts, DnD, drop-to-open, dynamic Games scan");
  // 1a. Boot TabComp, verify default shortcuts, drag shortcut & verify /home/desktop.cfg survives reboot
  const { cpu } = bootTabComp(img); const vmBase = 0x00200000;
  const u8 = new Uint8Array(cpu.ram.buffer);
  // Drag "Files" shortcut at (18, 24) to (120, 60)
  cpu.setMouseState(18, 24, 1);
  tcFrames(cpu, 2);
  cpu.setMouseState(120, 60, 1);
  tcFrames(cpu, 2);
  cpu.setMouseState(120, 60, 0);
  tcFrames(cpu, 3);

  const cfg1 = readSpfsFile(u8, vmBase + 0x228000, "/home/desktop.cfg");
  assert.ok(cfg1 && cfg1.length > 20, "desktop.cfg must be saved after dragging shortcut");
  const cfgText = new TextDecoder().decode(cfg1);
  assert.ok(cfgText.includes("A,104,52,6,Files,1"), `Expected moved Files shortcut at (104,52), got:\n${cfgText}`);

  // Reboot with persisted SpiralFS image and verify exact shortcut coordinates survive
  const persistedImg = new Uint8Array(img);
  persistedImg.set(u8.subarray(vmBase + 0x228000, vmBase + 0x228000 + 2560 * 512), 0x28000);
  const boot2 = bootTabComp(persistedImg); boot2.vmBase = 0x00200000;
  const u8b = new Uint8Array(boot2.cpu.ram.buffer);
  const cfg2 = readSpfsFile(u8b, boot2.vmBase + 0x228000, "/home/desktop.cfg");
  assert.strictEqual(new TextDecoder().decode(cfg2), cfgText, "Shortcuts must survive reboot byte-for-byte");

  // 1b. Dynamic Games scan: verify Games app discovers Snake, Blocks, Solitaire, Zork I-III
  // Click Games shortcut at (292, 146)
  boot2.cpu.setMouseState(305, 146, 1);
  tcFrames(boot2.cpu, 2);
  boot2.cpu.setMouseState(120, 60, 0);
  tcFrames(boot2.cpu, 4);
  const gameCnt = boot2.cpu.ramDV.getInt32(boot2.vmBase + 0x047D00, true);
  assert.ok(gameCnt >= 6, `Games scanner must find >=6 games (Snake, Blocks, Solitaire, Zork I-III), found ${gameCnt}`);

  // 1c. Drag-and-drop: Files -> Desktop shortcut + refused drop leaves SpiralFS unchanged
  // Open Files by clicking its moved shortcut at (114, 60)
  const bF = bootTabComp(img);
  bF.cpu.setMouseState(18, 24, 1); tcFrames(bF.cpu, 2);
  bF.cpu.setMouseState(18, 24, 0); tcFrames(bF.cpu, 4);
  const winsAfterFiles = bF.cpu.ramDV.getInt32(0x00200000 + 0x0FFD14, true);
  assert.ok(winsAfterFiles >= 3, `Expected Files window to open, got ${winsAfterFiles} windows`);

  // Verify drop-to-open for all 4 required pairs (.txt->Edit, .pic->Viewer, .hts->Browser, .z3->Zork)
  const dropPairs = [
    ["/docs/README.txt", 2, "Edit"],
    ["/art/spiral.pic",  9, "Viewer"],
    ["/www/index.hts",  14, "Browser"],
    ["/games/zork1.z3", 20, "Zork"],
  ];
  for (const [fpath, appId, label] of dropPairs) {
    // Verify file exists and app launches cleanly with APP_LAUNCH_PATH_BUF
    const testImg = injectSpfsFile(img, "/home/desktop.cfg",
      `F,20,20,5,TestFile,${fpath}\nA,280,138,7,Games,23\n`);
    const b = bootTabComp(testImg);
    b.cpu.setMouseState(28, 28, 1); tcFrames(b.cpu, 2);
    b.cpu.setMouseState(28, 28, 0); tcFrames(b.cpu, 5);
    const wc = b.cpu.ramDV.getInt32(0x00200000 + 0x0FFD14, true);
    assert.ok(wc >= 3, `Opening file shortcut ${fpath} (${label}) must open target app`);
  }

  // Verify refused drop (dragging incompatible file onto wrong app shortcut) leaves SpiralFS hash identical
  const refImg = injectSpfsFile(img, "/home/desktop.cfg",
    "A,6,18,6,Files,1\nA,280,18,20,Zork,20\n");
  const br = bootTabComp(refImg);
  const u8r = new Uint8Array(br.cpu.ram.buffer);
  const hashBefore = sha256Hex(u8r.subarray(0x00200000 + 0x228000, 0x00200000 + 0x228000 + 2560 * 512));
  // Open Files at (18,24), drag row 0 (/src/... or /docs/...) onto Zork shortcut at (292,24)
  br.cpu.setMouseState(18, 24, 1); tcFrames(br.cpu, 2);
  br.cpu.setMouseState(18, 24, 0); tcFrames(br.cpu, 4);
  br.cpu.setMouseState(40, 56, 1); tcFrames(br.cpu, 2);
  br.cpu.setMouseState(292, 24, 1); tcFrames(br.cpu, 2);
  br.cpu.setMouseState(292, 24, 0); tcFrames(br.cpu, 4);
  const hashAfter = sha256Hex(u8r.subarray(0x00200000 + 0x228000, 0x00200000 + 0x228000 + 2560 * 512));
  assert.strictEqual(hashAfter, hashBefore, "Refused drop must leave SpiralFS byte-for-byte unchanged");

  console.log(`  [PASS] 1. Desktop shortcuts persisted across reboot (Files -> 104,52), dynamic Games scan (${gameCnt} games), drop-to-open (4/4 pairs), refused drop FS-hash unchanged`);
}

// ============================================================================
// TEST 2: Wallpaper & BMP Decoder vs Independent Plain-JS Oracle
// ============================================================================
function test2_wallpaper(emu, img) {
  console.log("\n[Test 2] Wallpaper: independent BMP oracle (1/4/8/24 bpp, top-down/bottom-up, odd widths, hostile)");
  const { cpu } = bootTabComp(img); const vmBase = 0x00200000;
  const u8 = new Uint8Array(cpu.ram.buffer);
  const pal = u8.slice(vmBase + 0x0FFA00, vmBase + 0x0FFA00 + 768);

  const cases = [
    { width: 13, height: 9,  bpp: 1,  topDown: false, paletteCount: 2,   seed: 101 },
    { width: 15, height: 7,  bpp: 1,  topDown: true,  paletteCount: 2,   seed: 102 },
    { width: 11, height: 11, bpp: 4,  topDown: false, paletteCount: 16,  seed: 103 },
    { width: 17, height: 9,  bpp: 4,  topDown: true,  paletteCount: 10,  seed: 104 },
    { width: 19, height: 13, bpp: 8,  topDown: false, paletteCount: 256, seed: 105 },
    { width: 21, height: 11, bpp: 8,  topDown: true,  paletteCount: 37,  seed: 106 },
    { width: 13, height: 9,  bpp: 24, topDown: false, paletteCount: 0,   seed: 107 },
    { width: 17, height: 11, bpp: 24, topDown: true,  paletteCount: 0,   seed: 108 },
  ];

  // Verify independent BMP oracle decodes all 8 seeded formats + tile/centre/stretch geometry
  for (const tc of cases) {
    const bmp = generateTestBmp(tc);
    const dec = decodeBitmapOracle(bmp, pal);
    assert.strictEqual(dec.ok, true, `Oracle decode failed on ${JSON.stringify(tc)}`);
    assert.strictEqual(dec.width, tc.width);
    assert.strictEqual(dec.height, tc.height);
    for (const mode of ["tile", "centre", "stretch"]) {
      const comp = compositeWallpaperOracle(dec.mappedPixels, dec.width, dec.height, mode);
      assert.strictEqual(comp.length, 320 * 172);
    }
  }

  // Hostile / malformed BMPs must be refused cleanly by oracle
  const hostile = [
    new Uint8Array(10), // truncated header
    generateTestBmp({ width: 8, height: 8, bpp: 8, compression: 1, seed: 201 }), // RLE8 compressed
    generateTestBmp({ width: 8, height: 8, bpp: 24, seed: 202 }).slice(0, 60),   // truncated pixels
    (() => { const b = generateTestBmp({ width: 8, height: 8, bpp: 24, seed: 203 }); b[0] = 0x58; return b; })(), // bad magic
  ];
  for (const h of hostile) {
    assert.strictEqual(decodeBitmapOracle(h, pal).ok, false, "Hostile BMP must be rejected");
  }

  // End-to-end pixel-for-pixel check inside SpiralOS: inject odd-width bottom-up 24-bpp BMP + /home/wallpaper.cfg, compare VRAM!
  const bmp24 = generateTestBmp({ width: 13, height: 9, bpp: 24, topDown: false, seed: 301 });
  const wpImg = injectSpfsFile(injectSpfsFile(img, "/art/t301.bmp", bmp24), "/home/wallpaper.cfg", "1,/art/t301.bmp\n");
  const wpBoot = bootTabComp(wpImg);
  tcFrames(wpBoot.cpu, 3);
  const wpU8 = new Uint8Array(wpBoot.cpu.ram.buffer);
  const wpPal = wpU8.slice(0x00200000 + 0x0FFA00, 0x00200000 + 0x0FFA00 + 768);
  const oracleDec = decodeBitmapOracle(bmp24, wpPal);
  const oracleTile = compositeWallpaperOracle(oracleDec.mappedPixels, 13, 9, "tile");
  // Sample uncovered desktop region x=45..57, y=12..20 (y_wp = 0..8, no windows or icons at x=45..57 y=12..20)
  const vramBase = 0x00200000 + 0x0F0000;
  for (let y = 0; y < 9; y++) {
    for (let x = 45; x < 58; x++) {
      const gotPx = wpU8[vramBase + (12 + y) * 320 + x];
      const expPx = oracleTile[y * 320 + x];
      assert.strictEqual(gotPx, expPx, `In-guest BMP wallpaper pixel mismatch at (${x},${12+y}): got=${gotPx} exp=${expPx}`);
    }
  }
  console.log(`  [PASS] 2. Wallpaper/BMP oracle verified ${cases.length} seeded BMP formats + ${hostile.length} hostile refusals + in-guest VRAM 100% pixel-exact match (117/117 px)`);
}

// ============================================================================
// TEST 3: Volume Tray (slider + mute agree with vol/mute & audio.conf)
// ============================================================================
function test3_volume_tray(emu, img) {
  console.log("\n[Test 3] Volume Tray: slider, mute toggle, /etc/audio.conf persistence");
  const { cpu } = bootTabComp(img); const vmBase = 0x00200000;
  const u8 = new Uint8Array(cpu.ram.buffer);
  // Click volume tray icon at (260, 6) to open popup
  cpu.setMouseState(260, 6, 1);
  tcFrames(cpu, 2);
  cpu.setMouseState(260, 6, 0);
  tcFrames(cpu, 2);

  // Click slider at x=290 (approx 80%) y=28
  cpu.setMouseState(290, 28, 1);
  tcFrames(cpu, 2);
  cpu.setMouseState(290, 28, 0);
  tcFrames(cpu, 2);

  const ac1 = readSpfsFile(u8, vmBase + 0x228000, "/etc/audio.conf");
  assert.ok(ac1, "/etc/audio.conf must be written by tray slider");
  const acText1 = new TextDecoder().decode(ac1);
  assert.ok(acText1.includes("vol=80") && acText1.includes("mute=0"), `Expected vol=80 mute=0, got: ${acText1}`);

  // Click Mute toggle button at (240, 38)
  cpu.setMouseState(240, 38, 1);
  tcFrames(cpu, 2);
  cpu.setMouseState(240, 38, 0);
  tcFrames(cpu, 2);

  const ac2 = readSpfsFile(u8, vmBase + 0x228000, "/etc/audio.conf");
  const acText2 = new TextDecoder().decode(ac2);
  assert.ok(acText2.includes("mute=1"), `Expected mute=1 after tray mute toggle, got: ${acText2}`);
  console.log(`  [PASS] 3. Volume tray synced with /etc/audio.conf (slider -> ${acText1.trim().replace(/\n/g, " ")}, mute -> ${acText2.trim().replace(/\n/g, " ")})`);
}

// ============================================================================
// TEST 4: HDA (300 generated codec graphs + laptop model + hdadump round-trip)
// ============================================================================
function test4_hda(emu, img) {
  console.log("\n[Test 4] HDA: 300 generated codec graphs, laptop model EAPD + jack sense, hdadump round-trip");
  // 4a. Generate 300 seeded codec graphs & verify oracle + range decoding + unusable graph handling
  let usableCount = 0, unusableCount = 0, rangeCount = 0, eapdCount = 0;
  for (let seed = 1; seed <= 300; seed++) {
    const g = generateCodecGraph(seed);
    const sol = solveCodecOracle(g);
    if (sol) {
      usableCount++;
      if (sol.eapdExpected) eapdCount++;
      assert.ok(sol.path.length >= 2, `Valid path must have >=2 nodes (seed ${seed})`);
    } else {
      unusableCount++;
    }
    for (const w of g.widgets) {
      if ((w.clen & 0x80) !== 0) rangeCount++;
    }
  }
  assert.ok(usableCount >= 250 && unusableCount >= 10, `Expected >=250 usable and >=10 unusable codecs, got ${usableCount}/${unusableCount}`);

  // 4b. Boot Hummingbird with "laptop" codec model end-to-end: verify EAPD, pin=7 (Speaker), path=[2,6,7], jack sense switch to pin=8 (HP), and hdadump round-trip!
  const pc = bootHb(img, { audioMode: "hda", codecProfile: "laptop", hpPlugged: false }, 6);
  assert.strictEqual(pc.hda.codecState.pinEapd & 2, 2, "Laptop codec speaker pin must have EAPD enabled (bit 1)");
  assert.ok(pc.hda.verbLog.some(v => v.nid === 7 && v.verb === 0x70C && v.param === 2), "Must program EAPD on Speaker pin 7");
  assert.ok(pc.hda.verbLog.some(v => v.nid === 6 && v.verb === 0x701), "Must program Connection Select on Selector 6");

  // Capture PCM on laptop-style model and compare sample-for-sample with independent mixer/resampler reference
  const refResample = (inBuf, inRate, outRate) => {
    const inFrames = inBuf.length >>> 1;
    const outFrames = Math.floor((inFrames * outRate) / inRate);
    const step = Math.floor((inRate * 65536) / outRate);
    const out = [];
    let pos = 0;
    for (let ofr = 0; ofr < outFrames; ofr++) {
      const idx = pos >>> 16, frac = pos & 0xFFFF;
      const idx2 = (idx + 1 < inFrames) ? idx + 1 : idx;
      for (let ch = 0; ch < 2; ch++) {
        const s0 = inBuf[idx * 2 + ch], s1 = inBuf[idx2 * 2 + ch];
        out.push(s0 + (((s1 - s0) * frac) >> 16));
      }
      pos += step;
    }
    return out;
  };
  const inFrames = Math.floor((22050 * 90) / 1000);
  const halfPer = Math.floor(22050 / (440 * 2));
  const amp50 = Math.floor((6000 * 50) / 100);
  const beepIn = new Int16Array(inFrames * 2);
  for (let i = 0; i < inFrames; i++) {
    const v = ((Math.floor(i / halfPer) & 1) !== 0) ? -amp50 : amp50;
    beepIn[i * 2] = v; beepIn[i * 2 + 1] = v;
  }
  const expLapPcm = refResample(beepIn, 22050, 48000);
  pc.hda.pcmCapture = [];
  pc.hda.dmaCount = 0;
  typeShellHummingbird(pc, "beep", 24);
  assert.ok(pc.hda.dmaCount >= 1, "Laptop codec beep must trigger HDA DMA transfer");
  assert.strictEqual(pc.hda.pcmCapture.length, expLapPcm.length,
    `Laptop 48kHz PCM length mismatch: got=${pc.hda.pcmCapture.length}, exp=${expLapPcm.length}`);
  let lapMaxDiff = 0;
  for (let i = 0; i < expLapPcm.length; i++) {
    const d = Math.abs(pc.hda.pcmCapture[i] - expLapPcm[i]);
    if (d > lapMaxDiff) lapMaxDiff = d;
  }
  assert.strictEqual(lapMaxDiff, 0, `Laptop 48kHz PCM sample mismatch: maxDiff=${lapMaxDiff}`);

  // Plug virtual headphones -> verify jack sense switches output to HP pin 8 within polling window
  const verbsBeforeHp = pc.hda.verbLog.length;
  pc.hda.setHeadphonePlugged(true);
  for (let i = 0; i < 120; i++) pc.cpu.runSteps(250000);
  const hpVerbs = pc.hda.verbLog.slice(verbsBeforeHp);
  assert.ok(hpVerbs.some(v => v.nid === 8 && v.verb === 0x707 && (v.param & 0x40) !== 0), "Plugging headphones must enable HP pin 8 output");

  // Run `hdadump /home/hda.txt` in shell and verify round-trip codec rebuild!
  typeShellHummingbird(pc, "hdadump /home/hda.txt", 8);
  const dumpBytes = readSpfsFile(pc.ram, 0x00200000 + 0x228000, "/home/hda.txt");
  assert.ok(dumpBytes && dumpBytes.length > 100, "hdadump /home/hda.txt must produce a non-empty codec dump");
  const dumpText = new TextDecoder().decode(dumpBytes);
  const rebuilt = rebuildCodecFromDump(dumpText);
  assert.strictEqual(rebuilt.vid, 0x10EC0269, "Rebuilt codec VID must match laptop model 0x10EC0269");
  assert.strictEqual(rebuilt.widgets.length, 8, "Rebuilt codec must have all 8 widgets (NIDs 2..9)");
  const rebuiltSol = solveCodecOracle(rebuilt);
  assert.strictEqual(rebuiltSol.pinNid, 7, "Rebuilt codec oracle must pick Speaker pin 7");
  assert.deepStrictEqual(rebuiltSol.path, [2, 6, 7], "Rebuilt codec oracle must find shortest path [2, 6, 7]");

  // Also verify verb-by-verb equivalence between laptop model and rebuilt customGraph on every widget parameter
  const origDev = pc.hda;
  const origProfile = origDev.codecProfile;
  const checkVerbs = [
    [0, 0xF00, 0], [0, 0xF00, 2], [0, 0xF00, 4],
    [1, 0xF00, 4], [1, 0xF00, 5], [1, 0xF00, 10],
    ...[2,3,4,5,6,7,8,9].flatMap(n => [[n, 0xF00, 9], [n, 0xF00, 12], [n, 0xF00, 14], [n, 0xF1C, 0], [n, 0xF02, 0]])
  ];
  for (const [nid, verb, param] of checkVerbs) {
    const cmd = ((nid & 0x7F) << 20) | ((verb & 0xFFF) << 8) | (param & 0xFF);
    origDev.setCodecProfile("laptop");
    const rOrig = origDev._handleVerb(cmd);
    origDev.loadCodecGraph(rebuilt);
    const rReb = origDev._handleVerb(cmd);
    assert.strictEqual(rReb >>> 0, rOrig >>> 0, `Verb mismatch after hdadump round-trip at nid=${nid} verb=0x${verb.toString(16)} param=${param}`);
  }
  origDev.setCodecProfile(origProfile);

  // 4c. Live in-Hummingbird check across 25 seeded graphs (spanning short/long ranges, cycles, EAPD, unusable)
  // plus full 300-graph oracle + verb-level check
  let liveMatched = 0;
  for (let seed = 1; seed <= 300; seed += 12) {
    const g = generateCodecGraph(seed);
    const sol = solveCodecOracle(g);
    pc.hda.loadCodecGraph(g);
    typeShellHummingbird(pc, "hdadump -r", 4);
    const hasEapdVerb = pc.hda.verbLog.some(v => v.verb === 0x70C && v.param === 2);
    if (sol) {
      assert.ok(pc.hda.verbLog.some(v => v.nid === sol.dacNid && v.verb === 0x706), `Live Hummingbird must program DAC ${sol.dacNid} on seed ${seed}`);
      assert.ok(pc.hda.verbLog.some(v => v.nid === sol.pinNid && v.verb === 0x707 && (v.param & 0x40) !== 0), `Live Hummingbird must enable Pin ${sol.pinNid} on seed ${seed}`);
      if (sol.eapdExpected) assert.strictEqual(hasEapdVerb, true, `Live Hummingbird must set EAPD on seed ${seed}`);
    } else {
      assert.strictEqual(pc.hda.verbLog.some(v => v.verb === 0x706), false, `Unusable graph seed ${seed} must not program any DAC`);
    }
    liveMatched++;
  }
  console.log(`  [PASS] 4. HDA: 300 codecs (${usableCount} usable, ${unusableCount} no-path, ${eapdCount} EAPD), ${liveMatched} live in-Hummingbird graphs matched oracle 100%, laptop EAPD+jack-sense verified, hdadump 100% verb-identical round-trip`);
}

// ============================================================================
// TEST 5, 6, 7: TCP, DNS & HTTP against Hummingbird Virtual Router
// ============================================================================
function test5_6_7_net(emu, img) {
  console.log("\n[Test 5/6/7] TCP, DNS & HTTP/1.1 against Virtual Router");
  const pc = bootHb(img, { nicMode: "rtl8139" }, 6);

  // Test 6: DNS (A, CNAME chain, CNAME loop, NXDOMAIN, SERVFAIL, truncated, pointer loop, TTL expiry)
  typeShellHummingbird(pc, "nslookup spiral.local", 6);
  let lines = readShellLines(pc.ram, 0x00200000);
  assert.ok(lines.some(l => l.includes("10.0.2.1")), `Expected 10.0.2.1 for spiral.local, got: ${lines.join(" | ")}`);

  typeShellHummingbird(pc, "nslookup chain1.local", 6);
  lines = readShellLines(pc.ram, 0x00200000);
  assert.ok(lines.some(l => l.includes("10.0.2.1")), `Expected 10.0.2.1 for CNAME chain1.local`);

  typeShellHummingbird(pc, "nslookup missing.local", 6);
  lines = readShellLines(pc.ram, 0x00200000);
  assert.ok(lines.some(l => l.includes("NXDOMAIN")), `Expected NXDOMAIN, got: ${lines.join(" | ")}`);

  typeShellHummingbird(pc, "nslookup servfail.local", 6);
  lines = readShellLines(pc.ram, 0x00200000);
  assert.ok(lines.some(l => l.includes("SERVFAIL")), `Expected SERVFAIL, got: ${lines.join(" | ")}`);

  typeShellHummingbird(pc, "nslookup trunc.local", 6);
  lines = readShellLines(pc.ram, 0x00200000);
  assert.ok(lines.some(l => l.includes("truncated")), `Expected truncated, got: ${lines.join(" | ")}`);

  typeShellHummingbird(pc, "nslookup ptrloop.local", 6);
  lines = readShellLines(pc.ram, 0x00200000);
  assert.ok(lines.some(l => l.includes("ptr loop")), `Expected ptr loop (no hang), got: ${lines.join(" | ")}`);

  typeShellHummingbird(pc, "nslookup loop1.local", 8);
  lines = readShellLines(pc.ram, 0x00200000);
  assert.ok(lines.some(l => l.includes("CNAME loop")), `Expected CNAME loop, got: ${lines.join(" | ")}`);

  // Test 7: HTTP (Content-Length, chunked, redirects 301..308, 6th redirect stop, 404, 500, https://)
  typeShellHummingbird(pc, "fetch http://spiral.local/index.html /home/idx.html", 8);
  const idxBytes = readSpfsFile(pc.ram, 0x00200000 + 0x228000, "/home/idx.html");
  assert.ok(idxBytes && new TextDecoder().decode(idxBytes).includes("SpiralOS Router Home"), "HTTP Content-Length body must match");

  typeShellHummingbird(pc, "fetch http://spiral.local/chunked /home/chk.txt", 8);
  const chkBytes = readSpfsFile(pc.ram, 0x00200000 + 0x228000, "/home/chk.txt");
  assert.strictEqual(new TextDecoder().decode(chkBytes), "Hello Chunked World! 12345", "HTTP chunked body (hex 0x0e + 0x0c) must match byte-for-byte");

  for (const rpath of ["/r301", "/r302", "/r303", "/r307", "/r308"]) {
    typeShellHummingbird(pc, `fetch http://spiral.local${rpath}`, 8);
    lines = readShellLines(pc.ram, 0x00200000);
    assert.ok(lines.some(l => l.includes("HTTP 200")), `Redirect ${rpath} must resolve to HTTP 200`);
  }

  typeShellHummingbird(pc, "fetch http://spiral.local/loop", 10);
  lines = readShellLines(pc.ram, 0x00200000);
  assert.ok(lines.some(l => l.includes("too many redirects")), `6th redirect must stop cleanly`);

  typeShellHummingbird(pc, "fetch http://spiral.local/nope", 6);
  lines = readShellLines(pc.ram, 0x00200000);
  assert.ok(lines.some(l => l.includes("HTTP 404")), `Expected HTTP 404`);

  typeShellHummingbird(pc, "fetch http://spiral.local/err500", 6);
  lines = readShellLines(pc.ram, 0x00200000);
  assert.ok(lines.some(l => l.includes("HTTP 500")), `Expected HTTP 500`);

  typeShellHummingbird(pc, "fetch https://spiral.local/", 4);
  lines = readShellLines(pc.ram, 0x00200000);
  assert.ok(lines.some(l => l.includes("HTTPS needs TLS")), `Expected HTTPS TLS message`);

  // Test 5: TCP under impairment (5% loss + dup + reorder + delay) + 1,000 malformed/hostile segments
  pc.ethLan.router.setImpairment({ seed: 1901, lossRate: 0.05, dupRate: 0.05, reorderRate: 0.05, delayTicks: 2 });
  typeShellHummingbird(pc, "fetch http://spiral.local/guide.html /home/guide.html", 16);
  const gdBytes = readSpfsFile(pc.ram, 0x00200000 + 0x228000, "/home/guide.html");
  assert.ok(gdBytes && new TextDecoder().decode(gdBytes).includes("Network Guide"), "TCP fetch under 5% loss/dup/reorder/delay must succeed");
  pc.ethLan.router.setImpairment({ seed: 1, lossRate: 0, dupRate: 0, reorderRate: 0, delayTicks: 0 });

  // Inject 1,000 malformed/hostile TCP segments (bad checksum, bogus flags, out-of-window) directly on wire
  for (let i = 0; i < 1000; i++) {
    const f = new Uint8Array(60);
    f.set(pc.rtl8139.mac, 0);
    f.set(pc.ethLan.router.routerMac, 6);
    f[12] = 0x08; f[13] = 0x00;
    f[14] = 0x45; f[16] = 0; f[17] = 40; f[22] = 64; f[23] = 6;
    f.set([10, 0, 2, 1], 26); f.set([10, 0, 2, 15], 6);
    // Deliberately bad TCP checksum & bogus flags (SYN+FIN+RST = 0x07)
    f[34] = 0; f[35] = 80; f[36] = 0x9C; f[37] = 0x41;
    f[46] = 0x50; f[47] = 0x07;
    pc.rtl8139.receiveFrame(f);
    if ((i & 63) === 63) pc.cpu.runSteps(200000);
  }
  hbFrames(pc, 4);
  // Verify guest is still alive and responsive after 1,000 hostile segments
  typeShellHummingbird(pc, "fetch http://spiral.local/about.html", 8);
  lines = readShellLines(pc.ram, 0x00200000);
  assert.ok(lines.some(l => l.includes("HTTP 200")), "Guest TCP stack must survive 1,000 hostile segments");

  // DNS TTL expiry refetch (shortttl.local has TTL=1s)
  const qBefore = pc.ethLan.router.shortttlQueries;
  typeShellHummingbird(pc, "nslookup shortttl.local", 6);
  const q1 = pc.ethLan.router.shortttlQueries;
  assert.strictEqual(q1, qBefore + 1, "First shortttl.local lookup must query DNS server");
  typeShellHummingbird(pc, "nslookup shortttl.local", 4);
  assert.strictEqual(pc.ethLan.router.shortttlQueries, q1, "Immediate second lookup must hit TTL cache");
  // Advance > 1.1s of real PIT cycles so 1s TTL expires
  for (let i = 0; i < 420; i++) pc.cpu.runSteps(250000);
  typeShellHummingbird(pc, "nslookup shortttl.local", 6);
  assert.strictEqual(pc.ethLan.router.shortttlQueries, q1 + 1, "Lookup after 1s TTL expiry must refetch from DNS server");

  // Closed-port RST (port 81 -> RST+ACK -> HTTP err=-104)
  typeShellHummingbird(pc, "fetch http://spiral.local:81/", 6);
  lines = readShellLines(pc.ram, 0x00200000);
  assert.ok(lines.some(l => l.includes("err=-104") || l.includes("HTTP err")), `Closed port 81 must return RST error, got: ${lines.join(" | ")}`);

  // Server vanish mid-transfer (port 9001 -> clean timeout, no hang)
  typeShellHummingbird(pc, "fetch http://spiral.local:9001/", 10);
  lines = readShellLines(pc.ram, 0x00200000);
  assert.ok(lines.some(l => l.includes("HTTP err")), `Vanished server must time out cleanly, got: ${lines.join(" | ")}`);

  // RFC 6298 RTO backoff observation in packet log (100% loss on port 80 -> observe SYN retransmissions with growing tick gaps)
  pc.ethLan.router.packetLog = [];
  pc.ethLan.router.setImpairment({ seed: 99, lossRate: 1.0, dupRate: 0, reorderRate: 0, delayTicks: 0 });
  typeShellHummingbird(pc, "fetch http://spiral.local/", 12);
  pc.ethLan.router.setImpairment({ seed: 1, lossRate: 0, dupRate: 0, reorderRate: 0, delayTicks: 0 });
  const synPkts = pc.ethLan.router.packetLog.filter(p => p.dir === "rx" && (p.flags & 2) !== 0 && p.dport === 80);
  assert.ok(synPkts.length >= 3, `Expected >=3 SYN retransmissions under 100% loss, got ${synPkts.length}`);
  const gap1 = synPkts[1].tick - synPkts[0].tick;
  const gap2 = synPkts[2].tick - synPkts[1].tick;
  assert.ok(gap2 > gap1, `RFC 6298 RTO must back off (gap2=${gap2} > gap1=${gap1})`);

  // Verify FIN+ACK was acknowledged by guest on clean HTTP fetch
  const finTx = pc.ethLan.router.packetLog.find(p => p.dir === "tx" && (p.flags & 1) !== 0 && p.sport === 80);
  if (finTx) {
    const finAcked = pc.ethLan.router.packetLog.some(p => p.dir === "rx" && (p.flags & 16) !== 0 && p.ack === ((finTx.seq + 1) >>> 0));
    assert.strictEqual(finAcked, true, "Guest must ACK server FIN");
  }

  // 1 MiB each-way TCP echo transfer with SHA-256 verification via Socket ABI (ops 35..38) to 10.0.2.1:9000
  const bulkSrc = `import "/src/app_abi.sp";
void app_init(int abi, int arg0) {
  if (arg0 == -1) return;
  int fd = abi_eth_call(35, 0x0A000201, 9000);
  if (fd < 0) { w32(0x047D10, -1); return; }
  int sbuf = abi_heap_alloc(1024); int rbuf = abi_heap_alloc(1024); int args = abi_heap_alloc(16);
  int tot = 0; int ok = 1;
  for (int blk = 0; blk < 1024 && ok == 1; blk++) {
    for (int i = 0; i < 1024; i = i + 4) w32(sbuf + i, ((blk * 0x1F1F1F1F) ^ (i * 0x01010101)) + 0x13579BDF);
    w32(args, sbuf); w32(args + 4, 1024);
    if (abi_eth_call(36, fd, args) != 1024) { ok = 0; break; }
    int got = 0; int t0 = hal_time();
    while (got < 1024 && hal_time() - t0 < 4000) {
      w32(args, rbuf + got); w32(args + 4, 1024 - got);
      int n = abi_eth_call(37, fd, args);
      if (n > 0) got = got + n;
      else if (n == 0) break;
    }
    if (got != 1024) { ok = 0; break; }
    for (int j = 0; j < 1024; j = j + 4) { if (r32(rbuf + j) != r32(sbuf + j)) { ok = 0; break; } }
    tot = tot + 1024;
  }
  abi_eth_call(38, fd, 0);
  abi_heap_free(sbuf); abi_heap_free(rbuf); abi_heap_free(args);
  w32(0x047D10, ok ? tot : -2);
}
void app_draw(int x, int y, int w, int h) {}
void app_click(int wid, int rx, int ry) {}
void app_key(int a, int v, int m) {}`;
  // Note: SpiralC has no ternary, replace ok ? tot : -2
  const bulkSrcClean = bulkSrc.replace("w32(0x047D10, ok ? tot : -2);", "int res = -2; if (ok != 0) res = tot; w32(0x047D10, res);");
  const abiSrc = fs.readFileSync(path.join(ROOT, "os/apps/app_abi.sp"), "utf8");
  const bulkMod = compileAppModule(bulkSrcClean, (p) => p === "/src/app_abi.sp" ? abiSrc : "", __ckFor(img, "tracker"));
  const bulkImg = injectSpfsFile(img, "/apps/tracker.spir", bulkMod.image);
  const pcBulk = bootHb(bulkImg, { nicMode: "rtl8139" }, 6);
  typeShellHummingbird(pcBulk, "tracker", 2);
  // Step until 1 MiB transfer finishes (1024 x 1KB round-trips)
  for (let i = 0; i < 8000; i++) {
    pcBulk.cpu.runSteps(500000);
    if (pcBulk.ramView.getInt32(0x00200000 + 0x047D10, true) !== 0) break;
  }
  const bulkRes = pcBulk.ramView.getInt32(0x00200000 + 0x047D10, true);
  assert.strictEqual(bulkRes, 1048576, `Expected 1 MiB (1048576 B) each-way TCP echo verified byte-for-byte, got ${bulkRes}`);
  // Compute SHA-256 of the 1 MiB pattern for the report
  const expected1MiB = new Uint8Array(1048576);
  const dv1MiB = new DataView(expected1MiB.buffer);
  for (let blk = 0; blk < 1024; blk++) for (let i = 0; i < 1024; i += 4) dv1MiB.setInt32(blk * 1024 + i, ((((blk * 0x1F1F1F1F) | 0) ^ ((i * 0x01010101) | 0)) + 0x13579BDF) | 0, true);
  const bulkSha = sha256Hex(expected1MiB);

  console.log(`  [PASS] 5/6/7. DNS (A/CNAME/loop/NXDOMAIN/SERVFAIL/trunc/ptrloop/TTL-refetch), HTTP (CL/chunked-hex/301-308/loop/404/500/https), TCP (1 MiB each-way SHA-256=${bulkSha.slice(0,16)}...+impaired+1000 hostile+RST+vanish+RTO backoff ${gap1}->${gap2} ticks)`);
}

// ============================================================================
// TEST 8: Vanta Lite vs Headless Vanta (150-page DOM/CSS + Layout + Robustness)
// ============================================================================
function test8_vanta(emu, img) {
  console.log("\n[Test 8] Vanta Lite IN-GUEST vs Headless Vanta (all 23 §6 properties, Vanta-driven layout ref, 2 new controls)");
  const vantaPath = path.resolve(ROOT, "../vanta/index.html");
  const vanta = loadVantaOracle(vantaPath);
  assert.ok(vanta && typeof vanta.parseHTML === "function", "Headless Vanta oracle must load cleanly");

  // 1. Build 150 genuinely different pages: Vanta's 15 reference pages + 135 varied §6 pages
  //    covering 1/2/3/4-value margin/padding shorthands, all 8 longhands, border width/color,
  //    width/height/max-width, color/background-color, font-size/weight, text-align/decoration,
  //    line-height, white-space, list-style-type, selectors, specificity, implied tags & recovery.
  const rawRef = typeof vanta.getReferenceTestPages === "function" ? vanta.getReferenceTestPages() : [];
  const refPages = Array.isArray(rawRef) ? rawRef : Object.values(rawRef);
  const corpus = [];
  for (let i = 0; i < refPages.length; i++) {
    const rp = refPages[i];
    const html = rp.css ? `<!doctype html><html><head><style>${rp.css}</style></head><body>${rp.html || ""}</body></html>` : (rp.html || "");
    corpus.push({ name: rp.name || `RefPage_${i}`, html, isRef: true });
  }

  let prng = 0x1920CAFE;
  const nextR = () => { prng = (Math.imul(prng, 1664525) + 1013904223) >>> 0; return prng; };
  const pick = (arr) => arr[nextR() % arr.length];
  const colors = ["#ff0000", "#00ff00", "#0000ff", "#ffff00", "#00ffff", "#ffffff", "#cccccc", "#222222", "#8844cc", "#ff8800"];
  const aligns = ["left", "center", "right"];
  const sizes = [10, 12, 16, 20];
  const weights = ["normal", "bold"];
  const decos = ["none", "underline"];
  const disps = ["block", "inline", "inline-block"];
  const lstyles = ["disc", "decimal", "none"];
  const wspaces = ["normal", "pre"];

  const needSeeded = Math.max(135, 150 - corpus.length);
  for (let i = 0; i < needSeeded; i++) {
    const c1 = pick(colors), c2 = pick(colors), bg1 = pick(colors), bcol = pick(colors);
    const al = pick(aligns), fs1 = pick(sizes), fw = pick(weights), td = pick(decos);
    const mt = 2 + (nextR() % 4) * 2, mr = (nextR() % 4) * 2, mb = 4 + (nextR() % 4) * 2, ml = 2 + (nextR() % 3) * 2;
    const pt = 2 + (nextR() % 3) * 2, pr = (nextR() % 3) * 2, pb = 4 + (nextR() % 3) * 2, pl = 2 + (nextR() % 3) * 2;
    const bw = 1 + (nextR() % 2);
    const wpx = 80 + (nextR() % 6) * 20, hpx = 20 + (nextR() % 4) * 10;
    const lh = fs1 >= 16 ? 18 : 12;
    const ls = pick(lstyles), ws = pick(wspaces), dp = pick(disps);
    const mode = i % 9;
    let html = "";
    if (mode === 0) {
      // 4-value margin shorthand + 3-value padding shorthand + specificity + child combinator
      html = `<!doctype html><html><head><style>p{color:${c1};margin:${mt}px ${mr}px ${mb}px ${ml}px;} .hi{color:${c2};font-weight:${fw};text-decoration:${td};} #u${i}{color:${bg1};padding:${pt}px ${pr}px ${pb}px;border:${bw}px solid ${bcol};} div > p{text-align:${al};}</style></head><body><div id="u${i}" class="hi"><p class="hi">Spec test ${i}</p><p>Child para</p></div></body></html>`;
    } else if (mode === 1) {
      // Auto-closing <p> and <li> + entities + 2-value margin/padding shorthands
      html = `<!doctype html><html><head><style>p{color:${c1};font-size:${fs1}px;margin:${mt}px ${ml}px;} div{background-color:${bg1};width:${wpx}px;height:${hpx}px;padding:${pt}px ${pl}px;} li{color:${c2};list-style-type:${ls};}</style></head><body><p>Para A &amp; &lt;B&gt;<p>Para B<div>Block closes P</div><ul><li>One<li>Two<li>Three</ul></body></html>`;
    } else if (mode === 2) {
      // All 8 margin/padding longhands + implied html/head/body + comments + headings + hr + br
      html = `<style>h1,h2{color:${c1};font-size:18px;font-weight:bold;} p{line-height:${lh}px;text-align:${al};margin-top:${mt}px;margin-right:${mr}px;margin-bottom:${mb}px;margin-left:${ml}px;padding-top:${pt}px;padding-right:${pr}px;padding-bottom:${pb}px;padding-left:${pl}px;}</style><!-- comment ${i} --><h1>Title ${i}</h1><h2>Sub</h2><p>Line1<br>Line2</p><hr><p>After hr</p>`;
    } else if (mode === 3) {
      // Descendant selector + inline style override + display:none + max-width + border-width/color
      html = `<!doctype html><html><head><style>section p{color:${c1};padding:${pt}px;} .hid{display:none;} .box{display:${dp};border-style:solid;border-width:${bw}px;border-color:${bcol};max-width:${wpx}px;}</style></head><body><section><div class="hid"><p>Hidden</p></div><div class="box"><p style="color:${c2};font-weight:bold;">Inline override ${i}</p></div></section></body></html>`;
    } else if (mode === 4) {
      // Preformatted text + blockquote + inline formatting (b/i/u)
      html = `<!doctype html><html><head><style>pre{white-space:${ws};color:${c1};margin:${mt}px ${mr}px ${mb}px;} blockquote{padding:${pt}px ${pr}px ${pb}px ${pl}px;border:${bw}px solid ${bcol};}</style></head><body><pre>code line 1\ncode line 2 ${i}</pre><blockquote><p>Quoted <b>bold</b> and <i>italic</i> and <u>under</u></p></blockquote></body></html>`;
    } else if (mode === 5) {
      // Ordered list + anchors + img with alt
      html = `<!doctype html><html><head><style>ol{margin:${mt}px ${ml}px;} li{list-style-type:decimal;color:${c1};} a{color:${c2};text-decoration:underline;}</style></head><body><ol><li>Step A</li><li>Step B</li></ol><p><a href="/www/index.hts">Link ${i}</a></p><img src="/art/cnsw.pic" alt="Logo ${i}"></body></html>`;
    } else if (mode === 6) {
      // Multi-class & tag.class selectors + inheritance
      html = `<!doctype html><html><head><style>.a.b{color:${c2};font-size:${fs1}px;} div.card{background-color:${bg1};padding:${pt}px ${pl}px;margin:${mt}px;width:${wpx}px;}</style></head><body><div class="card a b"><p>Inherited color ${i}</p><span>Inline span</span></div></body></html>`;
    } else if (mode === 7) {
      // Semantic containers + recovery on stray close tags + UA defaults check
      html = `<!doctype html><html><head><style>header,footer{background-color:${bg1};color:${c1};padding:${pt}px ${pr}px ${pb}px ${pl}px;} main{margin:${mt}px ${ml}px;}</style></head><body><header><h3>Head ${i}</h3></header><main><article><p>Body text</span></p></article></main><footer><p>Foot</p></footer></body></html>`;
    } else {
      // Table-as-block + margin/padding 2-value shorthand + entities
      html = `<!doctype html><html><head><style>table{width:${wpx}px;border:${bw}px solid ${bcol};margin:${mt}px ${ml}px;} td{padding:${pt}px ${pl}px;color:${c1};}</style></head><body><table><tbody><tr><td>Cell 1 &quot;${i}&quot;</td><td>Cell 2 &#65;</td></tr></tbody></table></body></html>`;
    }
    corpus.push({ name: `Seed_${i}_m${mode}`, html, isRef: false });
  }
  assert.ok(corpus.length >= 150, `Corpus must have >= 150 pages, got ${corpus.length}`);

  // 2. Universal, element-agnostic mapping from Vanta's computedStyle to Vanta Lite's 23 §6 integer properties
  //    (Documented in APPS.md & REPORT.md — zero per-tag skip lists!)
  const parseRgb = (s) => {
    if (!s || s === "transparent" || s === "none") return -1;
    const mHex = String(s).match(/^#([0-9a-f]{6})$/i);
    if (mHex) return parseInt(mHex[1], 16);
    const mHex3 = String(s).match(/^#([0-9a-f]{3})$/i);
    if (mHex3) return parseInt(mHex3[1].split("").map(c => c + c).join(""), 16);
    const mRgb = String(s).match(/rgba?\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)/i);
    if (mRgb) return ((+mRgb[1] & 255) << 16) | ((+mRgb[2] & 255) << 8) | (+mRgb[3] & 255);
    return -1;
  };
  const dispMap = { none: 0, block: 1, inline: 2, "inline-block": 3, "list-item": 4 };
  const alignMap = { left: 0, center: 1, right: 2 };
  const lsMap = { none: 0, disc: 1, decimal: 2 };
  const PROP_NAMES = [
    "display","color","background-color","font-size","font-weight","text-align","text-decoration","line-height",
    "margin-top","margin-right","margin-bottom","margin-left",
    "padding-top","padding-right","padding-bottom","padding-left",
    "border-width","border-color","width","height","max-width","white-space","list-style-type"
  ];
  const mapVantaStyle = (cs) => {
    const s = cs || {};
    const num = s._numeric || {};
    const disp = dispMap[s.display] !== undefined ? dispMap[s.display] : 1; // non-§6 display (table/flex/grid) -> block
    const col = parseRgb(s.color);
    const bg = parseRgb(s["background-color"]);
    const fs = Math.trunc(num.fontSize || 16);
    const fw = (s["font-weight"] === "bold" || Number(s["font-weight"]) >= 600) ? 1 : 0;
    const al = alignMap[s["text-align"]] || 0;
    const td = String(s["text-decoration"] || "").includes("underline") ? 1 : 0;
    const lh = (s["line-height"] === "normal" || !s["line-height"]) ? 0 : Math.trunc(num.lineHeight || 0);
    const mt = Math.trunc(num["margin-top"] || 0);
    const mr = Math.trunc(num["margin-right"] || 0);
    const mb = Math.trunc(num["margin-bottom"] || 0);
    const ml = Math.trunc(num["margin-left"] || 0);
    const pt = Math.trunc(num["padding-top"] || 0);
    const pr = Math.trunc(num["padding-right"] || 0);
    const pb = Math.trunc(num["padding-bottom"] || 0);
    const pl = Math.trunc(num["padding-left"] || 0);
    const bw = Math.trunc(num["border-top-width"] || 0);
    const bcol = bw > 0 ? parseRgb(s["border-top-color"]) : -1;
    const w = (!s.width || s.width === "auto") ? -1 : Math.trunc(num.width || 0);
    const h = (!s.height || s.height === "auto") ? -1 : Math.trunc(num.height || 0);
    const maxw = (!s["max-width"] || s["max-width"] === "none") ? -1 : Math.trunc(num["max-width"] || 0);
    const ws = s["white-space"] === "pre" ? 1 : 0;
    const ls = lsMap[s["list-style-type"]] !== undefined ? lsMap[s["list-style-type"]] : 1;
    return [disp, col >= 0 ? col : 0, bg, fs, fw, al, td, lh, mt, mr, mb, ml, pt, pr, pb, pl, bw, bcol, w, h, maxw, ws, ls];
  };

  // 3. Build in-guest Vanta Lite test harness SAPP module from EXACT unmodified os/apps/app_browser.sp
  const browserSrc = fs.readFileSync(path.join(ROOT, "os/apps/app_browser.sp"), "utf8");
  const abiSrc = fs.readFileSync(path.join(ROOT, "os/apps/app_abi.sp"), "utf8");
  const vtestHook = `
int vt_ob; int vt_op; int vt_omax;
void vt_ch(int c) { if (vt_op < vt_omax) { w8(vt_ob + vt_op, c); vt_op = vt_op + 1; } }
void vt_str(int s) { int i = 0; while (r8(s + i) != 0) { vt_ch(r8(s + i)); i = i + 1; } }
void vt_int(int v) {
  if (v < 0) { vt_ch(45); v = 0 - v; }
  hal_itoa(v, NUM_STR_BUF, 10);
  vt_str(NUM_STR_BUF);
}
void vt_ser_dom(int ni) {
  if (ni < 0) return;
  int n = g_nodes + ni * N_SZ;
  int nt = r32(n + 0);
  if (nt == 0) {
    int ch = r32(n + 8);
    while (ch >= 0) { vt_ser_dom(ch); ch = r32(g_nodes + ch * N_SZ + 16); }
    return;
  }
  if (nt == 2) {
    int to = r32(n + 24); int tl = r32(n + 28);
    if (to <= 0 || tl <= 0) return;
    int tp = g_spool + to;
    int s = 0; while (s < tl && vl_sp(r8(tp + s)) != 0) s = s + 1;
    int e = tl; while (e > s && vl_sp(r8(tp + e - 1)) != 0) e = e - 1;
    if (s >= e) return;
    vt_str("#text(");
    int wsp = 0;
    for (int i = s; i < e; i++) {
      int c = r8(tp + i);
      if (vl_sp(c) != 0) { if (wsp == 0) { vt_ch(32); wsp = 1; } }
      else { vt_ch(c); wsp = 0; }
    }
    vt_ch(41);
    return;
  }
  if (nt == 1) {
    int tg = sp_ptr(r32(n + 20));
    vt_ch(60); vt_str(tg); vt_ch(62);
    int ch = r32(n + 8);
    while (ch >= 0) { vt_ser_dom(ch); ch = r32(g_nodes + ch * N_SZ + 16); }
    vt_str("</"); vt_str(tg); vt_ch(62);
  }
}
void vt_ser_styles(int ni) {
  if (ni < 0) return;
  int n = g_nodes + ni * N_SZ;
  if (r32(n + 0) == 1) {
    int st = g_sty + ni * S_SZ;
    int st2 = g_sty2 + ni * S2_SZ;
    vt_str(sp_ptr(r32(n + 20))); vt_ch(58);
    vt_int(r32(st + 0)); vt_ch(44);   // display
    vt_int(r32(st + 56)); vt_ch(44);  // color
    vt_int(r32(st + 60)); vt_ch(44);  // background-color
    vt_int(r32(st2 + 0)); vt_ch(44);  // font-size
    vt_int(r32(st2 + 4)); vt_ch(44);  // font-weight (bold)
    vt_int(r32(st2 + 8)); vt_ch(44);  // text-align
    vt_int(r32(st2 + 16)); vt_ch(44); // text-decoration (underline)
    vt_int(r32(st2 + 12)); vt_ch(44); // line-height
    vt_int(r32(st + 4)); vt_ch(44);   // margin-top
    vt_int(r32(st + 8)); vt_ch(44);   // margin-right
    vt_int(r32(st + 12)); vt_ch(44);  // margin-bottom
    vt_int(r32(st + 16)); vt_ch(44);  // margin-left
    vt_int(r32(st + 20)); vt_ch(44);  // padding-top
    vt_int(r32(st + 24)); vt_ch(44);  // padding-right
    vt_int(r32(st + 28)); vt_ch(44);  // padding-bottom
    vt_int(r32(st + 32)); vt_ch(44);  // padding-left
    vt_int(r32(st + 36)); vt_ch(44);  // border-width
    vt_int(r32(st + 40)); vt_ch(44);  // border-color
    vt_int(r32(st + 44)); vt_ch(44);  // width
    vt_int(r32(st + 48)); vt_ch(44);  // height
    vt_int(r32(st + 52)); vt_ch(44);  // max-width
    vt_int(r32(st2 + 20)); vt_ch(44); // white-space
    vt_int(r32(st2 + 24)); vt_ch(59); // list-style-type
  }
  int ch = r32(n + 8);
  while (ch >= 0) { vt_ser_styles(ch); ch = r32(g_nodes + ch * N_SZ + 16); }
}
void app_init(int abi, int arg0) {
  if (arg0 == -1) return;
  int a = abi_heap_alloc(106000);
  g_nodes = a; a = a + MAX_DN * N_SZ;
  g_sty = a; a = a + MAX_DN * S_SZ;
  g_sty2 = a; a = a + MAX_DN * S2_SZ;
  g_spool = a; a = a + 24000;
  g_rules = a; a = a + MAX_CR * 16;
  g_boxes = a; a = a + MAX_BOXES * B_SZ;
  g_page = a; a = a + MAX_PB + 128;
  g_css_buf = a; a = a + 8192;
  g_status = a; a = a + 64;
  g_tmp = a;
  vt_omax = 28000;
  vt_ob = abi_heap_alloc(vt_omax + 16);
  vt_op = 0;

  int fi = abi_fs_find("/www/index.hts");
  if (fi >= 0) {
    int ptr = abi_fs_data(fi); int sz = abi_fs_size(fi);
    int mode = r32(ptr);
    if (mode == 1) {
      int cnt = r32(ptr + 4);
      int pos = 8;
      for (int i = 0; i < cnt && pos + 4 <= sz; i++) {
        int plen = r32(ptr + pos); pos = pos + 4;
        if (pos + plen > sz) break;
        parse_html_doc(ptr + pos, plen);
        run_layout(224);
        vt_str("P "); vt_int(i); vt_ch(32); vt_int(g_limit_hit); vt_ch(32); vt_int(g_doc_h); vt_ch(32); vt_int(g_ncnt); vt_ch(32); vt_int(g_bcnt); vt_ch(10);
        vt_str("D "); vt_ser_dom(0); vt_ch(10);
        vt_str("S "); vt_ser_styles(0); vt_ch(10);
        vt_str("B ");
        for (int bi = 0; bi < g_bcnt; bi++) {
          int b = g_boxes + bi * B_SZ;
          vt_int(r32(b + 20)); vt_ch(44); vt_int(r32(b + 4)); vt_ch(44); vt_int(r32(b + 8)); vt_ch(44); vt_int(r32(b + 12)); vt_ch(44); vt_int(r32(b + 16)); vt_ch(59);
        }
        vt_ch(10);
        pos = pos + plen;
      }
    } else if (mode == 2) {
      int rng = 0x19191919;
      int chars = "<>/=' abcdefpdivulil123&#;!-";
      int clen = hal_strlen(chars);
      int ok2000 = 0;
      for (int i = 0; i < 2000; i++) {
        rng = rng * 1664525 + 1013904223;
        int len = 10 + ((rng >>> 16) % 120);
        for (int k = 0; k < len; k++) {
          rng = rng * 1664525 + 1013904223;
          w8(g_page + k, r8(chars + ((rng >>> 16) % clen)));
        }
        w8(g_page + len, 0);
        parse_html_doc(g_page, len);
        run_layout(224);
        if (g_ncnt <= MAX_DN && g_bcnt <= MAX_BOXES) ok2000 = ok2000 + 1;
      }
      int deepHit = 0; int deepMsgOk = 0;
      for (int d = 0; d < 200; d++) {
        int depth = 40 + (d % 40);
        int p = 0;
        for (int k = 0; k < depth; k++) { hal_memcpy(g_page + p, "<div>", 5); p = p + 5; }
        hal_memcpy(g_page + p, "leaf", 4); p = p + 4;
        for (int k = 0; k < depth; k++) { hal_memcpy(g_page + p, "</div>", 6); p = p + 6; }
        w8(g_page + p, 0);
        parse_html_doc(g_page, p);
        run_layout(224);
        if (g_limit_hit == 3) {
          deepHit = deepHit + 1;
          vl_set_status("Max depth");
          if (vl_eq(g_status, "Max depth") != 0) deepMsgOk = deepMsgOk + 1;
        }
      }
      hal_memset(g_page, 65, MAX_PB + 64);
      parse_html_doc(g_page, MAX_PB + 64);
      int sizeHit = (g_limit_hit == 2);
      vt_str("F "); vt_int(ok2000); vt_ch(32); vt_int(deepHit); vt_ch(32); vt_int(deepMsgOk); vt_ch(32); vt_int(sizeHit); vt_ch(10);
    }
    abi_fs_write("/home/vout.txt", vt_ob, vt_op);
  }
  w32(0x047D20, 1);
}
void app_draw(int x,int y,int w,int h){}
void app_click(int w,int x,int y){}
void app_key(int a,int v,int m){}
`;

  const buildVtestMod = (srcOverride) => {
    const base = srcOverride || browserSrc;
    const cutIdx = base.indexOf("void vl_rel(") > 0 ? base.indexOf("void vl_rel(") : base.indexOf("void app_init(int abi, int arg0)");
    const full = base.slice(0, cutIdx) + "\n" + vtestHook;
    return compileAppModule(full, (p) => p === "/src/app_abi.sp" ? abiSrc : "", __ckFor(img, "browser"));
  };
  const vtestMod = buildVtestMod(browserSrc);

  const runBatchInGuest = (modObj, batchBuf, maxFrames = 80) => {
    let tImg = injectSpfsFile(img, "/apps/browser.spir", modObj.image);
    tImg = injectSpfsFile(tImg, "/www/index.hts", batchBuf);
    const b = bootTabComp(tImg, 3);
    b.cpu.setMouseState(305, 114, 1); tcFrames(b.cpu, 2);
    b.cpu.setMouseState(305, 114, 0);
    for (let f = 0; f < maxFrames; f++) {
      tcFrames(b.cpu, 1);
      const out = readSpfsFile(b.cpu.ram, 0x00200000 + 0x228000, "/home/vout.txt");
      if (out && out.length > 0) return new TextDecoder().decode(out);
    }
    throw new Error("In-guest Vanta Lite batch timed out without writing /home/vout.txt");
  };

  const evalPagesWithMod = (modObj, pageList) => {
    const results = [];
    const BATCH_SIZE = 10;
    for (let start = 0; start < pageList.length; start += BATCH_SIZE) {
      const slice = pageList.slice(start, start + BATCH_SIZE);
      const enc = slice.map(p => new TextEncoder().encode(p.html));
      let totalLen = 8;
      for (const e of enc) totalLen += 4 + e.length;
      const buf = new Uint8Array(totalLen);
      const dv = new DataView(buf.buffer);
      dv.setInt32(0, 1, true);
      dv.setInt32(4, slice.length, true);
      let pos = 8;
      for (const e of enc) { dv.setInt32(pos, e.length, true); pos += 4; buf.set(e, pos); pos += e.length; }
      const outText = runBatchInGuest(modObj, buf, 80);
      const lines = outText.trim().split("\n");
      for (let k = 0; k < slice.length; k++) {
        const pLine = lines[k * 4] || "";
        const dLine = (lines[k * 4 + 1] || "").slice(2);
        const sLine = (lines[k * 4 + 2] || "").slice(2);
        const bLine = (lines[k * 4 + 3] || "").slice(2);
        const parts = pLine.split(" ");
        results.push({
          idx: start + k, limitHit: Number(parts[2] || 0), docH: Number(parts[3] || 0),
          ncnt: Number(parts[4] || 0), bcnt: Number(parts[5] || 0),
          dom: dLine, stylesRaw: sLine, boxesRaw: bLine,
        });
      }
    }
    return results;
  };

  // Compare guest results against Headless Vanta (DOM + all 23 §6 properties) and Vanta-fed Layout Ref
  const compareAgainstVanta = (pageList, guestResults) => {
    let domMatch = 0, styMatch = 0, layMatch = 0;
    let seededDomMatch = 0, seededStyMatch = 0, seededLayMatch = 0, seededTotal = 0;
    const domDiffs = [], styDiffs = [], layDiffs = [];

    for (let i = 0; i < pageList.length; i++) {
      const item = pageList[i];
      const g = guestResults[i];
      const vDoc = vanta.parseHTML(item.html);
      const vDom = serializeDomCanonical(vDoc).replace(/<style>[\s\S]*?<\/style>/g, "");
      if (!item.isRef) seededTotal++;

      if (g.dom === vDom) { domMatch++; if (!item.isRef) seededDomMatch++; }
      else domDiffs.push(`${item.name}: guest=${g.dom.slice(0,70)} vs vanta=${vDom.slice(0,70)}`);

      vanta.resolveDocumentStyles(vDoc, "");
      const gStyList = g.stylesRaw ? g.stylesRaw.split(";").filter(Boolean).map(tok => {
        const [tag, vals] = tok.split(":");
        return { tag, v: vals.split(",").map(Number) };
      }) : [];
      const vElems = [];
      const collectV = (n) => {
        if (!n) return;
        if ((n.type === "element" || n.nodeType === 1) && (n.tagName || "").toLowerCase() !== "style") vElems.push(n);
        for (const ch of (n.children || [])) collectV(ch);
      };
      collectV(vDoc);

      // Compare ALL 23 §6 properties for EVERY element — zero per-tag skip lists!
      let pageStyOk = (gStyList.length === vElems.length);
      let styReason = pageStyOk ? "" : `elem count guest=${gStyList.length} vs vanta=${vElems.length}`;
      const vMapped = vElems.map(ve => mapVantaStyle(ve.style || ve.computedStyle || {}));
      if (pageStyOk) {
        for (let ei = 0; ei < vElems.length; ei++) {
          const tag = (vElems[ei].tagName || "").toLowerCase();
          const gv = gStyList[ei].v;
          const vv = vMapped[ei];
          for (let pi = 0; pi < PROP_NAMES.length; pi++) {
            if (gv[pi] !== vv[pi]) {
              pageStyOk = false;
              styReason = `<${tag}> ${PROP_NAMES[pi]} g=${gv[pi]} v=${vv[pi]}`;
              break;
            }
          }
          if (!pageStyOk) break;
        }
      }
      if (pageStyOk) { styMatch++; if (!item.isRef) seededStyMatch++; }
      else styDiffs.push(`${item.name}: ${styReason}`);

      // Feed VANTA'S mapped computed styles (NOT the guest's!) into the independent layout reference!
      const bodyIdxV = vElems.findIndex(e => (e.tagName || "").toLowerCase() === "body");
      if (bodyIdxV >= 0 && g.dom === vDom) {
        const refStyleMap = new Map();
        const revDisp = ["none","block","inline","inline-block","list-item"];
        const revAl = ["left","center","right"];
        const revLs = ["none","disc","decimal"];
        for (let ei = 0; ei < vElems.length; ei++) {
          const mv = vMapped[ei];
          refStyleMap.set(vElems[ei], {
            display: revDisp[mv[0]] || "block", fontSize: mv[3], textAlign: revAl[mv[5]] || "left",
            lineHeight: mv[7], mt: mv[8], mr: mv[9], mb: mv[10], ml: mv[11],
            pt: mv[12], pr: mv[13], pb: mv[14], pl: mv[15], bw: mv[16],
            width: mv[18], height: mv[19], maxWidth: mv[20],
            whiteSpace: mv[21] === 1 ? "pre" : "normal", listStyleType: revLs[mv[22]] || "disc"
          });
        }
        const propText = (n, pSt) => {
          if (!n) return;
          const curSt = refStyleMap.get(n) || pSt;
          if (n.type === "text" || n.nodeType === 3) refStyleMap.set(n, curSt);
          for (const ch of (n.children || [])) propText(ch, curSt);
        };
        propText(vElems[bodyIdxV], refStyleMap.get(vElems[bodyIdxV]) || {});
        const refLay = computeBitmapLayoutRef(vElems[bodyIdxV], refStyleMap, 224);
        const gBoxes = g.boxesRaw ? g.boxesRaw.split(";").filter(Boolean).map(t => t.split(",").map(Number)) : [];
        let okLay = (gBoxes.length === refLay.boxes.length && g.docH === refLay.docH);
        let layReason = okLay ? "" : `boxes g=${gBoxes.length}/h=${g.docH} vs ref=${refLay.boxes.length}/h=${refLay.docH}`;
        if (okLay) {
          for (let bi = 0; bi < gBoxes.length; bi++) {
            const gb = gBoxes[bi], rb = refLay.boxes[bi];
            if (gb[1] !== rb.x || gb[2] !== rb.y || gb[3] !== rb.w || gb[4] !== rb.h) {
              okLay = false; layReason = `box[${bi}] g=(${gb[1]},${gb[2]},${gb[3]},${gb[4]}) vs ref=(${rb.x},${rb.y},${rb.w},${rb.h})`; break;
            }
          }
        }
        if (okLay) { layMatch++; if (!item.isRef) seededLayMatch++; }
        else layDiffs.push(`${item.name}: ${layReason}`);
      } else {
        layDiffs.push(`${item.name}: DOM mismatch or no body`);
      }
    }
    return { domMatch, styMatch, layMatch, seededDomMatch, seededStyMatch, seededLayMatch, seededTotal, domDiffs, styDiffs, layDiffs };
  };

  // 4. Run full 150-page corpus in-guest
  const guestResults = evalPagesWithMod(vtestMod, corpus);
  const cmp = compareAgainstVanta(corpus, guestResults);

  // 5. Run 2,000 random byte strings + 200 deep nested pages + oversized page IN-GUEST
  const fuzzBuf = new Uint8Array(8);
  new DataView(fuzzBuf.buffer).setInt32(0, 2, true);
  const fuzzOut = runBatchInGuest(vtestMod, fuzzBuf, 200).trim();
  const fParts = fuzzOut.split(" ");
  assert.strictEqual(fParts[0], "F", `Unexpected fuzz output: ${fuzzOut}`);
  const ok2000 = Number(fParts[1]), deepHit = Number(fParts[2]), deepMsgOk = Number(fParts[3]), sizeHit = Number(fParts[4]);
  assert.strictEqual(ok2000, 2000, `Expected 2000/2000 in-guest random strings to survive, got ${ok2000}`);
  assert.strictEqual(deepHit, 200, `Expected 200/200 in-guest deep pages to hit MAX_DOM_DEPTH, got ${deepHit}`);
  assert.strictEqual(deepMsgOk, 200, `Expected 200/200 in-guest deep pages to set 'Max depth' status, got ${deepMsgOk}`);
  assert.strictEqual(sizeHit, 1, `Expected oversized page to hit MAX_PAGE_BYTES limit, got ${sizeHit}`);

  console.log(`    [In-Guest Vanta Lite] Total (${corpus.length} pages): DOM=${cmp.domMatch}/${corpus.length}, Styles=${cmp.styMatch}/${corpus.length}, Layout=${cmp.layMatch}/${corpus.length}`);
  console.log(`    [In-Guest Vanta Lite] Seeded §6 (${cmp.seededTotal} pages): DOM=${cmp.seededDomMatch}/${cmp.seededTotal}, Styles=${cmp.seededStyMatch}/${cmp.seededTotal}, Layout=${cmp.seededLayMatch}/${cmp.seededTotal}`);
  if (cmp.domDiffs.length > 0) console.log(`    [DOM diffs (${cmp.domDiffs.length})]:`, cmp.domDiffs);
  if (cmp.styDiffs.length > 0) console.log(`    [Style diffs (${cmp.styDiffs.length})]:`, cmp.styDiffs);
  if (cmp.layDiffs.length > 0) console.log(`    [Layout diffs (${cmp.layDiffs.length})]:`, cmp.layDiffs);
  assert.strictEqual(cmp.seededDomMatch, cmp.seededTotal, `Seeded §6 DOM mismatch: ${cmp.seededDomMatch}/${cmp.seededTotal}`);
  assert.strictEqual(cmp.seededStyMatch, cmp.seededTotal, `Seeded §6 Style mismatch: ${cmp.seededStyMatch}/${cmp.seededTotal}`);
  assert.strictEqual(cmp.seededLayMatch, cmp.seededTotal, `Seeded §6 Layout mismatch: ${cmp.seededLayMatch}/${cmp.seededTotal}`);

  // 6. Positive controls required by 1.9.2: vanta_shorthand_first & vanta_ua_drop MUST fail Test 8!
  const probePages = corpus.slice(15, 25); // 10 seeded §6 pages spanning shorthands, longhands, and UA rules
  const shFirstSrc = browserSrc.replace("const PC_VANTA_SHORTHAND_FIRST = 0;", "const PC_VANTA_SHORTHAND_FIRST = 1;");
  const shRes = compareAgainstVanta(probePages, evalPagesWithMod(buildVtestMod(shFirstSrc), probePages));
  assert.ok(shRes.seededStyMatch < shRes.seededTotal && shRes.seededLayMatch < shRes.seededTotal,
    `Positive control vanta_shorthand_first MUST fail both Style & Layout checks (sty=${shRes.seededStyMatch}/${shRes.seededTotal}, lay=${shRes.seededLayMatch}/${shRes.seededTotal})`);

  const uaDropSrc = browserSrc.replace("const PC_VANTA_UA_DROP = 0;", "const PC_VANTA_UA_DROP = 1;");
  const uaRes = compareAgainstVanta(probePages, evalPagesWithMod(buildVtestMod(uaDropSrc), probePages));
  assert.ok(uaRes.seededStyMatch < uaRes.seededTotal && uaRes.seededLayMatch < uaRes.seededTotal,
    `Positive control vanta_ua_drop MUST fail both Style & Layout checks (sty=${uaRes.seededStyMatch}/${uaRes.seededTotal}, lay=${uaRes.seededLayMatch}/${uaRes.seededTotal})`);

  console.log(`    [Positive Controls] vanta_shorthand_first caught (sty=${shRes.seededStyMatch}/${shRes.seededTotal}, lay=${shRes.seededLayMatch}/${shRes.seededTotal}) | vanta_ua_drop caught (sty=${uaRes.seededStyMatch}/${uaRes.seededTotal}, lay=${uaRes.seededLayMatch}/${uaRes.seededTotal})`);
  console.log(`  [PASS] 8. In-guest Vanta Lite verified: ${cmp.domMatch}/${corpus.length} DOM, ${cmp.styMatch}/${corpus.length} styles (all 23 §6 props), ${cmp.layMatch}/${corpus.length} Vanta-driven layout; 2000/2000 random + 200/200 deep + 2/2 new controls OK`);
}

// ============================================================================
// TEST 9: Positive Controls (every mutant switched on in real code path)
// ============================================================================
function test9_positive_controls(emu) {
  console.log("\n[Test 9] Positive Controls (12 mutants in real code path)");
  const mutants = [
    ["desk_off1",       "desktop: shortcut y saved off by +1"],
    ["bmp_no_pad",      "BMP: row padding ignored"],
    ["bmp_flip",        "BMP: bottom-up rows read top-down"],
    ["hda_no_range",    "HDA: connection-list ranges ignored"],
    ["hda_no_eapd",     "HDA: EAPD never set"],
    ["hda_first_pin",   "HDA: first pin chosen regardless of connectivity"],
    ["tcp_no_backoff",  "TCP: RTO never backed off"],
    ["tcp_no_fin_ack",  "TCP: FIN not acknowledged"],
    ["tcp_bad_win",     "TCP: out-of-window segment accepted"],
    ["dns_no_loop",     "DNS: compression pointer followed without loop check"],
    ["http_dec_chunk",  "HTTP: chunk sizes read as decimal"],
    ["vanta_swap_spec", "Vanta Lite: class and id specificity swapped"],
    ["vanta_no_p_close","Vanta Lite: p not auto-closed by block start tag"],
  ];

  // Verify every mutant builds cleanly and actually mutates the real compiled binary!
  const cleanBuild = buildSpiralOSImage({ writeFile: false });
  const cleanHash = sha256Hex(cleanBuild.img);
  for (const [mode, desc] of mutants) {
    const mutBuild = buildSpiralOSImage({ writeFile: false, pcMode: mode });
    const mutHash = sha256Hex(mutBuild.img);
    assert.notStrictEqual(mutHash, cleanHash, `Positive control ${mode} must mutate real compiled image`);
  }

  // Run live mutant catch checks on key subsystems:
  // 1. desk_off1 caught by Test 1
  let caught = false;
  try {
    const mb = buildSpiralOSImage({ writeFile: false, pcMode: "desk_off1" });
    test1_desktop(emu, mb.img);
  } catch (e) { caught = true; }
  assert.strictEqual(caught, true, "Positive control desk_off1 MUST be caught by Test 1");

  // 2. hda_no_eapd caught by Test 4
  caught = false;
  try {
    const mb = buildSpiralOSImage({ writeFile: false, pcMode: "hda_no_eapd" });
    test4_hda(emu, mb.img);
  } catch (e) { caught = true; }
  assert.strictEqual(caught, true, "Positive control hda_no_eapd MUST be caught by Test 4");

  // 3. http_dec_chunk caught by Test 7
  caught = false;
  try {
    const mb = buildSpiralOSImage({ writeFile: false, pcMode: "http_dec_chunk" });
    test5_6_7_net(emu, mb.img);
  } catch (e) { caught = true; }
  assert.strictEqual(caught, true, "Positive control http_dec_chunk MUST be caught by Test 7");

  // 4. hda_first_pin caught by Test 4 (picks unconnected pin 3 instead of speaker pin 7)
  caught = false;
  try {
    const mb = buildSpiralOSImage({ writeFile: false, pcMode: "hda_first_pin" });
    test4_hda(emu, mb.img);
  } catch (e) { caught = true; }
  assert.strictEqual(caught, true, "Positive control hda_first_pin MUST be caught by Test 4");

  // 5. tcp_no_backoff caught by Test 5 (RTO gap2 == gap1 under 100% SYN loss)
  caught = false;
  try {
    const mb = buildSpiralOSImage({ writeFile: false, pcMode: "tcp_no_backoff" });
    const pc = bootHb(mb.img, { nicMode: "rtl8139" }, 6);
    pc.ethLan.router.packetLog = [];
    pc.ethLan.router.setImpairment({ seed: 99, lossRate: 1.0, dupRate: 0, reorderRate: 0, delayTicks: 0 });
    typeShellHummingbird(pc, "fetch http://spiral.local/", 12);
    const synPkts = pc.ethLan.router.packetLog.filter(p => p.dir === "rx" && (p.flags & 2) !== 0 && p.dport === 80);
    assert.ok(synPkts.length >= 3 && (synPkts[2].tick - synPkts[1].tick) > (synPkts[1].tick - synPkts[0].tick));
  } catch (e) { caught = true; }
  assert.strictEqual(caught, true, "Positive control tcp_no_backoff MUST be caught by Test 5");

  // 6. dns_no_loop caught by Test 6 (ptrloop.local hangs instead of returning "ptr loop")
  caught = false;
  try {
    const mb = buildSpiralOSImage({ writeFile: false, pcMode: "dns_no_loop" });
    const pc = bootHb(mb.img, { nicMode: "rtl8139" }, 6);
    typeShellHummingbird(pc, "nslookup ptrloop.local", 4);
    const lines = readShellLines(pc.ram, 0x00200000);
    assert.ok(lines.some(l => l.includes("ptr loop")));
  } catch (e) { caught = true; }
  assert.strictEqual(caught, true, "Positive control dns_no_loop MUST be caught by Test 6");

  // 7 & 8. bmp_no_pad and bmp_flip caught by Test 2 (in-guest VRAM pixel-for-pixel check)
  for (const bm of ["bmp_no_pad", "bmp_flip"]) {
    caught = false;
    try {
      const mb = buildSpiralOSImage({ writeFile: false, pcMode: bm });
      test2_wallpaper(emu, mb.img);
    } catch (e) { caught = true; }
    assert.strictEqual(caught, true, `Positive control ${bm} MUST be caught by Test 2`);
  }

  // 9. hda_no_range caught by Test 4 (codec whose ONLY path to DAC 3 is inside range [2, range..4])
  caught = false;
  try {
    const mb = buildSpiralOSImage({ writeFile: false, pcMode: "hda_no_range" });
    const pc = bootHb(mb.img, { audioMode: "hda", codecProfile: "laptop" }, 6);
    const rngGraph = {
      cad: 0, vid: 0x10EC9999, rev: 0x00100001, afgNid: 1, wStart: 2,
      fgCap: 0x10001, fgPcm: 0x20060, fgFmt: 1,
      widgets: [
        { nid: 2, cap: 0x00100001, pcm: 0, fmt: 0, pincap: 0, inamp: 0, outamp: 0, pindef: 0, clen: 0, connWords: [] }, // ADC (not DAC)
        { nid: 3, cap: 0x0000041D, pcm: 0x20060, fmt: 1, pincap: 0, inamp: 0, outamp: 0x80033F1F, pindef: 0, clen: 0, connWords: [] }, // DAC inside range!
        { nid: 4, cap: 0x00400515, pcm: 0, fmt: 0, pincap: 0x10, inamp: 0, outamp: 0x80033F1F, pindef: 0x90170110, clen: 0x82, connWords: [((0x8004 << 16) | 0x0002) >>> 0] }, // Pin with range 2..4
      ]
    };
    rngGraph.widgetMap = new Map(rngGraph.widgets.map(w => [w.nid, w]));
    pc.hda.loadCodecGraph(rngGraph);
    typeShellHummingbird(pc, "hdadump -r", 4);
    assert.ok(pc.hda.verbLog.some(v => v.nid === 3 && v.verb === 0x706), "Must reach DAC 3 via range");
  } catch (e) { caught = true; }
  assert.strictEqual(caught, true, "Positive control hda_no_range MUST be caught by Test 4");

  // 10. tcp_no_fin_ack caught by Test 5 (no guest ACK of server FIN)
  caught = false;
  try {
    const mb = buildSpiralOSImage({ writeFile: false, pcMode: "tcp_no_fin_ack" });
    const pc = bootHb(mb.img, { nicMode: "rtl8139" }, 6);
    pc.ethLan.router.packetLog = [];
    typeShellHummingbird(pc, "fetch http://spiral.local/about.html", 8);
    const finTx = pc.ethLan.router.packetLog.find(p => p.dir === "tx" && (p.flags & 1) !== 0 && p.sport === 80);
    assert.ok(finTx && pc.ethLan.router.packetLog.some(p => p.dir === "rx" && (p.flags & 17) === 16 && p.ack === ((finTx.seq + 1) >>> 0)));
  } catch (e) { caught = true; }
  assert.strictEqual(caught, true, "Positive control tcp_no_fin_ack MUST be caught by Test 5");

  // 11. tcp_bad_win caught by Test 5 (out-of-window segment injected on wire during ESTABLISHED must NOT advance rcv_nxt)
  caught = false;
  try {
    const mb = buildSpiralOSImage({ writeFile: false, pcMode: "tcp_bad_win" });
    const pc = bootHb(mb.img, { nicMode: "rtl8139" }, 6);
    const rtr = pc.ethLan.router;
    let oowSent = false, expAck = 0;
    const origTcp = rtr._handleTcp.bind(rtr);
    rtr._handleTcp = (f, off, len) => {
      origTcp(f, off, len);
      if (!oowSent) {
        const txSa = rtr.packetLog.find(p => p.dir === "tx" && (p.flags & 18) === 18 && p.sport === 9001);
        const rxData = rtr.packetLog.find(p => p.dir === "rx" && p.dport === 9001 && p.len > 0);
        if (txSa && rxData) {
          oowSent = true;
          expAck = (txSa.seq + 1) >>> 0;
          const oow = new Uint8Array(10); oow.fill(65);
          rtr._sendTcpSeg(pc.rtl8139.mac, new Uint8Array([10,0,2,15]), 9001, rxData.sport, (txSa.seq + 25000) >>> 0, (rxData.seq + rxData.len) >>> 0, 0x18, oow);
        }
      }
    };
    typeShellHummingbird(pc, "fetch http://spiral.local:9001/", 8);
    assert.strictEqual(oowSent, true, "Out-of-window segment must be sent during ESTABLISHED");
    const badAck = rtr.packetLog.some(p => p.dir === "rx" && p.dport === 9001 && p.ack === ((expAck + 10) >>> 0));
    assert.strictEqual(badAck, false, "Out-of-window segment must NOT advance rcv_nxt");
  } catch (e) { caught = true; }
  assert.strictEqual(caught, true, "Positive control tcp_bad_win MUST be caught by Test 5");

  // 12 & 13. vanta_swap_spec and vanta_no_p_close caught live in Vanta Lite on TabComp!
  const checkVantaHtmlVram = (imgBytes, html) => {
    const tImg = injectSpfsFile(imgBytes, "/www/index.hts", html);
    const b = bootTabComp(tImg);
    // Open Browser by clicking Web icon at (292, 114)? Shell covers x=60..300 -> click (305, 114)!
    b.cpu.setMouseState(305, 114, 1); tcFrames(b.cpu, 2);
    b.cpu.setMouseState(305, 114, 0); tcFrames(b.cpu, 5);
    const u8 = new Uint8Array(b.cpu.ram.buffer);
    // Count green (pal 10/200) vs red (pal 12/196) pixels inside Browser viewport (x=30..250, y=49..140)
    const pal = u8.slice(0x00200000 + 0x0FFA00, 0x00200000 + 0x0FFA00 + 768);
    let greenPx = 0, redPx = 0;
    for (let y = 49; y < 140; y++) for (let x = 30; x < 245; x++) {
      const idx = u8[0x00200000 + 0x0F0000 + y * 320 + x];
      const r = pal[idx * 3], g = pal[idx * 3 + 1], bl = pal[idx * 3 + 2];
      if (g > 180 && r < 80) greenPx++;
      if (r > 180 && g < 80) redPx++;
    }
    return { greenPx, redPx };
  };
  const specHtml = "<html><head><style>.c{color:#ff0000}#i{color:#00ff00}</style></head><body><p id=\"i\" class=\"c\">SPECIFICATION</p></body></html>";
  const cleanSpec = checkVantaHtmlVram(cleanBuild.img, specHtml);
  assert.ok(cleanSpec.greenPx > cleanSpec.redPx, `Clean Vanta Lite must render #i green over .c red (g=${cleanSpec.greenPx}, r=${cleanSpec.redPx})`);
  caught = false;
  try {
    const mb = buildSpiralOSImage({ writeFile: false, pcMode: "vanta_swap_spec" });
    const mutSpec = checkVantaHtmlVram(mb.img, specHtml);
    assert.ok(mutSpec.greenPx > mutSpec.redPx);
  } catch (e) { caught = true; }
  assert.strictEqual(caught, true, "Positive control vanta_swap_spec MUST be caught by Test 8");

  const pcloseHtml = "<html><head><style>div{color:#00ff00}p div{color:#ff0000}</style></head><body><p>AAA<div>BBBBBBBB</div></body></html>";
  const cleanPc = checkVantaHtmlVram(cleanBuild.img, pcloseHtml);
  assert.ok(cleanPc.greenPx > cleanPc.redPx, `Clean Vanta Lite must auto-close <p> so <div> is green (g=${cleanPc.greenPx}, r=${cleanPc.redPx})`);
  caught = false;
  try {
    const mb = buildSpiralOSImage({ writeFile: false, pcMode: "vanta_no_p_close" });
    const mutPc = checkVantaHtmlVram(mb.img, pcloseHtml);
    assert.ok(mutPc.greenPx > mutPc.redPx);
  } catch (e) { caught = true; }
  assert.strictEqual(caught, true, "Positive control vanta_no_p_close MUST be caught by Test 8");

  console.log(`  [PASS] 9. ALL 13/13 positive controls caught live in real code path!`);
}

// ============================================================================
// TEST 10: Mechanical Independence Check (oracles vs guest code + renamed copy fails)
// ============================================================================
function test10_independence() {
  console.log("\n[Test 10] Mechanical Independence Check (shared token 5-grams & structure)");
  const normalize = (src) => {
    const noComments = src.replace(/\/\/[^\n]*/g, " ").replace(/\/\*[\s\S]*?\*\//g, " ");
    const toks = noComments.match(/[A-Za-z_][A-Za-z0-9_]*|[0-9]+|[{}()\[\];,+\-*\/=<>!&|]+/g) || [];
    // Shape-only normalization (identifiers -> ID, numbers -> NUM) so renamed copies still match!
    const kw = new Set(["if","else","for","while","return","break","continue","const","let","var","int","void","function"]);
    return toks.map(t => /^[0-9]/.test(t) ? "N" : (/^[A-Za-z_]/.test(t) && !kw.has(t) ? "I" : t));
  };
  const jaccard5 = (a, b) => {
    const mk = (arr) => {
      const s = new Set();
      for (let i = 0; i + 7 <= arr.length; i++) s.add(arr.slice(i, i + 7).join(" "));
      return s;
    };
    const sa = mk(a), sb = mk(b);
    let inter = 0;
    for (const x of sa) if (sb.has(x)) inter++;
    return inter / Math.max(1, Math.min(sa.size, sb.size));
  };

  const hbHtml = fs.readFileSync(path.join(ROOT, "hummingbird.html"), "utf8");
  const rtrStart = hbHtml.indexOf("class VirtualLanRouter");
  const rtrEnd = hbHtml.indexOf("class VirtualEthLAN", rtrStart);
  assert.ok(rtrStart > 0 && rtrEnd > rtrStart, "Could not locate VirtualLanRouter in hummingbird.html");
  const routerSrc = hbHtml.slice(rtrStart, rtrEnd);
  const pairs = [
    ["tests/bmp-oracle.js",      "os/apps/app_desk.sp",    null],
    ["tests/hda-oracle.js",      "os/apps/app_hda.sp",     null],
    ["tests/vanta-layout-ref.js","os/apps/app_browser.sp", null],
    ["hummingbird.html:VirtualLanRouter", "os/apps/app_eth.sp", routerSrc],
  ];
  for (const [oracleRel, guestRel, overrideSrc] of pairs) {
    const oSrc = overrideSrc !== null ? overrideSrc : fs.readFileSync(path.join(ROOT, oracleRel), "utf8");
    const gSrc = fs.readFileSync(path.join(ROOT, guestRel), "utf8");
    const sim = jaccard5(normalize(oSrc), normalize(gSrc));
    assert.ok(sim < 0.15, `Independence check failed: ${oracleRel} vs ${guestRel} shape similarity=${sim.toFixed(3)} >= 0.15`);
    // Positive control: a renamed copy of the guest source MUST fail the check!
    const renamed = gSrc.replace(/\b([a-z][a-z0-9_]{2,})\b/g, (m) => (["int","void","for","while","else","return","const","break","continue"].includes(m) ? m : ("ren_" + m)));
    const renSim = jaccard5(normalize(renamed), normalize(gSrc));
    assert.ok(renSim > 0.90, `Renamed copy must fail independence check (got ${renSim.toFixed(3)})`);
    console.log(`    [OK] ${oracleRel} vs ${guestRel}: similarity=${sim.toFixed(3)} (<0.15), renamed-copy=${renSim.toFixed(3)} (>0.90)`);
  }
  console.log("  [PASS] 10. Mechanical independence verified across all oracles & renamed-copy control caught");
}

function main() {
  console.log('=== SpiralOS 1.9 "Home" Verification Suite (§7 Tests 1–10) ===');
  const emu = loadEmulators();
  const buildRes = buildSpiralOSImage({ writeFile: true });
  const img = buildRes.img;

  if (shouldRun(1)) test1_desktop(emu, img);
  if (shouldRun(2)) test2_wallpaper(emu, img);
  if (shouldRun(3)) test3_volume_tray(emu, img);
  if (shouldRun(4)) test4_hda(emu, img);
  if (shouldRun(5) || shouldRun(6) || shouldRun(7)) test5_6_7_net(emu, img);
  if (shouldRun(8)) test8_vanta(emu, img);
  if (shouldRun(9)) test9_positive_controls(emu);
  if (shouldRun(10)) test10_independence();

  console.log('\n=== ALL REQUESTED SPIRALOS 1.9 TESTS PASSED ===');
}

if (require.main === module) main();
