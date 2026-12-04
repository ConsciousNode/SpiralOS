// ============================================================================
// SpiralOS 1.9 "Home" — Theme & Wallpaper App (/src/app_theme.sp)
// Studio: ConsciousNode SoftWorks · Licence: MIT
// ============================================================================
import "/src/app_abi.sp";

int g_sel;
int g_wp_mode; // 0=None, 1=Tile, 2=Centre, 3=Stretch
int g_wp_idx;
int g_wp_cnt;
int g_wp_list; // 16 * 48 = 768 B

int th_ends_ci(int s, int suf) {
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

void th_add_wp(int p) {
  if (g_wp_cnt >= 16) return;
  int dst = g_wp_list + g_wp_cnt * 48;
  int n = hal_strlen(p); if (n > 46) n = 46;
  hal_memcpy(dst, p, n); w8(dst + n, 0);
  g_wp_cnt = g_wp_cnt + 1;
}

void th_scan_wp() {
  g_wp_cnt = 0;
  int fc = abi_fs_count();
  for (int i = 0; i < fc; i++) {
    int fi = abi_fs_nth(i);
    if (fi < 0) continue;
    int p = abi_fs_entry_ptr(fi);
    if (th_ends_ci(p, ".pic") == 1 || th_ends_ci(p, ".bmp") == 1) th_add_wp(p);
  }
  if (hal_disk2_info(0) > 0) {
    abi_fat_ensure();
    int sc = abi_fat_list("/shelf", FAT_LIST_BUF_ADDR, 16);
    for (int j = 0; j < sc; j++) {
      int ent = FAT_LIST_BUF_ADDR + j * 48;
      if (th_ends_ci(ent, ".pic") == 1 || th_ends_ci(ent, ".bmp") == 1) {
        int dst = g_wp_list + g_wp_cnt * 48;
        if (g_wp_cnt < 16) {
          hal_memcpy(dst, "/shelf/", 7);
          int el = hal_strlen(ent); if (el > 38) el = 38;
          hal_memcpy(dst + 7, ent, el); w8(dst + 7 + el, 0);
          g_wp_cnt = g_wp_cnt + 1;
        }
      }
    }
  }
  if (g_wp_idx >= g_wp_cnt) g_wp_idx = 0;
}

void app_init(int abi, int arg0) {
  if (arg0 == -1) {
    if (g_wp_list != 0) abi_heap_free(g_wp_list);
    g_wp_list = 0;
    return;
  }
  g_wp_list = abi_heap_alloc(16 * 48);
  g_wp_mode = 1;
  g_wp_idx = 0;
  th_scan_wp();
}

void app_draw(int x, int y, int w, int h) {
  gui_set_win(x, y, w, h);
  wstr(6, 15, "Theme:", 15);
  wbtn(6, 26, 70, 12, "1:Aether", g_sel == 0);
  wbtn(80, 26, 70, 12, "2:Amber", g_sel == 1);
  wbtn(6, 40, 70, 12, "3:Oberon", g_sel == 2);
  wbtn(80, 40, 70, 12, "4:Jade", g_sel == 3);

  wstr(6, 56, "Wallpaper (.pic/.bmp):", 14);
  if (g_wp_cnt > 0) {
    gui_str_clip(x + 6, y + 66, g_wp_list + g_wp_idx * 48, 18, 11, -1);
  } else {
    wstr(6, 66, "(none)", 7);
  }
  wbtn(6, 76, 36, 11, "Prev", 0);
  wbtn(44, 76, 36, 11, "Next", 0);
  wbtn(84, 76, 34, 11, "Off", g_wp_mode == 0);
  wbtn(6, 89, 44, 11, "Tile", g_wp_mode == 1);
  wbtn(52, 89, 52, 11, "Centre", g_wp_mode == 2);
  wbtn(106, 89, 52, 11, "Stretc", g_wp_mode == 3);
  int err = abi_desk_call(13, 0, 0);
  if (err != 0 && r8(err) != 0) {
    gui_str_clip(x + 6, y + 102, err, 20, 12, -1);
  }
}

void app_click(int wid, int rx, int ry) {
  if (ry >= 25 && ry < 39) {
    if (rx < 78) { g_sel = 0; abi_theme_select(0); }
    else { g_sel = 1; abi_theme_select(1); }
  } else if (ry >= 39 && ry < 53) {
    if (rx < 78) { g_sel = 2; abi_theme_select(2); }
    else { g_sel = 3; abi_theme_select(3); }
  } else if (ry >= 75 && ry < 88) {
    if (rx >= 6 && rx < 42 && g_wp_cnt > 0) g_wp_idx = (g_wp_idx + g_wp_cnt - 1) % g_wp_cnt;
    else if (rx >= 44 && rx < 80 && g_wp_cnt > 0) g_wp_idx = (g_wp_idx + 1) % g_wp_cnt;
    else if (rx >= 84 && rx < 118) { g_wp_mode = 0; abi_desk_call(9, 0, 0); }
  } else if (ry >= 88 && ry < 102 && g_wp_cnt > 0) {
    int p = g_wp_list + g_wp_idx * 48;
    if (rx >= 6 && rx < 50) { g_wp_mode = 1; abi_desk_call(9, p, 1); }
    else if (rx >= 52 && rx < 104) { g_wp_mode = 2; abi_desk_call(9, p, 2); }
    else if (rx >= 106 && rx < 160) { g_wp_mode = 3; abi_desk_call(9, p, 3); }
  }
}

void app_key(int ascii, int vk, int mods) {
  if (vk == 38 || vk == 37) { g_sel = (g_sel + 3) & 3; abi_theme_select(g_sel); }
  else if (vk == 40 || vk == 39) { g_sel = (g_sel + 1) & 3; abi_theme_select(g_sel); }
  else if (ascii >= 49 && ascii <= 52) { g_sel = ascii - 49; abi_theme_select(g_sel); }
}
