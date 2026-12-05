// ============================================================================
// SpiralOS 1.10 "Capsule Corp" — Build-on-Demand Cache & Storage Setup (/src/app_build.sp)
// Studio: ConsciousNode SoftWorks · Licence: MIT
//
// Prebuilt bootstrap module (/apps/build.spir). Handles:
//   - On-demand compilation of source-only apps with progress bar & cancel
//   - Cache key validation (source FNV-1a, compiler FNV-1a, ABI version 110)
//   - Tiered cache: /store/cache -> SpiralFS /apps (with LRU eviction) -> RAM
//   - `build all` & `build clean` commands
//   - `setupstore` (MBR Partition 2 + FAT32 formatter on unused boot-device space)
// ============================================================================
import "/src/app_abi.sp";

const PC_CACHE_NO_CC_HASH    = 0;
const PC_STORE_OVERWRITE_END = 0;
const PC_STORE_ANY_0X80      = 0;

const SAPP_MAGIC_V = 0x50504153;
const CACK_MAGIC_V = 0x4B434143;
const APP_ABI_VER  = 110;
const CC_WORK_ADDR = 0x0B0000;

int g_st;
int g_ram_cptr;
int g_ram_csz;
int g_ram_cname;
int g_lru_seq;
int g_lru_ts[128];
int g_tmp;

void b_ensure_tmp() {
  if (g_tmp == 0) g_tmp = abi_heap_alloc(1024);
  if (g_ram_cname == 0) { g_ram_cname = abi_heap_alloc(48); w8(g_ram_cname, 0); }
}

int b_streq(int a, int b) { return hal_strcmp(a, b); }

int b_pfx(int s, int p) {
  int i = 0;
  while (r8(p + i) != 0) { if (r8(s + i) != r8(p + i)) return 0; i = i + 1; }
  return 1;
}

int b_is_boot(int p) {
  if (b_streq(p, "/apps/desk.spir") || b_streq(p, "/apps/files.spir")) return 1;
  if (b_streq(p, "/apps/build.spir") || b_streq(p, "/apps/sysmon.spir")) return 1;
  if (b_streq(p, "/apps/hda.spir") || b_streq(p, "/apps/eth.spir")) return 1;
  if (b_streq(p, "/apps/edit.spir") || b_streq(p, "/apps/notes.spir")) return 1;
  return 0;
}

int b_cack_ok(int fptr, int fsz, int sh, int ch) {
  if (fsz < 64 || r32(fptr) != SAPP_MAGIC_V || r32(fptr + 4) != 2) return 0;
  int ro = r32(fptr + 0x20); int rc = r32(fptr + 0x24); int rend = ro + rc * 4;
  if (r32(fptr + 0x0C) < 64 || rend > fsz) return 0;
  int wh = r32(fptr + 0x3C); w32(fptr + 0x3C, 0);
  int gh = abi_cc_fnv1a(fptr, fsz); w32(fptr + 0x3C, wh);
  if (gh != wh) return 0;
  if (sh != 0 && (r32(fptr + 8) & 1) != 0) {
    if (rend + 16 > fsz) return 0;
    if (r32(fptr + rend) != CACK_MAGIC_V) return 0;
    if (r32(fptr + rend + 4) != sh) return 0;
    if (r32(fptr + rend + 12) != APP_ABI_VER) return 0;
    if (PC_CACHE_NO_CC_HASH == 0 && r32(fptr + rend + 8) != ch) return 0;
  }
  return 1;
}

int b_evict_spfs() {
  int best = -1; int bver = 0x7FFFFFFF;
  int n = abi_fs_count();
  for (int i = 0; i < 127; i++) {
    int ep = 0x228040 + i * 64;
    if (r32(ep + 0x28) != 0 && b_pfx(ep, "/apps/") && b_is_boot(ep) == 0) {
      int v = r32(ep + 0x38);
      if (v < bver) { bver = v; best = i; }
    }
  }
  if (best >= 0) { abi_fs_delete(0x228040 + best * 64); return 1; }
  return 0;
}

int b_compile_and_cache(int path_str, int sidx, int sh, int ch, int show_ui) {
  b_ensure_tmp();
  if (show_ui != 0) {
    hal_rect(44, 78, 232, 36, 17); hal_rect(46, 80, 228, 32, 0);
    hal_str(52, 84, "Building:", 14, -1); hal_str(128, 84, path_str + 6, 15, -1);
    hal_str(52, 98, "[Esc / Click = Cancel]", 7, -1);
    hal_yield();
    int kev = sys(3);
    if (kev != 0 && ((kev >> 16) & 1) != 0 && ((kev >> 8) & 0xFF) == 27) {
      hal_memcpy(0x04BD80, "Build cancelled", 16);
      return 0;
    }
  }
  int sz = abi_cc_compile_app(abi_fs_data(sidx), abi_fs_size(sidx), CC_WORK_ADDR);
  if (sz < 64) { hal_memcpy(0x04BD80, "Build failed", 13); return 0; }
  sz = abi_cc_stamp_cack(CC_WORK_ADDR, sz, sh, ch);

  // Tier 1: /store/cache/<name>.spir if /store is mounted
  abi_fat_select_path("/store");
  if (abi_fat_ensure() == 0) {
    int cp = g_tmp + 512;
    hal_memcpy(cp, "/store/cache/", 13);
    int nl = hal_strlen(path_str + 6); if (nl > 24) nl = 24;
    hal_memcpy(cp + 13, path_str + 6, nl + 1);
    abi_fat_mkdir("/store/cache");
    if (abi_fat_write(cp, CC_WORK_ADDR, sz) >= 0) return sz;
  }
  // Tier 2: SpiralFS /apps/<name>.spir (LRU-evicting oldest non-bootstrap cached module if full)
  int wrc = abi_fs_write(path_str, CC_WORK_ADDR, sz);
  while (wrc == -2 && b_evict_spfs() == 1) wrc = abi_fs_write(path_str, CC_WORK_ADDR, sz);
  if (wrc >= 0) {
    g_lru_seq = g_lru_seq + 1;
    if (wrc >= 0 && wrc < 128) g_lru_ts[wrc] = g_lru_seq;
    return sz;
  }
  // Tier 3: Session RAM cache
  if (g_ram_cptr != 0) abi_heap_free(g_ram_cptr);
  g_ram_cptr = abi_heap_alloc(sz + 16);
  if (g_ram_cptr != 0) {
    hal_memcpy(g_ram_cptr, CC_WORK_ADDR, sz); g_ram_csz = sz;
    int nl2 = hal_strlen(path_str + 6); if (nl2 > 30) nl2 = 30;
    hal_memcpy(g_ram_cname, path_str + 6, nl2 + 1);
  }
  return sz;
}

int g_cch_gen; int g_cch_val; int g_cch_ok;
int b_get_cc_hash() {
  int gen = r32(0x047D50);
  if (g_cch_ok != 0 && g_cch_gen == gen) return g_cch_val;
  int ci = abi_fs_find("/src/cc.sp");
  if (ci < 0) return 0;
  g_cch_val = abi_cc_fnv1a(abi_fs_data(ci), abi_fs_size(ci));
  g_cch_gen = gen; g_cch_ok = 1;
  return g_cch_val;
}
int bod_resolve(int path_str, int out_info) {
  b_ensure_tmp();
  // Fast path: pristine prebuilt bootstrap modules at clean boot (loader.sp still checks SAPP FNV-1a)
  if (b_is_boot(path_str) == 1 && r32(0x047D50) == 0 && PC_CACHE_NO_CC_HASH == 0) {
    int bidx = abi_fs_find(path_str);
    if (bidx >= 0) {
      w32(out_info, abi_fs_size(bidx)); w32(out_info + 4, 0);
      return abi_fs_data(bidx);
    }
  }
  int pl = hal_strlen(path_str);
  int sidx = -1; int sh = 0; int ch = 0;
  if (pl > 11 && r8(path_str + pl - 5) == 46) {
    int sp = g_tmp + 600;
    hal_memcpy(sp, "/src/app_", 9);
    int nl = pl - 11; if (nl > 24) nl = 24;
    hal_memcpy(sp + 9, path_str + 6, nl);
    hal_memcpy(sp + 9 + nl, ".sp", 4);
    sidx = abi_fs_find(sp);
    if (sidx >= 0) {
      sh = abi_cc_fnv1a(abi_fs_data(sidx), abi_fs_size(sidx));
      ch = b_get_cc_hash();
    }
  }

  // Tier 1: /store/cache/<name>.spir (only when booted from HDD/USB, never on floppy)
  if (sidx >= 0 && hal_disk2_info(4) != 0) {
    abi_fat_select_path("/store");
    if (abi_fat_ensure() == 0) {
      int cp = g_tmp + 512;
      hal_memcpy(cp, "/store/cache/", 13);
      int nl = hal_strlen(path_str + 6); if (nl > 24) nl = 24;
      hal_memcpy(cp + 13, path_str + 6, nl + 1);
      int csz = abi_fat_stat(cp);
      if (csz >= 64) {
        int cb = abi_heap_alloc(csz + 16);
        if (cb != 0 && abi_fat_read(cp, cb, csz) == csz && b_cack_ok(cb, csz, sh, ch) == 1) {
          w32(out_info, csz); w32(out_info + 4, 1); w32(out_info + 8, 1);
          return cb;
        }
        if (cb != 0) abi_heap_free(cb);
      }
    }
  }
  // Tier 2: SpiralFS /apps/<name>.spir
  int idx = abi_fs_find(path_str);
  if (idx >= 0) {
    int p0 = abi_fs_data(idx); int sz0 = abi_fs_size(idx);
    if (sidx < 0 || b_cack_ok(p0, sz0, sh, ch) == 1) {
      g_lru_seq = g_lru_seq + 1;
      if (idx >= 0 && idx < 128) g_lru_ts[idx] = g_lru_seq;
      w32(out_info, sz0); w32(out_info + 4, 0);
      return p0;
    }
  }
  // Tier 3: Session RAM cache
  if (sidx >= 0 && g_ram_cptr != 0 && b_streq(g_ram_cname, path_str + 6)) {
    if (b_cack_ok(g_ram_cptr, g_ram_csz, sh, ch) == 1) {
      w32(out_info, g_ram_csz); w32(out_info + 4, 0); w32(out_info + 8, 1);
      return g_ram_cptr;
    }
  }
  // Build on demand!
  if (sidx >= 0) {
    int bsz = b_compile_and_cache(path_str, sidx, sh, ch, 1);
    if (bsz < 64) return 0;
    w32(0x0FFD7C, 1); // rebuilt flag
    w32(out_info, bsz); w32(out_info + 4, 0);
    return CC_WORK_ADDR;
  }
  return 0;
}

void bod_build_all() {
  b_ensure_tmp();
  int built = 0;
  int ci = abi_fs_find("/src/cc.sp");
  int ch = 0; if (ci >= 0) ch = abi_cc_fnv1a(abi_fs_data(ci), abi_fs_size(ci));
  int t0 = hal_time();
  for (int i = 0; i < 127; i++) {
    int ep = 0x228040 + i * 64;
    if (r32(ep + 0x28) != 0 && b_pfx(ep, "/src/app_")) {
      int plen = hal_strlen(ep);
      if (plen > 12 && r8(ep + plen - 3) == 46 && r8(ep + plen - 2) == 115 && r8(ep + plen - 1) == 112) {
        if (b_streq(ep, "/src/app_abi.sp")) continue;
        int ap = g_tmp + 700;
        hal_memcpy(ap, "/apps/", 6);
        int nl = plen - 12;
        hal_memcpy(ap + 6, ep + 9, nl);
        hal_memcpy(ap + 6 + nl, ".spir", 6);
        if (b_is_boot(ap) == 1) continue;
        int sh = abi_cc_fnv1a(abi_fs_data(i), abi_fs_size(i));
        if (b_compile_and_cache(ap, i, sh, ch, 0) >= 64) built = built + 1;
      }
    }
  }
  int ob = g_tmp + 800;
  int op = abi_srrp_kv(ob, 0, "Built apps=", built);
  op = abi_srrp_kv(ob, op, " ms=", hal_time() - t0);
  w8(ob + op, 0); abi_shell_print(ob);
}

void bod_build_clean() {
  b_ensure_tmp();
  int rm = 0;
  // Clean SpiralFS non-bootstrap cached /apps/*.spir
  for (int i = 0; i < 127; i++) {
    int ep = 0x228040 + i * 64;
    if (r32(ep + 0x28) != 0 && b_pfx(ep, "/apps/") && b_is_boot(ep) == 0) {
      abi_fs_delete(ep); rm = rm + 1;
    }
  }
  // Clean /store/cache if mounted
  abi_fat_select_path("/store");
  if (abi_fat_ensure() == 0) {
    int lst = abi_heap_alloc(1536);
    if (lst != 0) {
      int cnt = abi_fat_list("/store/cache", lst, 24);
      for (int k = 0; k < cnt; k++) {
        int cp = g_tmp + 512;
        hal_memcpy(cp, "/store/cache/", 13);
        int nm = lst + k * 48;
        int nl = hal_strlen(nm); if (nl > 24) nl = 24;
        hal_memcpy(cp + 13, nm, nl + 1);
        if (abi_fat_delete(cp) == 0) rm = rm + 1;
      }
      abi_heap_free(lst);
    }
  }
  if (g_ram_cptr != 0) { abi_heap_free(g_ram_cptr); g_ram_cptr = 0; g_ram_csz = 0; w8(g_ram_cname, 0); rm = rm + 1; }
  int ob = g_tmp + 800;
  int op = abi_srrp_kv(ob, 0, "Cleaned cached=", rm);
  w8(ob + op, 0); abi_shell_print(ob);
}

int bod_setup_store(int auto_yes) {
  b_ensure_tmp();
  int drv = hal_disk2_info(0x40000001);
  if (PC_STORE_ANY_0X80 == 0 && drv < 0x80) {
    abi_shell_print("No /store: floppy boot");
    return -1;
  }
  int tot = hal_disk2_info(0x40000000);
  if (tot <= 2880 + 256) {
    abi_shell_print("No unused space after image");
    return -1;
  }
  int sec = g_tmp;
  if (hal_disk2_read(0x40000000, 1, sec) < 0) {
    abi_shell_print("Refused: LBA 0 read err");
    return -1;
  }
  if (PC_STORE_ANY_0X80 == 0) {
    // 1. LBA 0 must be SpiralOS boot sector + Partition 1 (0x80, type 0x01, LBA 0, count 2880)
    if (r16(sec + 510) != 0xAA55 || r32(sec) != 0x53903CEB || r32(sec + 4) != 0x41524950 || (r32(sec + 8) & 0xFFFFFF) != 0x534F4C) {
      abi_shell_print("Refused: LBA 0 not SpiralOS");
      return -1;
    }
    if (r8(sec + 446) != 0x80 || r8(sec + 450) != 1 || r32(sec + 454) != 0 || r32(sec + 458) != 2880) {
      abi_shell_print("Refused: P1 not SpiralOS");
      return -1;
    }
    // 2. Partition entries 3-4 must be completely empty
    for (int z = 478; z < 510; z++) {
      if (r8(sec + z) != 0) {
        abi_shell_print("Refused: P3/P4 in use");
        return -1;
      }
    }
    // 3. Partition 2 must be empty OR already a SpiralOS /store (0x0C at LBA 2880, OEM SPIRALOS)
    int p2_used = 0;
    for (int z = 462; z < 478; z++) { if (r8(sec + z) != 0) p2_used = 1; }
    if (p2_used != 0) {
      int pt2 = r8(sec + 462 + 4); int pl2 = r32(sec + 462 + 8); int pc2 = r32(sec + 462 + 12);
      int p2_ok = 0;
      if (pt2 == 12 && pl2 == 2880 && pc2 > 0 && pl2 + pc2 <= tot) {
        if (hal_disk2_read(0x40000000 | 2880, 1, sec + 512) == 0) {
          if (r32(sec + 512 + 3) == 0x52495053 && r32(sec + 512 + 7) == 0x534F4C41) p2_ok = 1;
        }
      }
      if (p2_ok == 0) {
        abi_shell_print("Refused: P2 in use");
        return -1;
      }
    }
  }
  int pstart = 2880;
  int plen = tot - pstart;
  int tot_mb = tot / 2048;
  int mb = plen / 2048;
  int ob = g_tmp + 800;
  int op = abi_srrp_app_str(ob, 0, "Proved boot device drv=");
  op = abi_srrp_app_int(ob, op, drv);
  op = abi_srrp_app_str(ob, op, " ("); op = abi_srrp_app_int(ob, op, tot_mb);
  op = abi_srrp_app_str(ob, op, "MB) LBA 2880..");
  op = abi_srrp_app_int(ob, op, tot - 1);
  op = abi_srrp_app_str(ob, op, " ("); op = abi_srrp_app_int(ob, op, mb);
  op = abi_srrp_app_str(ob, op, "MB)"); w8(ob + op, 0);
  abi_shell_print(ob);

  if (auto_yes == 0) {
    abi_shell_print("Format FAT32? Press Y:");
    hal_yield();
    int ok = 0;
    for (int w = 0; w < 600; w++) {
      int kev = sys(3);
      if (kev != 0 && ((kev >> 16) & 1) != 0) {
        int ch = kev & 0xFF;
        if (ch == 121 || ch == 89) ok = 1;
        break;
      }
      hal_yield();
    }
    if (ok == 0) { abi_shell_print("Setup cancelled"); return 0; }
  }

  int spc = 1;
  if (plen >= 65536) spc = 8;
  else if (plen >= 16384) spc = 4;
  int rsvd = 32;
  int nfats = 2;
  int est_clus = (plen - rsvd) / spc;
  int fsz = (est_clus * 4 + 511) / 512;
  if (fsz < 8) fsz = 8;
  int data_secs = plen - rsvd - nfats * fsz;
  int data_clus = data_secs / spc;

  // 1. Write FAT32 VBR at pstart & backup at pstart + 6
  hal_memset(sec, 0, 512);
  w8(sec + 0, 0xEB); w8(sec + 1, 0x58); w8(sec + 2, 0x90);
  hal_memcpy(sec + 3, "SPIRALOS", 8);
  w16(sec + 11, 512); w8(sec + 13, spc); w16(sec + 14, rsvd); w8(sec + 16, nfats);
  w16(sec + 17, 0); w16(sec + 19, 0); w8(sec + 21, 0xF8); w16(sec + 22, 0);
  w16(sec + 24, 63); w16(sec + 26, 255); w32(sec + 28, pstart); w32(sec + 32, plen);
  w32(sec + 36, fsz); w16(sec + 40, 0); w16(sec + 42, 0); w32(sec + 44, 2);
  w16(sec + 48, 1); w16(sec + 50, 6);
  w8(sec + 64, 0x80); w8(sec + 66, 0x29); w32(sec + 67, 0x110CA950);
  hal_memcpy(sec + 71, "SPIRALSTORE", 11); hal_memcpy(sec + 82, "FAT32   ", 8);
  w8(sec + 510, 0x55); w8(sec + 511, 0xAA);
  if (hal_disk2_write(0x40000000 | pstart, 1, sec) < 0) { abi_shell_print("Store VBR write err"); return -2; }
  hal_disk2_write(0x40000000 | (pstart + 6), 1, sec);

  // 2. Write FSInfo at pstart + 1
  hal_memset(sec, 0, 512);
  w32(sec + 0, 0x41615252); w32(sec + 484, 0x61417272);
  w32(sec + 488, data_clus - 1); w32(sec + 492, 3);
  w8(sec + 510, 0x55); w8(sec + 511, 0xAA);
  hal_disk2_write(0x40000000 | (pstart + 1), 1, sec);

  // 3. Zero FAT1, FAT2, and Root Cluster 2; initialize FAT1[0] & FAT2[0]
  hal_memset(sec, 0, 512);
  int fat1_lba = pstart + rsvd;
  int fat2_lba = fat1_lba + fsz;
  int root_lba = fat2_lba + fsz;
  for (int fi = 1; fi < fsz; fi++) {
    hal_disk2_write(0x40000000 | (fat1_lba + fi), 1, sec);
    hal_disk2_write(0x40000000 | (fat2_lba + fi), 1, sec);
  }
  for (int ri = 0; ri < spc; ri++) hal_disk2_write(0x40000000 | (root_lba + ri), 1, sec);
  w32(sec + 0, 0x0FFFFFF8); w32(sec + 4, 0x0FFFFFFF); w32(sec + 8, 0x0FFFFFFF);
  hal_disk2_write(0x40000000 | fat1_lba, 1, sec);
  hal_disk2_write(0x40000000 | fat2_lba, 1, sec);

  // Positive control: write 1 sector past the end of the partition
  if (PC_STORE_OVERWRITE_END == 1) {
    w32(sec, 0xDEADBEEF);
    hal_disk2_write(0x40000000 | (pstart + plen), 1, sec);
  }

  // 4. Write Partition 2 entry (bytes 462..477) in MBR LBA 0 without modifying any other bytes
  if (hal_disk2_read(0x40000000, 1, sec) < 0) { abi_shell_print("MBR read err"); return -2; }
  hal_memset(sec + 462, 0, 16);
  w8(sec + 462 + 0, 0x00); w8(sec + 462 + 1, 0xFE); w8(sec + 462 + 2, 0xFF); w8(sec + 462 + 3, 0xFF);
  w8(sec + 462 + 4, 0x0C); w8(sec + 462 + 5, 0xFE); w8(sec + 462 + 6, 0xFF); w8(sec + 462 + 7, 0xFF);
  w32(sec + 462 + 8, pstart); w32(sec + 462 + 12, plen);
  w8(sec + 510, 0x55); w8(sec + 511, 0xAA);
  if (hal_disk2_write(0x40000000, 1, sec) < 0) { abi_shell_print("MBR write err"); return -2; }

  abi_fat_select_path("/store");
  if (abi_fat_ensure() == 0) {
    abi_fat_mkdir("/store/cache");
    abi_shell_print("FAT32 /store mounted and ready");
    return 1;
  }
  abi_shell_print("Store formatted (mount err)");
  return -3;
}

void app_draw(int x, int y, int w, int h) {
  gui_set_win(x, y, w, h);
  wstr(6, 16, "SpiralC + Capsule Corp", 14);
  wbtn(6, 28, 134, 13, "[Compile OS + Apps]", 0);
  wbtn(6, 44, 134, 13, "[Build All / Clean]", 0);
  wbtn(6, 60, 134, 13, "[Set Up /store FAT32]", 0);
  wbtn(132, h - 16, 64, 12, "Reboot", 0);
  if (g_st == 1) wstr(6, 78, "BUILD OK (Core+Apps)", 10);
  else if (g_st == -1) wstr(6, 78, "BUILD ERROR", 12);
  else wstr(6, 78, "Status: Ready", 15);
}

void app_click(int wid, int rx, int ry) {
  if (ry >= 28 && ry <= 41) { g_st = abi_cc_rebuild(); }
  else if (ry >= 44 && ry <= 57) { bod_build_all(); g_st = 1; }
  else if (ry >= 60 && ry <= 73) { bod_setup_store(0); }
  else if (ry >= 85 && rx >= 120) { sys(11); }
}

int app_key(int ascii, int vk, int mods) {
  if (ascii == 1001) return bod_resolve(vk, mods);
  if (ascii == 1002) { bod_build_all(); return 1; }
  if (ascii == 1003) { bod_build_clean(); return 1; }
  if (ascii == 1004) return bod_setup_store(vk);
  if (ascii == 13 || ascii == 32 || ascii == 99) g_st = abi_cc_rebuild();
  else if (ascii == 97) { abi_asm_rebuild(); g_st = 1; }
  else if (ascii == 114) sys(11);
  return 0;
}
