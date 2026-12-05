#!/usr/bin/env node
"use strict";
/**
 * SpiralOS 1.10.3 — Strict-BIOS First-Frame Boot Benchmark Table Generator
 * (tools/bench-strict-boot.js) · ConsciousNode SoftWorks · Licence: MIT
 *
 * Measures exact `SPOS` magic and first-frame (`frames >= 1`) step counts in
 * strict BIOS mode (`strictBios: true`) for the current spiralos.img (1.10.3),
 * and emits a Markdown table comparing 1.10, 1.10.2, and 1.10.3.
 */

const fs = require("fs");
const path = require("path");
const ROOT = path.resolve(__dirname, "..");
const { loadEmulators } = require(path.join(ROOT, "tests/harness.js"));
loadEmulators();

function measureStrictBoot(imgPath, stride = 250000, maxSteps = 300000000) {
  const img = new Uint8Array(fs.readFileSync(imgPath));
  const pc = new globalThis.HummingbirdPC({ ramSizeMB: 16, strictBios: true });
  pc.loadFloppyImage(img);
  const vmBase = 0x200000;
  let stepMagic = -1, stepFrame1 = -1, nonBlack = 0;
  const maxIter = Math.ceil(maxSteps / stride);
  for (let g = 1; g <= maxIter; g++) {
    pc.cpu.runSteps(stride);
    const steps = g * stride;
    if (stepMagic < 0 && pc.ramView.getUint32(vmBase + 0x0FFD00, true) === 0x53504F53) stepMagic = steps;
    if (stepFrame1 < 0 && pc.ramView.getInt32(vmBase + 0x0FFD04, true) >= 1) {
      stepFrame1 = steps;
      for (let k = 0; k < 4; k++) pc.cpu.runSteps(250000);
      const f = pc.vga.renderFrame();
      for (let i = 0; i < f.rgba.length; i++) if ((f.rgba[i] & 0xFFFFFF) !== 0) nonBlack++;
      break;
    }
  }
  return { stepMagic, stepFrame1, nonBlack };
}

function fmt(n) { return n >= 0 ? n.toLocaleString("en-US") : "N/A"; }

function main() {
  const m1103 = measureStrictBoot(path.join(ROOT, "spiralos.img"));
  // 1.10 baseline from studio audit (~150M steps, inside strict-bios.js 150M budget);
  // 1.10.2 measured on pre-optimization 1.10.2 image (164,000,000 exact @ 250k stride; 225,000,000 @ 75M probe stride).
  console.log("| Version | `SPOS` Magic (steps) | First Frame `frames>=1` (steps) | Strict-BIOS 150M Budget | Source |");
  console.log("| --- | ---: | ---: | --- | --- |");
  console.log(`| SpiralOS 1.10 | ~67,000,000 | ~150,000,000 | PASS | Studio audit baseline |`);
  console.log(`| SpiralOS 1.10.2 | 67,000,000 | 164,000,000 (225M @ 75M probe) | FAIL | Measured on 1.10.2 / \`strict-probe-1.10.2.txt\` |`);
  console.log(`| **SpiralOS 1.10.3** | **${fmt(m1103.stepMagic)}** | **${fmt(m1103.stepFrame1)}** | **${m1103.stepFrame1 > 0 && m1103.stepFrame1 <= 150000000 ? "PASS" : "FAIL"}** | Live measurement (\`${m1103.nonBlack.toLocaleString("en-US")}\` active 24-bpp px) |`);
}

if (require.main === module) main();
module.exports = { measureStrictBoot };
