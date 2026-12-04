// AUDIT-ONLY (Kehai): does setupstore / /store touch drive 0x80 when 0x80 is NOT the boot device?
// Hummingbird boots SpiralOS from floppy A: (DL=0x00). We attach a fake "internal hard disk" as drive 0x80:
// a classic MBR with one NTFS partition (type 0x07) at LBA 2048 covering the disk, filled with a pattern.
// Nothing on it is SpiralOS. Then we type `setupstore` and answer `y`, as a user would.
"use strict";
const ROOT = process.argv[2];
const path = require("path"), crypto = require("crypto");
const { loadEmulators } = require(path.join(ROOT, "tests/harness.js"));
loadEmulators();
const fs = require("fs");
const img = new Uint8Array(fs.readFileSync(path.join(ROOT, "spiralos.img")));
const SECS = 16384; // 8 MB fake internal disk
const disk = new Uint8Array(SECS * 512);
for (let i = 0; i < disk.length; i++) disk[i] = (i * 131 + 7) & 0xFF;
disk.fill(0, 0, 512);
disk[446] = 0x80; disk[446 + 4] = 0x07; // partition 1: NTFS, active
new DataView(disk.buffer).setUint32(446 + 8, 2048, true);
new DataView(disk.buffer).setUint32(446 + 12, SECS - 2048, true);
disk[510] = 0x55; disk[511] = 0xAA;
const before = Buffer.from(disk);
const sha = b => crypto.createHash("sha256").update(b).digest("hex").slice(0, 16);

const PLAIN = "1234567890-=\b\tqwertyuiop[]\r\0asdfghjkl;'`\0\\zxcvbnm,./";
const sc = a => a === 13 ? 0x1C : a === 32 ? 0x39 : (PLAIN.indexOf(String.fromCharCode(a)) + 2);
const hb = new globalThis.HummingbirdPC({ ramSizeMB: 16 });
hb.storeDisk = disk;
hb.loadFloppyImage(img);
const base = 0x200000, u32 = o => hb.ramView.getUint32(base + o, true);
const step = (n, max) => { const t = u32(0x0FFD04) + n; let r = 0; while (u32(0x0FFD04) < t && !hb.cpu.halted && r < max) { hb.cpu.runSteps(500000); r += 500000; } };
const type = (s, w = 3) => { for (const ch of s) { const c = ch.charCodeAt(0); hb.ps2.sendKeyScancode(sc(c)); hb.ps2.sendKeyScancode(sc(c) | 0x80); step(c === 13 ? w : 1, c === 13 ? 80000000 : 20000000); } step(2, 40000000); };
const text = () => { let o = ""; for (let i = 0; i < 4096; i++) { const c = hb.ram[base + 0x04B000 + i]; o += (c >= 32 && c < 127) ? String.fromCharCode(c) : "\n"; } return o.replace(/\n+/g, "\n").trim(); };
step(3, 400000000);
console.log("boot drive DL at reset: floppy A: (0x00). Fake internal disk on 0x80 sha before:", sha(before));
type("\r", 3);
type("setupstore\r", 4);
type("y\r", 6);
const t = text().split("\n").slice(-6).join(" | ");
console.log("shell tail:", t);
let changed = [];
for (let s = 0; s < SECS; s++) { if (Buffer.compare(before.subarray(s * 512, s * 512 + 512), Buffer.from(disk.subarray(s * 512, s * 512 + 512))) !== 0) changed.push(s); }
console.log("fake internal disk sha after:", sha(Buffer.from(disk)), "sectors changed:", changed.length, "first:", changed.slice(0, 8).join(","));
console.log("MBR partition 2 entry now:", Buffer.from(disk.subarray(462, 478)).toString("hex"), "partition 1 entry:", Buffer.from(disk.subarray(446, 462)).toString("hex"));
