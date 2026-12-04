// ============================================================================
// SpiralOS 1.9 "Home" — Desktop Shortcuts, Drag-and-Drop, BMP Wallpaper & Volume Tray
// (/src/app_desk.sp) · Studio: ConsciousNode SoftWorks · Licence: MIT
//
// Loaded at boot as /apps/desk.spir. Driven by core via desk_call(op, a, b).
// BMP decoding follows Microsoft's published BITMAPFILEHEADER / BITMAPINFOHEADER
// specification (uncompressed BI_RGB 1/4/8/24 bpp, bottom-up & top-down).
// Color mapping: single documented function rgb_to_pal(r,g,b) — nearest palette
// entry in VMRAM_PALETTE (0x0FFA00) by squared Euclidean RGB distance, lowest index
// breaks ties, no dithering.
// Wallpaper cache: 320x172 = 55,040 bytes (decoded once on selection, blitted per frame).
// ============================================================================
import "/src/app_abi.sp";

const PC_DESK_SAVE_OFF1 = 0;
const PC_BMP_NO_PAD     = 0;
const PC_BMP_FLIP_ROWS  = 0;

const MAX_SC = 24;
const SC_STRIDE = 96;
// Per shortcut entry (96 bytes):
//  0: used (0/1)
//  4: kind (1=app, 2=file)
//  8: x
// 12: y
// 16: icon_id
// 20: app_id (if kind==1)
// 24..47: name (24 B)
// 48..95: target path (48 B)

int g_shm;        // 512 B shared IPC struct from core
int g_sc_tab;     // MAX_SC * SC_STRIDE = 2304 B
int g_sc_cnt;
int g_wp_buf;     // 320 * 172 = 55040 B cached wallpaper
int g_wp_active;  // 1 if custom wallpaper active
int g_wp_mode;    // 1=tile, 2=centre, 3=stretch
int g_wp_path;    // 64 B
int g_wp_err;     // 64 B
int g_toast_buf;  // 64 B
int g_toast_ms;
int g_vol_open;
int g_vol_drag;
int g_ctx_open;
int g_ctx_sc;
int g_ctx_x;
int g_ctx_y;
int g_ren_sc;
int g_ren_len;
int g_ren_buf;    // 32 B
int g_drag_kind;  // 0=none, 1=shortcut, 2=file
int g_drag_sc;
int g_drag_wid;
int g_drag_sx;
int g_drag_sy;
int g_drag_mx;
int g_drag_my;
int g_drag_moved;
int g_drag_path;  // 96 B
int g_drag_is_shelf;
int g_tmp_buf;    // 4096 B scratch for config/copy
int g_pal_cache;  // 768 B copy of palette

int d_str_eq(int a, int b) {
  int i = 0;
  while (1) {
    int ca = r8(a + i); int cb = r8(b + i);
    if (ca != cb) return 0;
    if (ca == 0) return 1;
    i = i + 1;
  }
}

int d_ends_with_ci(int s, int suf) {
  int sl = hal_strlen(s); int fl = hal_strlen(suf);
  if (sl < fl) return 0;
  for (int i = 0; i < fl; i++) {
    int ca = r8(s + sl - fl + i); int cb = r8(suf + i);
    if (ca >= 65 && ca <= 90) ca = ca + 32;
    if (cb >= 65 && cb <= 90) cb = cb + 32;
    if (ca != cb) return 0;
  }
  return 1;
}

void d_strcpy(int dst, int src, int maxl) {
  int n = hal_strlen(src);
  if (n >= maxl) n = maxl - 1;
  if (n > 0) hal_memcpy(dst, src, n);
  w8(dst + n, 0);
}

void d_toast(int msg) {
  d_strcpy(g_toast_buf, msg, 62);
  g_toast_ms = hal_time() + 3500;
  if (g_shm != 0) d_strcpy(g_shm + 192, msg, 62);
}

void d_set_wp_err(int msg) {
  d_strcpy(g_wp_err, msg, 62);
  if (g_shm != 0) d_strcpy(g_shm + 384, msg, 62);
}

// ============================================================================
// Single Documented Color-Mapping Function: rgb_to_pal(r, g, b)
// Nearest palette entry in VMRAM_PALETTE (0x0FFA00, 256 RGB triplets) by
// squared Euclidean distance (r-pr)^2 + (g-pg)^2 + (b-pb)^2. Ties broken by
// lowest palette index (0..255). No dithering.
// ============================================================================
int rgb_to_pal(int r, int g, int b) {
  int best_i = 0;
  int best_d = 999999;
  for (int i = 0; i < 256; i++) {
    int o = 0x0FFA00 + i * 3;
    int dr = r - r8(o);
    int dg = g - r8(o + 1);
    int db = b - r8(o + 2);
    int d = dr * dr + dg * dg + db * db;
    if (d < best_d) {
      best_d = d;
      best_i = i;
      if (d == 0) return i;
    }
  }
  return best_i;
}

int rd_u16(int p) { return r8(p) | (r8(p + 1) << 8); }
int rd_u32(int p) { return r8(p) | (r8(p + 1) << 8) | (r8(p + 2) << 16) | (r8(p + 3) << 24); }

// ============================================================================
// Uncompressed BMP Decoder (Microsoft BITMAPFILEHEADER + BITMAPINFOHEADER)
// Supports 1, 4, 8, 24 bpp, bottom-up (biHeight > 0) and top-down (biHeight < 0).
// Rejects compressed (BI_RLE8/BI_RLE4/BI_BITFIELDS), truncated, absurd (>1024x1024
// or >2 MiB), or wrong magic.
// Returns heap buffer: [w (4B), h (4B), pal_pixels (w*h B)], or 0 on error.
// ============================================================================
int bmp_decode_mem(int src, int sz) {
  if (src == 0 || sz < 54) { d_set_wp_err("BMP short hdr"); return 0; }
  if (r8(src) != 66 || r8(src + 1) != 77) { d_set_wp_err("Bad BMP magic"); return 0; }
  int bfOffBits = rd_u32(src + 10);
  int biSize = rd_u32(src + 14);
  if (biSize < 40) { d_set_wp_err("Bad BMP hdr"); return 0; }
  if (14 + biSize > sz) { d_set_wp_err("BMP short hdr"); return 0; }
  int w = rd_u32(src + 18);
  int h_raw = rd_u32(src + 22);
  int planes = rd_u16(src + 26);
  int bpp = rd_u16(src + 28);
  int comp = rd_u32(src + 30);
  int clrUsed = rd_u32(src + 46);
  if (planes != 1) { d_set_wp_err("Bad BMP planes"); return 0; }
  if (comp != 0) { d_set_wp_err("Compressed BMP"); return 0; }
  if (bpp != 1 && bpp != 4 && bpp != 8 && bpp != 24) { d_set_wp_err("Bad BMP bpp"); return 0; }
  int top_down = 0;
  int h = h_raw;
  if (h < 0) { top_down = 1; h = 0 - h; }
  if (w <= 0 || h <= 0 || w > 1024 || h > 1024 || w * h > 524288) {
    d_set_wp_err("Bad BMP size"); return 0;
  }
  int row_bits = w * bpp;
  int row_bytes = (row_bits + 7) >> 3;
  int stride = (row_bytes + 3) & (~3);
  if (PC_BMP_NO_PAD == 1) stride = row_bytes;
  if (bfOffBits < 14 + biSize || bfOffBits > sz) { d_set_wp_err("Bad BMP off"); return 0; }
  if (bfOffBits + stride * h > sz) { d_set_wp_err("BMP truncated"); return 0; }

  int pal_map = 0;
  if (bpp <= 8) {
    int n_ent = clrUsed;
    int max_ent = 1 << bpp;
    if (n_ent == 0 || n_ent > max_ent) n_ent = max_ent;
    int pal_off = 14 + biSize;
    if (pal_off + n_ent * 4 > sz) { d_set_wp_err("BMP bad pal"); return 0; }
    pal_map = abi_heap_alloc(256);
    if (pal_map == 0) { d_set_wp_err("Out of memory"); return 0; }
    hal_memset(pal_map, 0, 256);
    for (int ci = 0; ci < n_ent; ci++) {
      int pb = r8(src + pal_off + ci * 4 + 0);
      int pg = r8(src + pal_off + ci * 4 + 1);
      int pr = r8(src + pal_off + ci * 4 + 2);
      w8(pal_map + ci, rgb_to_pal(pr, pg, pb));
    }
  }

  int out = abi_heap_alloc(8 + w * h);
  if (out == 0) {
    if (pal_map != 0) abi_heap_free(pal_map);
    d_set_wp_err("Out of memory"); return 0;
  }
  w32(out, w);
  w32(out + 4, h);
  int dst = out + 8;

  for (int y = 0; y < h; y++) {
    int src_row = y;
    if (top_down == 0 && PC_BMP_FLIP_ROWS == 0) src_row = h - 1 - y;
    int rp = src + bfOffBits + src_row * stride;
    int dp = dst + y * w;
    if (bpp == 24) {
      for (int x = 0; x < w; x++) {
        int bb = r8(rp + x * 3 + 0);
        int gg = r8(rp + x * 3 + 1);
        int rr = r8(rp + x * 3 + 2);
        w8(dp + x, rgb_to_pal(rr, gg, bb));
      }
    } else if (bpp == 8) {
      for (int x = 0; x < w; x++) {
        w8(dp + x, r8(pal_map + r8(rp + x)));
      }
    } else if (bpp == 4) {
      for (int x = 0; x < w; x++) {
        int b = r8(rp + (x >> 1));
        int idx = b & 15; if ((x & 1) == 0) idx = (b >>> 4) & 15;
        w8(dp + x, r8(pal_map + idx));
      }
    } else { // 1 bpp
      for (int x = 0; x < w; x++) {
        int b = r8(rp + (x >> 3));
        int idx = (b >>> (7 - (x & 7))) & 1;
        w8(dp + x, r8(pal_map + idx));
      }
    }
  }
  if (pal_map != 0) abi_heap_free(pal_map);
  d_set_wp_err("");
  return out;
}

int read_file_any(int path, int out_sz_ptr) {
  if (r8(path) == 47 && r8(path + 1) == 115 && r8(path + 2) == 104 && r8(path + 3) == 101 && r8(path + 4) == 108 && r8(path + 5) == 102 && r8(path + 6) == 47) {
    if (hal_disk2_info(0) <= 0) { d_set_wp_err("No /shelf disk"); return 0; }
    int sz = abi_fat_stat(path);
    if (sz <= 0 || sz > 524288) { d_set_wp_err("Bad file"); return 0; }
    int buf = abi_heap_alloc(sz + 4);
    if (buf == 0) { d_set_wp_err("Out of memory"); return 0; }
    int n = abi_fat_read(path, buf, sz);
    if (n <= 0) { abi_heap_free(buf); d_set_wp_err("Read error"); return 0; }
    w32(out_sz_ptr, n);
    return buf;
  }
  int fi = abi_fs_find(path);
  if (fi < 0) { d_set_wp_err("File not found"); return 0; }
  int sz = abi_fs_size(fi);
  int buf = abi_heap_alloc(sz + 4);
  if (buf == 0) { d_set_wp_err("Out of memory"); return 0; }
  hal_memcpy(buf, abi_fs_data(fi), sz);
  w32(out_sz_ptr, sz);
  return buf;
}

// Mode: 0=none, 1=tile, 2=centre, 3=stretch (nearest-neighbour)
int wp_apply(int path, int mode) {
  if (mode == 0 || path == 0 || r8(path) == 0) {
    g_wp_active = 0; g_wp_mode = 0; w8(g_wp_path, 0);
    d_set_wp_err("");
    abi_fs_write("/home/wallpaper.cfg", "0,\n", 3);
    return 0;
  }
  int sz_box = g_tmp_buf;
  int raw = read_file_any(path, sz_box);
  if (raw == 0) return -1;
  int rsz = r32(sz_box);
  int dec = 0;
  if (d_ends_with_ci(path, ".pic") == 1) {
    if (rsz < 96 * 56) { abi_heap_free(raw); d_set_wp_err("PIC truncated"); return -2; }
    dec = abi_heap_alloc(8 + 96 * 56);
    if (dec == 0) { abi_heap_free(raw); d_set_wp_err("Out of memory"); return -3; }
    w32(dec, 96); w32(dec + 4, 56);
    hal_memcpy(dec + 8, raw, 96 * 56);
  } else {
    dec = bmp_decode_mem(raw, rsz);
  }
  abi_heap_free(raw);
  if (dec == 0) return -4;

  int sw = r32(dec); int sh = r32(dec + 4); int spix = dec + 8;
  if (g_wp_buf == 0) g_wp_buf = abi_heap_alloc(320 * 172);
  if (g_wp_buf == 0) { abi_heap_free(dec); d_set_wp_err("Out of memory"); return -5; }
  hal_memset(g_wp_buf, 16, 320 * 172);

  if (mode == 1) { // tile
    for (int y = 0; y < 172; y++) {
      int sy = y % sh;
      for (int x = 0; x < 320; x++) {
        w8(g_wp_buf + y * 320 + x, r8(spix + sy * sw + (x % sw)));
      }
    }
  } else if (mode == 2) { // centre
    int ox = (320 - sw) / 2;
    int oy = (172 - sh) / 2;
    for (int y = 0; y < sh; y++) {
      int dy = oy + y;
      if (dy < 0 || dy >= 172) continue;
      for (int x = 0; x < sw; x++) {
        int dx = ox + x;
        if (dx < 0 || dx >= 320) continue;
        w8(g_wp_buf + dy * 320 + dx, r8(spix + y * sw + x));
      }
    }
  } else { // stretch (nearest-neighbour)
    for (int y = 0; y < 172; y++) {
      int sy = (y * sh) / 172;
      for (int x = 0; x < 320; x++) {
        int sx = (x * sw) / 320;
        w8(g_wp_buf + y * 320 + x, r8(spix + sy * sw + sx));
      }
    }
  }
  abi_heap_free(dec);
  g_wp_active = 1;
  g_wp_mode = mode;
  d_strcpy(g_wp_path, path, 62);
  // Save /home/wallpaper.cfg: "<mode>,<path>\n"
  int p = 0;
  w8(g_tmp_buf + p, 48 + mode); p = p + 1;
  w8(g_tmp_buf + p, 44); p = p + 1;
  int pl = hal_strlen(g_wp_path);
  hal_memcpy(g_tmp_buf + p, g_wp_path, pl); p = p + pl;
  w8(g_tmp_buf + p, 10); p = p + 1;
  abi_fs_write("/home/wallpaper.cfg", g_tmp_buf, p);
  if (g_shm != 0) {
    w32(g_shm + 256, g_wp_active);
    w32(g_shm + 260, g_wp_mode);
    w32(g_shm + 264, g_wp_buf);
    w32(g_shm + 268, sw);
    w32(g_shm + 272, sh);
  }
  return 0;
}

// ============================================================================
// Desktop Shortcuts (/home/desktop.cfg)
// ============================================================================
void sc_add(int kind, int x, int y, int icon, int app_id, int name, int target) {
  if (g_sc_cnt >= MAX_SC) return;
  int e = g_sc_tab + g_sc_cnt * SC_STRIDE;
  hal_memset(e, 0, SC_STRIDE);
  w32(e + 0, 1);
  w32(e + 4, kind);
  w32(e + 8, x);
  w32(e + 12, y);
  w32(e + 16, icon);
  w32(e + 20, app_id);
  d_strcpy(e + 24, name, 22);
  if (target != 0) d_strcpy(e + 48, target, 46);
  g_sc_cnt = g_sc_cnt + 1;
}

void sc_defaults() {
  g_sc_cnt = 0;
  sc_add(1,   6,  18,  6, 1,  "Files", 0);
  sc_add(1,   6,  48,  5, 2,  "Edit",  0);
  sc_add(1,   6,  78, 19, 3,  "Shell", 0);
  sc_add(1,   6, 108,  2, 4,  "Build", 0);
  sc_add(1,   6, 138, 15, 5,  "Paint", 0);
  sc_add(1, 280,  18,  3, 6,  "Calc",  0);
  sc_add(1, 280,  48, 13, 7,  "Mon",   0);
  sc_add(1, 280,  78,  3, 12, "Chat",  0);
  sc_add(1, 280, 108, 20, 14, "Web",   0);
  sc_add(1, 280, 138,  7, 23, "Games", 0);
  sc_add(1, 240,  18, 14, 24, "Net",   0);
}

void sc_save() {
  int p = 0;
  for (int i = 0; i < g_sc_cnt; i++) {
    int e = g_sc_tab + i * SC_STRIDE;
    if (r32(e) == 0) continue;
    int kind = r32(e + 4);
    int sx = r32(e + 8);
    int sy = r32(e + 12);
    if (PC_DESK_SAVE_OFF1 == 1) sy = sy + 1;
    int icon = r32(e + 16);
    int aid = r32(e + 20);
    if (kind == 1) w8(g_tmp_buf + p, 65); else w8(g_tmp_buf + p, 70); p = p + 1;
    w8(g_tmp_buf + p, 44); p = p + 1;
    p = abi_srrp_app_int(g_tmp_buf, p, sx); w8(g_tmp_buf + p, 44); p = p + 1;
    p = abi_srrp_app_int(g_tmp_buf, p, sy); w8(g_tmp_buf + p, 44); p = p + 1;
    p = abi_srrp_app_int(g_tmp_buf, p, icon); w8(g_tmp_buf + p, 44); p = p + 1;
    p = abi_srrp_app_str(g_tmp_buf, p, e + 24); w8(g_tmp_buf + p, 44); p = p + 1;
    if (kind == 1) p = abi_srrp_app_int(g_tmp_buf, p, aid);
    else p = abi_srrp_app_str(g_tmp_buf, p, e + 48);
    w8(g_tmp_buf + p, 10); p = p + 1;
  }
  abi_fs_write("/home/desktop.cfg", g_tmp_buf, p);
}

int parse_dec(int ptr, int lim, int out_next) {
  int v = 0; int neg = 0; int p = ptr;
  if (p < lim && r8(p) == 45) { neg = 1; p = p + 1; }
  while (p < lim && r8(p) >= 48 && r8(p) <= 57) { v = v * 10 + (r8(p) - 48); p = p + 1; }
  if (p < lim && r8(p) == 44) p = p + 1;
  w32(out_next, p);
  if (neg != 0) return 0 - v; return v;
}

void sc_load() {
  int fi = abi_fs_find("/home/desktop.cfg");
  if (fi < 0) { sc_defaults(); return; }
  int ptr = abi_fs_data(fi); int sz = abi_fs_size(fi);
  if (sz < 5) { sc_defaults(); return; }
  g_sc_cnt = 0;
  int p = ptr; int end = ptr + sz;
  int nb = g_tmp_buf + 3800;
  while (p < end && g_sc_cnt < MAX_SC) {
    int le = p;
    while (le < end && r8(le) != 10) le = le + 1;
    if (le - p >= 5 && (r8(p) == 65 || r8(p) == 70) && r8(p + 1) == 44) {
      int kind = 2; if (r8(p) == 65) kind = 1;
      int q = p + 2;
      int sx = parse_dec(q, le, nb); q = r32(nb);
      int sy = parse_dec(q, le, nb); q = r32(nb);
      int ic = parse_dec(q, le, nb); q = r32(nb);
      int nm_s = q;
      while (q < le && r8(q) != 44) q = q + 1;
      int nm_l = q - nm_s; if (nm_l > 21) nm_l = 21;
      int nm_b = g_tmp_buf + 3840;
      hal_memcpy(nm_b, nm_s, nm_l); w8(nm_b + nm_l, 0);
      if (q < le && r8(q) == 44) q = q + 1;
      if (kind == 1) {
        int aid = parse_dec(q, le, nb);
        sc_add(1, sx, sy, ic, aid, nm_b, 0);
      } else {
        int tl = le - q; if (tl > 45) tl = 45;
        int tb = g_tmp_buf + 3900;
        hal_memcpy(tb, q, tl); w8(tb + tl, 0);
        sc_add(2, sx, sy, ic, 0, nm_b, tb);
      }
    }
    p = le + 1;
  }
  if (g_sc_cnt == 0) sc_defaults();
}

int sc_hit(int mx, int my) {
  for (int i = g_sc_cnt - 1; i >= 0; i--) {
    int e = g_sc_tab + i * SC_STRIDE;
    if (r32(e) == 0) continue;
    int sx = r32(e + 8); int sy = r32(e + 12);
    if (mx >= sx && mx < sx + 34 && my >= sy && my < sy + 26) return i;
  }
  return -1;
}

int sc_app_for_file(int path) {
  if (d_ends_with_ci(path, ".z3") == 1 || d_ends_with_ci(path, ".z5") == 1 || d_ends_with_ci(path, ".z8") == 1 || d_ends_with_ci(path, ".dat") == 1) return 20; // APP_ZORK
  if (d_ends_with_ci(path, ".pic") == 1 || d_ends_with_ci(path, ".bmp") == 1) return 9; // APP_VIEWER
  if (d_ends_with_ci(path, ".html") == 1 || d_ends_with_ci(path, ".htm") == 1 || d_ends_with_ci(path, ".hts") == 1) return 14; // APP_BROWSER
  if (d_ends_with_ci(path, ".txt") == 1 || d_ends_with_ci(path, ".sp") == 1 || d_ends_with_ci(path, ".md") == 1 || d_ends_with_ci(path, ".cfg") == 1 || d_ends_with_ci(path, ".conf") == 1) return 2; // APP_EDIT
  return 0;
}

int drop_file_on_app(int path, int app_id) {
  int ok = 0;
  if (app_id == 20 && (d_ends_with_ci(path, ".z3") == 1 || d_ends_with_ci(path, ".z5") == 1 || d_ends_with_ci(path, ".z8") == 1 || d_ends_with_ci(path, ".dat") == 1)) ok = 1;
  if (app_id == 9  && (d_ends_with_ci(path, ".pic") == 1 || d_ends_with_ci(path, ".bmp") == 1)) ok = 1;
  if (app_id == 2  && (d_ends_with_ci(path, ".txt") == 1 || d_ends_with_ci(path, ".sp") == 1 || d_ends_with_ci(path, ".md") == 1 || d_ends_with_ci(path, ".cfg") == 1 || d_ends_with_ci(path, ".conf") == 1)) ok = 1;
  if (app_id == 14 && (d_ends_with_ci(path, ".html") == 1 || d_ends_with_ci(path, ".htm") == 1 || d_ends_with_ci(path, ".hts") == 1)) ok = 1;
  if (ok == 0) {
    if (app_id == 20) d_toast("Need .z3/.dat");
    else if (app_id == 9) d_toast("Need .pic/.bmp");
    else if (app_id == 2) d_toast("Need text file");
    else if (app_id == 14) d_toast("Need .html");
    else d_toast("Cannot drop");
    return -1;
  }
  abi_open_app_arg(app_id, path);
  return 1;
}

void sc_open(int idx) {
  if (idx < 0 || idx >= g_sc_cnt) return;
  int e = g_sc_tab + idx * SC_STRIDE;
  if (r32(e) == 0) return;
  if (r32(e + 4) == 1) {
    abi_open_app(r32(e + 20));
  } else {
    int path = e + 48;
    int aid = sc_app_for_file(path);
    if (aid != 0) abi_open_app_arg(aid, path);
    else d_toast("No app");
  }
}

void sc_remove(int idx) {
  if (idx < 0 || idx >= g_sc_cnt) return;
  // Never deletes the target file — removes only the desktop shortcut!
  for (int i = idx; i < g_sc_cnt - 1; i++) {
    hal_memcpy(g_sc_tab + i * SC_STRIDE, g_sc_tab + (i + 1) * SC_STRIDE, SC_STRIDE);
  }
  g_sc_cnt = g_sc_cnt - 1;
  sc_save();
}

// ============================================================================
// Drag-and-Drop Copy / Move between two Files windows
// ============================================================================
int dnd_copy_or_move(int src_path, int dst_wid, int is_move) {
  int dst_dir = r32(g_shm + 448 + dst_wid * 4);
  if (dst_dir == 0) { d_toast("Bad target"); return -1; }
  // Extract basename of src_path
  int sl = hal_strlen(src_path);
  int base = src_path;
  for (int i = 0; i < sl; i++) { if (r8(src_path + i) == 47) base = src_path + i + 1; }
  // Build dst_path = dst_dir + "/" + base
  int dp = g_tmp_buf + 2048;
  hal_memset(dp, 0, 128);
  int dl = hal_strlen(dst_dir);
  hal_memcpy(dp, dst_dir, dl);
  if (dl == 0 || r8(dp + dl - 1) != 47) { w8(dp + dl, 47); dl = dl + 1; }
  int bl = hal_strlen(base);
  if (dl + bl > 120) bl = 120 - dl;
  hal_memcpy(dp + dl, base, bl);
  w8(dp + dl + bl, 0);

  if (d_str_eq(src_path, dp) == 1) {
    d_toast("Same folder");
    return -2;
  }
  int sz_box = g_tmp_buf;
  int data = read_file_any(src_path, sz_box);
  if (data == 0) { d_toast("Read error"); return -3; }
  int sz = r32(sz_box);

  int dst_is_shelf = (r8(dp) == 47 && r8(dp + 1) == 115 && r8(dp + 2) == 104 && r8(dp + 3) == 101 && r8(dp + 4) == 108 && r8(dp + 5) == 102 && r8(dp + 6) == 47);
  int wrc = -1;
  if (dst_is_shelf == 1) {
    if (hal_disk2_info(0) <= 0) { abi_heap_free(data); d_toast("No /shelf disk"); return -4; }
    wrc = abi_fat_write(dp, data, sz);
  } else {
    wrc = abi_fs_write(dp, data, sz);
  }
  abi_heap_free(data);
  if (wrc < 0) { d_toast("Write error"); return -5; }

  if (is_move == 1) {
    int src_is_shelf = (r8(src_path) == 47 && r8(src_path + 1) == 115 && r8(src_path + 2) == 104 && r8(src_path + 3) == 101 && r8(src_path + 4) == 108 && r8(src_path + 5) == 102 && r8(src_path + 6) == 47);
    if (src_is_shelf == 1) abi_fat_delete(src_path);
    else abi_fs_delete(src_path);
    d_toast("Moved file");
  } else {
    d_toast("Copied file");
  }
  return 1;
}

// ============================================================================
// Drawing helpers
// ============================================================================
void draw_shortcuts() {
  for (int i = 0; i < g_sc_cnt; i++) {
    int e = g_sc_tab + i * SC_STRIDE;
    if (r32(e) == 0) continue;
    int sx = r32(e + 8); int sy = r32(e + 12);
    int ic = r32(e + 16); int kind = r32(e + 4);
    int face = 30; if (kind == 1) face = 24;
    hal_rect(sx + 7, sy, 18, 15, face);
    hal_rect(sx + 7, sy, 18, 1, 31);
    hal_rect(sx + 7, sy, 1, 15, 31);
    hal_rect(sx + 7, sy + 14, 18, 1, 17);
    hal_rect(sx + 24, sy, 1, 15, 17);
    int tc = 200; if (kind == 1) tc = 68; hal_rect(sx + 9, sy + 2, 14, 3, tc);
    int bc = 11; if (kind == 1) bc = 208; hal_rect(sx + 10, sy + 7, 12, 5, bc);
    hal_char(sx + 12, sy + 4, 65 + (ic % 26), 15, -1);
    int lbl = e + 24; if (i == g_ren_sc) lbl = g_ren_buf;
    int slen = hal_strlen(lbl);
    int lx = sx + 16 - (slen * 4);
    if (lx < 2) lx = 2;
    if (i == g_ren_sc) {
      hal_rect(lx - 1, sy + 16, slen * 8 + 10, 10, 0);
      hal_str(lx, sy + 17, lbl, 14, 0);
    } else {
      hal_str(lx, sy + 17, lbl, 15, 16);
    }
  }
}

void draw_overlay(int mx, int my) {
  // 1. Volume tray icon in top status bar (x=246..278, y=1..10)
  int vol = abi_audio_vol_op(0, 0);
  int mut = abi_audio_vol_op(2, 0);
  int vbg = 20; if (g_vol_open != 0) vbg = 68; hal_rect(246, 1, 34, 10, vbg);
  hal_rect(246, 1, 34, 1, 31);
  if (mut != 0) {
    hal_str(248, 2, "MUTE", 12, -1);
  } else {
    w8(g_tmp_buf + 3700, 86); // 'V'
    hal_itoa(vol, g_tmp_buf + 3701, 10);
    hal_str(248, 2, g_tmp_buf + 3700, 14, -1);
  }

  // 2. Volume popup slider (x=214..316, y=12..46)
  if (g_vol_open == 1) {
    hal_rect(214, 12, 102, 34, 18);
    hal_rect(214, 12, 102, 1, 31);
    hal_rect(214, 45, 102, 1, 16);
    hal_rect(214, 12, 1, 34, 31);
    hal_rect(315, 12, 1, 34, 16);
    hal_str(218, 15, "Vol:", 15, -1);
    hal_itoa(vol, g_tmp_buf + 3710, 10);
    hal_str(250, 15, g_tmp_buf + 3710, 14, -1);
    // Slider track at x=218..310 (width 92), y=25..31
    hal_rect(218, 26, 92, 5, 16);
    int fw = (vol * 90) / 100;
    int sfc = 200; if (mut != 0) sfc = 8; hal_rect(219, 27, fw, 3, sfc);
    hal_rect(218 + fw, 24, 4, 9, 15);
    // Mute toggle button at x=218..264, y=34..43
    int mbg = 24; if (mut != 0) mbg = 196; hal_rect(218, 34, 48, 10, mbg);
    int mlbl = "Mute"; if (mut != 0) mlbl = "Unmut"; hal_str(222, 35, mlbl, 15, -1);
  }

  // 3. Shortcut context menu (Open / Rename / Remove)
  if (g_ctx_open == 1) {
    hal_rect(g_ctx_x, g_ctx_y, 64, 31, 18);
    hal_rect(g_ctx_x, g_ctx_y, 64, 1, 31);
    hal_rect(g_ctx_x, g_ctx_y + 30, 64, 1, 16);
    hal_str(g_ctx_x + 4, g_ctx_y + 3,  "Open",   15, -1);
    hal_str(g_ctx_x + 4, g_ctx_y + 12, "Rename", 15, -1);
    hal_str(g_ctx_x + 4, g_ctx_y + 21, "Remove", 12, -1);
  }

  // 4. Drag ghost badge
  if (g_drag_kind != 0 && g_drag_moved != 0) {
    int gx = mx + 6; int gy = my + 6;
    if (gx > 260) gx = 260; if (gy > 170) gy = 170;
    hal_rect(gx, gy, 54, 11, 68);
    if (g_drag_kind == 1) hal_str(gx + 2, gy + 2, "MoveSc", 15, -1);
    else {
      int sh = 0; if (g_shm != 0) sh = r32(g_shm + 36) & 1;
      int glbl = "Copy"; if (sh != 0) glbl = "Move"; hal_str(gx + 2, gy + 2, glbl, 14, -1);
    }
  }

  // 5. Status / Refused-drop toast
  if (g_toast_ms != 0) {
    if (hal_time() < g_toast_ms) {
      hal_rect(20, 171, 280, 12, 196);
      hal_str(24, 173, g_toast_buf, 15, -1);
    } else {
      g_toast_ms = 0;
    }
  }
}

// ============================================================================
// Main Dispatcher (app_key entrypoint used by core's desk_call)
// ============================================================================
void app_init(int abi, int arg0) {
  if (arg0 == -1) return;
  g_shm = arg0;
  g_sc_tab = abi_heap_alloc(MAX_SC * SC_STRIDE);
  g_wp_path = abi_heap_alloc(64);
  g_wp_err = abi_heap_alloc(64);
  g_toast_buf = abi_heap_alloc(64);
  g_ren_buf = abi_heap_alloc(32);
  g_drag_path = abi_heap_alloc(128);
  g_tmp_buf = abi_heap_alloc(4096);
  w8(g_wp_path, 0); w8(g_wp_err, 0); w8(g_toast_buf, 0);
  g_ren_sc = -1; g_ctx_sc = -1; g_drag_kind = 0;
  sc_load();
  // Restore saved wallpaper if present
  int wfi = abi_fs_find("/home/wallpaper.cfg");
  if (wfi >= 0) {
    int wp = abi_fs_data(wfi); int wsz = abi_fs_size(wfi);
    if (wsz >= 3 && r8(wp) >= 49 && r8(wp) <= 51 && r8(wp + 1) == 44) {
      int wm = r8(wp) - 48;
      int pl = wsz - 2;
      while (pl > 0 && (r8(wp + 2 + pl - 1) == 10 || r8(wp + 2 + pl - 1) == 13)) pl = pl - 1;
      if (pl > 0 && pl < 60) {
        hal_memcpy(g_wp_path, wp + 2, pl); w8(g_wp_path + pl, 0);
        wp_apply(g_wp_path, wm);
      }
    }
  }
}
void app_draw(int x, int y, int w, int h) {}
void app_click(int wid, int rx, int ry) {}
void app_tick() {}

int app_key(int op, int a, int b) {
  if (op == 1) { // draw_wallpaper
    if (g_wp_active == 1 && g_wp_buf != 0) {
      hal_memcpy(0x0F0000 + 3840, g_wp_buf, 55040);
      return 1;
    }
    return 0;
  }
  if (op == 2) { draw_shortcuts(); return 1; }
  if (op == 3) { draw_overlay(a, b); return 1; }
  if (op == 4) { // mouse_down(mx, my)
    int mx = a; int my = b;
    // Context menu click
    if (g_ctx_open == 1) {
      g_ctx_open = 0;
      if (mx >= g_ctx_x && mx < g_ctx_x + 64 && my >= g_ctx_y && my < g_ctx_y + 31) {
        int item = (my - g_ctx_y - 2) / 9;
        if (item == 0) sc_open(g_ctx_sc);
        else if (item == 1) {
          g_ren_sc = g_ctx_sc;
          d_strcpy(g_ren_buf, g_sc_tab + g_ctx_sc * SC_STRIDE + 24, 22);
          g_ren_len = hal_strlen(g_ren_buf);
        } else if (item == 2) {
          sc_remove(g_ctx_sc);
        }
        return 1;
      }
    }
    // Volume tray icon in top bar
    if (my < 12 && mx >= 246 && mx < 280) {
      g_vol_open = 1 - g_vol_open;
      return 1;
    }
    // Volume popup interaction
    if (g_vol_open == 1) {
      if (mx >= 214 && mx < 316 && my >= 12 && my < 46) {
        if (my >= 22 && my <= 33 && mx >= 218 && mx <= 310) {
          int v = ((mx - 218) * 100) / 90;
          if (v < 0) v = 0; if (v > 100) v = 100;
          abi_audio_vol_op(1, v);
          g_vol_drag = 1;
        } else if (my >= 34 && my <= 44 && mx >= 218 && mx <= 266) {
          int m = abi_audio_vol_op(2, 0);
          abi_audio_vol_op(3, 1 - m);
        }
        return 1;
      }
      g_vol_open = 0;
    }
    // If clicking empty desktop or shortcut (caller only sends desktop hits or overlay hits)
    if (my >= 12 && my < 184 && abi_win_info(mx, my | 0x4000) < 0) {
      int hit = sc_hit(mx, my);
      if (hit >= 0) {
        g_drag_kind = 1; g_drag_sc = hit;
        g_drag_sx = mx; g_drag_sy = my; g_drag_mx = mx; g_drag_my = my; g_drag_moved = 0;
        return 1;
      }
    }
    return 0;
  }
  if (op == 5) { // mouse_move(mx, my)
    int mx = a; int my = b;
    if (g_vol_drag == 1) {
      int v = ((mx - 218) * 100) / 90;
      if (v < 0) v = 0; if (v > 100) v = 100;
      abi_audio_vol_op(1, v);
      return 1;
    }
    if (g_drag_kind != 0) {
      g_drag_mx = mx; g_drag_my = my;
      int dx = mx - g_drag_sx; if (dx < 0) dx = 0 - dx;
      int dy = my - g_drag_sy; if (dy < 0) dy = 0 - dy;
      if (dx >= 4 || dy >= 4) g_drag_moved = 1;
      return 1;
    }
    return 0;
  }
  if (op == 6) { // mouse_up(mx, my)
    int mx = a; int my = b;
    g_vol_drag = 0;
    if (g_drag_kind == 1) {
      int idx = g_drag_sc; int mv = g_drag_moved;
      g_drag_kind = 0; g_drag_moved = 0;
      if (mv == 0) {
        sc_open(idx);
      } else {
        int nx = mx - 16; int ny = my - 8;
        if (nx < 2) nx = 2; if (nx > 284) nx = 284;
        if (ny < 14) ny = 14; if (ny > 158) ny = 158;
        int e = g_sc_tab + idx * SC_STRIDE;
        w32(e + 8, nx); w32(e + 12, ny);
        sc_save();
      }
      return 1;
    }
    if (g_drag_kind == 2) {
      int swid = g_drag_wid; int mv = g_drag_moved;
      g_drag_kind = 0; g_drag_moved = 0;
      if (mv == 0) return 0;
      int dst_wid = abi_win_info(mx, my | 0x4000);
      if (dst_wid >= 0) {
        int dapp = abi_win_info(dst_wid, 1);
        if (dapp == 1) { // APP_FILES
          if (dst_wid == swid) { d_toast("Same window"); return 1; }
          int sh = 0; if (g_shm != 0) sh = r32(g_shm + 36) & 1;
          dnd_copy_or_move(g_drag_path, dst_wid, sh);
          return 1;
        }
        drop_file_on_app(g_drag_path, dapp);
        return 1;
      }
      // Dropped on desktop: check if over an app shortcut
      int hit = sc_hit(mx, my);
      if (hit >= 0) {
        int e = g_sc_tab + hit * SC_STRIDE;
        if (r32(e + 4) == 1) {
          drop_file_on_app(g_drag_path, r32(e + 20));
          return 1;
        }
        d_toast("Cannot drop");
        return 1;
      }
      // Empty desktop -> create file shortcut!
      int nx = mx - 16; int ny = my - 8;
      if (nx < 2) nx = 2; if (nx > 284) nx = 284;
      if (ny < 14) ny = 14; if (ny > 158) ny = 158;
      int sl = hal_strlen(g_drag_path);
      int base = g_drag_path;
      for (int i = 0; i < sl; i++) { if (r8(g_drag_path + i) == 47) base = g_drag_path + i + 1; }
      sc_add(2, nx, ny, 5, 0, base, g_drag_path);
      sc_save();
      d_toast("Shortcut added");
      return 1;
    }
    return 0;
  }
  if (op == 7) { // right_click(mx, my)
    int mx = a; int my = b;
    if (abi_win_info(mx, my | 0x4000) >= 0) return 0;
    int hit = sc_hit(mx, my);
    if (hit >= 0) {
      g_ctx_open = 1; g_ctx_sc = hit;
      g_ctx_x = mx; g_ctx_y = my;
      if (g_ctx_x > 250) g_ctx_x = 250;
      if (g_ctx_y > 148) g_ctx_y = 148;
      return 1;
    }
    return 0;
  }
  if (op == 8) { // key(ascii, vk)
    if (g_ren_sc < 0) return 0;
    int ascii = a; int vk = b;
    if (vk == 27) { g_ren_sc = -1; return 1; }
    if (vk == 13 || ascii == 13) {
      if (g_ren_len > 0) {
        d_strcpy(g_sc_tab + g_ren_sc * SC_STRIDE + 24, g_ren_buf, 22);
        sc_save();
      }
      g_ren_sc = -1;
      return 1;
    }
    if (vk == 8 || ascii == 8) {
      if (g_ren_len > 0) { g_ren_len = g_ren_len - 1; w8(g_ren_buf + g_ren_len, 0); }
      return 1;
    }
    if (ascii >= 32 && ascii < 127 && g_ren_len < 20) {
      w8(g_ren_buf + g_ren_len, ascii); g_ren_len = g_ren_len + 1; w8(g_ren_buf + g_ren_len, 0);
      return 1;
    }
    return 1;
  }
  if (op == 9) { // wp_apply(path_ptr, mode)
    return wp_apply(a, b);
  }
  if (op == 10) { // bmp_decode_mem(src_ptr, src_len) -> [w, h, pixels...]
    return bmp_decode_mem(a, b);
  }
  if (op == 11) { // start_file_drag(wid, path_ptr)
    g_drag_kind = 2; g_drag_wid = a;
    d_strcpy(g_drag_path, b, 120);
    g_drag_sx = r32(g_shm + 16); g_drag_sy = r32(g_shm + 20);
    g_drag_mx = g_drag_sx; g_drag_my = g_drag_sy;
    g_drag_moved = 0;
    return 1;
  }
  if (op == 12) { // register_files_dir(wid, dir_ptr)
    if (g_shm != 0 && a >= 0 && a < 16) w32(g_shm + 448 + a * 4, b);
    return 1;
  }
  if (op == 13) { // get_wp_err_ptr()
    return g_wp_err;
  }
  if (op == 14) { // get_sc_count()
    return g_sc_cnt;
  }
  if (op == 15) { // get_sc_entry(idx)
    if (a < 0 || a >= g_sc_cnt) return 0;
    return g_sc_tab + a * SC_STRIDE;
  }
  if (op == 16) { // get_wp_buf()
    return g_wp_buf;
  }
  if (op == 17) { // sc_reload()
    sc_load(); return g_sc_cnt;
  }
  return 0;
}
