"use strict";
/**
 * Independent JS MBR + FAT32 Oracle (tests/fat32-mbr-oracle.js)
 * ConsciousNode SoftWorks · Licence: MIT
 *
 * Written from scratch against the Microsoft FAT32 specification, sharing zero
 * code with SpiralOS's os/fat.sp or os/apps/app_build.sp.
 */

function parseMBR(diskBytes) {
  if (!diskBytes || diskBytes.length < 512) throw new Error("Disk image < 512 bytes");
  const dv = new DataView(diskBytes.buffer, diskBytes.byteOffset, diskBytes.byteLength);
  const sig = dv.getUint16(510, true);
  if (sig !== 0xAA55) throw new Error(`Invalid MBR signature: 0x${sig.toString(16)}`);
  const partitions = [];
  for (let i = 0; i < 4; i++) {
    const o = 446 + i * 16;
    partitions.push({
      index: i + 1,
      status: diskBytes[o],
      active: diskBytes[o] === 0x80,
      type: diskBytes[o + 4],
      startLba: dv.getUint32(o + 8, true),
      sectorCount: dv.getUint32(o + 12, true),
    });
  }
  return { signature: sig, partitions };
}

class FAT32Volume {
  constructor(diskBytes, partStartLba, partSectorCount) {
    this.disk = diskBytes;
    this.dv = new DataView(diskBytes.buffer, diskBytes.byteOffset, diskBytes.byteLength);
    this.partStartLba = partStartLba;
    this.partSectorCount = partSectorCount;
    const base = partStartLba * 512;
    if (base + 512 > diskBytes.length) throw new Error("Partition start past end of disk");
    const sig = this.dv.getUint16(base + 510, true);
    if (sig !== 0xAA55) throw new Error(`Invalid FAT32 VBR signature: 0x${sig.toString(16)}`);

    this.bytesPerSec = this.dv.getUint16(base + 11, true);
    this.secPerClus = diskBytes[base + 13];
    this.rsvdSecCnt = this.dv.getUint16(base + 14, true);
    this.numFats = diskBytes[base + 16];
    this.rootEntCnt = this.dv.getUint16(base + 17, true);
    this.totSec16 = this.dv.getUint16(base + 19, true);
    this.fatSz16 = this.dv.getUint16(base + 22, true);
    this.totSec32 = this.dv.getUint32(base + 32, true);
    this.fatSz32 = this.dv.getUint32(base + 36, true);
    this.rootClus = this.dv.getUint32(base + 44, true);

    if (this.bytesPerSec !== 512) throw new Error(`Unsupported bytesPerSec=${this.bytesPerSec}`);
    if (this.rootEntCnt !== 0 || this.fatSz16 !== 0 || this.fatSz32 === 0) {
      throw new Error("Not a valid FAT32 BPB (rootEntCnt/fatSz16/fatSz32 mismatch)");
    }
    if ((this.secPerClus & (this.secPerClus - 1)) !== 0 || this.secPerClus === 0) {
      throw new Error(`Invalid secPerClus=${this.secPerClus}`);
    }
    if (this.numFats < 1 || this.numFats > 2) throw new Error(`Invalid numFats=${this.numFats}`);

    this.fatStartLba = partStartLba + this.rsvdSecCnt;
    this.dataStartLba = this.fatStartLba + this.numFats * this.fatSz32;
    const dataSecs = this.totSec32 - (this.rsvdSecCnt + this.numFats * this.fatSz32);
    this.maxCluster = Math.floor(dataSecs / this.secPerClus) + 1;
  }

  verifyDualFatMirror() {
    if (this.numFats < 2) return true;
    const f1 = this.fatStartLba * 512;
    const f2 = (this.fatStartLba + this.fatSz32) * 512;
    const len = this.fatSz32 * 512;
    for (let i = 0; i < len; i++) {
      if (this.disk[f1 + i] !== this.disk[f2 + i]) {
        throw new Error(`FAT1 != FAT2 mismatch at byte offset ${i}`);
      }
    }
    return true;
  }

  readFatEntry(clus) {
    const off = this.fatStartLba * 512 + clus * 4;
    return this.dv.getUint32(off, true) & 0x0FFFFFFF;
  }

  writeFatEntry(clus, val) {
    const v = val & 0x0FFFFFFF;
    for (let f = 0; f < this.numFats; f++) {
      const off = (this.fatStartLba + f * this.fatSz32) * 512 + clus * 4;
      const cur = this.dv.getUint32(off, true);
      this.dv.setUint32(off, (cur & 0xF0000000) | v, true);
    }
  }

  allocCluster() {
    for (let c = 2; c <= this.maxCluster; c++) {
      if (this.readFatEntry(c) === 0) {
        this.writeFatEntry(c, 0x0FFFFFFF);
        const start = this.clusterToOffset(c);
        this.disk.fill(0, start, start + this.secPerClus * 512);
        return c;
      }
    }
    throw new Error("FAT32 volume full");
  }

  clusterToOffset(clus) {
    return (this.dataStartLba + (clus - 2) * this.secPerClus) * 512;
  }

  getClusterChain(startClus) {
    const chain = [];
    let c = startClus & 0x0FFFFFFF;
    const seen = new Set();
    while (c >= 2 && c < 0x0FFFFFF8) {
      if (seen.has(c)) throw new Error(`FAT32 cluster loop at ${c}`);
      seen.add(c);
      chain.push(c);
      c = this.readFatEntry(c);
    }
    return chain;
  }

  readClusterChain(startClus, maxLen) {
    if (startClus < 2) return new Uint8Array(0);
    const chain = this.getClusterChain(startClus);
    const clusBytes = this.secPerClus * 512;
    const total = maxLen !== undefined ? Math.min(maxLen, chain.length * clusBytes) : chain.length * clusBytes;
    const out = new Uint8Array(total);
    let pos = 0;
    for (const c of chain) {
      const take = Math.min(clusBytes, total - pos);
      if (take <= 0) break;
      const off = this.clusterToOffset(c);
      out.set(this.disk.subarray(off, off + take), pos);
      pos += take;
    }
    return out;
  }

  listClusterDir(startClus) {
    const raw = this.readClusterChain(startClus);
    const entries = [];
    let lfnParts = [];
    for (let o = 0; o + 32 <= raw.length; o += 32) {
      const first = raw[o];
      if (first === 0x00) break;
      if (first === 0xE5) { lfnParts = []; continue; }
      const attr = raw[o + 11];
      if (attr === 0x0F) {
        const seq = first & 0x3F;
        let part = "";
        const offs = [1, 3, 5, 7, 9, 14, 16, 18, 20, 22, 24, 28, 30];
        for (const p of offs) {
          const ch = raw[o + p] | (raw[o + p + 1] << 8);
          if (ch === 0x0000 || ch === 0xFFFF) break;
          part += String.fromCharCode(ch);
        }
        lfnParts.push({ seq, part });
        continue;
      }
      if (attr & 0x08) { lfnParts = []; continue; } // volume label
      let shortBase = "";
      for (let i = 0; i < 8; i++) shortBase += String.fromCharCode(raw[o + i]);
      let shortExt = "";
      for (let i = 8; i < 11; i++) shortExt += String.fromCharCode(raw[o + i]);
      shortBase = shortBase.trimEnd();
      shortExt = shortExt.trimEnd();
      const shortName = shortExt ? `${shortBase}.${shortExt}` : shortBase;
      let name = shortName;
      if (lfnParts.length > 0) {
        lfnParts.sort((a, b) => a.seq - b.seq);
        name = lfnParts.map(x => x.part).join("");
        lfnParts = [];
      }
      const clusHi = raw[o + 20] | (raw[o + 21] << 8);
      const clusLo = raw[o + 26] | (raw[o + 27] << 8);
      const cluster = ((clusHi << 16) | clusLo) >>> 0;
      const size = (raw[o + 28] | (raw[o + 29] << 8) | (raw[o + 30] << 16) | (raw[o + 31] << 24)) >>> 0;
      entries.push({ name, shortName, attr, isDir: (attr & 0x10) !== 0, cluster, size });
    }
    return entries;
  }

  resolvePath(pathStr) {
    const parts = pathStr.replace(/^\/+/, "").split("/").filter(Boolean);
    let clus = this.rootClus;
    if (parts.length === 0) return { name: "/", isDir: true, cluster: clus, size: 0 };
    for (let i = 0; i < parts.length; i++) {
      const list = this.listClusterDir(clus);
      const hit = list.find(e => e.name.toLowerCase() === parts[i].toLowerCase() || e.shortName.toLowerCase() === parts[i].toLowerCase());
      if (!hit) return null;
      if (i === parts.length - 1) return hit;
      if (!hit.isDir) return null;
      clus = hit.cluster;
    }
    return null;
  }

  readFile(pathStr) {
    const ent = this.resolvePath(pathStr);
    if (!ent || ent.isDir) return null;
    return this.readClusterChain(ent.cluster, ent.size);
  }

  writeRootFile83(name83, dataBytes) {
    const upper = name83.toUpperCase();
    const [base, ext = ""] = upper.split(".");
    const clusBytes = this.secPerClus * 512;
    const needClus = Math.max(1, Math.ceil(dataBytes.length / clusBytes));
    let firstClus = 0, prevClus = 0;
    for (let i = 0; i < needClus; i++) {
      const c = this.allocCluster();
      if (!firstClus) firstClus = c;
      if (prevClus) this.writeFatEntry(prevClus, c);
      prevClus = c;
      const off = this.clusterToOffset(c);
      const slice = dataBytes.subarray(i * clusBytes, Math.min(dataBytes.length, (i + 1) * clusBytes));
      this.disk.set(slice, off);
    }
    // Find free 32-byte slot in root cluster
    const rootOff = this.clusterToOffset(this.rootClus);
    let slotOff = -1;
    for (let o = 0; o < clusBytes; o += 32) {
      const b0 = this.disk[rootOff + o];
      if (b0 === 0x00 || b0 === 0xE5) { slotOff = rootOff + o; break; }
    }
    if (slotOff < 0) throw new Error("Root directory cluster full");
    this.disk.fill(0, slotOff, slotOff + 32);
    for (let i = 0; i < 8; i++) this.disk[slotOff + i] = i < base.length ? base.charCodeAt(i) : 0x20;
    for (let i = 0; i < 3; i++) this.disk[slotOff + 8 + i] = i < ext.length ? ext.charCodeAt(i) : 0x20;
    this.disk[slotOff + 11] = 0x20; // archive
    this.dv.setUint16(slotOff + 20, (firstClus >>> 16) & 0xFFFF, true);
    this.dv.setUint16(slotOff + 26, firstClus & 0xFFFF, true);
    this.dv.setUint32(slotOff + 28, dataBytes.length >>> 0, true);
  }
}

module.exports = { parseMBR, FAT32Volume };
