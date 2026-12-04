"use strict";
/**
 * Independent RFC 1945 HTTP/1.0 Client over Raw Ethernet/IPv4/TCP Frames (tests/http10-client.js)
 * ConsciousNode SoftWorks · Licence: MIT
 *
 * Written from scratch against RFC 791, RFC 793, and RFC 1945, sharing zero
 * code with SpiralOS's os/apps/app_eth.sp.
 */

function ipChecksum(buf, off, len) {
  let sum = 0;
  for (let i = 0; i < len - 1; i += 2) sum += (buf[off + i] << 8) | buf[off + i + 1];
  if (len & 1) sum += buf[off + len - 1] << 8;
  while (sum >>> 16) sum = (sum & 0xFFFF) + (sum >>> 16);
  return (~sum) & 0xFFFF;
}

function tcpChecksum(srcIp, dstIp, tcpSeg) {
  let sum = ((srcIp >>> 16) & 0xFFFF) + (srcIp & 0xFFFF) +
            ((dstIp >>> 16) & 0xFFFF) + (dstIp & 0xFFFF) +
            6 + tcpSeg.length;
  for (let i = 0; i < tcpSeg.length - 1; i += 2) sum += (tcpSeg[i] << 8) | tcpSeg[i + 1];
  if (tcpSeg.length & 1) sum += tcpSeg[tcpSeg.length - 1] << 8;
  while (sum >>> 16) sum = (sum & 0xFFFF) + (sum >>> 16);
  return (~sum) & 0xFFFF;
}

function buildEthTcpFrame({ srcMac, dstMac, srcIp, dstIp, srcPort, dstPort, seq, ack, flags, payload = new Uint8Array(0) }) {
  const tcpLen = 20 + payload.length;
  const tcp = new Uint8Array(tcpLen);
  const tdv = new DataView(tcp.buffer);
  tdv.setUint16(0, srcPort, false);
  tdv.setUint16(2, dstPort, false);
  tdv.setUint32(4, seq >>> 0, false);
  tdv.setUint32(8, ack >>> 0, false);
  tcp[12] = 0x50; // 20-byte header
  tcp[13] = flags & 0xFF;
  tdv.setUint16(14, 16384, false);
  tcp.set(payload, 20);
  tdv.setUint16(16, tcpChecksum(srcIp, dstIp, tcp), false);

  const ipLen = 20 + tcpLen;
  const frame = new Uint8Array(Math.max(60, 14 + ipLen));
  frame.set(dstMac, 0);
  frame.set(srcMac, 6);
  frame[12] = 0x08; frame[13] = 0x00; // IPv4
  const dv = new DataView(frame.buffer);
  frame[14] = 0x45;
  dv.setUint16(16, ipLen, false);
  dv.setUint16(18, 0x1234, false);
  frame[22] = 64; // TTL
  frame[23] = 6;  // TCP
  dv.setUint32(26, srcIp >>> 0, false);
  dv.setUint32(30, dstIp >>> 0, false);
  dv.setUint16(24, ipChecksum(frame, 14, 20), false);
  frame.set(tcp, 34);
  return frame;
}

function parseEthTcpFrame(frame) {
  if (!frame || frame.length < 54) return null;
  if (frame[12] !== 0x08 || frame[13] !== 0x00) return null;
  if (frame[23] !== 6) return null;
  const dv = new DataView(frame.buffer, frame.byteOffset, frame.byteLength);
  const ihl = (frame[14] & 0x0F) * 4;
  const ipTot = dv.getUint16(16, false);
  const tOff = 14 + ihl;
  const tLen = ipTot - ihl;
  if (tLen < 20 || tOff + tLen > frame.length) return null;
  const doff = ((frame[tOff + 12] >>> 4) & 0x0F) * 4;
  return {
    srcIp: dv.getUint32(26, false),
    dstIp: dv.getUint32(30, false),
    srcPort: dv.getUint16(tOff, false),
    dstPort: dv.getUint16(tOff + 2, false),
    seq: dv.getUint32(tOff + 4, false),
    ack: dv.getUint32(tOff + 8, false),
    flags: frame[tOff + 13],
    payload: frame.slice(tOff + doff, tOff + tLen)
  };
}

function parseHttp10Response(rawBytes) {
  let sep = -1;
  for (let i = 0; i + 3 < rawBytes.length; i++) {
    if (rawBytes[i] === 13 && rawBytes[i + 1] === 10 && rawBytes[i + 2] === 13 && rawBytes[i + 3] === 10) {
      sep = i; break;
    }
  }
  if (sep < 0) return null;
  const headStr = new TextDecoder().decode(rawBytes.subarray(0, sep));
  const lines = headStr.split("\r\n");
  const statusMatch = lines[0].match(/^HTTP\/1\.[01]\s+(\d{3})\s*(.*)$/);
  if (!statusMatch) return null;
  const headers = {};
  for (let i = 1; i < lines.length; i++) {
    const col = lines[i].indexOf(":");
    if (col > 0) headers[lines[i].slice(0, col).trim().toLowerCase()] = lines[i].slice(col + 1).trim();
  }
  return {
    statusCode: parseInt(statusMatch[1], 10),
    reason: statusMatch[2],
    headers,
    body: rawBytes.slice(sep + 4)
  };
}

function createHttp10Client(pc, { clientIp = 0xC0A88901, serverIp = 0xC0A88902, clientMac = new Uint8Array([0x02, 0xCA, 0xFE, 0x00, 0x00, 0x01]) } = {}) {
  const nic = pc.activeNic || pc.rtl8139 || pc.rtl8169;
  const serverMac = new Uint8Array(nic.mac);
  const txFrames = [];
  if (pc.ethLan) {
    pc.ethLan.routerEnabled = true;
    pc.ethLan.router = { onWireFrame: (frame) => txFrames.push(new Uint8Array(frame)), tick: () => {} };
  }
  let nextPort = 41000;

  function pump(frames = 2) {
    const u32 = () => pc.ramView.getUint32(0x200000 + 0x0FFD04, true);
    const target = u32() + frames;
    let r = 0;
    while (u32() < target && !pc.cpu.halted && r < 80000000) { pc.cpu.runSteps(500000); r += 500000; }
  }

  function request(rawReqStr, { halfOpen = false } = {}) {
    txFrames.length = 0;
    const sport = nextPort++;
    let cSeq = 0x10001000;
    // 1. Send TCP SYN to port 80
    nic.receiveFrame(buildEthTcpFrame({
      srcMac: clientMac, dstMac: serverMac, srcIp: clientIp, dstIp: serverIp,
      srcPort: sport, dstPort: 80, seq: cSeq, ack: 0, flags: 0x02
    }));
    pump(2);
    let synAck = null;
    let gotRst = false;
    for (const f of txFrames) {
      const p = parseEthTcpFrame(f);
      if (!p || p.dstPort !== sport) continue;
      if (p.flags & 0x04) { gotRst = true; break; }
      if ((p.flags & 0x12) === 0x12) { synAck = p; break; }
    }
    if (gotRst) return { refused: true, gotRst: true };
    if (!synAck) return { refused: true, timeout: true };

    cSeq = (cSeq + 1) >>> 0;
    let sSeq = (synAck.seq + 1) >>> 0;
    txFrames.length = 0;

    if (halfOpen) {
      // Send only ACK and 4 bytes of incomplete request, never finishing headers
      nic.receiveFrame(buildEthTcpFrame({
        srcMac: clientMac, dstMac: serverMac, srcIp: clientIp, dstIp: serverIp,
        srcPort: sport, dstPort: 80, seq: cSeq, ack: sSeq, flags: 0x18,
        payload: new TextEncoder().encode("GET ")
      }));
      pump(2);
      return { refused: false, halfOpen: true, sport };
    }

    // 2. Send ACK + HTTP/1.0 request
    const reqBytes = new TextEncoder().encode(rawReqStr);
    nic.receiveFrame(buildEthTcpFrame({
      srcMac: clientMac, dstMac: serverMac, srcIp: clientIp, dstIp: serverIp,
      srcPort: sport, dstPort: 80, seq: cSeq, ack: sSeq, flags: 0x18,
      payload: reqBytes
    }));
    cSeq = (cSeq + reqBytes.length) >>> 0;

    // 3. Collect TCP response segments & send ACKs until FIN or idle
    const chunks = [];
    let gotFin = false;
    for (let round = 0; round < 35 && !gotFin; round++) {
      pump(1);
      const batch = txFrames.splice(0, txFrames.length);
      for (const f of batch) {
        const p = parseEthTcpFrame(f);
        if (!p || p.dstPort !== sport) continue;
        if (p.payload.length > 0 && p.seq === sSeq) {
          chunks.push(p.payload);
          sSeq = (sSeq + p.payload.length) >>> 0;
          nic.receiveFrame(buildEthTcpFrame({
            srcMac: clientMac, dstMac: serverMac, srcIp: clientIp, dstIp: serverIp,
            srcPort: sport, dstPort: 80, seq: cSeq, ack: sSeq, flags: 0x10
          }));
        }
        if (p.flags & 0x01) {
          sSeq = (sSeq + 1) >>> 0;
          nic.receiveFrame(buildEthTcpFrame({
            srcMac: clientMac, dstMac: serverMac, srcIp: clientIp, dstIp: serverIp,
            srcPort: sport, dstPort: 80, seq: cSeq, ack: sSeq, flags: 0x11
          }));
          gotFin = true;
        }
      }
    }
    let total = 0;
    for (const c of chunks) total += c.length;
    const raw = new Uint8Array(total);
    let off = 0;
    for (const c of chunks) { raw.set(c, off); off += c.length; }
    const parsed = parseHttp10Response(raw);
    return { refused: false, raw, parsed };
  }

  return { request, pump };
}

module.exports = { createHttp10Client, parseHttp10Response };
