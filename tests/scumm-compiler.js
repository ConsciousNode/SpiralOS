// ============================================================================
// SpiralOS 1.8 — Clean-Room SCUMM v5 Game Compiler (tests/scumm-compiler.js)
// Studio: ConsciousNode SoftWorks · Licence: MIT
//
// Compiles a synthetic multi-room adventure definition into real SCUMM v5
// binary index (.000) and data (.001) files (XOR 0x69 encrypted, IFF chunks:
// RNAM, MAXS, DROO, DSCR, DSOU, DCOS, DCHR, LECF, LOFF, LFLF, ROOM, RMHD,
// CLUT, RMIM, RMIH, IM00, SMAP, BOXD, OBCD, CDHD, VERB, OBNA, EXCD, ENCD,
// LSCR, SCRP, SOUN/ADL ). Zero copyrighted game data.
// ============================================================================
"use strict";

function u16le(v) { return [v & 0xFF, (v >>> 8) & 0xFF]; }
function u32le(v) { return [v & 0xFF, (v >>> 8) & 0xFF, (v >>> 16) & 0xFF, (v >>> 24) & 0xFF]; }
function u32be(v) { return [(v >>> 24) & 0xFF, (v >>> 16) & 0xFF, (v >>> 8) & 0xFF, v & 0xFF]; }

function makeChunk(tag, payload) {
  const body = payload instanceof Uint8Array ? payload : Uint8Array.from(payload);
  const out = new Uint8Array(8 + body.length);
  for (let i = 0; i < 4; i++) out[i] = tag.charCodeAt(i) & 0xFF;
  const total = 8 + body.length;
  out[4] = (total >>> 24) & 0xFF;
  out[5] = (total >>> 16) & 0xFF;
  out[6] = (total >>> 8) & 0xFF;
  out[7] = total & 0xFF;
  out.set(body, 8);
  return out;
}

function concatU8(parts) {
  let tot = 0;
  for (const p of parts) tot += p.length;
  const out = new Uint8Array(tot);
  let off = 0;
  for (const p of parts) { out.set(p, off); off += p.length; }
  return out;
}

function xorBytes(u8, key = 0x69) {
  const out = new Uint8Array(u8.length);
  for (let i = 0; i < u8.length; i++) out[i] = u8[i] ^ key;
  return out;
}

// SCUMM v5 SMAP stripe encoder: 8-pixel-wide vertical strips.
// Method 1 = uncompressed raw 8*height bytes (supported by all SCUMM v5 decoders).
// Method 2 = RLE vertical stripe: [count-1, color] pairs (compact for synthetic rooms).
function encodeSmap(pixels, width, height, useRle = true) {
  const numStrips = width >> 3;
  const strips = [];
  for (let s = 0; s < numStrips; s++) {
    const sx = s * 8;
    if (!useRle) {
      const raw = new Uint8Array(1 + 8 * height);
      raw[0] = 1; // Uncompressed raw strip
      let p = 1;
      for (let y = 0; y < height; y++) {
        for (let x = 0; x < 8; x++) raw[p++] = pixels[y * width + sx + x];
      }
      strips.push(raw);
    } else {
      const rle = [2]; // Method 2: RLE [runLen(1..128), color] pairs covering 8*height pixels
      let cur = pixels[sx];
      let run = 0;
      for (let y = 0; y < height; y++) {
        for (let x = 0; x < 8; x++) {
          const c = pixels[y * width + sx + x];
          if (c === cur && run < 128) {
            run++;
          } else {
            rle.push(run, cur);
            cur = c;
            run = 1;
          }
        }
      }
      if (run > 0) rle.push(run, cur);
      strips.push(Uint8Array.from(rle));
    }
  }
  const hdrLen = 8 + numStrips * 4;
  const offTab = [];
  let curOff = hdrLen;
  for (const st of strips) {
    offTab.push(...u32le(curOff));
    curOff += st.length;
  }
  return makeChunk("SMAP", concatU8([Uint8Array.from(offTab), ...strips]));
}

// Clean-room SCUMM v5 bytecode assembler
class ScummAsm {
  constructor() {
    this.bytes = [];
    this.labels = new Map();
    this.fixups = [];
  }
  u8(v) { this.bytes.push(v & 0xFF); }
  u16(v) { this.bytes.push(v & 0xFF, (v >>> 8) & 0xFF); }
  str0(s) { for (let i = 0; i < s.length; i++) this.u8(s.charCodeAt(i)); this.u8(0); }
  label(name) { this.labels.set(name, this.bytes.length); }
  rel16(targetLabel) {
    const pos = this.bytes.length;
    this.u16(0);
    this.fixups.push({ pos, targetLabel });
  }
  // Standard SCUMM v5 opcodes
  stopObjectCode() { this.u8(0x00); }
  breakHere() { this.u8(0x80); }
  delay(jiffies) { this.u8(0x2E); this.u8(jiffies & 0xFF); this.u8((jiffies >>> 8) & 0xFF); this.u8((jiffies >>> 16) & 0xFF); }
  move(varId, val, valIsVar = false) { this.u8(valIsVar ? 0x9A : 0x1A); this.u16(varId); this.u16(val); }
  add(varId, val, valIsVar = false) { this.u8(valIsVar ? 0xDA : 0x5A); this.u16(varId); this.u16(val); }
  sub(varId, val, valIsVar = false) { this.u8(valIsVar ? 0xBA : 0x3A); this.u16(varId); this.u16(val); }
  mul(varId, val, valIsVar = false) { this.u8(valIsVar ? 0xDB : 0x5B); this.u16(varId); this.u16(val); }
  div(varId, val, valIsVar = false) { this.u8(valIsVar ? 0x9B : 0x1B); this.u16(varId); this.u16(val); }
  inc(varId) { this.u8(0x46); this.u16(varId); }
  dec(varId) { this.u8(0xC6); this.u16(varId); }
  jump(lbl) { this.u8(0x18); this.rel16(lbl); }
  ifEq(varId, val, lbl, valIsVar = false) { this.u8(valIsVar ? 0xC8 : 0x48); this.u16(varId); this.u16(val); this.rel16(lbl); }
  ifNeq(varId, val, lbl, valIsVar = false) { this.u8(valIsVar ? 0x88 : 0x08); this.u16(varId); this.u16(val); this.rel16(lbl); }
  ifLt(varId, val, lbl, valIsVar = false) { this.u8(valIsVar ? 0xC4 : 0x44); this.u16(varId); this.u16(val); this.rel16(lbl); }
  ifGt(varId, val, lbl, valIsVar = false) { this.u8(valIsVar ? 0xF8 : 0x78); this.u16(varId); this.u16(val); this.rel16(lbl); }
  ifZero(varId, lbl) { this.u8(0x28); this.u16(varId); this.rel16(lbl); }
  ifNotZero(varId, lbl) { this.u8(0xA8); this.u16(varId); this.rel16(lbl); }
  loadRoom(roomId) { this.u8(0x72); this.u8(roomId); }
  startScript(scriptId) { this.u8(0x0A); this.u8(scriptId); this.u8(0xFF); }
  stopScript(scriptId) { this.u8(0x62); this.u8(scriptId); }
  setState(objId, state) { this.u8(0x07); this.u16(objId); this.u8(state); }
  getState(destVar, objId) { this.u8(0x0F); this.u16(destVar); this.u16(objId); }
  setOwnerOf(objId, owner) { this.u8(0x29); this.u16(objId); this.u8(owner); }
  getOwnerOf(destVar, objId) { this.u8(0x10); this.u16(destVar); this.u16(objId); }
  putActor(actor, x, y) { this.u8(0x01); this.u8(actor); this.u16(x); this.u16(y); }
  putActorInRoom(actor, roomId) { this.u8(0x2D); this.u8(actor); this.u8(roomId); }
  walkActorTo(actor, x, y) { this.u8(0x1E); this.u8(actor); this.u16(x); this.u16(y); }
  startSound(soundId) { this.u8(0x1C); this.u8(soundId); }
  printEgo(text) { this.u8(0xD8); this.u8(0x0F); this.str0(text); }
  printActor(actor, text) { this.u8(0x14); this.u8(actor); this.u8(0x0F); this.str0(text); }
  verbOn(verbId, name, x, y) {
    this.u8(0x7A); this.u8(verbId);
    this.u8(0x02); this.str0(name);
    this.u8(0x05); this.u16(x); this.u16(y);
    this.u8(0x07); // on
    this.u8(0xFF);
  }

  finish() {
    for (const fx of this.fixups) {
      if (!this.labels.has(fx.targetLabel)) throw new Error("Unknown SCUMM label: " + fx.targetLabel);
      const target = this.labels.get(fx.targetLabel);
      const rel = target - (fx.pos + 2);
      this.bytes[fx.pos] = rel & 0xFF;
      this.bytes[fx.pos + 1] = (rel >>> 8) & 0xFF;
    }
    return Uint8Array.from(this.bytes);
  }
}

function compileScummGame(gameDef) {
  const numRooms = gameDef.rooms.length;
  const maxScripts = Math.max(16, (gameDef.globalScripts || []).reduce((m, s) => Math.max(m, s.id + 1), 1));
  const maxSounds = Math.max(8, (gameDef.sounds || []).reduce((m, s) => Math.max(m, s.id + 1), 1));

  // Build LFLF containers for each room
  const lflfChunks = [];
  const roomOffsets = [];
  const dscrRoom = new Uint8Array(maxScripts);
  const dscrOff = new Uint32Array(maxScripts);
  const dsouRoom = new Uint8Array(maxSounds);
  const dsouOff = new Uint32Array(maxSounds);

  for (const rm of gameDef.rooms) {
    const rmhd = makeChunk("RMHD", Uint8Array.from([...u16le(rm.width), ...u16le(rm.height), ...u16le((rm.objects || []).length)]));
    const clut = makeChunk("CLUT", rm.palette);
    const rmih = makeChunk("RMIH", Uint8Array.from(u16le(0)));
    const smap = encodeSmap(rm.pixels, rm.width, rm.height, true);
    const im00 = makeChunk("IM00", smap);
    const rmim = makeChunk("RMIM", concatU8([rmih, im00]));

    // BOXD walkboxes
    const boxes = rm.walkboxes || [{ ulx: 16, uly: 96, urx: 304, ury: 96, lrx: 304, lry: 138, llx: 16, lly: 138, mask: 0, flags: 0 }];
    const boxBytes = [...u16le(boxes.length)];
    for (const b of boxes) {
      boxBytes.push(
        ...u16le(b.ulx), ...u16le(b.uly), ...u16le(b.urx), ...u16le(b.ury),
        ...u16le(b.lrx), ...u16le(b.lry), ...u16le(b.llx), ...u16le(b.lly),
        b.mask & 0xFF, b.flags & 0xFF
      );
    }
    const boxd = makeChunk("BOXD", Uint8Array.from(boxBytes));

    // OBCD objects
    const obcdChunks = [];
    for (const obj of (rm.objects || [])) {
      const cdhd = makeChunk("CDHD", Uint8Array.from([
        ...u16le(obj.id),
        (obj.x >> 3) & 0xFF, (obj.y >> 3) & 0xFF,
        (obj.w >> 3) & 0xFF, (obj.h >> 3) & 0xFF,
        obj.flags || 0, obj.parent || 0,
        ...u16le(obj.walkX || obj.x), ...u16le(obj.walkY || (obj.y + obj.h)),
        obj.actorDir || 0
      ]));
      // VERB table: [verbId:u8, offset:u16le]... 0x00, followed by verb scripts
      const verbEntries = Object.entries(obj.verbs || {});
      const vTabLen = verbEntries.length * 3 + 1;
      const vHeader = [];
      const vBodies = [];
      let vOff = 8 + vTabLen; // offset from start of VERB chunk
      for (const [vidStr, code] of verbEntries) {
        vHeader.push(parseInt(vidStr, 10) & 0xFF, ...u16le(vOff));
        vBodies.push(code);
        vOff += code.length;
      }
      vHeader.push(0); // end of verb table
      const verbChunk = makeChunk("VERB", concatU8([Uint8Array.from(vHeader), ...vBodies]));
      const obna = makeChunk("OBNA", Uint8Array.from([...Array.from(obj.name, c => c.charCodeAt(0)), 0]));
      obcdChunks.push(makeChunk("OBCD", concatU8([cdhd, verbChunk, obna])));
    }

    const encd = makeChunk("ENCD", rm.entryScript || Uint8Array.from([0x00]));
    const excd = makeChunk("EXCD", rm.exitScript || Uint8Array.from([0x00]));
    const lscrChunks = (rm.localScripts || []).map(ls => makeChunk("LSCR", concatU8([Uint8Array.from([ls.id & 0xFF]), ls.code])));

    const roomChunk = makeChunk("ROOM", concatU8([rmhd, clut, rmim, boxd, ...obcdChunks, excd, encd, ...lscrChunks]));

    // Attach global scripts & sounds owned by this room
    const extraChunks = [];
    let relInLflf = 8 + roomChunk.length;
    for (const gs of (gameDef.globalScripts || [])) {
      if (gs.roomId === rm.id) {
        const sc = makeChunk("SCRP", gs.code);
        dscrRoom[gs.id] = rm.id;
        dscrOff[gs.id] = relInLflf;
        extraChunks.push(sc);
        relInLflf += sc.length;
      }
    }
    for (const snd of (gameDef.sounds || [])) {
      if (snd.roomId === rm.id) {
        // ADL subchunk: [count:u16le] + count * [delayTicks:u16le, reg:u8, val:u8]
        const evBytes = [...u16le(snd.events.length)];
        for (const ev of snd.events) evBytes.push(...u16le(ev.delay || 0), ev.reg & 0xFF, ev.val & 0xFF);
        const adl = makeChunk("ADL ", Uint8Array.from(evBytes));
        const sc = makeChunk("SOUN", adl);
        dsouRoom[snd.id] = rm.id;
        dsouOff[snd.id] = relInLflf;
        extraChunks.push(sc);
        relInLflf += sc.length;
      }
    }

    const lflf = makeChunk("LFLF", concatU8([roomChunk, ...extraChunks]));
    lflfChunks.push({ roomId: rm.id, chunk: lflf });
  }

  // LOFF table inside LECF
  const loffSize = 8 + 1 + lflfChunks.length * 5;
  let curPos = 8 + loffSize; // offset inside LECF -> file offset of each LFLF
  const loffBody = [lflfChunks.length & 0xFF];
  for (const item of lflfChunks) {
    roomOffsets.push({ roomId: item.roomId, offset: curPos });
    loffBody.push(item.roomId & 0xFF, ...u32le(curPos));
    curPos += item.chunk.length;
  }
  const loff = makeChunk("LOFF", Uint8Array.from(loffBody));
  const lecf = makeChunk("LECF", concatU8([loff, ...lflfChunks.map(x => x.chunk)]));

  // Build Index file (.000): RNAM, MAXS, DROO, DSCR, DSOU, DCOS, DCHR
  const rnamBody = [];
  for (const rm of gameDef.rooms) {
    rnamBody.push(rm.id & 0xFF);
    const nm = (rm.name || ("ROOM" + rm.id)).padEnd(9, "\0").slice(0, 9);
    for (let i = 0; i < 9; i++) rnamBody.push(nm.charCodeAt(i) ^ 0xFF);
  }
  rnamBody.push(0);
  const rnam = makeChunk("RNAM", Uint8Array.from(rnamBody));
  const maxs = makeChunk("MAXS", Uint8Array.from([
    ...u16le(800), ...u16le(0), ...u16le(2048), ...u16le(200),
    ...u16le(50), ...u16le(16), ...u16le(numRooms + 1), ...u16le(maxScripts),
    ...u16le(maxSounds), ...u16le(16), ...u16le(8), ...u16le(64), ...u16le(20), ...u16le(16)
  ]));

  const maxRoomId = gameDef.rooms.reduce((m, r) => Math.max(m, r.id), 0) + 1;
  const drooDisk = new Uint8Array(maxRoomId);
  const drooOff = new Uint32Array(maxRoomId);
  for (const ro of roomOffsets) { drooDisk[ro.roomId] = 1; drooOff[ro.roomId] = ro.offset; }
  const makeDir = (tag, roomsArr, offsArr) => {
    const b = [...u16le(roomsArr.length), ...roomsArr];
    for (let i = 0; i < offsArr.length; i++) b.push(...u32le(offsArr[i]));
    return makeChunk(tag, Uint8Array.from(b));
  };
  const droo = makeDir("DROO", drooDisk, drooOff);
  const dscr = makeDir("DSCR", dscrRoom, dscrOff);
  const dsou = makeDir("DSOU", dsouRoom, dsouOff);
  const dcos = makeDir("DCOS", new Uint8Array(1), new Uint32Array(1));
  const dchr = makeDir("DCHR", new Uint8Array(1), new Uint32Array(1));

  const indexRaw = concatU8([rnam, maxs, droo, dscr, dsou, dcos, dchr]);
  return {
    indexFile: xorBytes(indexRaw, 0x69),
    dataFile: xorBytes(lecf, 0x69),
    indexRaw,
    dataRaw: lecf
  };
}

// Build our clean-room 3-room synthetic SCUMM v5 adventure ("The Spiral Vault")
function buildSyntheticVaultGame() {
  const W = 320, H = 144;
  function makePalette(bgR, bgG, bgB, accR, accG, accB) {
    const pal = new Uint8Array(256 * 3);
    // 0 = black, 1 = wall/sky, 2 = floor, 3 = accent/door, 4 = gold/key, 5 = actor, 15 = white
    const set = (i, r, g, b) => { pal[i*3] = r; pal[i*3+1] = g; pal[i*3+2] = b; };
    set(0, 0, 0, 0);
    set(1, bgR, bgG, bgB);
    set(2, Math.floor(bgR * 0.6), Math.floor(bgG * 0.6), Math.floor(bgB * 0.6));
    set(3, accR, accG, accB);
    set(4, 240, 200, 48);
    set(5, 64, 220, 240);
    set(7, 192, 192, 192);
    set(15, 255, 255, 255);
    return pal;
  }
  function makeRoomPixels(wallCol, floorCol, rects) {
    const px = new Uint8Array(W * H);
    for (let y = 0; y < H; y++) {
      const c = y < 96 ? wallCol : floorCol;
      for (let x = 0; x < W; x++) px[y * W + x] = c;
    }
    for (const r of rects) {
      for (let y = r.y; y < r.y + r.h && y < H; y++) {
        for (let x = r.x; x < r.x + r.w && x < W; x++) px[y * W + x] = r.c;
      }
    }
    return px;
  }

  // Global Script 1 (boot script): register verbs, place Ego in Room 1, start background counter script 2, load Room 1
  const s1 = new ScummAsm();
  s1.verbOn(1, "Walk to", 8, 152);
  s1.verbOn(2, "Look at", 88, 152);
  s1.verbOn(3, "Pick up", 168, 152);
  s1.verbOn(4, "Use", 248, 152);
  s1.verbOn(5, "Open", 8, 168);
  s1.verbOn(6, "Talk to", 88, 168);
  s1.move(1, 1);          // VAR_EGO = 1
  s1.move(10, 0);         // var[10] = hasKey
  s1.move(11, 0);         // var[11] = doorOpen
  s1.move(12, 0);         // var[12] = orbPlaced
  s1.move(20, 0);         // var[20] = background thread ticks
  s1.move(100, 0);        // var[100] = victory flag (42 on win)
  s1.putActorInRoom(1, 1);
  s1.putActor(1, 80, 118);
  s1.startScript(2);      // concurrent background script testing breakHere scheduling
  s1.loadRoom(1);
  s1.stopObjectCode();

  // Global Script 2: concurrent script incrementing var[20] once per frame via breakHere (tests multi-thread VM)
  const s2 = new ScummAsm();
  s2.label("loop");
  s2.inc(20);
  s2.breakHere();
  s2.ifLt(20, 500, "loop");
  s2.stopObjectCode();

  // Room 1 Entry Script: welcome text + OPL2 chime (sound 1)
  const r1En = new ScummAsm();
  r1En.printEgo("Entry Hall of the Spiral Vault.");
  r1En.startSound(1);
  r1En.stopObjectCode();

  // Object 10 (Brass Key in Room 1): Look (verb 2), Pick up (verb 3)
  const keyLook = new ScummAsm();
  keyLook.printEgo("A gleaming brass key.");
  keyLook.stopObjectCode();

  const keyPick = new ScummAsm();
  keyPick.walkActorTo(1, 56, 118);
  keyPick.setOwnerOf(10, 1);
  keyPick.setState(10, 1);
  keyPick.move(10, 1);
  keyPick.add(10, 0); // exercise add
  keyPick.printEgo("I picked up the brass key.");
  keyPick.startSound(1);
  keyPick.stopObjectCode();

  // Object 11 (Locked Door in Room 1): Look (verb 2), Open (verb 5)
  const doorLook = new ScummAsm();
  doorLook.ifEq(11, 1, "is_open");
  doorLook.printEgo("A heavy vault door. It is locked.");
  doorLook.jump("done");
  doorLook.label("is_open");
  doorLook.printEgo("The vault door stands open.");
  doorLook.label("done");
  doorLook.stopObjectCode();

  const doorOpen = new ScummAsm();
  doorOpen.ifEq(10, 1, "unlock");
  doorOpen.printEgo("Locked! I need a key.");
  doorOpen.jump("done");
  doorOpen.label("unlock");
  doorOpen.move(11, 1);
  doorOpen.setState(11, 1);
  doorOpen.printEgo("The key turns! Entering the Vault...");
  doorOpen.putActorInRoom(1, 2);
  doorOpen.putActor(1, 60, 118);
  doorOpen.loadRoom(2);
  doorOpen.label("done");
  doorOpen.stopObjectCode();

  // Room 2 Entry Script
  const r2En = new ScummAsm();
  r2En.printEgo("The Vault Chamber. A crystal orb glows here.");
  r2En.stopObjectCode();

  // Object 20 (Crystal Orb in Room 2): Pick up (verb 3) -> Use on Pedestal (Object 21, verb 4) -> Room 3
  const orbPick = new ScummAsm();
  orbPick.setOwnerOf(20, 1);
  orbPick.setState(20, 1);
  orbPick.move(12, 1);
  orbPick.printEgo("Got the Crystal Orb!");
  orbPick.stopObjectCode();

  const pedUse = new ScummAsm();
  pedUse.ifEq(12, 1, "activate");
  pedUse.printEgo("An empty stone pedestal.");
  pedUse.jump("done");
  pedUse.label("activate");
  pedUse.printEgo("The pedestal opens a passage to the Observatory!");
  pedUse.putActorInRoom(1, 3);
  pedUse.putActor(1, 160, 118);
  pedUse.loadRoom(3);
  pedUse.label("done");
  pedUse.stopObjectCode();

  // Room 3 Entry Script: victory math check (6 * 7 = 42 -> var[100]) + OPL2 fanfare (sound 2)
  const r3En = new ScummAsm();
  r3En.move(100, 6);
  r3En.mul(100, 7);
  r3En.printEgo("Observatory reached! Score: 42.");
  r3En.startSound(2);
  r3En.stopObjectCode();

  // Object 30 (Telescope in Room 3)
  const teleLook = new ScummAsm();
  teleLook.printEgo("Stars wheel above SpiralOS.");
  teleLook.stopObjectCode();

  // Sound 1 (OPL2 FM brass chime) & Sound 2 (OPL2 FM two-note fanfare)
  const snd1Events = [
    { delay: 0, reg: 0x20, val: 0x21 }, // Mod: EGT=1, MULT=1
    { delay: 0, reg: 0x40, val: 0x10 }, // Mod: TL=16 (strong FM modulation!)
    { delay: 0, reg: 0x60, val: 0xF2 }, // Mod: AR=15, DR=2
    { delay: 0, reg: 0x80, val: 0x24 }, // Mod: SL=2, RR=4
    { delay: 0, reg: 0x23, val: 0x21 }, // Car: EGT=1, MULT=1
    { delay: 0, reg: 0x43, val: 0x00 }, // Car: TL=0 (full vol)
    { delay: 0, reg: 0x63, val: 0xF2 }, // Car: AR=15, DR=2
    { delay: 0, reg: 0x83, val: 0x24 }, // Car: SL=2, RR=4
    { delay: 0, reg: 0xC0, val: 0x06 }, // Ch0: FB=3, FM mode (CNT=0)
    { delay: 0, reg: 0xA0, val: 0x41 }, // F-Num lo (A4 ~ 440Hz)
    { delay: 0, reg: 0xB0, val: 0x31 }  // KeyOn=1, Block=4, F-Num hi=1
  ];
  const snd2Events = [
    ...snd1Events,
    { delay: 4, reg: 0xA0, val: 0xAE }, // C#5
    { delay: 0, reg: 0xB0, val: 0x32 }
  ];

  return compileScummGame({
    globalScripts: [
      { id: 1, roomId: 1, code: s1.finish() },
      { id: 2, roomId: 1, code: s2.finish() }
    ],
    sounds: [
      { id: 1, roomId: 1, events: snd1Events },
      { id: 2, roomId: 3, events: snd2Events }
    ],
    rooms: [
      {
        id: 1, name: "HALL", width: W, height: H,
        palette: makePalette(32, 48, 88, 160, 88, 40),
        pixels: makeRoomPixels(1, 2, [
          { x: 48, y: 100, w: 16, h: 16, c: 4 },  // Brass Key
          { x: 240, y: 40, w: 40, h: 64, c: 3 }   // Locked Door
        ]),
        entryScript: r1En.finish(),
        objects: [
          { id: 10, name: "Brass Key", x: 48, y: 100, w: 16, h: 16, walkX: 56, walkY: 118, verbs: { 2: keyLook.finish(), 3: keyPick.finish() } },
          { id: 11, name: "Locked Door", x: 240, y: 40, w: 40, h: 64, walkX: 232, walkY: 118, verbs: { 2: doorLook.finish(), 5: doorOpen.finish() } }
        ]
      },
      {
        id: 2, name: "VAULT", width: W, height: H,
        palette: makePalette(48, 32, 72, 80, 200, 180),
        pixels: makeRoomPixels(1, 2, [
          { x: 80, y: 80, w: 24, h: 24, c: 5 },   // Crystal Orb
          { x: 200, y: 64, w: 32, h: 40, c: 3 }   // Pedestal
        ]),
        entryScript: r2En.finish(),
        objects: [
          { id: 20, name: "Crystal Orb", x: 80, y: 80, w: 24, h: 24, walkX: 92, walkY: 118, verbs: { 3: orbPick.finish() } },
          { id: 21, name: "Pedestal", x: 200, y: 64, w: 32, h: 40, walkX: 196, walkY: 118, verbs: { 4: pedUse.finish() } }
        ]
      },
      {
        id: 3, name: "OBSERV", width: W, height: H,
        palette: makePalette(16, 24, 56, 220, 180, 64),
        pixels: makeRoomPixels(1, 2, [
          { x: 144, y: 32, w: 32, h: 56, c: 4 }   // Telescope
        ]),
        entryScript: r3En.finish(),
        objects: [
          { id: 30, name: "Telescope", x: 144, y: 32, w: 32, h: 56, walkX: 160, walkY: 118, verbs: { 2: teleLook.finish() } }
        ]
      }
    ]
  });
}

module.exports = { ScummAsm, compileScummGame, buildSyntheticVaultGame, encodeSmap, xorBytes };
