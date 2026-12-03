#!/usr/bin/env python3
"""
SpiralOS 1.8 Host Page Patcher (tools/patch_18_hosts.py)
ConsciousNode SoftWorks · MIT

Adds to the three host HTML pages (only host device additions allowed by SPEC-1.8):
  1. ClipboardDevice on hummingbird.html (ports 0x02B0..0x02B4),
     tabcomp.html (TC-32 syscall 42), triton/spiralos-triton.html (ports 33..35).
  2. Real PCI bus model on hummingbird.html (with Bus 0->1 PCI-to-PCI bridge,
     generic BAR sizing, VBE, Intel HDA, and bridged Ethernet NIC).
  3. RTL8139 and RTL8169/8101E network cards + VirtualEthLAN + independent
     RFC-compliant VirtualLanRouter (ARP/IPv4/ICMP/UDP/DHCP) on hummingbird.html.
  4. Intel HDA controller + simple documented codec + Web Audio output on
     hummingbird.html, with UI selectors for NIC (RTL8139/RTL8169) and Audio (SB16/HDA).
"""

import os
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))

# =============================================================================
# 1. Hummingbird Devices JS Block
# =============================================================================
HB_DEVICES_JS = r"""
// ============================================================================
// SpiralOS 1.8 Host Devices: Clipboard, RTL8139, RTL8169, Virtual LAN & Router, Intel HDA
// ============================================================================

class ClipboardDevice {
  constructor() {
    this.hostText = "";
    this.txBytes = [];
    this.rxBytes = [];
    this.rxPos = 0;
    this.guestWriteCount = 0;
  }
  reset() {
    this.txBytes = [];
    this.rxBytes = [];
    this.rxPos = 0;
  }
  getText() { return this.hostText; }
  setText(str) { this.hostText = String(str || ""); }
  portRead(port) {
    if (port === 0x02B4) return 0xC1;
    if (port === 0x02B2) return this.rxBytes.length & 0xFF;
    if (port === 0x02B3) return (this.rxBytes.length >>> 8) & 0xFF;
    if (port === 0x02B1) {
      if (this.rxPos < this.rxBytes.length) return this.rxBytes[this.rxPos++] & 0xFF;
      return 0;
    }
    return 0;
  }
  portWrite(port, val) {
    val &= 0xFF;
    if (port === 0x02B0) {
      if (val === 1) {
        this.txBytes = [];
      } else if (val === 2) {
        let s = "";
        for (let i = 0; i < this.txBytes.length; i++) s += String.fromCharCode(this.txBytes[i]);
        this.hostText = s;
        this.guestWriteCount++;
      } else if (val === 3) {
        this.rxBytes = [];
        for (let i = 0; i < this.hostText.length && i < 24000; i++) {
          this.rxBytes.push(this.hostText.charCodeAt(i) & 0xFF);
        }
        this.rxPos = 0;
      }
    } else if (port === 0x02B1) {
      if (this.txBytes.length < 24000) this.txBytes.push(val);
    }
  }
}

// Independent RFC-compliant Virtual LAN Router (RFC 826, 791, 792, 768, 2131)
// Peer on the Ethernet wire only — never inspects guest RAM.
class VirtualLanRouter {
  constructor(lan) {
    this.lan = lan;
    this.routerMac = new Uint8Array([0x02, 0x00, 0x5E, 0x00, 0x00, 0x01]);
    this.routerIp = new Uint8Array([10, 0, 2, 1]);
    this.subnetMask = new Uint8Array([255, 255, 255, 0]);
    this.leases = new Map(); // macHex -> ipLastOctet
    this.nextHostOctet = 15;
    this.rxCount = 0;
    this.txCount = 0;
    this.arpReplies = 0;
    this.icmpReplies = 0;
    this.dhcpOffers = 0;
    this.dhcpAcks = 0;
  }
  _macKey(bytes, off) {
    let k = "";
    for (let i = 0; i < 6; i++) k += bytes[off + i].toString(16).padStart(2, "0");
    return k;
  }
  _allocIp(macHex) {
    if (!this.leases.has(macHex)) {
      const oct = this.nextHostOctet++;
      if (this.nextHostOctet > 250) this.nextHostOctet = 15;
      this.leases.set(macHex, oct);
    }
    return new Uint8Array([10, 0, 2, this.leases.get(macHex)]);
  }
  _cksum16(buf, off, len) {
    let sum = 0;
    for (let i = 0; i + 1 < len; i += 2) {
      sum += ((buf[off + i] << 8) | buf[off + i + 1]);
    }
    if (len & 1) sum += (buf[off + len - 1] << 8);
    while (sum >>> 16) sum = (sum & 0xFFFF) + (sum >>> 16);
    return (~sum) & 0xFFFF;
  }
  _sameIp(buf, off, target) {
    return buf[off] === target[0] && buf[off+1] === target[1] && buf[off+2] === target[2] && buf[off+3] === target[3];
  }
  onWireFrame(frame) {
    if (!frame || frame.length < 14) return;
    this.rxCount++;
    const etype = (frame[12] << 8) | frame[13];
    if (etype === 0x0806 && frame.length >= 42) {
      this._handleArp(frame);
    } else if (etype === 0x0800 && frame.length >= 34) {
      this._handleIpv4(frame);
    }
  }
  _emit(pkt) {
    this.txCount++;
    this.lan.deliverFromRouter(pkt);
  }
  _handleArp(f) {
    const htype = (f[14] << 8) | f[15];
    const ptype = (f[16] << 8) | f[17];
    const oper  = (f[20] << 8) | f[21];
    if (htype !== 1 || ptype !== 0x0800 || oper !== 1) return;
    if (!this._sameIp(f, 38, this.routerIp)) return;
    const out = new Uint8Array(42);
    out.set(f.subarray(6, 12), 0);       // dst mac = requester
    out.set(this.routerMac, 6);          // src mac = router
    out[12] = 0x08; out[13] = 0x06;
    out[14] = 0x00; out[15] = 0x01;      // Ethernet
    out[16] = 0x08; out[17] = 0x00;      // IPv4
    out[18] = 6; out[19] = 4;
    out[20] = 0x00; out[21] = 0x02;      // ARP reply
    out.set(this.routerMac, 22);
    out.set(this.routerIp, 28);
    out.set(f.subarray(22, 28), 32);
    out.set(f.subarray(28, 32), 38);
    this.arpReplies++;
    this._emit(out);
  }
  _handleIpv4(f) {
    const verIhl = f[14];
    if ((verIhl >>> 4) !== 4) return;
    const ihl = (verIhl & 0x0F) * 4;
    if (ihl < 20 || f.length < 14 + ihl) return;
    if (this._cksum16(f, 14, ihl) !== 0) return;
    const totalLen = (f[16] << 8) | f[17];
    if (totalLen < ihl || 14 + totalLen > f.length) return;
    const proto = f[23];
    const ipOff = 14 + ihl;
    const payLen = totalLen - ihl;
    if (proto === 1 && payLen >= 8 && this._sameIp(f, 30, this.routerIp)) {
      // ICMP Echo Request (type 8, code 0)
      if (f[ipOff] !== 8 || f[ipOff + 1] !== 0) return;
      if (this._cksum16(f, ipOff, payLen) !== 0) return;
      const out = new Uint8Array(14 + 20 + payLen);
      out.set(f.subarray(6, 12), 0);
      out.set(this.routerMac, 6);
      out[12] = 0x08; out[13] = 0x00;
      out[14] = 0x45; out[15] = 0x00;
      const tot = 20 + payLen;
      out[16] = (tot >>> 8) & 0xFF; out[17] = tot & 0xFF;
      out[18] = f[18]; out[19] = f[19];
      out[20] = 0x00; out[21] = 0x00;
      out[22] = 64; out[23] = 1;
      out.set(this.routerIp, 26);
      out.set(f.subarray(26, 30), 30);
      const ipSum = this._cksum16(out, 14, 20);
      out[24] = (ipSum >>> 8) & 0xFF; out[25] = ipSum & 0xFF;
      out.set(f.subarray(ipOff, ipOff + payLen), 34);
      out[34] = 0; out[35] = 0; out[36] = 0; out[37] = 0;
      const icmpSum = this._cksum16(out, 34, payLen);
      out[36] = (icmpSum >>> 8) & 0xFF; out[37] = icmpSum & 0xFF;
      this.icmpReplies++;
      this._emit(out);
    } else if (proto === 17 && payLen >= 8) {
      const srcPort = (f[ipOff] << 8) | f[ipOff + 1];
      const dstPort = (f[ipOff + 2] << 8) | f[ipOff + 3];
      if (srcPort === 68 && dstPort === 67 && payLen >= 8 + 240) {
        this._handleDhcp(f, ipOff + 8, payLen - 8);
      }
    }
  }
  _handleDhcp(f, off, len) {
    if (f[off] !== 1) return; // BOOTREQUEST
    if (f[off + 236] !== 99 || f[off + 237] !== 130 || f[off + 238] !== 83 || f[off + 239] !== 99) return;
    let msgType = 0;
    let p = off + 240;
    const end = off + len;
    while (p < end) {
      const opt = f[p++];
      if (opt === 0) continue;
      if (opt === 255) break;
      if (p >= end) break;
      const olen = f[p++];
      if (opt === 53 && olen >= 1) msgType = f[p];
      p += olen;
    }
    if (msgType !== 1 && msgType !== 3) return;
    const macHex = this._macKey(f, off + 28);
    const assignedIp = this._allocIp(macHex);
    const replyType = (msgType === 1) ? 2 : 5; // OFFER or ACK
    if (replyType === 2) this.dhcpOffers++; else this.dhcpAcks++;

    const dhcpLen = 240 + 32;
    const udpLen = 8 + dhcpLen;
    const ipTot = 20 + udpLen;
    const out = new Uint8Array(14 + ipTot);
    out.set([0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF], 0);
    out.set(this.routerMac, 6);
    out[12] = 0x08; out[13] = 0x00;
    out[14] = 0x45; out[16] = (ipTot >>> 8) & 0xFF; out[17] = ipTot & 0xFF;
    out[22] = 64; out[23] = 17;
    out.set(this.routerIp, 26);
    out.set([255, 255, 255, 255], 30);
    const ipSum = this._cksum16(out, 14, 20);
    out[24] = (ipSum >>> 8) & 0xFF; out[25] = ipSum & 0xFF;
    // UDP header
    out[34] = 0; out[35] = 67;
    out[36] = 0; out[37] = 68;
    out[38] = (udpLen >>> 8) & 0xFF; out[39] = udpLen & 0xFF;
    // BOOTP/DHCP payload
    const d = 42;
    out[d + 0] = 2; out[d + 1] = 1; out[d + 2] = 6;
    out.set(f.subarray(off + 4, off + 8), d + 4);   // xid
    out.set(assignedIp, d + 16);                    // yiaddr
    out.set(this.routerIp, d + 20);                 // siaddr
    out.set(f.subarray(off + 28, off + 34), d + 28);// chaddr
    out[d + 236] = 99; out[d + 237] = 130; out[d + 238] = 83; out[d + 239] = 99;
    let q = d + 240;
    out[q++] = 53; out[q++] = 1; out[q++] = replyType;
    out[q++] = 1;  out[q++] = 4; out.set(this.subnetMask, q); q += 4;
    out[q++] = 3;  out[q++] = 4; out.set(this.routerIp, q); q += 4;
    out[q++] = 54; out[q++] = 4; out.set(this.routerIp, q); q += 4;
    out[q++] = 51; out[q++] = 4; out[q++] = 0; out[q++] = 0; out[q++] = 0x0E; out[q++] = 0x10;
    out[q++] = 255;
    this._emit(out);
  }
}

class VirtualEthLAN {
  constructor(ownerPc) {
    this.ownerPc = ownerPc;
    this.router = new VirtualLanRouter(this);
    this.routerEnabled = true;
    this.bc = null;
    if (!globalThis.__spiralEthHub) globalThis.__spiralEthHub = new Set();
    globalThis.__spiralEthHub.add(this);
    if (typeof BroadcastChannel !== "undefined" && typeof process === "undefined") {
      try {
        this.bc = new BroadcastChannel("spiralos-eth-lan-v1");
        this.bc.onmessage = (ev) => {
          if (ev && ev.data && ev.data.frame) {
            const arr = new Uint8Array(ev.data.frame);
            if (this.ownerPc && this.ownerPc.activeNic) {
              this.ownerPc.activeNic.receiveFrame(arr);
            }
          }
        };
      } catch (e) {}
    }
  }
  destroy() {
    if (globalThis.__spiralEthHub) globalThis.__spiralEthHub.delete(this);
    if (this.bc) { try { this.bc.close(); } catch (e) {} this.bc = null; }
  }
  transmitFromGuest(frameBytes) {
    const copy = new Uint8Array(frameBytes);
    // Deliver to other Hummingbird instances on in-memory hub
    if (globalThis.__spiralEthHub) {
      for (const peer of globalThis.__spiralEthHub) {
        if (peer !== this && peer.ownerPc && peer.ownerPc.activeNic) {
          peer.ownerPc.activeNic.receiveFrame(new Uint8Array(copy));
        }
      }
    }
    // Deliver to other tabs via BroadcastChannel
    if (this.bc) {
      try { this.bc.postMessage({ frame: Array.from(copy) }); } catch (e) {}
    }
    // Deliver to built-in Virtual Router
    if (this.routerEnabled && this.router) {
      this.router.onWireFrame(copy);
    }
  }
  deliverFromRouter(frameBytes) {
    if (this.ownerPc && this.ownerPc.activeNic) {
      this.ownerPc.activeNic.receiveFrame(new Uint8Array(frameBytes));
    }
  }
}

// Ethernet CRC32 helper (IEEE 802.3)
function ethCrc32(bytes) {
  let c = 0xFFFFFFFF;
  for (let i = 0; i < bytes.length; i++) {
    c ^= bytes[i];
    for (let k = 0; k < 8; k++) c = (c & 1) ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
  }
  return (c ^ 0xFFFFFFFF) >>> 0;
}

// Realtek RTL8139C/D NIC Model (10EC:8139) — DMA to RBSTART and TSAD[0..3] only
class RTL8139Device {
  constructor(pc, macBytes) {
    this.pc = pc;
    this.mac = new Uint8Array(macBytes || [0x52, 0x54, 0x00, 0x18, 0x39, 0x01]);
    this.reset();
  }
  reset() {
    this.rbstart = 0;
    this.tsad = [0, 0, 0, 0];
    this.tsd = [0x00002000, 0x00002000, 0x00002000, 0x00002000];
    this.cr = 0x01; // BUFE=1
    this.capr = 0xFFF0;
    this.cbr = 0;
    this.imr = 0;
    this.isr = 0;
    this.rcr = 0;
    this.tcr = 0x03000000;
    this.rxQueue = [];
    this.txFrames = 0;
    this.rxFrames = 0;
  }
  _ringSize() {
    const rblen = (this.rcr >>> 11) & 3;
    return (8192 << rblen);
  }
  receiveFrame(frame) {
    if ((this.cr & 0x08) === 0 || this.rbstart === 0) {
      if (this.rxQueue.length < 256) this.rxQueue.push(frame);
      return;
    }
    this._dmaDeliver(frame);
  }
  _drainQueue() {
    while (this.rxQueue.length > 0 && (this.cr & 0x08) !== 0 && this.rbstart !== 0) {
      this._dmaDeliver(this.rxQueue.shift());
    }
  }
  _dmaDeliver(frame) {
    const ringSize = this._ringSize();
    const flen = frame.length;
    const totalWithFcs = flen + 4;
    const crc = ethCrc32(frame);
    const hdr = [0x01, 0x00, totalWithFcs & 0xFF, (totalWithFcs >>> 8) & 0xFF];
    const fcs = [crc & 0xFF, (crc >>> 8) & 0xFF, (crc >>> 16) & 0xFF, (crc >>> 24) & 0xFF];
    let pos = this.cbr % ringSize;
    const writeByte = (b) => {
      const p = (this.rbstart + pos) >>> 0;
      if (p < this.pc.ramSize) this.pc.ram[p] = b & 0xFF;
      pos = (pos + 1) % ringSize;
    };
    for (let i = 0; i < 4; i++) writeByte(hdr[i]);
    for (let i = 0; i < flen; i++) writeByte(frame[i]);
    for (let i = 0; i < 4; i++) writeByte(fcs[i]);
    this.cbr = ((this.cbr + 4 + totalWithFcs + 3) & ~3) % ringSize;
    this.cr &= ~0x01; // clear BUFE
    this.isr |= 0x01; // ROK
    this.rxFrames++;
  }
  readReg(off, size) {
    off &= 0xFF;
    const rd8 = (o) => {
      if (o < 6) return this.mac[o];
      if (o >= 0x10 && o < 0x20) return (this.tsd[(o - 0x10) >>> 2] >>> ((o & 3) * 8)) & 0xFF;
      if (o >= 0x20 && o < 0x30) return (this.tsad[(o - 0x20) >>> 2] >>> ((o & 3) * 8)) & 0xFF;
      if (o >= 0x30 && o < 0x34) return (this.rbstart >>> ((o - 0x30) * 8)) & 0xFF;
      if (o === 0x37) {
        const caprReal = (this.capr + 16) & 0xFFFF;
        if (caprReal === this.cbr) this.cr |= 0x01; else this.cr &= ~0x01;
        return this.cr & 0xFF;
      }
      if (o === 0x38) return this.capr & 0xFF;
      if (o === 0x39) return (this.capr >>> 8) & 0xFF;
      if (o === 0x3A) return this.cbr & 0xFF;
      if (o === 0x3B) return (this.cbr >>> 8) & 0xFF;
      if (o === 0x3C) return this.imr & 0xFF;
      if (o === 0x3D) return (this.imr >>> 8) & 0xFF;
      if (o === 0x3E) return this.isr & 0xFF;
      if (o === 0x3F) return (this.isr >>> 8) & 0xFF;
      if (o >= 0x40 && o < 0x44) return (this.tcr >>> ((o - 0x40) * 8)) & 0xFF;
      if (o >= 0x44 && o < 0x48) return (this.rcr >>> ((o - 0x44) * 8)) & 0xFF;
      if (o === 0x52) return 0;
      if (o === 0x64) return 0x2D; // BMSR low: link up
      if (o === 0x65) return 0x78;
      return 0;
    };
    if (size === 1) return rd8(off);
    if (size === 2) return rd8(off) | (rd8(off + 1) << 8);
    return (rd8(off) | (rd8(off + 1) << 8) | (rd8(off + 2) << 16) | (rd8(off + 3) << 24)) >>> 0;
  }
  writeReg(off, val, size) {
    off &= 0xFF;
    val >>>= 0;
    if (off === 0x37 && size === 1) {
      if (val & 0x10) { this.reset(); return; }
      this.cr = (this.cr & 0x01) | (val & 0x0C);
      if (this.cr & 0x08) this._drainQueue();
      return;
    }
    if (off === 0x30 && size === 4) { this.rbstart = val; this._drainQueue(); return; }
    if (off === 0x38 && size === 2) {
      this.capr = val & 0xFFFF;
      const caprReal = (this.capr + 16) % this._ringSize();
      if (caprReal === this.cbr) this.cr |= 0x01;
      return;
    }
    if (off === 0x3C && size === 2) { this.imr = val & 0xFFFF; return; }
    if (off === 0x3E && size === 2) { this.isr &= ~(val & 0xFFFF); return; }
    if (off === 0x44 && size === 4) { this.rcr = val; return; }
    if (off === 0x40 && size === 4) { this.tcr = (this.tcr & 0x7C800000) | (val & ~0x7C800000); return; }
    if (off >= 0x20 && off < 0x30 && size === 4) {
      this.tsad[(off - 0x20) >>> 2] = val;
      return;
    }
    if (off >= 0x10 && off < 0x20 && size === 4) {
      const idx = (off - 0x10) >>> 2;
      const len = val & 0x1FFF;
      const phys = this.tsad[idx] >>> 0;
      if (len > 0 && len <= 1792 && (this.cr & 0x04) && phys + len <= this.pc.ramSize) {
        const frame = new Uint8Array(len);
        for (let i = 0; i < len; i++) frame[i] = this.pc.ram[phys + i];
        this.tsd[idx] = (val & 0x1FFF) | 0x0000A000; // TOK | OWN
        this.isr |= 0x04;
        this.txFrames++;
        if (this.pc.ethLan) this.pc.ethLan.transmitFromGuest(frame);
      } else {
        this.tsd[idx] = val | 0x00002000;
      }
      return;
    }
  }
}

// Realtek RTL8101E / RTL8169-family NIC Model (10EC:8136) — Descriptor Rings DMA only
class RTL8169Device {
  constructor(pc, macBytes) {
    this.pc = pc;
    this.mac = new Uint8Array(macBytes || [0x52, 0x54, 0x00, 0x18, 0x69, 0x01]);
    this.reset();
  }
  reset() {
    this.cr = 0;
    this.tnpdsLo = 0; this.tnpdsHi = 0;
    this.rdsarLo = 0; this.rdsarHi = 0;
    this.txIdx = 0;
    this.rxIdx = 0;
    this.imr = 0; this.isr = 0;
    this.tcr = 0x34000000; // XID = 0x340 (RTL8101E / 8102E family)
    this.rcr = 0;
    this.rms = 0x0600;
    this.phyar = 0;
    this.phyRegs = new Uint16Array(32);
    this.phyRegs[0] = 0x1000; // BMCR: auto-neg enabled
    this.phyRegs[1] = 0x782D; // BMSR: link up + auto-neg complete
    this.phyRegs[2] = 0x001C; // PHYID1: Realtek
    this.phyRegs[3] = 0xC816; // PHYID2
    this.rxQueue = [];
    this.txFrames = 0;
    this.rxFrames = 0;
    this.rxDroppedNoOwn = 0;
  }
  _rd32(phys) {
    if (phys + 3 >= this.pc.ramSize) return 0;
    return (this.pc.ram[phys] | (this.pc.ram[phys+1]<<8) | (this.pc.ram[phys+2]<<16) | (this.pc.ram[phys+3]<<24)) >>> 0;
  }
  _wr32(phys, v) {
    if (phys + 3 >= this.pc.ramSize) return;
    this.pc.ram[phys] = v & 0xFF;
    this.pc.ram[phys+1] = (v >>> 8) & 0xFF;
    this.pc.ram[phys+2] = (v >>> 16) & 0xFF;
    this.pc.ram[phys+3] = (v >>> 24) & 0xFF;
  }
  receiveFrame(frame) {
    if ((this.cr & 0x08) === 0 || this.rdsarLo === 0) {
      if (this.rxQueue.length < 256) this.rxQueue.push(frame);
      return;
    }
    this._dmaDeliver(frame);
  }
  _drainQueue() {
    while (this.rxQueue.length > 0 && (this.cr & 0x08) !== 0 && this.rdsarLo !== 0) {
      if (!this._dmaDeliver(this.rxQueue[0])) break;
      this.rxQueue.shift();
    }
  }
  _dmaDeliver(frame) {
    const descPhys = (this.rdsarLo + this.rxIdx * 16) >>> 0;
    const opts1 = this._rd32(descPhys);
    if ((opts1 & 0x80000000) === 0) {
      // OWN bit clear -> hardware CANNOT overwrite guest descriptor!
      this.rxDroppedNoOwn++;
      return false;
    }
    const bufSize = opts1 & 0x3FFF;
    const eor = opts1 & 0x40000000;
    const bufPhys = this._rd32(descPhys + 8);
    const flen = Math.min(frame.length, bufSize);
    if (bufPhys + flen <= this.pc.ramSize) {
      for (let i = 0; i < flen; i++) this.pc.ram[bufPhys + i] = frame[i];
    }
    const outLen = Math.min(flen + 4, bufSize);
    // Clear OWN (bit 31), preserve EOR (bit 30), set FS|LS (0x30000000) + length
    const newOpts1 = (eor | 0x30000000 | (outLen & 0x3FFF)) >>> 0;
    this._wr32(descPhys, newOpts1);
    this.rxIdx = eor ? 0 : (this.rxIdx + 1);
    this.isr |= 0x01; // ROK
    this.rxFrames++;
    return true;
  }
  _processTxRing() {
    if ((this.cr & 0x04) === 0 || this.tnpdsLo === 0) return;
    for (let guard = 0; guard < 64; guard++) {
      const descPhys = (this.tnpdsLo + this.txIdx * 16) >>> 0;
      const opts1 = this._rd32(descPhys);
      if ((opts1 & 0x80000000) === 0) break; // OWN clear
      const eor = opts1 & 0x40000000;
      const len = opts1 & 0x3FFF;
      const bufPhys = this._rd32(descPhys + 8);
      if (len > 0 && len <= 1792 && bufPhys + len <= this.pc.ramSize) {
        const frame = new Uint8Array(len);
        for (let i = 0; i < len; i++) frame[i] = this.pc.ram[bufPhys + i];
        this.txFrames++;
        if (this.pc.ethLan) this.pc.ethLan.transmitFromGuest(frame);
      }
      this._wr32(descPhys, (opts1 & ~0x80000000) >>> 0); // Clear OWN
      this.txIdx = eor ? 0 : (this.txIdx + 1);
      this.isr |= 0x04; // TOK
    }
  }
  readReg(off, size) {
    off &= 0xFF;
    const rd8 = (o) => {
      if (o < 6) return this.mac[o];
      if (o >= 0x20 && o < 0x24) return (this.tnpdsLo >>> ((o - 0x20) * 8)) & 0xFF;
      if (o === 0x37) return this.cr & 0xFF;
      if (o === 0x3C) return this.imr & 0xFF;
      if (o === 0x3D) return (this.imr >>> 8) & 0xFF;
      if (o === 0x3E) return this.isr & 0xFF;
      if (o === 0x3F) return (this.isr >>> 8) & 0xFF;
      if (o >= 0x40 && o < 0x44) return (this.tcr >>> ((o - 0x40) * 8)) & 0xFF;
      if (o >= 0x44 && o < 0x48) return (this.rcr >>> ((o - 0x44) * 8)) & 0xFF;
      if (o >= 0x60 && o < 0x64) return (this.phyar >>> ((o - 0x60) * 8)) & 0xFF;
      if (o === 0x6C) return 0x13; // LinkUp(0x02) | 100Mbps(0x10) | FullDuplex(0x01)
      if (o === 0xDA) return this.rms & 0xFF;
      if (o === 0xDB) return (this.rms >>> 8) & 0xFF;
      if (o >= 0xE4 && o < 0xE8) return (this.rdsarLo >>> ((o - 0xE4) * 8)) & 0xFF;
      return 0;
    };
    if (size === 1) return rd8(off);
    if (size === 2) return rd8(off) | (rd8(off + 1) << 8);
    return (rd8(off) | (rd8(off + 1) << 8) | (rd8(off + 2) << 16) | (rd8(off + 3) << 24)) >>> 0;
  }
  writeReg(off, val, size) {
    off &= 0xFF;
    val >>>= 0;
    if (off === 0x37 && size === 1) {
      if (val & 0x10) { this.reset(); return; }
      this.cr = val & 0x0C;
      if (this.cr & 0x08) this._drainQueue();
      return;
    }
    if (off === 0x38 && size === 1) {
      if (val & 0x40) this._processTxRing();
      return;
    }
    if (off === 0x20 && size === 4) { this.tnpdsLo = val; this.txIdx = 0; return; }
    if (off === 0x24 && size === 4) { this.tnpdsHi = val; return; }
    if (off === 0xE4 && size === 4) { this.rdsarLo = val; this.rxIdx = 0; this._drainQueue(); return; }
    if (off === 0xE8 && size === 4) { this.rdsarHi = val; return; }
    if (off === 0x3C && size === 2) { this.imr = val & 0xFFFF; return; }
    if (off === 0x3E && size === 2) { this.isr &= ~(val & 0xFFFF); return; }
    if (off === 0x40 && size === 4) { this.tcr = (this.tcr & 0x7CC00000) | (val & ~0x7CC00000); return; }
    if (off === 0x44 && size === 4) { this.rcr = val; return; }
    if (off === 0xDA && size === 2) { this.rms = val & 0x3FFF; return; }
    if (off === 0x60 && size === 4) {
      const reg = (val >>> 16) & 0x1F;
      if (val & 0x80000000) {
        this.phyRegs[reg] = val & 0xFFFF;
        this.phyar = val & 0x7FFFFFFF; // clear busy
      } else {
        this.phyar = 0x80000000 | (reg << 16) | (this.phyRegs[reg] & 0xFFFF);
      }
      return;
    }
  }
}

// Intel High Definition Audio Controller + Simple Documented Codec (MMIO 0xFEB00000)
// Codec 0 (Vendor/Device 0x1AF41800):
//   NID 0x01: AFG (4 widgets: 0x02..0x05)
//   NID 0x02: Audio Output DAC (44.1kHz + 48kHz, 16-bit stereo)
//   NID 0x03: Audio Mixer <- [0x02]
//   NID 0x04: Pin Complex (Integrated Speaker, EAPD capable) <- [0x03]
//   NID 0x05: Pin Complex (Line Out Jack) <- [0x03]
class IntelHDADevice {
  constructor(pc) {
    this.pc = pc;
    this.pcmCapture = [];
    this.audioCtx = null;
    this.nextPlayTime = 0;
    this.reset();
  }
  reset() {
    this.gctl = 0;
    this.statests = 0;
    this.corblbase = 0; this.corbubase = 0;
    this.corbwp = 0; this.corbrp = 0;
    this.corbctl = 0; this.corbsts = 0;
    this.rirblbase = 0; this.rirbubase = 0;
    this.rirbwp = 0; this.rirbctl = 0; this.rirbsts = 0;
    this.sd0ctl = 0; this.sd0sts = 0; this.sd0lpib = 0;
    this.sd0cbl = 0; this.sd0lvi = 0; this.sd0fmt = 0;
    this.sd0bdlpl = 0; this.sd0bdlpu = 0;
    this.codecState = {
      dacStreamCh: 0,
      dacFmt: 0,
      pin4Ctrl: 0,
      pin4Eapd: 0,
      dacGain: 0,
      verbsHandled: 0
    };
    this.lastBdlIoc = 0;
    this.lastStreamCh = 0;
    this.lastStreamRate = 0;
    this.dmaCount = 0;
    this.pcmCapture = [];
  }
  _rd32(phys) {
    if (phys + 3 >= this.pc.ramSize) return 0;
    return (this.pc.ram[phys] | (this.pc.ram[phys+1]<<8) | (this.pc.ram[phys+2]<<16) | (this.pc.ram[phys+3]<<24)) >>> 0;
  }
  _wr32(phys, v) {
    if (phys + 3 >= this.pc.ramSize) return;
    this.pc.ram[phys] = v & 0xFF;
    this.pc.ram[phys+1] = (v >>> 8) & 0xFF;
    this.pc.ram[phys+2] = (v >>> 16) & 0xFF;
    this.pc.ram[phys+3] = (v >>> 24) & 0xFF;
  }
  _handleVerb(cmd) {
    const cad = (cmd >>> 28) & 0x0F;
    const nid = (cmd >>> 20) & 0x7F;
    const verb12 = (cmd >>> 8) & 0xFFF;
    const verb4 = (cmd >>> 16) & 0x0F;
    const param8 = cmd & 0xFF;
    const param16 = cmd & 0xFFFF;
    if (cad !== 0) return 0;
    this.codecState.verbsHandled++;
    if (verb12 === 0xF00) {
      // GET_PARAMETER
      if (nid === 0x00) {
        if (param8 === 0x00) return 0x1AF41800; // Vendor/Device ID
        if (param8 === 0x02) return 0x00100001; // Revision
        if (param8 === 0x04) return 0x00010001; // 1 node starting at 0x01
      } else if (nid === 0x01) {
        if (param8 === 0x04) return 0x00020004; // 4 widgets: 0x02..0x05
        if (param8 === 0x05) return 0x00000001; // AFG
        if (param8 === 0x0A) return 0x00020060; // 16-bit, 44.1kHz (bit 5) + 48kHz (bit 6)
      } else if (nid === 0x02) {
        if (param8 === 0x09) return 0x0000001D; // Type 0 (Audio Output), Stereo, AmpOut, FmtOvrd
        if (param8 === 0x0A) return 0x00020060; // 16-bit, 44.1kHz + 48kHz
        if (param8 === 0x0E) return 0x00000000; // 0 connections
      } else if (nid === 0x03) {
        if (param8 === 0x09) return 0x00200001; // Type 2 (Audio Mixer)
        if (param8 === 0x0E) return 0x00000001; // 1 connection
      } else if (nid === 0x04) {
        if (param8 === 0x09) return 0x00400011; // Type 4 (Pin Complex)
        if (param8 === 0x0C) return 0x00010010; // Pin Caps: Output(0x10) + EAPD(0x10000)
        if (param8 === 0x0E) return 0x00000001; // 1 connection
      } else if (nid === 0x05) {
        if (param8 === 0x09) return 0x00400011; // Type 4 (Pin Complex)
        if (param8 === 0x0C) return 0x00000010; // Pin Caps: Output(0x10)
        if (param8 === 0x0E) return 0x00000001; // 1 connection
      }
      return 0;
    }
    if (verb12 === 0xF02) {
      // GET_CONN_LIST
      if (nid === 0x03) return 0x00000002;
      if (nid === 0x04 || nid === 0x05) return 0x00000003;
      return 0;
    }
    if (verb12 === 0xF1C) {
      // GET_CONFIG_DEFAULT
      if (nid === 0x04) return 0x90170110; // Integrated Speaker (dev=1)
      if (nid === 0x05) return 0x01014020; // Rear Line Out Jack (dev=0)
      return 0;
    }
    if (verb12 === 0x706 && nid === 0x02) { this.codecState.dacStreamCh = param8; return 0; }
    if (verb12 === 0x707 && nid === 0x04) { this.codecState.pin4Ctrl = param8; return 0; }
    if (verb12 === 0x70C && nid === 0x04) { this.codecState.pin4Eapd = param8; return 0; }
    if (verb4 === 0x2 && nid === 0x02) { this.codecState.dacFmt = param16; return 0; }
    if (verb4 === 0x3 && nid === 0x02) { this.codecState.dacGain = param16 & 0x7F; return 0; }
    return 0;
  }
  _processCorb() {
    if ((this.corbctl & 0x02) === 0 || this.corblbase === 0 || this.rirblbase === 0) return;
    let guard = 0;
    while ((this.corbrp & 0xFF) !== (this.corbwp & 0xFF) && guard < 256) {
      guard++;
      this.corbrp = (this.corbrp + 1) & 0xFF;
      const verb = this._rd32((this.corblbase + this.corbrp * 4) >>> 0);
      const resp = this._handleVerb(verb);
      this.rirbwp = (this.rirbwp + 1) & 0xFF;
      const rOff = (this.rirblbase + this.rirbwp * 8) >>> 0;
      this._wr32(rOff, resp);
      this._wr32(rOff + 4, 0); // CAD 0
      this.rirbsts |= 0x01;
    }
  }
  _runOutputStream() {
    if (this.sd0bdlpl === 0 || this.sd0cbl === 0) return;
    const fmt = this.sd0fmt & 0xFFFF;
    const ch = (fmt & 0x0F) + 1;
    const baseRate = (fmt & 0x4000) ? 44100 : 48000;
    this.lastStreamCh = ch;
    this.lastStreamRate = baseRate;
    const bdlPhys = this.sd0bdlpl >>> 0;
    const pcmPhys = this._rd32(bdlPhys);
    const lenBytes = this._rd32(bdlPhys + 8);
    const ioc = this._rd32(bdlPhys + 12) & 1;
    this.lastBdlIoc = ioc;
    if (lenBytes === 0 || pcmPhys + lenBytes > this.pc.ramSize) return;
    const numSamples = lenBytes >>> 1; // 16-bit samples
    const captured = new Int16Array(numSamples);
    for (let i = 0; i < numSamples; i++) {
      const lo = this.pc.ram[pcmPhys + i * 2];
      const hi = this.pc.ram[pcmPhys + i * 2 + 1];
      let s = lo | (hi << 8);
      if (s >= 32768) s -= 65536;
      captured[i] = s;
      if (this.pcmCapture.length < 262144) this.pcmCapture.push(s);
    }
    this.sd0lpib = lenBytes;
    if (ioc && (this.sd0ctl & 0x04)) {
      this.sd0sts |= 0x04; // BCIS (Buffer Completion Interrupt Status)
    }
    this.dmaCount++;
    this._playWebAudio(captured, baseRate, ch);
  }
  _playWebAudio(samples, rate, ch) {
    if (typeof window === "undefined") return;
    const AC = window.AudioContext || window.webkitAudioContext;
    if (!AC) return;
    try {
      if (!this.audioCtx) this.audioCtx = new AC();
      if (this.audioCtx.state === "suspended") this.audioCtx.resume().catch(() => {});
      const frames = Math.floor(samples.length / Math.max(1, ch));
      if (frames <= 0) return;
      const buf = this.audioCtx.createBuffer(2, frames, rate);
      const chL = buf.getChannelData(0);
      const chR = buf.getChannelData(1);
      for (let i = 0; i < frames; i++) {
        chL[i] = samples[i * ch] / 32768;
        chR[i] = (ch > 1 ? samples[i * ch + 1] : samples[i * ch]) / 32768;
      }
      const src = this.audioCtx.createBufferSource();
      src.buffer = buf;
      src.connect(this.audioCtx.destination);
      const now = this.audioCtx.currentTime;
      const start = Math.max(now, this.nextPlayTime);
      src.start(start);
      this.nextPlayTime = start + frames / rate;
    } catch (e) {}
  }
  readReg(off, size) {
    off &= 0x3FFF;
    const rd32 = (o) => {
      if (o === 0x00) return 0x00014401; // GCAP + VMIN/VMAJ
      if (o === 0x08) return this.gctl;
      if (o === 0x0C) return (this.statests << 16);
      if (o === 0x40) return this.corblbase;
      if (o === 0x44) return this.corbubase;
      if (o === 0x48) return (this.corbwp & 0xFFFF) | ((this.corbrp & 0xFFFF) << 16);
      if (o === 0x4C) return (this.corbctl & 0xFF) | ((this.corbsts & 0xFF) << 8) | (0x42 << 16);
      if (o === 0x50) return this.rirblbase;
      if (o === 0x54) return this.rirbubase;
      if (o === 0x58) return (this.rirbwp & 0xFFFF);
      if (o === 0x5C) return (this.rirbctl & 0xFF) | ((this.rirbsts & 0xFF) << 8) | (0x42 << 16);
      if (o === 0x100) return (this.sd0ctl & 0xFFFFFF) | ((this.sd0sts & 0xFF) << 24);
      if (o === 0x104) return this.sd0lpib;
      if (o === 0x108) return this.sd0cbl;
      if (o === 0x10C) return (this.sd0lvi & 0xFFFF);
      if (o === 0x110) return (this.sd0fmt & 0xFFFF) << 16;
      if (o === 0x118) return this.sd0bdlpl;
      if (o === 0x11C) return this.sd0bdlpu;
      return 0;
    };
    const aligned = off & ~3;
    const shift = (off & 3) * 8;
    const v = rd32(aligned);
    if (size === 4) return v >>> 0;
    if (size === 2) return (v >>> shift) & 0xFFFF;
    return (v >>> shift) & 0xFF;
  }
  writeReg(off, val, size) {
    off &= 0x3FFF;
    val >>>= 0;
    if (off === 0x08) {
      const prev = this.gctl & 1;
      this.gctl = val;
      if ((val & 1) === 0) {
        this.statests = 0;
      } else if (prev === 0 && (val & 1) === 1) {
        this.statests = 0x0001; // Codec 0 present
      }
      return;
    }
    if (off === 0x0E) { this.statests &= ~(val & 0xFFFF); return; }
    if (off === 0x40) { this.corblbase = val; return; }
    if (off === 0x44) { this.corbubase = val; return; }
    if (off === 0x48) {
      this.corbwp = val & 0xFF;
      this._processCorb();
      return;
    }
    if (off === 0x4A) {
      if (val & 0x8000) this.corbrp = 0;
      return;
    }
    if (off === 0x4C) {
      this.corbctl = val & 0xFF;
      if (this.corbctl & 0x02) this._processCorb();
      return;
    }
    if (off === 0x50) { this.rirblbase = val; return; }
    if (off === 0x54) { this.rirbubase = val; return; }
    if (off === 0x58) { if (val & 0x8000) this.rirbwp = 0; return; }
    if (off === 0x5C) { this.rirbctl = val & 0xFF; return; }
    if (off === 0x5D) { this.rirbsts &= ~(val & 0xFF); return; }
    if (off === 0x100) {
      this.sd0ctl = val & 0xFFFFFF;
      if (this.sd0ctl & 0x01) { this.sd0sts = 0; this.sd0lpib = 0; }
      if (this.sd0ctl & 0x02) this._runOutputStream();
      return;
    }
    if (off === 0x103) { this.sd0sts &= ~(val & 0xFF); return; }
    if (off === 0x108) { this.sd0cbl = val; return; }
    if (off === 0x10C) { this.sd0lvi = val & 0xFFFF; return; }
    if (off === 0x112) { this.sd0fmt = val & 0xFFFF; return; }
    if (off === 0x118) { this.sd0bdlpl = val; return; }
    if (off === 0x11C) { this.sd0bdlpu = val; return; }
  }
}
"""

def patch_hummingbird():
    p = os.path.join(ROOT, "hummingbird.html")
    s = open(p, "r", encoding="utf-8").read()
    if "class IntelHDADevice" in s:
        print("hummingbird.html already patched for 1.8")
        return

    # 1. Insert new device classes right before class PCIBus
    assert "class PCIBus {" in s, "class PCIBus not found"
    s = s.replace("class PCIBus {", HB_DEVICES_JS + "\nclass PCIBus {", 1)

    # 2. Upgrade PCIBus with PCI-to-PCI bridge (00:03.0 -> bus 1), Intel HDA (00:04.0), bridged NIC (01:00.0), generic BAR sizing & getDeviceTable()
    old_pci_reset = """  reset() {
    this.configAddr = 0;
    this.devices.clear();

    // Bus 0, Device 0, Function 0 (devfn = 0x00): Intel 440FX Host Bridge
    const hostBridge = new Uint8Array(256);
    const hbView = new DataView(hostBridge.buffer);
    hbView.setUint16(0x00, 0x8086, true); // Vendor: Intel
    hbView.setUint16(0x02, 0x1237, true); // Device: 82441FX
    hbView.setUint16(0x04, 0x0006, true); // Command
    hbView.setUint16(0x06, 0x0200, true); // Status
    hbView.setUint32(0x08, 0x06000002, true); // Class 060000 (Host bridge), Rev 2
    this.devices.set(0x0000, hostBridge);

    // Bus 0, Device 2, Function 0 (devfn = 0x10): Standard VBE VGA Controller
    const vgaDev = new Uint8Array(256);
    const vgaView = new DataView(vgaDev.buffer);
    vgaView.setUint16(0x00, 0x1234, true); // Vendor: Standard QEMU/Bochs VBE
    vgaView.setUint16(0x02, 0x1111, true); // Device: Standard VGA
    vgaView.setUint16(0x04, 0x0003, true); // Command: I/O + Mem enabled
    vgaView.setUint16(0x06, 0x0000, true); // Status
    vgaView.setUint32(0x08, 0x03000000, true); // Class 030000 (VGA compatible controller)
    vgaView.setUint32(0x10, 0xE0000008, true); // BAR0: Prefetchable LFB at 0xE0000000
    this.devices.set(0x0010, vgaDev);
  }"""

    new_pci_reset = """  _addDev(bus, dev, fn, cfg) {
    const devfn = ((dev & 31) << 3) | (fn & 7);
    const key = ((bus & 0xFF) << 8) | devfn;
    const buf = new Uint8Array(256);
    const dv = new DataView(buf.buffer);
    dv.setUint16(0x00, cfg.vendor, true);
    dv.setUint16(0x02, cfg.device, true);
    dv.setUint16(0x04, cfg.cmd || 0, true);
    dv.setUint16(0x06, cfg.status || 0, true);
    dv.setUint32(0x08, ((cfg.classCode << 24) | (cfg.subclass << 16) | ((cfg.progIf || 0) << 8) | (cfg.rev || 0)) >>> 0, true);
    buf[0x0E] = cfg.hdrType || 0;
    if (cfg.hdrType === 1) {
      buf[0x18] = cfg.priBus || 0;
      buf[0x19] = cfg.secBus || 1;
      buf[0x1A] = cfg.subBus || 1;
    }
    const barMeta = [];
    if (cfg.bars) {
      for (let i = 0; i < cfg.bars.length; i++) {
        const b = cfg.bars[i];
        if (b) {
          dv.setUint32(0x10 + i * 4, b.raw >>> 0, true);
          barMeta[i] = b;
        }
      }
    }
    buf[0x3C] = cfg.irqLine || 0;
    buf[0x3D] = cfg.irqPin || 0;
    this.devices.set(key, buf);
    this.barMeta.set(key, barMeta);
    this.devList.push({ bus, dev, fn, ...cfg });
  }

  getDeviceTable() {
    return this.devList.map(d => ({
      bus: d.bus, dev: d.dev, fn: d.fn,
      vendor: d.vendor, device: d.device,
      classCode: d.classCode, subclass: d.subclass,
      hdrType: d.hdrType || 0
    }));
  }

  reset() {
    this.configAddr = 0;
    this.devices.clear();
    this.barMeta = new Map();
    this.devList = [];

    // 00:00.0 Intel 440FX Host Bridge
    this._addDev(0, 0, 0, { vendor: 0x8086, device: 0x1237, cmd: 0x0006, status: 0x0200, classCode: 0x06, subclass: 0x00, rev: 2 });
    // 00:02.0 Standard VBE VGA Controller
    this._addDev(0, 2, 0, {
      vendor: 0x1234, device: 0x1111, cmd: 0x0003, classCode: 0x03, subclass: 0x00,
      bars: [{ raw: 0xE0000008, size: 16 * 1024 * 1024, flags: 0x08 }]
    });
    // 00:03.0 Intel PCI-to-PCI Bridge (Bus 0 -> Bus 1)
    this._addDev(0, 3, 0, {
      vendor: 0x8086, device: 0x244E, cmd: 0x0007, classCode: 0x06, subclass: 0x04,
      hdrType: 1, priBus: 0, secBus: 1, subBus: 1
    });
    // 00:04.0 Intel ICH9 HDA Controller (unless disabled)
    if (!this.pc || !this.pc.disableHda) {
      this._addDev(0, 4, 0, {
        vendor: 0x8086, device: 0x293E, cmd: 0x0000, classCode: 0x04, subclass: 0x03,
        irqLine: 11, irqPin: 1,
        bars: [{ raw: 0xFEB00000, size: 16384, flags: 0x00 }]
      });
    }
    // 01:00.0 Bridged Ethernet NIC (behind PCI-to-PCI bridge on Bus 1!)
    const nicMode = (this.pc && this.pc.nicMode) ? this.pc.nicMode : "rtl8139";
    if (nicMode === "rtl8139") {
      this._addDev(1, 0, 0, {
        vendor: 0x10EC, device: 0x8139, cmd: 0x0000, classCode: 0x02, subclass: 0x00,
        irqLine: 10, irqPin: 1,
        bars: [
          { raw: 0x0000C001, size: 256, flags: 0x01 },
          { raw: 0xFEB10000, size: 256, flags: 0x00 }
        ]
      });
    } else if (nicMode === "rtl8169") {
      this._addDev(1, 0, 0, {
        vendor: 0x10EC, device: 0x8136, cmd: 0x0000, classCode: 0x02, subclass: 0x00,
        irqLine: 10, irqPin: 1,
        bars: [
          { raw: 0x0000C001, size: 256, flags: 0x01 },
          { raw: 0xFEB10000, size: 4096, flags: 0x00 }
        ]
      });
    }
  }"""

    assert old_pci_reset in s, "old_pci_reset not found"
    s = s.replace(old_pci_reset, new_pci_reset, 1)

    old_bar_probe = """    if (key === 0x0010 && offset === 0x10) {
      // BAR0 size probe (16 MB = 0xFF000008)
      if ((val >>> 0) === 0xFFFFFFFF) {
        val = 0xFF000008;
      } else {
        val = (val & 0xFF000000) | 0x08;
      }
    }"""

    new_bar_probe = """    if (offset >= 0x10 && offset <= 0x24) {
      const bIdx = (offset - 0x10) >>> 2;
      const meta = this.barMeta ? this.barMeta.get(key) : null;
      const bm = meta ? meta[bIdx] : null;
      if (!bm) {
        val = 0;
      } else if ((val >>> 0) === 0xFFFFFFFF) {
        val = ((~(bm.size - 1)) | bm.flags) >>> 0;
      } else {
        val = ((val & (~(bm.size - 1))) | bm.flags) >>> 0;
      }
    }"""

    assert old_bar_probe in s, "old_bar_probe not found"
    s = s.replace(old_bar_probe, new_bar_probe, 1)

    # 3. Wire devices into HummingbirdPC constructor & reset()
    old_ctor = """    this.pci = new PCIBus(this);"""

    new_ctor = """    this.nicMode = "rtl8139";   // 'rtl8139' | 'rtl8169' | 'none'
    this.audioMode = "sb16";    // 'sb16' | 'hda' | 'none'
    this.disableHda = false;
    this.clipboard = new ClipboardDevice();
    this.ethLan = new VirtualEthLAN(this);
    this.rtl8139 = new RTL8139Device(this);
    this.rtl8169 = new RTL8169Device(this);
    this.activeNic = this.rtl8139;
    this.hda = new IntelHDADevice(this);
    this.pci = new PCIBus(this);"""

    assert old_ctor in s, "old_ctor not found"
    s = s.replace(old_ctor, new_ctor, 1)

    old_reset = """    this.pci.reset();"""
    new_reset = """    this.activeNic = (this.nicMode === "rtl8169") ? this.rtl8169 : (this.nicMode === "rtl8139" ? this.rtl8139 : null);
    if (this.rtl8139) this.rtl8139.reset();
    if (this.rtl8169) this.rtl8169.reset();
    if (this.hda) this.hda.reset();
    if (this.clipboard) this.clipboard.reset();
    this.pci.reset();"""
    assert old_reset in s, "old_reset not found"
    s = s.replace(old_reset, new_reset, 1)

    # 4. Wire MMIO (0xFEB00000 HDA, 0xFEB10000 NIC) into physRead8/16/32 and physWrite8/16/32
    s = s.replace(
        "    if (physAddr >= this.vbeLfbPhysBase && physAddr < (this.vbeLfbPhysBase + this.vga.vbeLfbSize) >>> 0) {\n      return this.vga.vbeLfb[(physAddr - this.vbeLfbPhysBase) >>> 0];\n    }\n    return 0xFF;",
        "    if (physAddr >= this.vbeLfbPhysBase && physAddr < (this.vbeLfbPhysBase + this.vga.vbeLfbSize) >>> 0) {\n      return this.vga.vbeLfb[(physAddr - this.vbeLfbPhysBase) >>> 0];\n    }\n"
        "    if (physAddr >= 0xFEB00000 && physAddr < 0xFEB04000 && this.hda && !this.disableHda) return this.hda.readReg(physAddr - 0xFEB00000, 1);\n"
        "    if (physAddr >= 0xFEB10000 && physAddr < 0xFEB11000 && this.activeNic) return this.activeNic.readReg(physAddr - 0xFEB10000, 1);\n"
        "    return 0xFF;", 1
    )
    s = s.replace(
        "    if (physAddr >= this.vbeLfbPhysBase && physAddr < (this.vbeLfbPhysBase + this.vga.vbeLfbSize) >>> 0) {\n      this.vga.vbeLfb[(physAddr - this.vbeLfbPhysBase) >>> 0] = val & 0xFF;\n    }",
        "    if (physAddr >= this.vbeLfbPhysBase && physAddr < (this.vbeLfbPhysBase + this.vga.vbeLfbSize) >>> 0) {\n      this.vga.vbeLfb[(physAddr - this.vbeLfbPhysBase) >>> 0] = val & 0xFF;\n      return;\n    }\n"
        "    if (physAddr >= 0xFEB00000 && physAddr < 0xFEB04000 && this.hda && !this.disableHda) { this.hda.writeReg(physAddr - 0xFEB00000, val, 1); return; }\n"
        "    if (physAddr >= 0xFEB10000 && physAddr < 0xFEB11000 && this.activeNic) { this.activeNic.writeReg(physAddr - 0xFEB10000, val, 1); return; }", 1
    )
    s = s.replace(
        "    return this.physRead8(physAddr) | (this.physRead8((physAddr + 1) >>> 0) << 8);",
        "    if (physAddr >= 0xFEB00000 && physAddr < 0xFEB04000 && this.hda && !this.disableHda) return this.hda.readReg(physAddr - 0xFEB00000, 2);\n"
        "    if (physAddr >= 0xFEB10000 && physAddr < 0xFEB11000 && this.activeNic) return this.activeNic.readReg(physAddr - 0xFEB10000, 2);\n"
        "    return this.physRead8(physAddr) | (this.physRead8((physAddr + 1) >>> 0) << 8);", 1
    )
    s = s.replace(
        "    this.physWrite8(physAddr, val & 0xFF);\n    this.physWrite8((physAddr + 1) >>> 0, (val >>> 8) & 0xFF);",
        "    if (physAddr >= 0xFEB00000 && physAddr < 0xFEB04000 && this.hda && !this.disableHda) { this.hda.writeReg(physAddr - 0xFEB00000, val, 2); return; }\n"
        "    if (physAddr >= 0xFEB10000 && physAddr < 0xFEB11000 && this.activeNic) { this.activeNic.writeReg(physAddr - 0xFEB10000, val, 2); return; }\n"
        "    this.physWrite8(physAddr, val & 0xFF);\n    this.physWrite8((physAddr + 1) >>> 0, (val >>> 8) & 0xFF);", 1
    )
    s = s.replace(
        "    return (\n      this.physRead8(physAddr) |\n      (this.physRead8((physAddr + 1) >>> 0) << 8) |\n      (this.physRead8((physAddr + 2) >>> 0) << 16) |\n      (this.physRead8((physAddr + 3) >>> 0) << 24)\n    ) >>> 0;",
        "    if (physAddr >= 0xFEB00000 && physAddr < 0xFEB04000 && this.hda && !this.disableHda) return this.hda.readReg(physAddr - 0xFEB00000, 4);\n"
        "    if (physAddr >= 0xFEB10000 && physAddr < 0xFEB11000 && this.activeNic) return this.activeNic.readReg(physAddr - 0xFEB10000, 4);\n"
        "    return (\n      this.physRead8(physAddr) |\n      (this.physRead8((physAddr + 1) >>> 0) << 8) |\n      (this.physRead8((physAddr + 2) >>> 0) << 16) |\n      (this.physRead8((physAddr + 3) >>> 0) << 24)\n    ) >>> 0;", 1
    )
    # physWrite32: hook right before fallback physWrite8
    s = s.replace(
        "    this.physWrite8(physAddr, val & 0xFF);\n    this.physWrite8((physAddr + 1) >>> 0, (val >>> 8) & 0xFF);\n    this.physWrite8((physAddr + 2) >>> 0, (val >>> 16) & 0xFF);",
        "    if (physAddr >= 0xFEB00000 && physAddr < 0xFEB04000 && this.hda && !this.disableHda) { this.hda.writeReg(physAddr - 0xFEB00000, val, 4); return; }\n"
        "    if (physAddr >= 0xFEB10000 && physAddr < 0xFEB11000 && this.activeNic) { this.activeNic.writeReg(physAddr - 0xFEB10000, val, 4); return; }\n"
        "    this.physWrite8(physAddr, val & 0xFF);\n    this.physWrite8((physAddr + 1) >>> 0, (val >>> 8) & 0xFF);\n    this.physWrite8((physAddr + 2) >>> 0, (val >>> 16) & 0xFF);", 1
    )

    # 5. Wire I/O ports: Clipboard (0x02B0..0x02B7), NIC I/O (0xC000..0xC0FF), and gate SB16 on audioMode === 'sb16'
    s = s.replace(
        "    if (port >= 0xCF8 && port <= 0xCFF) {\n      return this.pci.portRead(port, size);\n    }",
        "    if (port >= 0xCF8 && port <= 0xCFF) {\n      return this.pci.portRead(port, size);\n    }\n"
        "    if (port >= 0x02B0 && port <= 0x02B7 && !this.strictBios && this.clipboard) {\n      return this.clipboard.portRead(port);\n    }\n"
        "    if (port >= 0xC000 && port <= 0xC0FF && this.activeNic) {\n      return this.activeNic.readReg(port - 0xC000, size);\n    }", 1
    )
    s = s.replace(
        "    if (port >= 0xCF8 && port <= 0xCFF) {\n      this.pci.portWrite(port, val, size);\n      return;\n    }",
        "    if (port >= 0xCF8 && port <= 0xCFF) {\n      this.pci.portWrite(port, val, size);\n      return;\n    }\n"
        "    if (port >= 0x02B0 && port <= 0x02B7 && !this.strictBios && this.clipboard) {\n      this.clipboard.portWrite(port, val);\n      return;\n    }\n"
        "    if (port >= 0xC000 && port <= 0xC0FF && this.activeNic) {\n      this.activeNic.writeReg(port - 0xC000, val, size);\n      return;\n    }", 1
    )
    # Gate SB16 on audioMode === 'sb16'
    s = s.replace(
        "return this.sb16.portRead(port);",
        "return (this.audioMode === 'sb16') ? this.sb16.portRead(port) : 0xFF;", 1
    )
    s = s.replace(
        "if (!this.strictBios) this.sb16.portWrite(port, val);",
        "if (!this.strictBios && this.audioMode === 'sb16') this.sb16.portWrite(port, val);", 1
    )

    # 6. Add UI dropdowns for NIC & Audio and Clipboard Sync button in toolbar (after sel-vbe-pitch-pad)
    ui_anchor = '<select id="sel-vbe-pitch-pad"'
    if ui_anchor in s:
        idx = s.find("</select>", s.find(ui_anchor))
        if idx != -1:
            idx += len("</select>")
            ui_add = (
                '\n      <select id="sel-nic-mode" class="select-ctrl" title="PCI Ethernet NIC (Bus 1)">'
                '<option value="rtl8139">NIC: RTL8139</option>'
                '<option value="rtl8169">NIC: RTL8101E/8169</option>'
                '<option value="none">NIC: None</option></select>'
                '\n      <select id="sel-audio-mode" class="select-ctrl" title="Audio Controller">'
                '<option value="sb16">Audio: SB16</option>'
                '<option value="hda">Audio: Intel HDA</option></select>'
                '\n      <button id="btn-clip-sync" class="btn" title="Copy OS clipboard to browser (user gesture)">Copy Clip</button>'
            )
            s = s[:idx] + ui_add + s[idx:]

    # Wire UI listeners safely if document exists
    ui_js_anchor = "window.hummingbirdPC = pc;"
    if ui_js_anchor in s:
        ui_js = """window.hummingbirdPC = pc;
  const selNic = document.getElementById('sel-nic-mode');
  if (selNic) selNic.addEventListener('change', () => { pc.nicMode = selNic.value; pc.reset(); });
  const selAud = document.getElementById('sel-audio-mode');
  if (selAud) selAud.addEventListener('change', () => { pc.audioMode = selAud.value; pc.reset(); });
  const btnClip = document.getElementById('btn-clip-sync');
  if (btnClip) btnClip.addEventListener('click', () => {
    const txt = pc.clipboard ? pc.clipboard.getText() : '';
    if (navigator.clipboard && navigator.clipboard.writeText && txt) navigator.clipboard.writeText(txt).catch(() => {});
  });"""
        s = s.replace(ui_js_anchor, ui_js, 1)

    open(p, "w", encoding="utf-8").write(s)
    print("Patched hummingbird.html OK")

def patch_tabcomp():
    p = os.path.join(ROOT, "tabcomp.html")
    s = open(p, "r", encoding="utf-8").read()
    if "case 42: { // CLIP_IO" in s:
        print("tabcomp.html already patched for 1.8")
        return

    # Add hostClipboard state in TC32 constructor
    s = s.replace(
        "this.pcmCapture = [];",
        "this.pcmCapture = [];\n      this.hostClipboard = '';\n      this.getHostClipboard = () => this.hostClipboard;\n      this.setHostClipboard = (t) => { this.hostClipboard = String(t || ''); };", 1
    )

    # Add TC-32 syscall 42 right after case 41
    target = "        case 41: { // AUDIO_WRITE(src_phys_addr, num_frames) -> frames_written"
    assert target in s, "case 41 not found in tabcomp.html"
    # Find end of case 41 block
    pos = s.find(target)
    end_case41 = s.find("        default:", pos)
    assert end_case41 != -1, "default: after case 41 not found"
    clip_case = """        case 42: { // CLIP_IO(cmd=R0, physAddr=R1, len=R2)
          const cmd = this.reg[0] | 0;
          const phys = this.reg[1] >>> 0;
          const len = this.reg[2] | 0;
          if (cmd === 0) { this.reg[0] = 1; break; }
          if (cmd === 1) {
            const n = Math.max(0, Math.min(len, 24000));
            let out = "";
            for (let i = 0; i < n; i++) {
              const a = (phys + i) >>> 0;
              if (a < this.ram.length) out += String.fromCharCode(this.ram[a]);
            }
            this.hostClipboard = out;
            this.reg[0] = n;
          } else if (cmd === 2) {
            const n = Math.max(0, Math.min(len, this.hostClipboard.length));
            for (let i = 0; i < n; i++) {
              const a = (phys + i) >>> 0;
              if (a < this.ram.length) this.ram[a] = this.hostClipboard.charCodeAt(i) & 0xFF;
            }
            this.reg[0] = n;
          } else {
            this.reg[0] = -1;
          }
          break;
        }
"""
    s = s[:end_case41] + clip_case + s[end_case41:]
    open(p, "w", encoding="utf-8").write(s)
    print("Patched tabcomp.html OK")

def patch_triton():
    p = os.path.join(ROOT, "triton/spiralos-triton.html")
    s = open(p, "r", encoding="utf-8").read()
    if "this.clipAddr" in s:
        print("triton/spiralos-triton.html already patched for 1.8")
        return

    s = s.replace(
        "    this.audioDmaAddr = 0;",
        "    this.audioDmaAddr = 0;\n    this.clipAddr = 0;\n    this.clipLen = 0;\n    this.clipRes = 0;\n    this.hostClipboard = '';\n    this.getHostClipboard = () => this.hostClipboard;\n    this.setHostClipboard = (t) => { this.hostClipboard = String(t || ''); };", 1
    )
    # handlePortIn: port 35 -> clipRes
    s = s.replace(
        "    } else if (port === 32) {",
        "    } else if (port === 35) {\n      this.setReg(rd, this.clipRes);\n    } else if (port === 32) {", 1
    )
    # handlePortOut: ports 33, 34, 35
    s = s.replace(
        "    } else if (port === 30) {",
        "    } else if (port === 33) {\n"
        "      this.clipAddr = fullVal;\n"
        "    } else if (port === 34) {\n"
        "      this.clipLen = fullVal;\n"
        "    } else if (port === 35) {\n"
        "      if (w0 === 0) { this.clipRes = 1; }\n"
        "      else if (w0 === 1) {\n"
        "        const n = Math.max(0, Math.min(this.clipLen, 24000));\n"
        "        let out = '';\n"
        "        for (let i = 0; i < n; i++) {\n"
        "          const a = this.clipAddr + i;\n"
        "          if (a >= 0 && a < this.ramSize) out += String.fromCharCode(this.mem[a] & 0xFF);\n"
        "        }\n"
        "        this.hostClipboard = out;\n"
        "        this.clipRes = n;\n"
        "      } else if (w0 === 2) {\n"
        "        const n = Math.max(0, Math.min(this.clipLen, this.hostClipboard.length));\n"
        "        for (let i = 0; i < n; i++) {\n"
        "          const a = this.clipAddr + i;\n"
        "          if (a >= 0 && a < this.ramSize) this.mem[a] = this.hostClipboard.charCodeAt(i) & 0xFF;\n"
        "        }\n"
        "        this.clipRes = n;\n"
        "      } else { this.clipRes = -1; }\n"
        "    } else if (port === 30) {", 1
    )
    open(p, "w", encoding="utf-8").write(s)
    print("Patched triton/spiralos-triton.html OK")

if __name__ == "__main__":
    patch_hummingbird()
    patch_tabcomp()
    patch_triton()
