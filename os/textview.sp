// SpiralOS 1.8 — Shared 1,000-Line Scrolling TextView (/src/textview.sp)
// Studio: ConsciousNode SoftWorks · Licence: MIT
const PC_TV_DROP_EARLY = 0;
const PC_TV_COPY_SHORT = 0;
int g_tv_clip_len;

int tv_word(int c) {
  if ((c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95 || c == 45) return 1;
  return 0;
}

int tv_create(int max_l, int buf_b) {
  if (max_l < 64) max_l = 1000;
  if (PC_TV_DROP_EARLY == 1 && max_l >= 1000) max_l = 999;
  if (buf_b < 8192) buf_b = 65536;
  int tv = heap_alloc(96);
  if (tv == 0) return 0;
  hal_memset(tv, 0, 96);
  w32(tv, heap_alloc(buf_b));
  w32(tv + 4, buf_b);
  w32(tv + 12, heap_alloc((max_l + 4) * 4));
  w32(tv + 16, heap_alloc((max_l + 4) * 4));
  w32(tv + 20, max_l);
  w32(tv + 32, 1); w32(tv + 76, 36); w32(tv + 80, 12);
  return tv;
}

void tv_clear(int tv) {
  if (tv == 0) return;
  w32(tv + 8, 0); w32(tv + 24, 0); w32(tv + 28, 0); w32(tv + 32, 1);
  w32(tv + 36, 0); w32(tv + 40, 0); w32(tv + 60, 0); w32(tv + 88, 0);
}

void tv_compact(int tv) {
  int cnt = r32(tv + 24);
  if (cnt <= 0) { w32(tv + 8, 0); return; }
  int loff = r32(tv + 12); int f0 = r32(loff);
  if (f0 <= 0) return;
  int keep = r32(tv + 8) - f0; if (keep < 0) keep = 0;
  if (keep > 0) hal_memcpy(r32(tv), r32(tv) + f0, keep);
  for (int i = 0; i < cnt; i++) w32(loff + i * 4, r32(loff + i * 4) - f0);
  w32(tv + 8, keep);
}

void tv_drop_oldest(int tv) {
  int cnt = r32(tv + 24); if (cnt <= 0) return;
  int loff = r32(tv + 12); int llen = r32(tv + 16);
  int cols = r32(tv + 76); if (cols < 1) cols = 36;
  int ol = r32(llen); int ow = 1; if (ol > 0) ow = (ol + cols - 1) / cols;
  for (int i = 0; i < cnt - 1; i++) {
    w32(loff + i * 4, r32(loff + i * 4 + 4));
    w32(llen + i * 4, r32(llen + i * 4 + 4));
  }
  w32(tv + 24, cnt - 1);
  if (r32(tv + 32) == 0) { int st = r32(tv + 28) - ow; if (st < 0) st = 0; w32(tv + 28, st); }
  if (r32(tv + 40) != 0) {
    int al = r32(tv + 44) - 1; int bl = r32(tv + 52) - 1;
    if (al < 0 || bl < 0) w32(tv + 40, 0); else { w32(tv + 44, al); w32(tv + 52, bl); }
  }
  if (r32(tv + 8) > r32(tv + 4) - 2048) tv_compact(tv);
}

void tv_append_char(int tv, int ch) {
  if (tv == 0) return;
  int loff = r32(tv + 12); int llen = r32(tv + 16);
  int cnt = r32(tv + 24); int open = r32(tv + 88);
  if (ch == 10) {
    if (open == 0) {
      if (cnt >= r32(tv + 20)) { tv_drop_oldest(tv); cnt = r32(tv + 24); }
      w32(loff + cnt * 4, r32(tv + 8)); w32(llen + cnt * 4, 0); w32(tv + 24, cnt + 1);
    }
    w32(tv + 88, 0);
    if (r32(tv + 32) == 0) w32(tv + 36, 1);
    return;
  }
  if (ch < 32 || ch > 126) return;
  if (open == 0) {
    if (cnt >= r32(tv + 20)) { tv_drop_oldest(tv); cnt = r32(tv + 24); }
    while (r32(tv + 8) >= r32(tv + 4) - 256 && r32(tv + 24) > 1) { tv_drop_oldest(tv); tv_compact(tv); }
    cnt = r32(tv + 24);
    w32(loff + cnt * 4, r32(tv + 8)); w32(llen + cnt * 4, 0);
    w32(tv + 24, cnt + 1); w32(tv + 88, 1);
  }
  int u = r32(tv + 8);
  if (u >= r32(tv + 4) - 4) { tv_compact(tv); u = r32(tv + 8); if (u >= r32(tv + 4) - 4) return; }
  w8(r32(tv) + u, ch); w32(tv + 8, u + 1);
  int ci = r32(tv + 24) - 1;
  w32(llen + ci * 4, r32(llen + ci * 4) + 1);
  if (r32(tv + 32) == 0) w32(tv + 36, 1);
}

void tv_append_line(int tv, int s) {
  if (tv == 0 || s == 0) return;
  for (int i = 0; r8(s + i) != 0; i++) tv_append_char(tv, r8(s + i));
  tv_append_char(tv, 10);
}

int tv_count_wrows(int tv, int cols) {
  if (cols < 1) cols = 1;
  int cnt = r32(tv + 24); int llen = r32(tv + 16); int tot = 0;
  for (int i = 0; i < cnt; i++) {
    int l = r32(llen + i * 4);
    if (l > 0) tot = tot + (l + cols - 1) / cols; else tot = tot + 1;
  }
  return tot;
}

void tv_scroll_by(int tv, int delta) {
  if (tv == 0) return;
  int ms = tv_count_wrows(tv, r32(tv + 76)) - r32(tv + 80);
  if (ms < 0) ms = 0;
  int st = r32(tv + 28) + delta;
  if (st < 0) st = 0;
  if (st >= ms) { st = ms; w32(tv + 32, 1); w32(tv + 36, 0); } else w32(tv + 32, 0);
  w32(tv + 28, st);
}

void tv_draw(int tv, int x, int y, int w, int h, int fg, int bg, int rh) {
  if (tv == 0 || w < 20 || h < rh) return;
  hal_rect(x, y, w, h, bg);
  int cols = (w - 12) / 8; if (cols < 1) cols = 1;
  int vis = h / rh; if (vis < 1) vis = 1;
  w32(tv + 76, cols); w32(tv + 80, vis);
  int tot = tv_count_wrows(tv, cols); w32(tv + 84, tot);
  int ms = tot - vis; if (ms < 0) ms = 0;
  int st = r32(tv + 28);
  if (r32(tv + 32) != 0) { st = ms; w32(tv + 28, st); w32(tv + 36, 0); }
  else if (st > ms) { st = ms; w32(tv + 28, st); }

  int al = r32(tv + 44); int ac = r32(tv + 48); int bl = r32(tv + 52); int bc = r32(tv + 56);
  if (al > bl || (al == bl && ac > bc)) { int t = al; al = bl; bl = t; t = ac; ac = bc; bc = t; }
  int sel_on = r32(tv + 40);
  int tbuf = r32(tv); int loff = r32(tv + 12); int llen = r32(tv + 16); int cnt = r32(tv + 24);
  int cwr = 0; int dr = 0;
  for (int i = 0; i < cnt && dr < vis; i++) {
    int off = r32(loff + i * 4); int l = r32(llen + i * 4);
    int wr = 1; if (l > 0) wr = (l + cols - 1) / cols;
    if (cwr + wr <= st) { cwr = cwr + wr; continue; }
    for (int r = 0; r < wr && dr < vis; r++) {
      if (cwr >= st) {
        int ry = y + 1 + dr * rh; int sc = r * cols; int seg = l - sc; if (seg > cols) seg = cols;
        for (int c = 0; c < seg; c++) {
          int col = sc + c; int cbg = -1; int cfg = fg;
          if (sel_on != 0 && i >= al && i <= bl && (i > al || col >= ac) && (i < bl || col < bc)) { cbg = thm_title_active; cfg = 15; }
          hal_char(x + 2 + c * 8, ry, r8(tbuf + off + col), cfg, cbg, 0);
        }
        dr = dr + 1;
      }
      cwr = cwr + 1;
    }
  }
  int sbx = x + w - 8;
  hal_rect(sbx, y, 8, h, 8);
  if (tot > vis && h > 8) {
    int th = (vis * h) / tot; if (th < 8) th = 8;
    hal_rect(sbx + 1, y + (st * (h - th)) / ms, 6, th, 7);
  } else hal_rect(sbx + 1, y + 1, 6, h - 2, 7);
  if (r32(tv + 32) == 0 && r32(tv + 36) != 0 && w >= 60 && h >= 14) {
    hal_rect(sbx - 44, y + h - 11, 42, 10, 14);
    hal_str(sbx - 42, y + h - 10, "NEW v", 0, -1);
  }
}

void tv_hit(int tv, int rx, int ry, int rh) {
  int cols = r32(tv + 76); if (cols < 1) cols = 1;
  int twr = r32(tv + 28) + (ry / rh); if (twr < 0) twr = 0;
  int ciw = (rx - 2) / 8; if (ciw < 0) ciw = 0; if (ciw > cols) ciw = cols;
  int cnt = r32(tv + 24); int llen = r32(tv + 16); int cwr = 0;
  int hl = cnt - 1; if (hl < 0) hl = 0; int hc = 0;
  for (int i = 0; i < cnt; i++) {
    int l = r32(llen + i * 4); int wr = 1; if (l > 0) wr = (l + cols - 1) / cols;
    if (twr < cwr + wr) { hl = i; hc = (twr - cwr) * cols + ciw; if (hc > l) hc = l; break; }
    cwr = cwr + wr;
  }
  w32(0x044F80, hl); w32(0x044F84, hc);
}

void tv_mouse(int tv, int rx, int ry, int w, int h, int rh, int drag, int sh) {
  if (tv == 0) return;
  int ms = r32(tv + 84) - r32(tv + 80); if (ms < 0) ms = 0;
  if (drag == 0) {
    if (r32(tv + 32) == 0 && r32(tv + 36) != 0 && rx >= w - 52 && rx < w - 8 && ry >= h - 11) {
      w32(tv + 28, ms); w32(tv + 32, 1); w32(tv + 36, 0); return;
    }
    if (rx >= w - 8) {
      w32(tv + 60, 2);
      if (ms > 0 && h > 1) { int ns = (ry * ms) / (h - 1); w32(tv + 28, ns); w32(tv + 32, ns >= ms); if (ns >= ms) w32(tv + 36, 0); }
      return;
    }
    tv_hit(tv, rx, ry, rh);
    int hl = r32(0x044F80); int hc = r32(0x044F84); int now = hal_time();
    int dc = (now - r32(tv + 64) < 450 && r32(tv + 68) == hl && hc - r32(tv + 72) >= -1 && hc - r32(tv + 72) <= 1);
    w32(tv + 64, now); w32(tv + 68, hl); w32(tv + 72, hc); w32(tv + 60, 1);
    if (sh != 0 && r32(tv + 40) != 0) { w32(tv + 52, hl); w32(tv + 56, hc); return; }
    if (dc != 0) {
      int off = r32(r32(tv + 12) + hl * 4); int l = r32(r32(tv + 16) + hl * 4);
      int ws = hc; if (ws >= l && l > 0) ws = l - 1; int we = ws;
      while (ws > 0 && tv_word(r8(r32(tv) + off + ws - 1)) != 0) ws = ws - 1;
      while (we < l && tv_word(r8(r32(tv) + off + we)) != 0) we = we + 1;
      w32(tv + 40, 1); w32(tv + 44, hl); w32(tv + 48, ws); w32(tv + 52, hl); w32(tv + 56, we); return;
    }
    w32(tv + 40, 1); w32(tv + 44, hl); w32(tv + 48, hc); w32(tv + 52, hl); w32(tv + 56, hc); return;
  }
  int cy = ry; if (cy < 0) cy = 0; if (cy >= h) cy = h - 1;
  if (r32(tv + 60) == 2 && ms > 0 && h > 1) {
    int ns = (cy * ms) / (h - 1); w32(tv + 28, ns); w32(tv + 32, ns >= ms); if (ns >= ms) w32(tv + 36, 0);
  } else if (r32(tv + 60) == 1) {
    if (ry < 0) tv_scroll_by(tv, -1); else if (ry >= h) tv_scroll_by(tv, 1);
    tv_hit(tv, rx, cy, rh); w32(tv + 52, r32(0x044F80)); w32(tv + 56, r32(0x044F84));
  }
}

void tv_set_sel(int tv, int al, int ac, int bl, int bc) {
  if (tv == 0) return;
  w32(tv + 40, 1); w32(tv + 44, al); w32(tv + 48, ac); w32(tv + 52, bl); w32(tv + 56, bc);
}

int tv_copy_sel(int tv) {
  if (tv == 0 || r32(tv + 40) == 0) return 0;
  int al = r32(tv + 44); int ac = r32(tv + 48); int bl = r32(tv + 52); int bc = r32(tv + 56);
  if (al > bl || (al == bl && ac > bc)) { int t = al; al = bl; bl = t; t = ac; ac = bc; bc = t; }
  int cnt = r32(tv + 24); if (al < 0) al = 0; if (bl >= cnt) bl = cnt - 1;
  if (al > bl || (al == bl && ac >= bc)) return 0;
  int out = 0;
  for (int i = al; i <= bl && out < 23900; i++) {
    int off = r32(r32(tv + 12) + i * 4); int l = r32(r32(tv + 16) + i * 4);
    int s0 = 0; if (i == al) s0 = ac; int s1 = l; if (i == bl && bc < l) s1 = bc;
    for (int c = s0; c < s1 && out < 23900; c++) { w8(0x030000 + out, r8(r32(tv) + off + c)); out = out + 1; }
    if (i < bl && out < 23900) { w8(0x030000 + out, 10); out = out + 1; }
  }
  if (PC_TV_COPY_SHORT == 1 && out > 0) out = out - 1;
  w8(0x030000 + out, 0); g_tv_clip_len = out; sys(34, 1, 0x030000, out);
  return out;
}

int tv_save_transcript(int tv, int path) {
  if (tv == 0 || path == 0) return -1;
  int cnt = r32(tv + 24); int need = 0;
  for (int i = 0; i < cnt; i++) need = need + r32(r32(tv + 16) + i * 4) + 1;
  int tmp = heap_alloc(need + 16); if (tmp == 0) return -1;
  int p = 0;
  for (int j = 0; j < cnt; j++) {
    int l = r32(r32(tv + 16) + j * 4);
    if (l > 0) { hal_memcpy(tmp + p, r32(tv) + r32(r32(tv + 12) + j * 4), l); p = p + l; }
    w8(tmp + p, 10); p = p + 1;
  }
  w8(tmp + p, 0);
  int rc = 0;
  if (r8(path) == '/' && r8(path + 1) == 's' && r8(path + 2) == 'h' && r8(path + 3) == 'e' && r8(path + 4) == 'l' && r8(path + 5) == 'f') rc = fat_write_file(path, tmp, p);
  else rc = fs_write(path, tmp, p);
  heap_free(tmp);
  return rc;
}

int tv_line_count(int tv) { if (tv == 0) return 0; return r32(tv + 24); }
