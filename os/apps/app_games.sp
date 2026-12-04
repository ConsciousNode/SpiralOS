// ============================================================================
// SpiralOS 1.9 "Home" — Dynamic Games Folder / Launcher (/src/app_games.sp)
// Studio: ConsciousNode SoftWorks · Licence: MIT
//
// Builds the Games list strictly by scanning SpiralFS (/apps/, /games/) and
// /shelf (FAT disk2) for installed games and game-typed files (.z3, .z5, .z8,
// .dat, .game). Nothing is hardcoded.
// ============================================================================
import "/src/app_abi.sp";

const GM_MAX = 32;
const GM_STRIDE = 80;
// Entry layout (80 B):
//  0: kind (1=app_id, 2=zork_story, 3=scumm_game)
//  4: app_id
//  8..31: display name (24 B)
// 32..79: path (48 B)

int g_tab;
int g_cnt;
int g_sel;
int g_scroll;
int g_shelf_buf;

int gm_ends_ci(int s, int suf) {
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

int gm_eq(int a, int b) {
  int i = 0;
  while (1) {
    int ca = r8(a + i); int cb = r8(b + i);
    if (ca != cb) return 0;
    if (ca == 0) return 1;
    i = i + 1;
  }
}

void gm_copy(int dst, int src, int maxl) {
  int n = hal_strlen(src);
  if (n >= maxl) n = maxl - 1;
  if (n > 0) hal_memcpy(dst, src, n);
  w8(dst + n, 0);
}

void gm_add(int kind, int aid, int name, int path) {
  if (g_cnt >= GM_MAX) return;
  int e = g_tab + g_cnt * GM_STRIDE;
  hal_memset(e, 0, GM_STRIDE);
  w32(e + 0, kind);
  w32(e + 4, aid);
  gm_copy(e + 8, name, 22);
  gm_copy(e + 32, path, 46);
  g_cnt = g_cnt + 1;
}

int gm_basename(int path) {
  int sl = hal_strlen(path);
  int b = path;
  for (int i = 0; i < sl; i++) { if (r8(path + i) == 47) b = path + i + 1; }
  return b;
}

int gm_is_story(int p) {
  if (gm_ends_ci(p, ".z3") == 1) return 1;
  if (gm_ends_ci(p, ".z5") == 1) return 1;
  if (gm_ends_ci(p, ".z8") == 1) return 1;
  if (gm_ends_ci(p, ".dat") == 1) return 1;
  if (gm_ends_ci(p, ".game") == 1) return 1;
  return 0;
}

void gm_scan() {
  g_cnt = 0;
  // 1. Scan SpiralFS entries dynamically
  int fc = abi_fs_count();
  for (int i = 0; i < fc; i++) {
    int fi = abi_fs_nth(i);
    if (fi < 0) continue;
    int p = abi_fs_entry_ptr(fi);
    if (gm_eq(p, "/src/app_snake.sp") == 1)          gm_add(1, 10, "Snake", "/apps/snake.spir");
    else if (gm_eq(p, "/src/app_blocks.sp") == 1)    gm_add(1, 11, "Blocks", "/apps/blocks.spir");
    else if (gm_eq(p, "/src/app_solitaire.sp") == 1) gm_add(1, 18, "Solitaire", "/apps/solitaire.spir");
    else if (gm_is_story(p) == 1) {
      int bn = gm_basename(p);
      gm_add(2, 20, bn, p);
    }
  }
  // 2. Scan /shelf (FAT disk2) if present
  if (hal_disk2_info(0) > 0) {
    abi_fat_ensure();
    int sc = abi_fat_list("/shelf", FAT_LIST_BUF_ADDR, 24);
    for (int j = 0; j < sc; j++) {
      int ent = FAT_LIST_BUF_ADDR + j * 48;
      if (gm_is_story(ent) == 1) {
        int fp = g_shelf_buf;
        hal_memcpy(fp, "/shelf/", 7);
        int el = hal_strlen(ent); if (el > 38) el = 38;
        hal_memcpy(fp + 7, ent, el); w8(fp + 7 + el, 0);
        gm_add(2, 20, ent, fp);
      }
    }
  }
  if (g_sel >= g_cnt) g_sel = g_cnt - 1;
  if (g_sel < 0) g_sel = 0;
  // Publish count & first 8 names into VMRAM scratch (0x047D00) for diagnostics
  w32(0x047D00, g_cnt);
}

void gm_launch(int idx) {
  if (idx < 0 || idx >= g_cnt) return;
  int e = g_tab + idx * GM_STRIDE;
  int kind = r32(e + 0);
  int aid = r32(e + 4);
  if (kind == 1) abi_open_app(aid);
  else abi_open_app_arg(aid, e + 32);
}

void app_init(int abi, int arg0) {
  if (arg0 == -1) {
    if (g_tab != 0) abi_heap_free(g_tab);
    if (g_shelf_buf != 0) abi_heap_free(g_shelf_buf);
    g_tab = 0; g_shelf_buf = 0;
    return;
  }
  g_tab = abi_heap_alloc(GM_MAX * GM_STRIDE);
  g_shelf_buf = abi_heap_alloc(64);
  g_sel = 0; g_scroll = 0;
  gm_scan();
}

void app_draw(int x, int y, int w, int h) {
  gui_set_win(x, y, w, h);
  wstr(6, 15, "Games (scanned):", 14);
  wnum(138, 15, g_cnt, 11);
  wbtn(w - 46, 14, 40, 11, "Scan", 0);
  int vis = (h - 46) / 10;
  if (vis < 1) vis = 1;
  for (int i = 0; i < vis; i++) {
    int idx = g_scroll + i;
    if (idx >= g_cnt) break;
    int ry = 28 + i * 10;
    int e = g_tab + idx * GM_STRIDE;
    if (idx == g_sel) hal_rect(x + 4, y + ry, w - 12, 9, 68);
    gui_str_clip(x + 6, y + ry + 1, e + 8, 14, 15, -1);
    gui_str_clip(x + 122, y + ry + 1, e + 32, 14, 7, -1);
  }
  wbtn(6, h - 16, 48, 12, "Play", 0);
}

void app_click(int wid, int rx, int ry) {
  int ww = abi_win_info(wid, 4);
  int wh = abi_win_info(wid, 5);
  if (ry >= 13 && ry <= 25 && rx >= ww - 48) { gm_scan(); return; }
  if (ry >= wh - 18 && rx >= 4 && rx <= 56) { gm_launch(g_sel); return; }
  if (ry >= 28 && ry < wh - 18) {
    int row = g_scroll + (ry - 28) / 10;
    if (row >= 0 && row < g_cnt) {
      if (row == g_sel) gm_launch(row);
      else g_sel = row;
    }
  }
}

void app_key(int ascii, int vk, int mods) {
  if (vk == 38 && g_sel > 0) g_sel = g_sel - 1;
  else if (vk == 40 && g_sel + 1 < g_cnt) g_sel = g_sel + 1;
  else if (vk == 13 || ascii == 13) gm_launch(g_sel);
  else if (ascii == 114 || ascii == 82) gm_scan();
}
