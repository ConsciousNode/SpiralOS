import "/src/app_abi.sp";
// SpiralOS 1.8 — Clean-Room SCUMM v5 Engine + YM3812 OPL2 FM Synth (/src/app_scumm.sp)
// Studio: ConsciousNode SoftWorks · Licence: MIT
// Clean-room from public SCUMM v5 IFF/bytecode specs & Yamaha YM3812 manual.

const PC_SCUMM_BAD_XOR  = 0;
const PC_SCUMM_NO_BREAK = 0;
const PC_OPL2_NO_FM     = 0;
const PC_SCUMM_BAD_SAVE = 0;

// Runtime state pointers (heap-allocated on app_init)
int g_idx_buf; int g_idx_len;
int g_dat_buf; int g_dat_len;
int g_fb;      // 320*144 room framebuffer (46,080 B)
int g_vars;    // 800 * 4 B SCUMM global variables
int g_bvars;   // 256 B SCUMM bit variables (2048 bits)
int g_ostate;  // 128 B object states
int g_oowner;  // 128 B object owners
int g_act_r;   // 16*4 actor room
int g_act_x;   // 16*4 actor x
int g_act_y;   // 16*4 actor y
int g_rm_off;  // 64*4 LFLF file offsets by roomId
int g_scr_rm;  // 64 B script room dir
int g_scr_off; // 64*4 script rel offset dir
int g_snd_rm;  // 32 B sound room dir
int g_snd_off; // 32*4 sound rel offset dir
// Active room objects (up to 16): stride 40 B [id,x,y,w,h,wx,wy,voff,vend,namePtr]
int g_objs; int g_obj_cnt;
// Verbs (up to 8): stride 24 B [on,x,y,name(12B)]
int g_verbs; int g_sel_verb;
// Concurrent script threads (up to 12): stride 20 B [alive,id,base,len,pc/delay]
int g_thr;
int g_cur_rm; int g_rm_w; int g_rm_h;
int g_msg_buf; int g_dir_buf; int g_tmp_path;
int g_sc_ok; int g_sc_ticks;
// YM3812 OPL2 state: 18 ops (stride 40B) + 9 chans (stride 20B) + 65-entry quarter sine + PCM buf
int g_op_tab; int g_ch_tab; int g_qsin; int g_pcm_buf; int g_snd_cnt;

int rd16le(int p) { return r8(p) | (r8(p + 1) << 8); }
int rds16le(int p) { int v = r8(p) | (r8(p + 1) << 8); if (v >= 32768) v = v - 65536; return v; }
int rd32le(int p) { return r8(p) | (r8(p + 1) << 8) | (r8(p + 2) << 16) | (r8(p + 3) << 24); }
int rd32be(int p) { return (r8(p) << 24) | (r8(p + 1) << 16) | (r8(p + 2) << 8) | r8(p + 3); }
int tag_eq(int p, int a, int b, int c, int d) { return r8(p) == a && r8(p + 1) == b && r8(p + 2) == c && r8(p + 3) == d; }

int sc_is_shelf(int p) {
  return r8(p) == 47 && r8(p + 1) == 115 && r8(p + 2) == 104 && r8(p + 3) == 101 && r8(p + 4) == 108 && r8(p + 5) == 102;
}

int sc_read_file(int path, int dst, int max_b) {
  if (sc_is_shelf(path) != 0) { abi_fat_ensure(); return abi_fat_read(path, dst, max_b); }
  int fi = abi_fs_find(path);
  if (fi < 0) return -1;
  int sz = abi_fs_size(fi); if (sz > max_b) sz = max_b;
  hal_memcpy(dst, abi_fs_data(fi), sz);
  return sz;
}

int sc_write_file(int path, int src, int len) {
  if (sc_is_shelf(path) != 0) { abi_fat_ensure(); return abi_fat_write(path, src, len); }
  return abi_fs_write(path, src, len);
}

void sc_mk_path(int suffix) {
  int d = g_dir_buf; int o = g_tmp_path; int i = 0;
  while (r8(d + i) != 0 && i < 48) { w8(o + i, r8(d + i)); i = i + 1; }
  if (i > 0 && r8(o + i - 1) != 47) { w8(o + i, 47); i = i + 1; }
  int j = 0;
  while (r8(suffix + j) != 0 && i < 62) { w8(o + i, r8(suffix + j)); i = i + 1; j = j + 1; }
  w8(o + i, 0);
}

// ============================================================================
// YM3812 (OPL2) FM Synthesizer — 9 channels, 18 operators, 22,050 Hz PCM
// ============================================================================
void opl_init() {
  hal_memset(g_op_tab, 0, 18 * 40);
  hal_memset(g_ch_tab, 0, 9 * 20);
  for (int i = 0; i < 18; i++) { w32(g_op_tab + i * 40 + 12, 1); w32(g_op_tab + i * 40 + 20, 15); w32(g_op_tab + i * 40 + 32, 15); }
  int ex = "00000101020103010401050106010700079908970995109211891285138014741567166017511842193120192106219122762359244025202598267527512824289629673035310231663229329033493406346135133564361236593703374537843822385738893920394839733996401740364052406540764085409140954096";
  for (int k = 0; k < 65; k++) {
    int p = ex + k * 4;
    int v = (r8(p) - 48) * 1000 + (r8(p + 1) - 48) * 100 + (r8(p + 2) - 48) * 10 + (r8(p + 3) - 48);
    w32(g_qsin + k * 4, v);
  }
  w32(g_qsin + 64 * 4, 4096);
}

int opl_sin(int idx) {
  int i = idx & 255;
  if (i <= 64) return r32(g_qsin + i * 4);
  if (i < 128) return r32(g_qsin + (128 - i) * 4);
  if (i <= 192) return -r32(g_qsin + (i - 128) * 4);
  return -r32(g_qsin + (256 - i) * 4);
}

int opl_wave(int wf, int idx) {
  int i = idx & 255;
  if (wf == 0) return opl_sin(i);
  if (wf == 1) { if (i < 128) return opl_sin(i); return 0; }
  if (wf == 2) { int s = opl_sin(i); if (s < 0) s = -s; return s; }
  if ((i & 127) < 64) return opl_sin(i & 63);
  return 0;
}

int opl_slot_to_op(int off) {
  int g = off / 8; int r = off % 8;
  if (g > 2 || r > 5) return -1;
  int c = g * 3 + (r % 3);
  if (r < 3) return c * 2;
  return c * 2 + 1;
}

void opl_write_reg(int reg, int val) {
  reg = reg & 255; val = val & 255;
  if (reg >= 0x20 && reg <= 0x35) {
    int oi = opl_slot_to_op(reg - 0x20);
    if (oi >= 0) { int b = g_op_tab + oi * 40; w32(b + 36, (r32(b + 36) & (~1)) | ((val >>> 5) & 1)); w32(b + 12, val & 15); }
  } else if (reg >= 0x40 && reg <= 0x55) {
    int oi = opl_slot_to_op(reg - 0x40);
    if (oi >= 0) w32(g_op_tab + oi * 40 + 16, val & 63);
  } else if (reg >= 0x60 && reg <= 0x75) {
    int oi = opl_slot_to_op(reg - 0x60);
    if (oi >= 0) { int b = g_op_tab + oi * 40; w32(b + 20, (val >>> 4) & 15); w32(b + 24, val & 15); }
  } else if (reg >= 0x80 && reg <= 0x95) {
    int oi = opl_slot_to_op(reg - 0x80);
    if (oi >= 0) { int b = g_op_tab + oi * 40; w32(b + 28, (val >>> 4) & 15); w32(b + 32, val & 15); }
  } else if (reg >= 0xE0 && reg <= 0xF5) {
    int oi = opl_slot_to_op(reg - 0xE0);
    if (oi >= 0) w32(g_op_tab + oi * 40 + 8, (r32(g_op_tab + oi * 40 + 8) & 15) | ((val & 3) << 8));
  } else if (reg >= 0xA0 && reg <= 0xA8) {
    int cb = g_ch_tab + (reg - 0xA0) * 20;
    w32(cb, (r32(cb) & 0x300) | val);
  } else if (reg >= 0xB0 && reg <= 0xB8) {
    int c = reg - 0xB0; int cb = g_ch_tab + c * 20;
    w32(cb, (r32(cb) & 255) | ((val & 3) << 8));
    w32(cb + 4, (val >>> 2) & 7);
    int nk = (val >>> 5) & 1; int ok = r32(cb + 8);
    if (nk != 0 && ok == 0) {
      for (int k = 0; k < 2; k++) { int ob = g_op_tab + (c * 2 + k) * 40; w32(ob, 0); w32(ob + 8, (r32(ob + 8) & 0x300) | 1); }
    } else if (nk == 0 && ok != 0) {
      for (int k = 0; k < 2; k++) { int ob = g_op_tab + (c * 2 + k) * 40; if ((r32(ob + 8) & 15) != 0) w32(ob + 8, (r32(ob + 8) & 0x300) | 4); }
    }
    w32(cb + 8, nk);
  } else if (reg >= 0xC0 && reg <= 0xC8) {
    int cb = g_ch_tab + (reg - 0xC0) * 20;
    w32(cb + 12, (val >>> 1) & 7); w32(cb + 16, val & 1);
  }
}

int opl_step_env(int ob) {
  int st = r32(ob + 8) & 15; int wf = r32(ob + 8) & 0x300;
  if (st == 0) return 0;
  int env = r32(ob + 4);
  int sl = 4096 - r32(ob + 28) * 256; if (sl < 0) sl = 0;
  if (st == 1) {
    int ar = r32(ob + 20); int sh = ((ar + 1) / 2) + 2; if (sh > 12) sh = 12;
    if (ar > 0) env = env + (1 << sh);
    if (env >= 4096) { env = 4096; st = 2; }
  } else if (st == 2) {
    int dr = r32(ob + 24); int sh = (dr + 1) / 2; if (sh > 10) sh = 10;
    if (dr > 0) env = env - (1 << sh);
    if (env <= sl) { env = sl; if ((r32(ob + 36) & 1) != 0) st = 3; else st = 4; }
  } else if (st == 4) {
    int rr = r32(ob + 32); int sh = (rr + 1) / 2; if (sh > 10) sh = 10;
    int dec = 1; if (rr > 0) dec = 1 << sh;
    env = env - dec;
    if (env <= 0) { env = 0; st = 0; }
  }
  w32(ob + 4, env); w32(ob + 8, wf | st);
  return env;
}

int opl_mult2x(int m) {
  if (m == 0) return 1;
  if (m <= 10) return m * 2;
  if (m == 11) return 20;
  if (m <= 13) return 24;
  return 30;
}

void opl_render(int nframes) {
  if (nframes <= 0) return;
  int rem = nframes;
  while (rem > 0) {
    int chnk = rem; if (chnk > 256) chnk = 256;
    for (int f = 0; f < chnk; f++) {
      int acc = 0;
      for (int c = 0; c < 9; c++) {
        int cb = g_ch_tab + c * 20;
        int mb = g_op_tab + (c * 2) * 40; int kb = mb + 40;
        if ((r32(mb + 8) & 15) == 0 && (r32(kb + 8) & 15) == 0) continue;
        int bs = (r32(cb) << r32(cb + 4)) * 37;
        int ms = (bs * opl_mult2x(r32(mb + 12))) >>> 5;
        int ks = (bs * opl_mult2x(r32(kb + 12))) >>> 5;
        int me = opl_step_env(mb); int ke = opl_step_env(kb);
        int fb = r32(cb + 12); int fbm = 0;
        int prev = r32(mb + 36) >> 8; // packed prevOut in upper 24 bits? No, store in g_ch_tab? Wait: use separate slot?
        // Cleanly store prevOut at cb+16? No, cb+16 is cnt! Keep prevOut in unused upper bits? No, use 0..17 int array? We have g_op_tab stride 40, let's check: 0=ph,4=env,8=wf|st,12=mult,16=tl,20=ar,24=dr,28=sl,32=rr,36=egt|prev!
        // Pack egt in bit 0 of ob+36 and prevOut in (ob+36 >> 1):
        if (fb > 0 && PC_OPL2_NO_FM == 0) fbm = (r32(mb + 36) >> 1) >> (9 - fb);
        int mr = opl_wave((r32(mb + 8) >>> 8) & 3, ((r32(mb) >>> 16) + fbm) & 255);
        int mo = (((mr * me) >> 12) * (63 - r32(mb + 16))) >> 6;
        w32(mb + 36, (r32(mb + 36) & 1) | (mo << 1));
        int co = 0;
        if (r32(cb + 16) == 0) {
          int md = mo >> 5; if (PC_OPL2_NO_FM == 1) md = 0;
          int kr = opl_wave((r32(kb + 8) >>> 8) & 3, ((r32(kb) >>> 16) + md) & 255);
          co = (((kr * ke) >> 12) * (63 - r32(kb + 16))) >> 6;
        } else {
          int kr = opl_wave((r32(kb + 8) >>> 8) & 3, (r32(kb) >>> 16) & 255);
          co = (mo + ((((kr * ke) >> 12) * (63 - r32(kb + 16))) >> 6)) >> 1;
        }
        w32(mb, (r32(mb) + ms) & 0xFFFFFF);
        w32(kb, (r32(kb) + ks) & 0xFFFFFF);
        acc = acc + co;
      }
      int s = acc * 2;
      if (s > 32767) s = 32767;
      if (s < -32768) s = -32768;
      int po = g_pcm_buf + f * 4;
      w8(po, s & 255); w8(po + 1, (s >>> 8) & 255);
      w8(po + 2, s & 255); w8(po + 3, (s >>> 8) & 255);
    }
    if (hal_audio_info(0) != 0) hal_audio_write(g_pcm_buf, chnk);
    rem = rem - chnk;
  }
}

void sc_play_sound(int sid) {
  g_snd_cnt = g_snd_cnt + 1;
  if (sid < 0 || sid >= 32) return;
  int rm = r8(g_snd_rm + sid); if (rm == 0) return;
  int loff = r32(g_rm_off + rm * 4);
  int pos = loff + r32(g_snd_off + sid * 4);
  if (pos + 8 > g_dat_len || tag_eq(g_dat_buf + pos, 83, 79, 85, 78) == 0) return; // "SOUN"
  int sz = rd32be(g_dat_buf + pos + 4); int p = pos + 8; int end = pos + sz;
  while (p + 8 <= end) {
    int ssz = rd32be(g_dat_buf + p + 4); if (ssz < 8) break;
    if (tag_eq(g_dat_buf + p, 65, 68, 76, 32) != 0) { // "ADL "
      int cnt = rd16le(g_dat_buf + p + 8); int ep = g_dat_buf + p + 10;
      for (int i = 0; i < cnt; i++) {
        int dly = rd16le(ep); int reg = r8(ep + 2); int val = r8(ep + 3); ep = ep + 4;
        if (dly > 0) opl_render(dly * 128);
        opl_write_reg(reg, val);
      }
      opl_render(256);
    }
    p = p + ssz;
  }
}

// ============================================================================
// SCUMM v5 Container Loader, SMAP Decoder & Multi-Thread Script VM
// ============================================================================
int sc_get_var(int id) {
  if ((id & 0x8000) != 0) { int bi = id & 2047; return (r8(g_bvars + (bi >>> 3)) >>> (bi & 7)) & 1; }
  int vi = id & 0x3FFF; if (vi >= 800) return 0;
  return r32(g_vars + vi * 4);
}
void sc_set_var(int id, int val) {
  if ((id & 0x8000) != 0) {
    int bi = id & 2047; int cur = r8(g_bvars + (bi >>> 3));
    if (val != 0) cur = cur | (1 << (bi & 7)); else cur = cur & (~(1 << (bi & 7)));
    w8(g_bvars + (bi >>> 3), cur); return;
  }
  int vi = id & 0x3FFF; if (vi < 800) w32(g_vars + vi * 4, val);
}

void sc_spawn_code(int id, int base, int len) {
  for (int i = 0; i < 12; i++) {
    int tb = g_thr + i * 20;
    if (r32(tb) == 0) { w32(tb, 1); w32(tb + 4, id); w32(tb + 8, base); w32(tb + 12, len); w32(tb + 16, 0); return; }
  }
}

void sc_spawn_script(int sid) {
  if (sid < 0 || sid >= 64) return;
  int rm = r8(g_scr_rm + sid); if (rm == 0) return;
  int abs_o = r32(g_rm_off + rm * 4) + r32(g_scr_off + sid * 4);
  if (abs_o + 8 > g_dat_len || tag_eq(g_dat_buf + abs_o, 83, 67, 82, 80) == 0) return; // "SCRP"
  int sz = rd32be(g_dat_buf + abs_o + 4);
  sc_spawn_code(sid, g_dat_buf + abs_o + 8, sz - 8);
}

void sc_decode_smap(int smap_off, int smap_end, int w, int h) {
  int ns = w >>> 3;
  for (int s = 0; s < ns; s++) {
    int soff = rd32le(g_dat_buf + smap_off + 8 + s * 4);
    int p = g_dat_buf + smap_off + soff;
    int meth = r8(p); p = p + 1;
    int sx = s * 8;
    if (meth == 1) {
      for (int y = 0; y < h; y++) { for (int x = 0; x < 8; x++) { w8(g_fb + y * w + sx + x, r8(p)); p = p + 1; } }
    } else if (meth == 2) {
      int pi = 0; int tot = h * 8; int pe = g_dat_buf + smap_end;
      while (pi < tot && p + 1 < pe) {
        int run = r8(p); int col = r8(p + 1); p = p + 2;
        for (int r = 0; r < run && pi < tot; r++) {
          w8(g_fb + (pi >>> 3) * w + sx + (pi & 7), col); pi = pi + 1;
        }
      }
    }
  }
}

void sc_load_room(int rid) {
  if (rid <= 0 || rid >= 64) return;
  int loff = r32(g_rm_off + rid * 4); if (loff <= 0 || loff + 8 > g_dat_len) return;
  int lsz = rd32be(g_dat_buf + loff + 4);
  int p = loff + 8; int lend = loff + lsz;
  int rm_start = 0; int rm_end = 0;
  while (p + 8 <= lend) {
    int csz = rd32be(g_dat_buf + p + 4); if (csz < 8) break;
    if (tag_eq(g_dat_buf + p, 82, 79, 79, 77) != 0) { rm_start = p + 8; rm_end = p + csz; break; } // "ROOM"
    p = p + csz;
  }
  if (rm_start == 0) return;
  g_cur_rm = rid; sc_set_var(4, rid); g_obj_cnt = 0;
  int encd_ptr = 0; int encd_len = 0;
  p = rm_start;
  while (p + 8 <= rm_end) {
    int sz = rd32be(g_dat_buf + p + 4); if (sz < 8) break;
    int tp = g_dat_buf + p;
    if (tag_eq(tp, 82, 77, 72, 68) != 0) { g_rm_w = rd16le(tp + 8); g_rm_h = rd16le(tp + 10); } // RMHD
    else if (tag_eq(tp, 82, 77, 73, 77) != 0) { // RMIM -> IM00 -> SMAP
      int rp = p + 8; int re = p + sz;
      while (rp + 8 <= re) {
        int rsz = rd32be(g_dat_buf + rp + 4); if (rsz < 8) break;
        if (tag_eq(g_dat_buf + rp, 73, 77, 48, 48) != 0) {
          int ip = rp + 8; int ie = rp + rsz;
          while (ip + 8 <= ie) {
            int isz = rd32be(g_dat_buf + ip + 4); if (isz < 8) break;
            if (tag_eq(g_dat_buf + ip, 83, 77, 65, 80) != 0) sc_decode_smap(ip, ip + isz, g_rm_w, g_rm_h);
            ip = ip + isz;
          }
        }
        rp = rp + rsz;
      }
    } else if (tag_eq(tp, 79, 66, 67, 68) != 0 && g_obj_cnt < 16) { // OBCD
      int ob = g_objs + g_obj_cnt * 40; hal_memset(ob, 0, 40);
      int op = p + 8; int oe = p + sz;
      while (op + 8 <= oe) {
        int osz = rd32be(g_dat_buf + op + 4); if (osz < 8) break;
        int otp = g_dat_buf + op;
        if (tag_eq(otp, 67, 68, 72, 68) != 0) { // CDHD
          w32(ob + 0, rd16le(otp + 8));
          w32(ob + 4, r8(otp + 10) * 8); w32(ob + 8, r8(otp + 11) * 8);
          w32(ob + 12, r8(otp + 12) * 8); w32(ob + 16, r8(otp + 13) * 8);
          w32(ob + 20, rd16le(otp + 16)); w32(ob + 24, rd16le(otp + 18));
        } else if (tag_eq(otp, 86, 69, 82, 66) != 0) { w32(ob + 28, op); w32(ob + 32, op + osz); } // VERB
        else if (tag_eq(otp, 79, 66, 78, 65) != 0) { w32(ob + 36, g_dat_buf + op + 8); } // OBNA
        op = op + osz;
      }
      g_obj_cnt = g_obj_cnt + 1;
    } else if (tag_eq(tp, 69, 78, 67, 68) != 0) { encd_ptr = tp + 8; encd_len = sz - 8; } // ENCD
    p = p + sz;
  }
  if (encd_ptr != 0) sc_spawn_code(900 + rid, encd_ptr, encd_len);
}

void sc_run_thread(int tb) {
  int base = r32(tb + 8); int clen = r32(tb + 12); int pc = r32(tb + 16);
  for (int st = 0; st < 2048 && pc < clen; st++) {
    int op = r8(base + pc); pc = pc + 1;
    if (op == 0 || op == 0xA0) { w32(tb, 0); return; }
    if (op == 0x80) { if (PC_SCUMM_NO_BREAK == 0) { w32(tb + 16, pc); return; } continue; }
    if (op == 0x2E) { pc = pc + 3; w32(tb + 16, pc); return; }
    if (op == 0x1A || op == 0x9A) { int d = rd16le(base + pc); int v = rds16le(base + pc + 2); pc = pc + 4; if (op == 0x9A) v = sc_get_var(v & 0xFFFF); sc_set_var(d, v); }
    else if (op == 0x5A || op == 0xDA) { int d = rd16le(base + pc); int v = rds16le(base + pc + 2); pc = pc + 4; if (op == 0xDA) v = sc_get_var(v & 0xFFFF); sc_set_var(d, sc_get_var(d) + v); }
    else if (op == 0x3A || op == 0xBA) { int d = rd16le(base + pc); int v = rds16le(base + pc + 2); pc = pc + 4; if (op == 0xBA) v = sc_get_var(v & 0xFFFF); sc_set_var(d, sc_get_var(d) - v); }
    else if (op == 0x5B || op == 0xDB) { int d = rd16le(base + pc); int v = rds16le(base + pc + 2); pc = pc + 4; if (op == 0xDB) v = sc_get_var(v & 0xFFFF); sc_set_var(d, sc_get_var(d) * v); }
    else if (op == 0x1B || op == 0x9B) { int d = rd16le(base + pc); int v = rds16le(base + pc + 2); pc = pc + 4; if (op == 0x9B) v = sc_get_var(v & 0xFFFF); if (v != 0) sc_set_var(d, sc_get_var(d) / v); }
    else if (op == 0x46) { int d = rd16le(base + pc); pc = pc + 2; sc_set_var(d, sc_get_var(d) + 1); }
    else if (op == 0xC6) { int d = rd16le(base + pc); pc = pc + 2; sc_set_var(d, sc_get_var(d) - 1); }
    else if (op == 0x18) { pc = pc + 2 + rds16le(base + pc); }
    else if (op == 0x48 || op == 0xC8 || op == 0x08 || op == 0x88 || op == 0x44 || op == 0xC4 || op == 0x78 || op == 0xF8) {
      int d = rd16le(base + pc); int v = rds16le(base + pc + 2); int rel = rds16le(base + pc + 4); pc = pc + 6;
      int lhs = sc_get_var(d); int rhs = v; if ((op & 0x80) != 0) rhs = sc_get_var(v & 0xFFFF);
      int b = op & 0x7F; int ok = 0;
      if (b == 0x48) ok = (lhs == rhs); else if (b == 0x08) ok = (lhs != rhs);
      else if (b == 0x44) ok = (lhs < rhs); else if (b == 0x78) ok = (lhs > rhs);
      if (ok != 0) pc = pc + rel;
    } else if (op == 0x28 || op == 0xA8) {
      int d = rd16le(base + pc); int rel = rds16le(base + pc + 2); pc = pc + 4;
      int v = sc_get_var(d); if ((op == 0x28 && v == 0) || (op == 0xA8 && v != 0)) pc = pc + rel;
    } else if (op == 0x72) { int rid = r8(base + pc); pc = pc + 1; sc_load_room(rid); }
    else if (op == 0x0A) { int sid = r8(base + pc); pc = pc + 1; while (pc < clen && r8(base + pc) != 0xFF) pc = pc + 1; if (pc < clen) pc = pc + 1; sc_spawn_script(sid); }
    else if (op == 0x62) { int sid = r8(base + pc); pc = pc + 1; for (int ti = 0; ti < 12; ti++) if (r32(g_thr + ti * 20 + 4) == sid) w32(g_thr + ti * 20, 0); }
    else if (op == 0x07) { int oi = rd16le(base + pc); int sv = r8(base + pc + 2); pc = pc + 3; if (oi < 128) w8(g_ostate + oi, sv); }
    else if (op == 0x0F) { int d = rd16le(base + pc); int oi = rd16le(base + pc + 2); pc = pc + 4; int sv = 0; if (oi < 128) sv = r8(g_ostate + oi); sc_set_var(d, sv); }
    else if (op == 0x29) { int oi = rd16le(base + pc); int ow = r8(base + pc + 2); pc = pc + 3; if (oi < 128) w8(g_oowner + oi, ow); }
    else if (op == 0x10) { int d = rd16le(base + pc); int oi = rd16le(base + pc + 2); pc = pc + 4; int ow = 0; if (oi < 128) ow = r8(g_oowner + oi); sc_set_var(d, ow); }
    else if (op == 0x01 || op == 0x1E) { int a = r8(base + pc); int ax = rd16le(base + pc + 1); int ay = rd16le(base + pc + 3); pc = pc + 5; if (a < 16) { w32(g_act_x + a * 4, ax); w32(g_act_y + a * 4, ay); } }
    else if (op == 0x2D) { int a = r8(base + pc); int r = r8(base + pc + 1); pc = pc + 2; if (a < 16) w32(g_act_r + a * 4, r); }
    else if (op == 0x1C) { int sid = r8(base + pc); pc = pc + 1; sc_play_sound(sid); }
    else if (op == 0xD8 || op == 0x14) {
      if (op == 0x14) pc = pc + 1;
      int sub = r8(base + pc); pc = pc + 1;
      if (sub == 0x0F) {
        int mi = 0;
        while (pc < clen && r8(base + pc) != 0) { if (mi < 95) { w8(g_msg_buf + mi, r8(base + pc)); mi = mi + 1; } pc = pc + 1; }
        w8(g_msg_buf + mi, 0); if (pc < clen) pc = pc + 1;
      }
    } else if (op == 0x7A) {
      int vid = r8(base + pc); pc = pc + 1;
      int vb = g_verbs + (vid & 7) * 24;
      while (pc < clen) {
        int sub = r8(base + pc); pc = pc + 1;
        if (sub == 0xFF) break;
        if (sub == 0x02) {
          int ni = 0; while (pc < clen && r8(base + pc) != 0) { if (ni < 11) { w8(vb + 12 + ni, r8(base + pc)); ni = ni + 1; } pc = pc + 1; }
          w8(vb + 12 + ni, 0); if (pc < clen) pc = pc + 1;
        } else if (sub == 0x05) { w32(vb + 4, rd16le(base + pc)); w32(vb + 8, rd16le(base + pc + 2)); pc = pc + 4; }
        else if (sub == 0x07) w32(vb, 1); else if (sub == 0x08) w32(vb, 0);
      }
    } else { w32(tb, 0); return; }
  }
  w32(tb + 16, pc);
  if (pc >= clen) w32(tb, 0);
}

void sc_step_tick() {
  g_sc_ticks = g_sc_ticks + 1;
  for (int i = 0; i < 12; i++) {
    int tb = g_thr + i * 20;
    if (r32(tb) != 0) sc_run_thread(tb);
  }
  // Sync compact telemetry header at 0x044E00 for test/shell inspection
  w32(0x044E00, g_sc_ok); w32(0x044E04, g_cur_rm);
  w32(0x044E08, sc_get_var(10)); w32(0x044E0C, sc_get_var(20));
  w32(0x044E10, sc_get_var(100)); w32(0x044E14, g_snd_cnt);
  w32(0x044E18, g_fb); w32(0x044E1C, g_msg_buf);
}

void sc_verb_obj(int vid, int obj_idx) {
  int ob = g_objs + obj_idx * 40;
  int vstart = r32(ob + 28); int vend = r32(ob + 32);
  if (vstart == 0) return;
  int p = vstart + 8;
  while (p < vend && r8(g_dat_buf + p) != 0) {
    int id = r8(g_dat_buf + p); int rel = rd16le(g_dat_buf + p + 1); p = p + 3;
    if (id == vid) { sc_spawn_code(1000 + vid, g_dat_buf + vstart + rel, vend - (vstart + rel)); sc_step_tick(); return; }
  }
}

void sc_save_game() {
  int buf = abi_heap_alloc(3600); if (buf == 0) return;
  w32(buf, 0x53435635); w32(buf + 4, g_cur_rm);
  if (PC_SCUMM_BAD_SAVE == 0) hal_memcpy(buf + 8, g_vars, 3200); else hal_memset(buf + 8, 0, 3200);
  hal_memcpy(buf + 3208, g_ostate, 128); hal_memcpy(buf + 3336, g_oowner, 128);
  hal_memcpy(buf + 3464, g_act_x, 64); hal_memcpy(buf + 3528, g_act_y, 64);
  sc_mk_path("save0.sav"); sc_write_file(g_tmp_path, buf, 3592);
  abi_heap_free(buf);
  hal_memcpy(g_msg_buf, "Game saved.", 12);
}

void sc_load_game() {
  int buf = abi_heap_alloc(3600); if (buf == 0) return;
  sc_mk_path("save0.sav");
  int n = sc_read_file(g_tmp_path, buf, 3592);
  if (n >= 3592 && r32(buf) == 0x53435635) {
    hal_memcpy(g_vars, buf + 8, 3200);
    hal_memcpy(g_ostate, buf + 3208, 128); hal_memcpy(g_oowner, buf + 3336, 128);
    hal_memcpy(g_act_x, buf + 3464, 64); hal_memcpy(g_act_y, buf + 3528, 64);
    sc_load_room(r32(buf + 4));
    hal_memcpy(g_msg_buf, "Game restored.", 15);
    sc_step_tick();
  }
  abi_heap_free(buf);
}

void sc_boot_game(int dir_str) {
  g_sc_ok = 0; g_cur_rm = 0; g_obj_cnt = 0; g_snd_cnt = 0; g_sel_verb = 2;
  hal_memset(g_vars, 0, 3200); hal_memset(g_bvars, 0, 256);
  hal_memset(g_ostate, 0, 128); hal_memset(g_oowner, 0, 128);
  hal_memset(g_thr, 0, 240); hal_memset(g_verbs, 0, 192);
  hal_memset(g_rm_off, 0, 256); hal_memset(g_scr_rm, 0, 64); hal_memset(g_snd_rm, 0, 32);
  opl_init();
  int dl = hal_strlen(dir_str); if (dl > 46) dl = 46;
  hal_memcpy(g_dir_buf, dir_str, dl); w8(g_dir_buf + dl, 0);
  int xk = 0x69; if (PC_SCUMM_BAD_XOR == 1) xk = 0x68;
  sc_mk_path("game.000"); g_idx_len = sc_read_file(g_tmp_path, g_idx_buf, 16384);
  sc_mk_path("game.001"); g_dat_len = sc_read_file(g_tmp_path, g_dat_buf, 65536);
  if (g_idx_len < 16 || g_dat_len < 16) { hal_memcpy(g_msg_buf, "SCUMM: game files not found", 28); return; }
  for (int i = 0; i < g_idx_len; i++) w8(g_idx_buf + i, r8(g_idx_buf + i) ^ xk);
  for (int j = 0; j < g_dat_len; j++) w8(g_dat_buf + j, r8(g_dat_buf + j) ^ xk);
  // Parse DSCR / DSOU from index
  int p = 0;
  while (p + 8 <= g_idx_len) {
    int sz = rd32be(g_idx_buf + p + 4); if (sz < 8 || p + sz > g_idx_len) break;
    int tp = g_idx_buf + p;
    if (tag_eq(tp, 68, 83, 67, 82) != 0) { // DSCR
      int c = rd16le(tp + 8);
      for (int k = 0; k < c && k < 64; k++) { w8(g_scr_rm + k, r8(tp + 10 + k)); w32(g_scr_off + k * 4, rd32le(tp + 10 + c + k * 4)); }
    } else if (tag_eq(tp, 68, 83, 79, 85) != 0) { // DSOU
      int c = rd16le(tp + 8);
      for (int k = 0; k < c && k < 32; k++) { w8(g_snd_rm + k, r8(tp + 10 + k)); w32(g_snd_off + k * 4, rd32le(tp + 10 + c + k * 4)); }
    }
    p = p + sz;
  }
  // Parse LECF -> LOFF from data file
  if (tag_eq(g_dat_buf, 76, 69, 67, 70) == 0) { hal_memcpy(g_msg_buf, "SCUMM: bad LECF header", 23); return; }
  int lsz = rd32be(g_dat_buf + 4); p = 8;
  while (p + 8 <= lsz && p + 8 <= g_dat_len) {
    int sz = rd32be(g_dat_buf + p + 4); if (sz < 8) break;
    if (tag_eq(g_dat_buf + p, 76, 79, 70, 70) != 0) { // LOFF
      int c = r8(g_dat_buf + p + 8);
      for (int k = 0; k < c; k++) { int rid = r8(g_dat_buf + p + 9 + k * 5); if (rid < 64) w32(g_rm_off + rid * 4, rd32le(g_dat_buf + p + 10 + k * 5)); }
    }
    p = p + sz;
  }
  g_sc_ok = 1;
  sc_spawn_script(1);
  sc_step_tick();
  sc_step_tick();
}

void app_init(int abi, int arg0) {
  g_idx_buf = abi_heap_alloc(16384); g_dat_buf = abi_heap_alloc(65536);
  g_fb = abi_heap_alloc(46080); g_vars = abi_heap_alloc(3200); g_bvars = abi_heap_alloc(256);
  g_ostate = abi_heap_alloc(128); g_oowner = abi_heap_alloc(128);
  g_act_r = abi_heap_alloc(64); g_act_x = abi_heap_alloc(64); g_act_y = abi_heap_alloc(64);
  g_rm_off = abi_heap_alloc(256); g_scr_rm = abi_heap_alloc(64); g_scr_off = abi_heap_alloc(256);
  g_snd_rm = abi_heap_alloc(32); g_snd_off = abi_heap_alloc(128);
  g_objs = abi_heap_alloc(640); g_verbs = abi_heap_alloc(192); g_thr = abi_heap_alloc(240);
  g_msg_buf = abi_heap_alloc(128); g_dir_buf = abi_heap_alloc(64); g_tmp_path = abi_heap_alloc(64);
  g_op_tab = abi_heap_alloc(720); g_ch_tab = abi_heap_alloc(180); g_qsin = abi_heap_alloc(260);
  g_pcm_buf = abi_heap_alloc(1024);
  w8(g_msg_buf, 0);
  int lp = APP_LAUNCH_PATH_BUF;
  if (r8(lp) != 0) sc_boot_game(lp);
  else sc_boot_game("/home/scumm");
}

void app_draw(int x, int y, int w, int h) {
  gui_set_win(x, y, w, h);
  hal_rect(x + 2, y + 14, w - 4, h - 16, 0);
  if (g_sc_ok == 0) { hal_str(x + 8, y + 24, g_msg_buf, 14, -1); return; }
  // Render room viewport (2:1 horizontal/vertical preview fitting SpiralOS window)
  int vw = w - 8; if (vw > 260) vw = 260; int vh = h - 52; if (vh > 100) vh = 100;
  if (vw > 16 && vh > 16 && g_rm_w > 0 && g_rm_h > 0) {
    for (int py = 0; py < vh; py = py + 2) {
      int sy = (py * g_rm_h) / vh;
      for (int px = 0; px < vw; px = px + 4) {
        int sx = (px * g_rm_w) / vw;
        int col = r8(g_fb + sy * g_rm_w + sx);
        hal_rect(x + 4 + px, y + 24 + py, 4, 2, col & 15);
      }
    }
    // Draw Actor 1 (Ego)
    int ex = x + 4 + (r32(g_act_x + 4) * vw) / g_rm_w;
    int ey = y + 24 + (r32(g_act_y + 4) * vh) / g_rm_h;
    hal_rect(ex - 2, ey - 8, 5, 8, 11);
  }
  // Dialogue / message bar
  hal_rect(x + 4, y + 14, w - 8, 10, 1);
  gui_str_clip(x + 6, y + 15, g_msg_buf, (w - 12) / 8, 15, -1);
  // Verb bar + Save/Load
  int vy = y + h - 26;
  for (int v = 1; v <= 6; v++) {
    int vb = g_verbs + v * 24;
    if (r32(vb) != 0) {
      int bg = 8; if (g_sel_verb == v) bg = 14;
      hal_rect(x + 4 + (v - 1) * 42, vy, 40, 10, bg);
      gui_str_clip(x + 6 + (v - 1) * 42, vy + 1, vb + 12, 5, 15, -1);
    }
  }
  hal_str(x + 6, vy + 12, "1-6:Verb A-Z:Obj S:Save L:Load", 7, -1);
}

void app_click(int wid, int rx, int ry) {
  if (g_sc_ok == 0) return;
  if (ry >= 130 && ry < 145) { int v = (rx - 4) / 42 + 1; if (v >= 1 && v <= 6) g_sel_verb = v; return; }
  for (int i = 0; i < g_obj_cnt; i++) {
    int ob = g_objs + i * 40;
    if (rx >= 4 && ry >= 24) { sc_verb_obj(g_sel_verb, i); return; }
  }
}

void app_tick() { if (g_sc_ok != 0) sc_step_tick(); }

void app_key(int ascii, int vk, int mods) {
  if (g_sc_ok == 0) return;
  if (ascii >= 49 && ascii <= 54) { g_sel_verb = ascii - 48; return; } // '1'..'6' select verb
  if (ascii == 115 || ascii == 83) { sc_save_game(); return; }         // 's'/'S' Save
  if (ascii == 108 || ascii == 76) { sc_load_game(); return; }         // 'l'/'L' Load
  if (ascii >= 97 && ascii <= 106) {                                   // 'a'..'j' act on room object 0..9
    int oi = ascii - 97;
    if (oi < g_obj_cnt) sc_verb_obj(g_sel_verb, oi);
  }
}
