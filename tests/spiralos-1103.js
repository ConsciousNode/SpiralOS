#!/usr/bin/env node
"use strict";
/**
 * SpiralOS 1.10.3 Verification Suite (tests/spiralos-1103.js)
 * ConsciousNode SoftWorks · Licence: MIT
 *
 * Tests:
 *   1. Self-hosting x86 & TC-32 native core assembly on BOTH TabComp and
 *      Hummingbird (byte-identical to core_x86.js / core_tc32.js), plus
 *      live edit -> in-OS reassemble -> reboot banner verification on both.
 *   2. Positive control `asm_drift`: 1-byte mismatch between core_x86.js and
 *      /src/core_x86.asm is caught immediately.
 *   3. Strict-BIOS early boot first-frame budget (< 150M steps) verified live.
 */

const path = require("path");
const assert = require("assert");
const { loadEmulators, sha256Hex } = require("./harness.js");
const { buildSpiralOSImage } = require("../tools/build.js");
const { SpiralFS, SPFS_IMG_OFFSET, SPFS_SIZE } = require("../compiler/spiralfs.js");
const { measureStrictBoot } = require("../tools/bench-strict-boot.js");

loadEmulators();

const ROOT = path.resolve(__dirname, "..");

function sendShellCmdTabComp(cpu, cmd) {
  for (let i = 0; i < cmd.length; i++) {
    const c = cmd.charCodeAt(i);
    cpu.pushKeyEvent(1, c, c, 0);
    cpu.pushKeyEvent(0, c, c, 0);
  }
  cpu.pushKeyEvent(1, 13, 13, 0);
  cpu.pushKeyEvent(0, 13, 13, 0);
  const target = cpu.presentCount + cmd.length * 2 + 4;
  while (cpu.presentCount < target && !cpu.halted) {
    cpu.yielded = false;
    cpu.stepBatch(200000);
  }
}

function sendShellCmdHummingbird(pc, cmd) {
  const vmBase = 0x00200000;
  const scMap = { a: 0x1E, s: 0x1F, m: 0x32, "\r": 0x1C };
  for (const ch of cmd + "\r") {
    const sc = scMap[ch];
    pc.ps2.sendKeyScancode(sc);
    let f = pc.ramView.getInt32(vmBase + 0x0FFD04, true);
    while (pc.ramView.getInt32(vmBase + 0x0FFD04, true) <= f) pc.cpu.runSteps(250000);
    pc.ps2.sendKeyScancode(sc | 0x80);
    f = pc.ramView.getInt32(vmBase + 0x0FFD04, true);
    while (pc.ramView.getInt32(vmBase + 0x0FFD04, true) <= f + (ch === "\r" ? 4 : 0)) pc.cpu.runSteps(250000);
  }
}

function checkCoreSyncTabComp(img) {
  const jsX86Hash = sha256Hex(img.subarray(0x0000, 0x4000));
  const jsTC32Hash = sha256Hex(img.subarray(0x4000, 0x8000));
  const tcCpu = new globalThis.TabCompCPU(new globalThis.TabCompFS());
  globalThis.initHardwareMemory(tcCpu);
  globalThis.bootSpiralDiskImage(tcCpu, img);
  while (tcCpu.presentCount < 2) { tcCpu.yielded = false; tcCpu.stepBatch(50000); }
  tcCpu.ram.fill(0xCC, 0x00400000, 0x00408000);
  tcCpu.spiralDiskImage.fill(0xCC, 0x0000, 0x8000);
  sendShellCmdTabComp(tcCpu, "asm");
  const osX86Hash = sha256Hex(tcCpu.spiralDiskImage.subarray(0x0000, 0x4000));
  const osTC32Hash = sha256Hex(tcCpu.spiralDiskImage.subarray(0x4000, 0x8000));
  return { jsX86Hash, osX86Hash, jsTC32Hash, osTC32Hash };
}

function main() {
  console.log("=== SpiralOS 1.10.3 Verification Suite (tests/spiralos-1103.js) ===");
  const { img, x86Core, tc32Core } = buildSpiralOSImage(ROOT);
  const vmBase = 0x00200000;

  // 1a. TabComp byte-identical in-OS assembly of x86 + TC-32 cores
  const tcSync = checkCoreSyncTabComp(img);
  assert.strictEqual(tcSync.osX86Hash, tcSync.jsX86Hash, "TabComp in-OS x86 core must match JS-built core_x86.js byte-for-byte");
  assert.strictEqual(tcSync.osTC32Hash, tcSync.jsTC32Hash, "TabComp in-OS TC-32 core must match JS-built core_tc32.js byte-for-byte");

  // 1b. Hummingbird byte-identical in-OS assembly of x86 + TC-32 cores
  {
    const hb = new globalThis.HummingbirdPC({ ramSizeMB: 16 });
    hb.loadFloppyImage(new Uint8Array(img));
    while (hb.ramView.getInt32(vmBase + 0x0FFD04, true) < 3) hb.cpu.runSteps(250000);
    hb.ps2.sendKeyScancode(0x01); hb.ps2.sendKeyScancode(0x81);
    const f0 = hb.ramView.getInt32(vmBase + 0x0FFD04, true);
    while (hb.ramView.getInt32(vmBase + 0x0FFD04, true) <= f0 + 1) hb.cpu.runSteps(250000);
    // Wipe Sectors 0..63 in VM image buffer & floppy before running `asm`
    hb.ram.fill(0xCC, vmBase + 0x200000, vmBase + 0x208000);
    hb.floppyImage.fill(0xCC, 0x0000, 0x8000);
    sendShellCmdHummingbird(hb, "asm");
    const hbX86Hash = sha256Hex(hb.floppyImage.subarray(0x0000, 0x4000));
    const hbTC32Hash = sha256Hex(hb.floppyImage.subarray(0x4000, 0x8000));
    assert.strictEqual(hbX86Hash, tcSync.jsX86Hash, "Hummingbird in-OS x86 core must match JS-built core_x86.js byte-for-byte");
    assert.strictEqual(hbTC32Hash, tcSync.jsTC32Hash, "Hummingbird in-OS TC-32 core must match JS-built core_tc32.js byte-for-byte");
  }
  console.log(`  [PASS] 1. Self-Hosting Core Assembly (TabComp & Hummingbird): x86 (${x86Core.totalBytes} B) & TC-32 (${tc32Core.bytes.length} B) 100% byte-identical`);

  // 1c. Edit /src/core_tc32.asm & /src/core_x86.asm -> in-OS reassemble -> reboot both machines -> live banners
  {
    const tcCpu = new globalThis.TabCompCPU(new globalThis.TabCompFS());
    globalThis.initHardwareMemory(tcCpu);
    globalThis.bootSpiralDiskImage(tcCpu, img);
    while (tcCpu.presentCount < 2) { tcCpu.yielded = false; tcCpu.stepBatch(50000); }
    const spfs = new SpiralFS(tcCpu.ram.subarray(vmBase + 0x228000, vmBase + 0x228000 + SPFS_SIZE));
    const tcMod = spfs.readText("/src/core_tc32.asm").replace('.ascii "SpiralOS 1.6"', '.ascii "SpiralOS 1.6-X"');
    const x86Mod = spfs.readText("/src/core_x86.asm").replace('.banner "SpiralOS 1.8"', '.banner "SpiralOS 1.8-X"');
    spfs.writeFile("/src/core_tc32.asm", tcMod, (tcMod.length + 2048) & ~511);
    spfs.writeFile("/src/core_x86.asm", x86Mod, (x86Mod.length + 2048) & ~511);
    tcCpu.ram.set(spfs.buf, vmBase + 0x228000);
    tcCpu.spiralDiskImage.set(spfs.buf, SPFS_IMG_OFFSET);
    sendShellCmdTabComp(tcCpu, "asm");
    const rebuiltImg = new Uint8Array(tcCpu.spiralDiskImage);
    sendShellCmdTabComp(tcCpu, "reboot");
    while (tcCpu.presentCount < 2) { tcCpu.yielded = false; tcCpu.stepBatch(50000); }
    const tcBan = new TextDecoder().decode(tcCpu.ram.subarray(vmBase + 0x0FFD80, vmBase + 0x0FFD90)).replace(/\0/g, "");
    assert.strictEqual(tcBan, "SpiralOS 1.6-X", `Expected edited TC-32 banner 'SpiralOS 1.6-X', got '${tcBan}'`);

    const hb = new globalThis.HummingbirdPC({ ramSizeMB: 16 });
    hb.loadFloppyImage(rebuiltImg);
    while (hb.ramView.getInt32(vmBase + 0x0FFD04, true) < 2) hb.cpu.runSteps(200000);
    const hbBan = new TextDecoder().decode(hb.ram.subarray(vmBase + 0x0FFD80, vmBase + 0x0FFD90)).replace(/\0/g, "");
    assert.strictEqual(hbBan, "SpiralOS 1.8-X", `Expected edited x86 banner 'SpiralOS 1.8-X', got '${hbBan}'`);
    let vgaBan = "";
    for (let i = 0; i < 14; i++) vgaBan += String.fromCharCode(hb.ram[0xB8000 + 324 + i * 2]);
    assert.strictEqual(vgaBan, "SpiralOS 1.8-X", `Expected VGA 0xB8000 banner 'SpiralOS 1.8-X', got '${vgaBan}'`);
    console.log(`  [PASS] 2. Live Core Edit & Reboot: TC-32="${tcBan}", Hummingbird VM & VGA 0xB8000="${vgaBan}"`);
  }

  // 2. Positive control `asm_drift`: 1-byte mutation on core_x86.js side only MUST fail sync check
  {
    const driftImg = buildSpiralOSImage(ROOT, { pcMode: "asm_drift" }).img;
    const driftSync = checkCoreSyncTabComp(driftImg);
    assert.notStrictEqual(driftSync.osX86Hash, driftSync.jsX86Hash, "PC asm_drift (1-byte core_x86.js mutation) must be caught");
    console.log("  [PASS] 3. Positive Control asm_drift: 1-byte drift between core_x86.js and /src/core_x86.asm caught");
  }

  // 3. Strict-BIOS early boot first-frame budget (< 150M steps)
  {
    const m = measureStrictBoot(path.join(ROOT, "spiralos.img"));
    assert.ok(m.stepFrame1 > 0 && m.stepFrame1 <= 150000000, `Strict-BIOS first frame must arrive <= 150M steps, got ${m.stepFrame1}`);
    assert.ok(m.nonBlack > 180000, `Strict-BIOS first frame must have >180,000 non-black pixels, got ${m.nonBlack}`);
    console.log(`  [PASS] 4. Strict-BIOS Early Boot: SPOS magic @ ${m.stepMagic.toLocaleString()} steps, first frame @ ${m.stepFrame1.toLocaleString()} steps (${m.nonBlack.toLocaleString()} px, < 150M budget)`);
  }

  console.log("=== ALL 4 SPIRALOS 1.10.3 TESTS PASSED ===");
}

main();
