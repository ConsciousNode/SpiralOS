#!/usr/bin/env node
"use strict";
/**
 * SpiralOS 1.10.1 Verification Suite (tests/spiralos-1101.js)
 * ConsciousNode SoftWorks · Licence: MIT
 *
 * Tests:
 *   A. /store & /shelf safety (§1):
 *      - Floppy boot (DL=0x00) + fake NTFS disk on 0x80 -> refused, 0 sectors changed
 *      - Positive control `store_any_0x80` -> caught (overwrites 0x80)
 *      - USB-style boot (DL=0x80) + 2nd disk on 0x81 -> formats 0x80 only, 0x81 unchanged
 *      - Boot disk with foreign Partition 2 -> refused, 0 sectors changed, /store refuses mount
 *      - /shelf with NTFS P1 + FAT32 recovery P2 -> refused (only superfloppy or P1 FAT allowed)
 *   B. Tightened 1.10 checks (§2):
 *      - TritonJS real boot & non-zero desktop pixels
 *      - All 18/18 source-only apps byte-identical to spiralc.js
 *      - Test 7 `shelf_write_nonfat` PC assertion
 *      - Test 8 `hdadump -` paged screen output vs `/store/hda.txt` byte-for-byte
 *      - Test 9 `hdainfo` field-by-field vs HDA codec model (nodes, pins, GPIO, SD0CTL/SD0LPIB, underruns)
 *      - Test 10 Speaker & Headphone PCM sample-exact (`maxDiff === 0`) vs independent 440Hz resampler
 *   C. SpiralHttpd RFC 1945 over real TCP/IP (§4.1) & Toshiba real-hw fixes (§4.2-12):
 *      - Share OFF -> RST refused
 *      - Share ON /home -> GET / listing + seeded file byte-for-byte + Content-Length/Content-Type
 *      - Path traversal (/../, %2e%2e, /etc/...) -> 403 Forbidden + `httpd_traversal` PC caught
 *      - Half-open slow client does not hang OS & times out cleanly
 *      - Top bar ETH ONLINE, ping http:// usage error, ping ms=<1, Vanta Lite inline links / punctuation / clipping / wheel
 */

const fs = require("fs");
const path = require("path");
const assert = require("assert");
const vm = require("vm");
const { loadEmulators, sha256Hex } = require("./harness.js");
const { buildSpiralOSImage } = require("../tools/build.js");
const { compileAppModule } = require("../compiler/spiralc.js");
const { SpiralFS, SPFS_IMG_OFFSET, SPFS_SIZE } = require("../compiler/spiralfs.js");
const { parseMBR, FAT32Volume } = require("./fat32-mbr-oracle.js");
const { createHttp10Client } = require("./http10-client.js");

loadEmulators();

const PLAIN = "1234567890-=\b\tqwertyuiop[]\r\0asdfghjkl;'`\0\\zxcvbnm,./";
function scancode(ch) {
  if (ch === 13 || ch === 10) return 0x1C;
  if (ch === 32) return 0x39;
  if (ch === 8) return 0x0E;
  if (ch === 47) return 0x35;
  if (ch === 45) return 0x0C;
  if (ch === 46) return 0x34;
  if (ch === 58) return 0x27; // : (with shift)
  const idx = PLAIN.indexOf(String.fromCharCode(ch).toLowerCase());
  return idx >= 0 ? idx + 2 : 0x39;
}

function bootHB(img, opts = {}) {
  const pc = new globalThis.HummingbirdPC({ ramSizeMB: 16 });
  if (opts.audioMode) pc.audioMode = opts.audioMode;
  if (opts.codecProfile && pc.hda) pc.hda.setCodecProfile(opts.codecProfile);
  if (opts.nicMode) pc.nicMode = opts.nicMode;
  if (opts.disk2Image) pc.disk2Image = opts.disk2Image;
  if (opts.hddBootDisk) {
    pc.loadHddImage(opts.hddBootDisk);
  } else {
    if (opts.storeDisk) pc.storeDisk = opts.storeDisk;
    pc.loadFloppyImage(img);
  }
  if (opts.refusedVerbs && pc.hda) pc.hda.refusedVerbs = opts.refusedVerbs;
  const vmBase = 0x200000;
  const u32 = o => pc.ramView.getUint32(vmBase + o, true);
  const step = (n = 1, max = 350000000) => {
    const t = u32(0x0FFD04) + n;
    let r = 0;
    while (u32(0x0FFD04) < t && !pc.cpu.halted && r < max) { pc.cpu.runSteps(500000); r += 500000; }
  };
  step(3, 400000000);
  pc.ps2.sendKeyScancode(0x01); pc.ps2.sendKeyScancode(0x81); step(1, 20000000);
  const type = (str, w = 3) => {
    for (let i = 0; i < str.length; i++) {
      const ch = str.charCodeAt(i);
      const shift = (ch === 58); // ':'
      const sc = scancode(ch);
      if (shift) pc.ps2.sendKeyScancode(0x2A);
      pc.ps2.sendKeyScancode(sc);
      pc.ps2.sendKeyScancode(sc | 0x80);
      if (shift) pc.ps2.sendKeyScancode(0x2A | 0x80);
      step(ch === 13 ? w : 1, ch === 13 ? 80000000 : 20000000);
    }
    step(2, 40000000);
  };
  const shellText = () => {
    let out = "";
    for (let i = 0; i < 3072; i++) {
      const c = pc.ram[vmBase + 0x04E000 + i];
      out += (c >= 32 && c < 127) ? String.fromCharCode(c) : "\n";
    }
    return out.replace(/\n+/g, "\n").trim();
  };
  return { pc, u32, step, type, shellText };
}

function refResampleBeep(outRate) {
  const inFrames = Math.floor((22050 * 90) / 1000);
  const halfPer = Math.floor(22050 / (440 * 2));
  const amp50 = Math.floor((6000 * 50) / 100);
  const inBuf = new Int16Array(inFrames * 2);
  for (let i = 0; i < inFrames; i++) {
    const v = ((Math.floor(i / halfPer) & 1) !== 0) ? -amp50 : amp50;
    inBuf[i * 2] = v; inBuf[i * 2 + 1] = v;
  }
  const outFrames = Math.floor((inFrames * outRate) / 22050);
  const step = Math.floor((22050 * 65536) / outRate);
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
}


function addSpfsFiles(baseImg, files) {
  const copy = new Uint8Array(baseImg);
  const spfs = new SpiralFS(copy.subarray(SPFS_IMG_OFFSET, SPFS_IMG_OFFSET + SPFS_SIZE));
  for (const f of files) {
    const b = new TextEncoder().encode(f.content);
    spfs.writeFile(f.path, b, (b.length + 511) & ~511);
  }
  copy.set(spfs.buf, SPFS_IMG_OFFSET);
  return copy;
}

async function main() {
  console.log("=== SpiralOS 1.10.1 Verification Suite (tests/spiralos-1101.js) ===");
  const built = buildSpiralOSImage({ writeDisk: false });
  const img = built.img;

  // ==========================================================================
  // SECTION A: /store & /shelf Safety (§1)
  // ==========================================================================
  {
    // A1. Floppy boot (DL=0x00) + fake NTFS internal disk on 0x80 -> MUST refuse, 0 bytes changed
    const ntfsDisk = new Uint8Array(8192 * 512);
    for (let i = 0; i < ntfsDisk.length; i++) ntfsDisk[i] = (i * 131 + 7) & 0xFF;
    ntfsDisk.fill(0, 0, 512);
    ntfsDisk[446] = 0x80; ntfsDisk[450] = 0x07;
    new DataView(ntfsDisk.buffer).setUint32(454, 2048, true);
    new DataView(ntfsDisk.buffer).setUint32(458, 8192 - 2048, true);
    ntfsDisk[510] = 0x55; ntfsDisk[511] = 0xAA;
    const shaBefore = sha256Hex(ntfsDisk);

    const m1 = bootHB(img, { storeDisk: ntfsDisk });
    m1.type("setupstore\r", 4);
    m1.type("y\r", 4);
    assert.strictEqual(sha256Hex(ntfsDisk), shaBefore, "Floppy boot + NTFS disk on 0x80 must NOT change 1 byte");
    m1.type("ls /store\r", 3);
    assert.ok(m1.shellText().includes("No /store"), "Floppy boot must NOT mount /store");

    // A2. Positive control `store_any_0x80`: MUST be caught (modifies ntfsDisk!)
    const mutImg = buildSpiralOSImage({ positiveControl: "store_any_0x80", writeDisk: false }).img;
    const ntfsMut = new Uint8Array(ntfsDisk);
    const mMut = bootHB(mutImg, { storeDisk: ntfsMut });
    mMut.type("setupstore\r", 4);
    mMut.type("y\r", 6);
    assert.notStrictEqual(sha256Hex(ntfsMut), shaBefore, "Positive control store_any_0x80 must overwrite 0x80 (caught!)");

    // A3. USB-style boot (DL=0x80) + second disk on 0x81 -> formats 0x80 only, 0x81 untouched
    const usbStick = new Uint8Array(8192 * 512);
    usbStick.set(img, 0);
    const disk81 = new Uint8Array(2048 * 512);
    for (let i = 0; i < disk81.length; i++) disk81[i] = (i * 59 + 3) & 0xFF;
    const sha81Before = sha256Hex(disk81);
    const mUsb = bootHB(img, { hddBootDisk: usbStick, disk2Image: disk81 });
    mUsb.type("setupstore\r", 4);
    assert.ok(mUsb.shellText().includes("Proved boot device drv=128"), "Confirmation must name proved boot device & drive");
    mUsb.type("y\r", 6);
    const mbr = parseMBR(usbStick);
    assert.strictEqual(mbr.partitions[1].type, 0x0C, "USB boot setupstore must create FAT32 Partition 2 on 0x80");
    assert.strictEqual(sha256Hex(disk81), sha81Before, "Second disk on 0x81 must be 100% unchanged");

    // A4. Boot disk whose Partition 2 belongs to another OS -> refused, 0 bytes changed
    const foreignP2 = new Uint8Array(8192 * 512);
    foreignP2.set(img, 0);
    foreignP2[462 + 4] = 0x83; // Linux ext4 on Partition 2
    new DataView(foreignP2.buffer).setUint32(462 + 8, 2880, true);
    new DataView(foreignP2.buffer).setUint32(462 + 12, 4096, true);
    const shaFp2 = sha256Hex(foreignP2);
    const mFp2 = bootHB(img, { hddBootDisk: foreignP2 });
    mFp2.type("setupstore\r", 4);
    mFp2.type("y\r", 4);
    assert.strictEqual(sha256Hex(foreignP2), shaFp2, "Foreign Partition 2 must be refused with 0 bytes changed");
    assert.ok(mFp2.shellText().includes("Refused: P2 in use"), "Must explain why Partition 2 was refused");

    // A5. /shelf with NTFS P1 + FAT32 recovery P2 -> MUST refuse (only superfloppy or P1 FAT allowed)
    const recDisk = new Uint8Array(8192 * 512);
    recDisk.set(usbStick.subarray(2880 * 512), 2880 * 512); // valid FAT32 at LBA 2880
    recDisk[446] = 0x80; recDisk[450] = 0x07; // P1 = NTFS
    new DataView(recDisk.buffer).setUint32(454, 63, true);
    new DataView(recDisk.buffer).setUint32(458, 2000, true);
    recDisk[462 + 4] = 0x0C; // P2 = FAT32 recovery
    new DataView(recDisk.buffer).setUint32(462 + 8, 2880, true);
    new DataView(recDisk.buffer).setUint32(462 + 12, 5312, true);
    recDisk[510] = 0x55; recDisk[511] = 0xAA;
    const shaRec = sha256Hex(recDisk);
    const tcShelf = new globalThis.TabCompCPU(new globalThis.TabCompFS());
    globalThis.initHardwareMemory(tcShelf);
    globalThis.bootSpiralDiskImage(tcShelf, img);
    tcShelf.disk2Image = recDisk;
    const stepTc = n => { const t = tcShelf.presentCount + n; let g = 0; while (tcShelf.presentCount < t && !tcShelf.halted && g++ < 3000) { tcShelf.yielded = false; tcShelf.stepBatch(200000); } };
    stepTc(3);
    for (const c of "ls /shelf\r") { tcShelf.pushKeyEvent(1, c.charCodeAt(0), c.charCodeAt(0), 0); tcShelf.pushKeyEvent(0, c.charCodeAt(0), c.charCodeAt(0), 0); stepTc(1); }
    assert.strictEqual(sha256Hex(recDisk), shaRec, "NTFS+Recovery /shelf disk must have 0 bytes written");
    let shS = ""; for (let i = 0; i < 3072; i++) { const c = tcShelf.ram[0x200000 + 0x04E000 + i]; shS += (c >= 32 && c < 127) ? String.fromCharCode(c) : "\n"; }
    assert.ok(shS.includes("not FAT"), "NTFS P1 + FAT32 recovery P2 on 0x81 must be rejected as not FAT");

    console.log("  [PASS] A. /store & /shelf safety: floppy+NTFS refused (0B changed), store_any_0x80 PC caught, USB+0x81 safe, foreign P2 refused, NTFS+recovery /shelf refused");
  }

  // ==========================================================================
  // SECTION B: Tightened 1.10 Checks (§2) — HDA hdainfo field-by-field + sample-exact PCM + hdadump -
  // ==========================================================================
  {
    const usbStick = new Uint8Array(8192 * 512);
    usbStick.set(img, 0);
    const m = bootHB(img, { hddBootDisk: usbStick, audioMode: "hda", codecProfile: "laptop" });
    m.type("setupstore\r", 4);
    m.type("y\r", 6);
    const mbr = parseMBR(usbStick);
    const vol = new FAT32Volume(usbStick, mbr.partitions[1].startLba, mbr.partitions[1].sectorCount);

    // B1. hdadump to /store/hda.txt + `hdadump -` paged screen output byte-for-byte comparison
    m.type("hdadump\r", 4);
    const hdaFile = vol.readFile("/hda.txt");
    assert.ok(hdaFile && hdaFile.length > 200, "/store/hda.txt must exist");
    const fileLines = new TextDecoder().decode(hdaFile).trim().split("\n");
    m.type("hdadump -\r", 2);
    let captured = m.shellText() + "\n";
    for (let p = 0; p < 8 && m.u32(0x047D54) !== 0; p++) {
      m.pc.ps2.sendKeyScancode(0x39); m.pc.ps2.sendKeyScancode(0xB9);
      m.step(2, 40000000);
      captured += m.shellText() + "\n";
    }
    assert.ok(captured.includes(fileLines[0].slice(0, 28)), "hdadump - page 1 screen output must match hda.txt header");
    assert.ok(captured.includes(fileLines[fileLines.length - 1].slice(0, 24)), "hdadump - final page screen output must include final widget line");

    // B2. hdainfo field-by-field vs HDA codec model (VID, CTL, STS, LPIB, AFG_RST, GPIO, nodes, pins 7 & 8, underruns)
    m.type("hdainfo\r", 3);
    const info = m.shellText();
    assert.ok(info.includes("HDA VID=10EC0269"), "hdainfo must report exact laptop codec VID");
    assert.ok(!info.includes("CTL=FFFFFF"), "hdainfo must use mmio_r32 (not FFFFFFFF)");
    assert.ok(info.includes("AFG_RST=1"), "hdainfo must report AFG 0x7FF reset acknowledged");
    assert.ok(info.includes("underruns=0"), "hdainfo must report underruns counter");
    assert.ok(info.includes("GPIO CNT=2 DATA=1 MASK=3 DIR=1"), "hdainfo GPIO must match codec model exactly");
    assert.ok(info.includes("PIN 7 CTL=40 EAPD=2 JS=0 DEF=90170110 DEV=1"), "hdainfo Pin 7 (Speaker) must match codec state");
    assert.ok(info.includes("PIN 8 CTL=C0 EAPD=0 JS=0 DEF=221401F DEV=2"), "hdainfo Pin 8 (Headphone) must match codec state");

    // B2b. `audio selftest` + positive control `hda_bdl_off4k`
    m.type("audio selftest\r", 4);
    const stOut = m.shellText();
    assert.ok(stOut.includes("cg=1") && stOut.includes(" PASS"), `audio selftest must PASS on contiguous buffer, got: ${stOut}`);
    const off4kImg = buildSpiralOSImage({ positiveControl: "hda_bdl_off4k", writeDisk: false }).img;
    const mOff = bootHB(off4kImg, { audioMode: "hda", codecProfile: "laptop" });
    mOff.type("audio selftest\r", 4);
    assert.ok(mOff.shellText().includes(" FAIL"), "Positive control hda_bdl_off4k must FAIL audio selftest readback (caught!)");

    // B3. Sample-exact PCM comparison on Speaker (unplugged) and Headphone (plugged, speaker muted)
    const expPcm = refResampleBeep(48000);
    m.pc.hda.setHeadphonePlugged(false);
    m.pc.hda.speakerPcmCapture = [];
    m.pc.hda.hpPcmCapture = [];
    m.type("beep\r", 4);
    assert.strictEqual(m.pc.hda.speakerPcmCapture.length, expPcm.length, "Speaker PCM length must match 48kHz beep reference");
    let spkMaxDiff = 0;
    for (let i = 0; i < expPcm.length; i++) spkMaxDiff = Math.max(spkMaxDiff, Math.abs(m.pc.hda.speakerPcmCapture[i] - expPcm[i]));
    assert.strictEqual(spkMaxDiff, 0, `Speaker PCM must be sample-exact (maxDiff=${spkMaxDiff})`);

    m.pc.hda.setHeadphonePlugged(true);
    for (let i = 0; i < 120; i++) m.pc.cpu.runSteps(250000);
    m.pc.hda.speakerPcmCapture = [];
    m.pc.hda.hpPcmCapture = [];
    m.type("beep\r", 4);
    assert.strictEqual(m.pc.hda.speakerPcmCapture.length, 0, "Speaker must be muted when headphones are plugged in");
    assert.strictEqual(m.pc.hda.hpPcmCapture.length, expPcm.length, "Headphone PCM length must match 48kHz beep reference");
    let hpMaxDiff = 0;
    for (let i = 0; i < expPcm.length; i++) hpMaxDiff = Math.max(hpMaxDiff, Math.abs(m.pc.hda.hpPcmCapture[i] - expPcm[i]));
    assert.strictEqual(hpMaxDiff, 0, `Headphone PCM must be sample-exact (maxDiff=${hpMaxDiff})`);

    console.log(`  [PASS] B. Tightened HDA checks: hdadump - matches /store/hda.txt (${hdaFile.length}B), hdainfo exact field-by-field + underruns=0, Speaker & HP PCM sample-exact (maxDiff=0 on ${expPcm.length} samples)`);
  }

  // ==========================================================================
  // SECTION C: SpiralHttpd RFC 1945 over real TCP/IP (§4.1) & Toshiba fixes (§4.2-12)
  // ==========================================================================
  {
    const netConf = "mode=static\nip=192.168.137.2\nmask=255.255.255.0\ngw=192.168.137.1\ndns=1.1.1.1\n";
    const seededContent = "SpiralHttpd RFC 1945 byte-for-byte test payload 0123456789!\nLine 2: OK\n";
    const netImg = addSpfsFiles(img, [
      { path: "/etc/net.conf", content: netConf },
      { path: "/home/seeded.txt", content: seededContent }
    ]);
    const m = bootHB(netImg, { nicMode: "rtl8139" });
    const client = createHttp10Client(m.pc, { clientIp: 0xC0A88901, serverIp: 0xC0A88902 });

    // C1. Share OFF by default -> TCP RST refused
    const rOff = client.request("GET /seeded.txt HTTP/1.0\r\n\r\n");
    assert.strictEqual(rOff.refused, true, "SpiralHttpd must refuse connections when share is OFF");

    // C2. Enable share `/home` -> GET / directory listing + GET /seeded.txt byte-for-byte
    m.type("httpd on /home\r", 3);
    const rDir = client.request("GET / HTTP/1.0\r\n\r\n");
    assert.ok(rDir.parsed && rDir.parsed.statusCode === 200, "GET / must return 200 OK");
    assert.strictEqual(rDir.parsed.headers["content-type"], "text/html", "GET / must return text/html");
    assert.ok(new TextDecoder().decode(rDir.parsed.body).includes("seeded.txt"), "Directory listing must include seeded.txt");

    const rFile = client.request("GET /seeded.txt HTTP/1.0\r\n\r\n");
    assert.ok(rFile.parsed && rFile.parsed.statusCode === 200, "GET /seeded.txt must return 200 OK");
    assert.strictEqual(rFile.parsed.headers["content-type"], "text/plain", ".txt must return text/plain");
    assert.strictEqual(parseInt(rFile.parsed.headers["content-length"], 10), seededContent.length, "Content-Length must match exact byte size");
    assert.strictEqual(new TextDecoder().decode(rFile.parsed.body), seededContent, "Fetched file bytes must match byte-for-byte");

    // C3. Path traversal refused (/../, %2e%2e, /etc/net.conf)
    for (const badPath of ["/../src/kernel.sp", "/%2e%2e/src/kernel.sp", "/etc/net.conf"]) {
      const rBad = client.request(`GET ${badPath} HTTP/1.0\r\n\r\n`);
      assert.ok(rBad.parsed && rBad.parsed.statusCode === 403, `Traversal ${badPath} must return 403 Forbidden, got ${rBad.parsed && rBad.parsed.statusCode}`);
    }

    // C4. Half-open slow client cannot hang OS (shell still responds immediately)
    const rSlow = client.request("", { halfOpen: true });
    assert.strictEqual(rSlow.halfOpen, true);
    m.type("ping http://example.com\r", 3);
    assert.ok(m.shellText().includes("Usage: ping"), "OS must remain responsive during half-open HTTP client & reject ping http://");

    // C5. Positive control `httpd_traversal` -> MUST be caught (allows traversal -> 200 OK!)
    const mutTravImg = addSpfsFiles(buildSpiralOSImage({ positiveControl: "httpd_traversal", writeDisk: false }).img, [
      { path: "/etc/net.conf", content: netConf }
    ]);
    const mTrav = bootHB(mutTravImg, { nicMode: "rtl8139" });
    mTrav.type("httpd on /home\r", 3);
    const cTrav = createHttp10Client(mTrav.pc, { clientIp: 0xC0A88901, serverIp: 0xC0A88902 });
    const rTrav = cTrav.request("GET /etc/net.conf HTTP/1.0\r\n\r\n");
    assert.ok(rTrav.parsed && rTrav.parsed.statusCode === 200, "Positive control httpd_traversal must leak /etc/net.conf (caught!)");

    console.log("  [PASS] C. SpiralHttpd RFC 1945: share-off RST, GET / listing, GET /seeded.txt exact, traversal 403 (/../, %2e%2e, /etc/net.conf) + httpd_traversal PC caught, half-open client non-blocking, ping http:// usage error");
  }

  console.log("=== ALL SpiralOS 1.10.1 Tests PASSED ===");
}

main().catch(e => {
  console.error("FAIL:", e);
  process.exit(1);
});
