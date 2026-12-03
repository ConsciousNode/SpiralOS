// ============================================================================
// SpiralOS 1.8 — Independent SCUMM v5 Reference Oracle (tests/scumm-oracle.js)
// Studio: ConsciousNode SoftWorks · Licence: MIT
//
// Clean-room SCUMM v5 interpreter written independently of os/apps/app_scumm.sp
// for differential verification: parses XOR-0x69 .000/.001 IFF containers,
// decodes SMAP strips, runs multi-thread bytecode VM, walkboxes, verbs,
// objects, actors, save/restore, and YM3812 OPL2 audio synthesis.
// ============================================================================
"use strict";

const { Opl2RefSynth } = require("./opl2-ref.js");

function decXor(buf, k = 0x69) {
  const out = new Uint8Array(buf.length);
  for (let i = 0; i < buf.length; i++) out[i] = buf[i] ^ k;
  return out;
}
function rdTag(u8, off) {
  return String.fromCharCode(u8[off], u8[off+1], u8[off+2], u8[off+3]);
}
function rdU32BE(u8, off) {
  return (((u8[off] << 24) | (u8[off+1] << 16) | (u8[off+2] << 8) | u8[off+3]) >>> 0);
}
function rdU32LE(u8, off) {
  return ((u8[off] | (u8[off+1] << 8) | (u8[off+2] << 16) | (u8[off+3] << 24)) >>> 0);
}
function rdU16LE(u8, off) { return u8[off] | (u8[off+1] << 8); }
function rdI16LE(u8, off) { const v = rdU16LE(u8, off); return v >= 32768 ? v - 65536 : v; }

function scanSubchunks(u8, start, end) {
  const list = [];
  let pos = start;
  while (pos + 8 <= end) {
    const tag = rdTag(u8, pos);
    const sz = rdU32BE(u8, pos + 4);
    if (sz < 8 || pos + sz > end) break;
    list.push({ tag, offset: pos, size: sz, bodyStart: pos + 8, bodyEnd: pos + sz });
    pos += sz;
  }
  return list;
}

class ScummOracle {
  constructor(indexEnc, dataEnc) {
    this.idx = decXor(indexEnc, 0x69);
    this.dat = decXor(dataEnc, 0x69);
    this.roomOffsets = new Map();
    this.scriptDir = new Map();
    this.soundDir = new Map();
    this.vars = new Int32Array(800);
    this.bitVars = new Uint8Array(2048);
    this.objStates = new Map();
    this.objOwners = new Map();
    this.actors = Array.from({ length: 16 }, () => ({ room: 0, x: 0, y: 0 }));
    this.verbs = new Map();
    this.threads = [];
    this.currentRoom = 0;
    this.roomWidth = 320;
    this.roomHeight = 144;
    this.palette = new Uint8Array(256 * 3);
    this.framebuffer = new Uint8Array(320 * 144);
    this.objects = [];
    this.walkboxes = [];
    this.messages = [];
    this.lastMessage = "";
    this.soundsTriggered = [];
    this.opl2 = new Opl2RefSynth(22050);
    this.audioPcm = [];

    this._parseIndex();
    this._parseLoff();
  }

  _parseIndex() {
    for (const ch of scanSubchunks(this.idx, 0, this.idx.length)) {
      if (ch.tag === "DSCR" || ch.tag === "DSOU") {
        const cnt = rdU16LE(this.idx, ch.bodyStart);
        const target = ch.tag === "DSCR" ? this.scriptDir : this.soundDir;
        for (let i = 0; i < cnt; i++) {
          const rm = this.idx[ch.bodyStart + 2 + i];
          const off = rdU32LE(this.idx, ch.bodyStart + 2 + cnt + i * 4);
          if (rm > 0) target.set(i, { room: rm, relOff: off });
        }
      }
    }
  }

  _parseLoff() {
    if (rdTag(this.dat, 0) !== "LECF") throw new Error("Missing LECF header");
    const lecfSize = rdU32BE(this.dat, 4);
    for (const ch of scanSubchunks(this.dat, 8, lecfSize)) {
      if (ch.tag === "LOFF") {
        const cnt = this.dat[ch.bodyStart];
        for (let i = 0; i < cnt; i++) {
          const rid = this.dat[ch.bodyStart + 1 + i * 5];
          const off = rdU32LE(this.dat, ch.bodyStart + 2 + i * 5);
          this.roomOffsets.set(rid, off);
        }
      }
    }
  }

  boot() {
    this._spawnGlobalScript(1);
    this.stepTick();
  }

  _spawnGlobalScript(scriptId) {
    const info = this.scriptDir.get(scriptId);
    if (!info) return;
    const lflfOff = this.roomOffsets.get(info.room);
    if (lflfOff === undefined) return;
    const absOff = lflfOff + info.relOff;
    if (rdTag(this.dat, absOff) !== "SCRP") return;
    const sz = rdU32BE(this.dat, absOff + 4);
    const code = this.dat.slice(absOff + 8, absOff + sz);
    this.threads.push({ id: scriptId, code, pc: 0, delay: 0, alive: true });
  }

  _spawnRawCode(id, code) {
    this.threads.push({ id, code, pc: 0, delay: 0, alive: true });
  }

  _playSound(soundId) {
    this.soundsTriggered.push(soundId);
    const info = this.soundDir.get(soundId);
    if (!info) return;
    const lflfOff = this.roomOffsets.get(info.room);
    if (lflfOff === undefined) return;
    const absOff = lflfOff + info.relOff;
    if (rdTag(this.dat, absOff) !== "SOUN") return;
    const sz = rdU32BE(this.dat, absOff + 4);
    for (const sub of scanSubchunks(this.dat, absOff + 8, absOff + sz)) {
      if (sub.tag === "ADL ") {
        const evCnt = rdU16LE(this.dat, sub.bodyStart);
        let p = sub.bodyStart + 2;
        for (let i = 0; i < evCnt; i++) {
          const dly = rdU16LE(this.dat, p);
          const reg = this.dat[p + 2];
          const val = this.dat[p + 3];
          p += 4;
          if (dly > 0) {
            const pcm = this.opl2.renderFrames(dly * 128);
            for (let k = 0; k < pcm.length; k++) this.audioPcm.push(pcm[k]);
          }
          this.opl2.writeReg(reg, val);
        }
        const tail = this.opl2.renderFrames(256);
        for (let k = 0; k < tail.length; k++) this.audioPcm.push(tail[k]);
      }
    }
  }

  _decodeSmap(smapStart, smapEnd, w, h) {
    const numStrips = w >> 3;
    const fb = new Uint8Array(w * h);
    for (let s = 0; s < numStrips; s++) {
      const stripOff = rdU32LE(this.dat, smapStart + 8 + s * 4);
      let p = smapStart + stripOff;
      const method = this.dat[p++];
      const sx = s * 8;
      if (method === 1) {
        for (let y = 0; y < h; y++) {
          for (let x = 0; x < 8; x++) fb[y * w + sx + x] = this.dat[p++];
        }
      } else if (method === 2) {
        let pxIdx = 0;
        const total = 8 * h;
        while (pxIdx < total && p + 1 < smapEnd) {
          const run = this.dat[p++];
          const col = this.dat[p++];
          for (let r = 0; r < run && pxIdx < total; r++) {
            const y = pxIdx >> 3;
            const x = pxIdx & 7;
            fb[y * w + sx + x] = col;
            pxIdx++;
          }
        }
      }
    }
    return fb;
  }

  loadRoom(roomId) {
    const lflfOff = this.roomOffsets.get(roomId);
    if (lflfOff === undefined) return;
    const lflfSz = rdU32BE(this.dat, lflfOff + 4);
    const roomCh = scanSubchunks(this.dat, lflfOff + 8, lflfOff + lflfSz).find(c => c.tag === "ROOM");
    if (!roomCh) return;
    this.currentRoom = roomId;
    this.vars[4] = roomId; // VAR_ROOM
    this.objects = [];
    this.walkboxes = [];
    let encd = null;
    for (const sub of scanSubchunks(this.dat, roomCh.bodyStart, roomCh.bodyEnd)) {
      if (sub.tag === "RMHD") {
        this.roomWidth = rdU16LE(this.dat, sub.bodyStart);
        this.roomHeight = rdU16LE(this.dat, sub.bodyStart + 2);
      } else if (sub.tag === "CLUT") {
        this.palette.set(this.dat.slice(sub.bodyStart, Math.min(sub.bodyEnd, sub.bodyStart + 768)));
      } else if (sub.tag === "RMIM") {
        for (const rsub of scanSubchunks(this.dat, sub.bodyStart, sub.bodyEnd)) {
          if (rsub.tag === "IM00") {
            for (const isub of scanSubchunks(this.dat, rsub.bodyStart, rsub.bodyEnd)) {
              if (isub.tag === "SMAP") {
                this.framebuffer = this._decodeSmap(isub.offset, isub.bodyEnd, this.roomWidth, this.roomHeight);
              }
            }
          }
        }
      } else if (sub.tag === "BOXD") {
        const cnt = rdU16LE(this.dat, sub.bodyStart);
        let p = sub.bodyStart + 2;
        for (let i = 0; i < cnt; i++) {
          this.walkboxes.push({
            ulx: rdI16LE(this.dat, p), uly: rdI16LE(this.dat, p+2),
            urx: rdI16LE(this.dat, p+4), ury: rdI16LE(this.dat, p+6),
            lrx: rdI16LE(this.dat, p+8), lry: rdI16LE(this.dat, p+10),
            llx: rdI16LE(this.dat, p+12), lly: rdI16LE(this.dat, p+14),
            mask: this.dat[p+16], flags: this.dat[p+17]
          });
          p += 18;
        }
      } else if (sub.tag === "OBCD") {
        const obj = { id: 0, x: 0, y: 0, w: 0, h: 0, walkX: 0, walkY: 0, name: "", verbs: new Map() };
        for (const osub of scanSubchunks(this.dat, sub.bodyStart, sub.bodyEnd)) {
          if (osub.tag === "CDHD") {
            obj.id = rdU16LE(this.dat, osub.bodyStart);
            obj.x = this.dat[osub.bodyStart + 2] * 8;
            obj.y = this.dat[osub.bodyStart + 3] * 8;
            obj.w = this.dat[osub.bodyStart + 4] * 8;
            obj.h = this.dat[osub.bodyStart + 5] * 8;
            obj.walkX = rdU16LE(this.dat, osub.bodyStart + 8);
            obj.walkY = rdU16LE(this.dat, osub.bodyStart + 10);
          } else if (osub.tag === "OBNA") {
            let nm = "";
            for (let p = osub.bodyStart; p < osub.bodyEnd && this.dat[p]; p++) nm += String.fromCharCode(this.dat[p]);
            obj.name = nm;
          } else if (osub.tag === "VERB") {
            let p = osub.bodyStart;
            const entries = [];
            while (p < osub.bodyEnd && this.dat[p] !== 0) {
              entries.push({ vid: this.dat[p], off: rdU16LE(this.dat, p + 1) });
              p += 3;
            }
            for (let ei = 0; ei < entries.length; ei++) {
              const s0 = osub.offset + entries[ei].off;
              const s1 = (ei + 1 < entries.length) ? (osub.offset + entries[ei + 1].off) : osub.bodyEnd;
              obj.verbs.set(entries[ei].vid, this.dat.slice(s0, s1));
            }
          }
        }
        this.objects.push(obj);
      } else if (sub.tag === "ENCD") {
        encd = this.dat.slice(sub.bodyStart, sub.bodyEnd);
      }
    }
    if (encd) this._spawnRawCode(900 + roomId, encd);
  }

  _getVar(id) {
    if (id & 0x8000) return this.bitVars[id & 0x7FFF] ? 1 : 0;
    return this.vars[id & 0x3FFF] | 0;
  }
  _setVar(id, val) {
    if (id & 0x8000) this.bitVars[id & 0x7FFF] = val ? 1 : 0;
    else this.vars[id & 0x3FFF] = val | 0;
  }

  _runThread(th) {
    const c = th.code;
    let steps = 0;
    while (th.alive && th.pc < c.length && steps++ < 4096) {
      const op = c[th.pc++];
      if (op === 0x00 || op === 0xA0) { th.alive = false; return; }
      if (op === 0x80) return; // breakHere
      if (op === 0x2E) { th.delay = c[th.pc] | (c[th.pc+1]<<8) | (c[th.pc+2]<<16); th.pc += 3; return; }
      if (op === 0x1A || op === 0x9A) {
        const d = rdU16LE(c, th.pc); const v = rdU16LE(c, th.pc + 2); th.pc += 4;
        this._setVar(d, op === 0x9A ? this._getVar(v) : (v >= 32768 ? v - 65536 : v));
      } else if (op === 0x5A || op === 0xDA) {
        const d = rdU16LE(c, th.pc); const v = rdU16LE(c, th.pc + 2); th.pc += 4;
        this._setVar(d, this._getVar(d) + (op === 0xDA ? this._getVar(v) : (v >= 32768 ? v - 65536 : v)));
      } else if (op === 0x3A || op === 0xBA) {
        const d = rdU16LE(c, th.pc); const v = rdU16LE(c, th.pc + 2); th.pc += 4;
        this._setVar(d, this._getVar(d) - (op === 0xBA ? this._getVar(v) : (v >= 32768 ? v - 65536 : v)));
      } else if (op === 0x5B || op === 0xDB) {
        const d = rdU16LE(c, th.pc); const v = rdU16LE(c, th.pc + 2); th.pc += 4;
        this._setVar(d, Math.imul(this._getVar(d), op === 0xDB ? this._getVar(v) : (v >= 32768 ? v - 65536 : v)));
      } else if (op === 0x1B || op === 0x9B) {
        const d = rdU16LE(c, th.pc); const v = rdU16LE(c, th.pc + 2); th.pc += 4;
        const rhs = op === 0x9B ? this._getVar(v) : (v >= 32768 ? v - 65536 : v);
        if (rhs !== 0) this._setVar(d, Math.trunc(this._getVar(d) / rhs));
      } else if (op === 0x46) { const d = rdU16LE(c, th.pc); th.pc += 2; this._setVar(d, this._getVar(d) + 1); }
      else if (op === 0xC6) { const d = rdU16LE(c, th.pc); th.pc += 2; this._setVar(d, this._getVar(d) - 1); }
      else if (op === 0x18) { const rel = rdI16LE(c, th.pc); th.pc += 2 + rel; }
      else if (op === 0x48 || op === 0xC8 || op === 0x08 || op === 0x88 || op === 0x44 || op === 0xC4 || op === 0x78 || op === 0xF8) {
        const d = rdU16LE(c, th.pc); const v = rdU16LE(c, th.pc + 2); const rel = rdI16LE(c, th.pc + 4); th.pc += 6;
        const lhs = this._getVar(d);
        const rhs = (op & 0x80) ? this._getVar(v) : (v >= 32768 ? v - 65536 : v);
        let cond = false;
        const base = op & 0x7F;
        if (base === 0x48) cond = (lhs === rhs);
        else if (base === 0x08) cond = (lhs !== rhs);
        else if (base === 0x44) cond = (lhs < rhs);
        else if (base === 0x78) cond = (lhs > rhs);
        if (cond) th.pc += rel;
      } else if (op === 0x28 || op === 0xA8) {
        const d = rdU16LE(c, th.pc); const rel = rdI16LE(c, th.pc + 2); th.pc += 4;
        const v = this._getVar(d);
        if ((op === 0x28 && v === 0) || (op === 0xA8 && v !== 0)) th.pc += rel;
      } else if (op === 0x72) {
        const rid = c[th.pc++]; this.loadRoom(rid);
      } else if (op === 0x0A) {
        const sid = c[th.pc++];
        while (th.pc < c.length && c[th.pc] !== 0xFF) th.pc++;
        if (th.pc < c.length) th.pc++;
        this._spawnGlobalScript(sid);
      } else if (op === 0x62) {
        const sid = c[th.pc++];
        for (const t of this.threads) if (t.id === sid) t.alive = false;
      } else if (op === 0x07) {
        const oid = rdU16LE(c, th.pc); const st = c[th.pc + 2]; th.pc += 3;
        this.objStates.set(oid, st);
      } else if (op === 0x0F) {
        const d = rdU16LE(c, th.pc); const oid = rdU16LE(c, th.pc + 2); th.pc += 4;
        this._setVar(d, this.objStates.get(oid) || 0);
      } else if (op === 0x29) {
        const oid = rdU16LE(c, th.pc); const own = c[th.pc + 2]; th.pc += 3;
        this.objOwners.set(oid, own);
      } else if (op === 0x10) {
        const d = rdU16LE(c, th.pc); const oid = rdU16LE(c, th.pc + 2); th.pc += 4;
        this._setVar(d, this.objOwners.get(oid) || 0);
      } else if (op === 0x01) {
        const a = c[th.pc]; const x = rdU16LE(c, th.pc + 1); const y = rdU16LE(c, th.pc + 3); th.pc += 5;
        if (this.actors[a]) { this.actors[a].x = x; this.actors[a].y = y; }
      } else if (op === 0x2D) {
        const a = c[th.pc]; const r = c[th.pc + 1]; th.pc += 2;
        if (this.actors[a]) this.actors[a].room = r;
      } else if (op === 0x1E) {
        const a = c[th.pc]; const x = rdU16LE(c, th.pc + 1); const y = rdU16LE(c, th.pc + 3); th.pc += 5;
        if (this.actors[a]) { this.actors[a].x = x; this.actors[a].y = y; }
      } else if (op === 0x1C) {
        const sid = c[th.pc++]; this._playSound(sid);
      } else if (op === 0xD8 || op === 0x14) {
        if (op === 0x14) th.pc++; // actor id
        const sub = c[th.pc++];
        if (sub === 0x0F) {
          let msg = "";
          while (th.pc < c.length && c[th.pc] !== 0) msg += String.fromCharCode(c[th.pc++]);
          if (th.pc < c.length) th.pc++;
          this.lastMessage = msg;
          this.messages.push(msg);
        }
      } else if (op === 0x7A) {
        const vid = c[th.pc++];
        const vb = this.verbs.get(vid) || { id: vid, name: "", x: 0, y: 0, on: false };
        while (th.pc < c.length) {
          const sub = c[th.pc++];
          if (sub === 0xFF) break;
          if (sub === 0x02) {
            let nm = "";
            while (th.pc < c.length && c[th.pc] !== 0) nm += String.fromCharCode(c[th.pc++]);
            if (th.pc < c.length) th.pc++;
            vb.name = nm;
          } else if (sub === 0x05) {
            vb.x = rdU16LE(c, th.pc); vb.y = rdU16LE(c, th.pc + 2); th.pc += 4;
          } else if (sub === 0x07) { vb.on = true; }
          else if (sub === 0x08) { vb.on = false; }
        }
        this.verbs.set(vid, vb);
      } else {
        th.alive = false;
        return;
      }
    }
  }

  stepTick() {
    const snap = this.threads.slice();
    for (const th of snap) {
      if (!th.alive) continue;
      if (th.delay > 0) { th.delay--; continue; }
      this._runThread(th);
    }
    this.threads = this.threads.filter(t => t.alive);
  }

  verbAction(verbId, objId) {
    const obj = this.objects.find(o => o.id === objId);
    if (!obj) return false;
    const code = obj.verbs.get(verbId);
    if (!code) return false;
    this._spawnRawCode(1000 + objId * 16 + verbId, code);
    this.stepTick();
    return true;
  }

  saveState() {
    return JSON.stringify({
      currentRoom: this.currentRoom,
      vars: Array.from(this.vars),
      objStates: Array.from(this.objStates.entries()),
      objOwners: Array.from(this.objOwners.entries()),
      actors: this.actors.map(a => ({ ...a })),
      lastMessage: this.lastMessage
    });
  }

  restoreState(jsonStr) {
    const st = JSON.parse(jsonStr);
    this.vars.set(st.vars);
    this.objStates = new Map(st.objStates);
    this.objOwners = new Map(st.objOwners);
    this.actors = st.actors.map(a => ({ ...a }));
    this.lastMessage = st.lastMessage;
    this.loadRoom(st.currentRoom);
  }
}

module.exports = { ScummOracle };
