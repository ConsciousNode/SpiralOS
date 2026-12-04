// ============================================================================
// SpiralOS 1.9 — Independent BMP Decoder & Wallpaper Geometry Oracle (tests/bmp-oracle.js)
// Studio: ConsciousNode SoftWorks · Licence: MIT
//
// Written independently from Microsoft's BITMAPFILEHEADER / BITMAPINFOHEADER
// specification. Shares zero code or identifier structure with os/apps/app_desk.sp.
// ============================================================================
"use strict";

function makePrng(seedVal) {
  let state = (seedVal >>> 0) || 0x13579BDF;
  return () => {
    state = (state ^ (state << 13)) >>> 0;
    state = (state ^ (state >>> 17)) >>> 0;
    state = (state ^ (state << 5)) >>> 0;
    return state >>> 0;
  };
}

function nearestPaletteSlot(red, green, blue, paletteBytes) {
  let winner = 0;
  let minMetric = 0x7FFFFFFF;
  for (let slot = 0; slot < 256; slot++) {
    const base = slot * 3;
    const dr = red - paletteBytes[base];
    const dg = green - paletteBytes[base + 1];
    const db = blue - paletteBytes[base + 2];
    const metric = dr * dr + dg * dg + db * db;
    if (metric < minMetric) {
      minMetric = metric;
      winner = slot;
      if (metric === 0) break;
    }
  }
  return winner;
}

function decodeBitmapOracle(rawBytes, paletteBytes) {
  if (!(rawBytes instanceof Uint8Array) || rawBytes.length < 54) {
    return { ok: false, reason: "truncated_header" };
  }
  if (rawBytes[0] !== 0x42 || rawBytes[1] !== 0x4D) {
    return { ok: false, reason: "bad_signature" };
  }
  const view = new DataView(rawBytes.buffer, rawBytes.byteOffset, rawBytes.byteLength);
  const pixelOffset = view.getUint32(10, true);
  const infoHeaderBytes = view.getUint32(14, true);
  if (infoHeaderBytes < 40 || 14 + infoHeaderBytes > rawBytes.length) {
    return { ok: false, reason: "bad_info_header" };
  }
  const imgWidth = view.getInt32(18, true);
  const rawHeight = view.getInt32(22, true);
  const colorPlanes = view.getUint16(26, true);
  const bitsPerPixel = view.getUint16(28, true);
  const compressionType = view.getUint32(30, true);
  const colorsUsed = view.getUint32(46, true);

  if (colorPlanes !== 1) return { ok: false, reason: "bad_planes" };
  if (compressionType !== 0) return { ok: false, reason: "compressed_unsupported" };
  if (![1, 4, 8, 24].includes(bitsPerPixel)) return { ok: false, reason: "unsupported_depth" };

  const isTopDown = rawHeight < 0;
  const imgHeight = Math.abs(rawHeight);
  if (imgWidth <= 0 || imgHeight <= 0 || imgWidth > 1024 || imgHeight > 1024 || imgWidth * imgHeight > 524288) {
    return { ok: false, reason: "invalid_dimensions" };
  }

  const rawRowBytes = Math.ceil((imgWidth * bitsPerPixel) / 8);
  const alignedRowBytes = (rawRowBytes + 3) & ~3;
  if (pixelOffset < 14 + infoHeaderBytes || pixelOffset + alignedRowBytes * imgHeight > rawBytes.length) {
    return { ok: false, reason: "truncated_pixels" };
  }

  let colorTable = null;
  if (bitsPerPixel <= 8) {
    const maxEntries = 1 << bitsPerPixel;
    const tableCount = (colorsUsed === 0 || colorsUsed > maxEntries) ? maxEntries : colorsUsed;
    const tableStart = 14 + infoHeaderBytes;
    if (tableStart + tableCount * 4 > rawBytes.length) {
      return { ok: false, reason: "truncated_palette" };
    }
    colorTable = [];
    for (let k = 0; k < maxEntries; k++) {
      if (k < tableCount) {
        const off = tableStart + k * 4;
        colorTable.push([rawBytes[off + 2], rawBytes[off + 1], rawBytes[off]]);
      } else {
        colorTable.push([0, 0, 0]);
      }
    }
  }

  const rgbPixels = new Uint8Array(imgWidth * imgHeight * 3);
  const mappedPixels = new Uint8Array(imgWidth * imgHeight);

  for (let row = 0; row < imgHeight; row++) {
    const fileRow = isTopDown ? row : (imgHeight - 1 - row);
    const rowBase = pixelOffset + fileRow * alignedRowBytes;
    for (let col = 0; col < imgWidth; col++) {
      let r = 0, g = 0, b = 0;
      if (bitsPerPixel === 24) {
        const px = rowBase + col * 3;
        b = rawBytes[px]; g = rawBytes[px + 1]; r = rawBytes[px + 2];
      } else if (bitsPerPixel === 8) {
        const entry = colorTable[rawBytes[rowBase + col]];
        r = entry[0]; g = entry[1]; b = entry[2];
      } else if (bitsPerPixel === 4) {
        const packed = rawBytes[rowBase + (col >>> 1)];
        const nibble = (col & 1) === 0 ? (packed >>> 4) : (packed & 0x0F);
        const entry = colorTable[nibble];
        r = entry[0]; g = entry[1]; b = entry[2];
      } else {
        const packed = rawBytes[rowBase + (col >>> 3)];
        const bit = (packed >>> (7 - (col & 7))) & 1;
        const entry = colorTable[bit];
        r = entry[0]; g = entry[1]; b = entry[2];
      }
      const idx = row * imgWidth + col;
      rgbPixels[idx * 3] = r; rgbPixels[idx * 3 + 1] = g; rgbPixels[idx * 3 + 2] = b;
      if (paletteBytes) mappedPixels[idx] = nearestPaletteSlot(r, g, b, paletteBytes);
    }
  }

  return { ok: true, width: imgWidth, height: imgHeight, rgbPixels, mappedPixels };
}

function compositeWallpaperOracle(srcPixels, srcW, srcH, modeName, canvasW = 320, canvasH = 172, bgSlot = 16) {
  const out = new Uint8Array(canvasW * canvasH);
  out.fill(bgSlot);
  if (modeName === "tile") {
    for (let y = 0; y < canvasH; y++) {
      const sy = y % srcH;
      for (let x = 0; x < canvasW; x++) {
        out[y * canvasW + x] = srcPixels[sy * srcW + (x % srcW)];
      }
    }
  } else if (modeName === "centre") {
    const ox = Math.trunc((canvasW - srcW) / 2);
    const oy = Math.trunc((canvasH - srcH) / 2);
    for (let y = 0; y < srcH; y++) {
      const dy = oy + y;
      if (dy < 0 || dy >= canvasH) continue;
      for (let x = 0; x < srcW; x++) {
        const dx = ox + x;
        if (dx < 0 || dx >= canvasW) continue;
        out[dy * canvasW + dx] = srcPixels[y * srcW + x];
      }
    }
  } else if (modeName === "stretch") {
    for (let y = 0; y < canvasH; y++) {
      const sy = Math.trunc((y * srcH) / canvasH);
      for (let x = 0; x < canvasW; x++) {
        const sx = Math.trunc((x * srcW) / canvasW);
        out[y * canvasW + x] = srcPixels[sy * srcW + sx];
      }
    }
  }
  return out;
}

function generateTestBmp({ width, height, bpp, topDown = false, paletteCount = 0, seed = 42, compression = 0 }) {
  const rng = makePrng(seed);
  const rawRow = Math.ceil((width * bpp) / 8);
  const stride = (rawRow + 3) & ~3;
  const maxPal = bpp <= 8 ? (1 << bpp) : 0;
  const palCount = bpp <= 8 ? (paletteCount > 0 ? Math.min(paletteCount, maxPal) : maxPal) : 0;
  const pixelOff = 54 + palCount * 4;
  const totalBytes = pixelOff + stride * height;
  const buf = new Uint8Array(totalBytes);
  const dv = new DataView(buf.buffer);
  buf[0] = 0x42; buf[1] = 0x4D;
  dv.setUint32(2, totalBytes, true);
  dv.setUint32(10, pixelOff, true);
  dv.setUint32(14, 40, true);
  dv.setInt32(18, width, true);
  dv.setInt32(22, topDown ? -height : height, true);
  dv.setUint16(26, 1, true);
  dv.setUint16(28, bpp, true);
  dv.setUint32(30, compression, true);
  dv.setUint32(34, stride * height, true);
  dv.setUint32(46, paletteCount, true);

  for (let i = 0; i < palCount; i++) {
    const o = 54 + i * 4;
    buf[o] = rng() & 255; buf[o + 1] = rng() & 255; buf[o + 2] = rng() & 255; buf[o + 3] = 0;
  }
  for (let r = 0; r < height; r++) {
    const rowOff = pixelOff + r * stride;
    for (let x = 0; x < width; x++) {
      if (bpp === 24) {
        buf[rowOff + x * 3] = rng() & 255;
        buf[rowOff + x * 3 + 1] = rng() & 255;
        buf[rowOff + x * 3 + 2] = rng() & 255;
      } else if (bpp === 8) {
        buf[rowOff + x] = rng() % palCount;
      } else if (bpp === 4) {
        const val = rng() % palCount;
        if ((x & 1) === 0) buf[rowOff + (x >>> 1)] |= (val << 4);
        else buf[rowOff + (x >>> 1)] |= val;
      } else {
        const bit = rng() & 1;
        if (bit) buf[rowOff + (x >>> 3)] |= (1 << (7 - (x & 7)));
      }
    }
  }
  return buf;
}

module.exports = { decodeBitmapOracle, compositeWallpaperOracle, generateTestBmp, nearestPaletteSlot };
