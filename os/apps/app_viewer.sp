// ============================================================================
// SpiralOS 1.9 "Home" — Image Viewer (.pic & .bmp) (/src/app_viewer.sp)
// Studio: ConsciousNode SoftWorks · Licence: MIT
// ============================================================================
import "/src/app_abi.sp";

int g_idx;
int g_custom_path;
int g_dec_buf;
int g_err_msg;

int vw_ends_ci(int s, int suf) {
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

void vw_load_custom(int path) {
  if (g_dec_buf != 0) { abi_heap_free(g_dec_buf); g_dec_buf = 0; }
  w8(g_err_msg, 0);
  int pl = hal_strlen(path); if (pl > 60) pl = 60;
  hal_memcpy(g_custom_path, path, pl); w8(g_custom_path + pl, 0);
  g_idx = 3;
  int raw = 0; int rsz = 0;
  if (r8(path) == 47 && r8(path + 1) == 115 && r8(path + 2) == 104 && r8(path + 3) == 101 && r8(path + 4) == 108 && r8(path + 5) == 102 && r8(path + 6) == 47) {
    rsz = abi_fat_stat(path);
    if (rsz > 0 && rsz <= 262144) {
      raw = abi_heap_alloc(rsz + 4);
      if (raw != 0) rsz = abi_fat_read(path, raw, rsz);
    }
  } else {
    int fi = abi_fs_find(path);
    if (fi >= 0) {
      rsz = abi_fs_size(fi);
      raw = abi_heap_alloc(rsz + 4);
      if (raw != 0) hal_memcpy(raw, abi_fs_data(fi), rsz);
    }
  }
  if (raw == 0 || rsz <= 0) {
    hal_memcpy(g_err_msg, "Cannot load image", 18);
    return;
  }
  if (vw_ends_ci(path, ".bmp") == 1) {
    g_dec_buf = abi_desk_call(10, raw, rsz);
    if (g_dec_buf == 0) hal_memcpy(g_err_msg, "Invalid BMP", 12);
  } else {
    if (rsz >= 96 * 56) {
      g_dec_buf = abi_heap_alloc(8 + 96 * 56);
      if (g_dec_buf != 0) {
        w32(g_dec_buf, 96); w32(g_dec_buf + 4, 56);
        hal_memcpy(g_dec_buf + 8, raw, 96 * 56);
      }
    } else {
      hal_memcpy(g_err_msg, "Truncated .pic", 15);
    }
  }
  abi_heap_free(raw);
}

void app_init(int abi, int arg0) {
  if (arg0 == -1) {
    if (g_dec_buf != 0) abi_heap_free(g_dec_buf);
    if (g_custom_path != 0) abi_heap_free(g_custom_path);
    if (g_err_msg != 0) abi_heap_free(g_err_msg);
    g_dec_buf = 0; g_custom_path = 0; g_err_msg = 0;
    return;
  }
  g_custom_path = abi_heap_alloc(64);
  g_err_msg = abi_heap_alloc(32);
  w8(g_custom_path, 0); w8(g_err_msg, 0);
  g_idx = 0; g_dec_buf = 0;
  if (r8(APP_LAUNCH_PATH_BUF) != 0) {
    vw_load_custom(APP_LAUNCH_PATH_BUF);
    w8(APP_LAUNCH_PATH_BUF, 0);
  }
}

void app_draw(int x, int y, int w, int h) {
  gui_set_win(x, y, w, h);
  wbtn(6, 15, 44, 11, "Spiral", g_idx == 0);
  wbtn(52, 15, 44, 11, "Prism", g_idx == 1);
  wbtn(98, 15, 40, 11, "User", g_idx == 2);
  if (g_idx == 3) {
    if (g_dec_buf != 0) {
      int iw = r32(g_dec_buf); int ih = r32(g_dec_buf + 4);
      gui_blit_clipped(x + 8, y + 30, iw, ih, w - 12, h - 34, g_dec_buf + 8);
    } else {
      wstr(8, 36, g_err_msg, 12);
    }
    return;
  }
  int path = "/art/spiral.pic";
  if (g_idx == 1) path = "/art/prism.pic";
  if (g_idx == 2) path = "/art/user.pic";
  int idx = abi_fs_find(path);
  if (idx >= 0) gui_blit_clipped(x + 8, y + 30, 96, 56, w - 12, h - 34, abi_fs_data(idx));
  else wstr(8, 36, "No /art/user.pic yet", 12);
}

void app_click(int wid, int rx, int ry) {
  if (ry >= 15 && ry <= 26) {
    if (rx >= 6 && rx < 50) g_idx = 0;
    else if (rx >= 52 && rx < 96) g_idx = 1;
    else if (rx >= 98 && rx < 138) g_idx = 2;
  }
}

void app_key(int ascii, int vk, int mods) {
  if (vk == 37) g_idx = (g_idx + 2) % 3;
  else if (vk == 39 || ascii == 32) g_idx = (g_idx + 1) % 3;
}
