// ============================================================================
// SpiralOS 1.9 "Home" — Spec-Driven Intel HDA 1.0a Driver & hdadump (/src/app_hda.sp)
// Studio: ConsciousNode SoftWorks · Licence: MIT
//
// Written from the Intel High Definition Audio Specification 1.0a.
// - Enumerates every codec from STATESTS, every AFG, and every widget.
// - Decodes short (8-bit) and long (16-bit) connection lists including ranges.
// - Output pin selection rule: skip Port Connectivity == 1 (no physical conn)
//   and non-output pins; prefer Internal Speaker (1) > HP Out (2) > Line Out (0)
//   > other output; tie-break by lowest NID.
// - Path selection rule: BFS backward from chosen pin to Audio Output (DAC,
//   type 0) over decoded connection lists (cycle-safe); shortest hop count,
//   tie-break by connection-list order.
// - Powers D0, programs selectors, unmutes/sets gains on all path amps, enables
//   EAPD where supported, and polls headphone jack sense every 250 ms.
// - Provides `audio` diagnostic report and `hdadump [file]` complete codec dump.
// ============================================================================
import "/src/app_abi.sp";

const HDA_ENABLE         = 1;
const PC_HDA_NO_IOC      = 0;
const PC_HDA_BAD_CH      = 0;
const PC_HDA_CORBWP_OFF1 = 0;
const PC_HDA_NO_RINTFL   = 0;
const PC_HDA_NO_RANGE    = 0;
const PC_HDA_NO_EAPD     = 0;
const PC_HDA_FIRST_PIN   = 0;
const PC_HDAINFO_FAKE    = 0;
const PC_HDA_BDL_OFF4K  = 0;

const MAX_WIDGETS = 64;
const W_STRIDE    = 128;
// Per-widget record (128 bytes):
//  0: nid      4: cap      8: pcm     12: fmt
// 16: pincap  20: inamp   24: outamp  28: pindef
// 32: clen_raw 36: conn_cnt
// 40..103: expanded conn nids (up to 16 ints)
// 104..127: raw conn words (up to 6 ints)

int g_hda_info_ptr;
int g_hda_active; int g_hda_mmio; int g_hda_sd0; int g_hda_pci_id;
int g_hda_corb; int g_hda_rirb; int g_hda_bdl; int g_hda_pcm;
int g_hda_corbwp; int g_hda_corb_mask; int g_hda_rirbrp; int g_hda_rirb_mask;
int g_hda_statests;
int g_hda_cad; int g_hda_codec_id; int g_hda_afg_nid;
int g_hda_wtab; int g_hda_wcnt; int g_hda_wstart;
int g_hda_pin_nid; int g_hda_pin_dev; int g_hda_dac_nid;
int g_hda_path; int g_hda_plen;
int g_hda_hp_pin; int g_hda_hp_path; int g_hda_hp_plen; int g_hda_hp_plugged;
int g_hda_spk_pin; int g_hda_spk_path; int g_hda_spk_plen;
int g_hda_eapd_on; int g_hda_rate; int g_hda_stage;
int g_hda_vol; int g_hda_muted; int g_hda_last_js_ms; int g_hda_underruns; int g_hda_last_lpib; int g_hda_verb_acked; int g_hda_afg_rst;
int g_pg_buf; int g_pg_len; int g_pg_pos;
int g_hda_bfs_q; int g_hda_bfs_vis; int g_hda_bfs_par;

int hda_verb(int cad, int nid, int verb, int param) {
  g_hda_verb_acked = 0;
  int cmd = ((cad & 15) << 28) | ((nid & 127) << 20);
  if (verb < 16) cmd = cmd | ((verb & 15) << 16) | (param & 65535);
  else cmd = cmd | ((verb & 0xFFF) << 8) | (param & 255);
  int wp = (g_hda_corbwp + 1) & g_hda_corb_mask;
  w32(g_hda_corb + wp * 4, cmd);
  g_hda_corbwp = wp;
  int wv = wp; if (PC_HDA_CORBWP_OFF1 == 1) wv = (wp - 1) & g_hda_corb_mask;
  sys(33, 10, g_hda_mmio + 0x48, wv);
  for (int t = 0; t < 5000; t++) {
    int rwp = sys(33, 7, g_hda_mmio + 0x58, 0) & g_hda_rirb_mask;
    if (rwp != g_hda_rirbrp) {
      g_hda_rirbrp = (g_hda_rirbrp + 1) & g_hda_rirb_mask;
      int resp = r32(g_hda_rirb + g_hda_rirbrp * 8);
      if (PC_HDA_NO_RINTFL == 0) sys(33, 9, g_hda_mmio + 0x5D, 5);
      g_hda_verb_acked = 1;
      return resp;
    }
  }
  return 0;
}

int w_find(int nid) {
  for (int i = 0; i < g_hda_wcnt; i++) {
    if (r32(g_hda_wtab + i * W_STRIDE) == nid) return g_hda_wtab + i * W_STRIDE;
  }
  return 0;
}

void w_add_conn(int rec, int nid) {
  int cnt = r32(rec + 36);
  if (cnt >= 16) return;
  w32(rec + 40 + cnt * 4, nid);
  w32(rec + 36, cnt + 1);
}

void hda_enum_widgets(int cad, int afg) {
  g_hda_wcnt = 0;
  int wsub = hda_verb(cad, afg, 0xF00, 4);
  int ws = (wsub >>> 16) & 255;
  int wn = wsub & 255;
  g_hda_wstart = ws;
  if (wn > MAX_WIDGETS) wn = MAX_WIDGETS;
  for (int i = 0; i < wn; i++) {
    int nid = ws + i;
    int rec = g_hda_wtab + g_hda_wcnt * W_STRIDE;
    hal_memset(rec, 0, W_STRIDE);
    int cap = hda_verb(cad, nid, 0xF00, 9);
    int wt = (cap >>> 20) & 15;
    w32(rec + 0, nid);
    w32(rec + 4, cap);
    w32(rec + 8, hda_verb(cad, nid, 0xF00, 10));
    w32(rec + 12, hda_verb(cad, nid, 0xF00, 11));
    if (wt == 4) {
      w32(rec + 16, hda_verb(cad, nid, 0xF00, 12));
      w32(rec + 28, hda_verb(cad, nid, 0xF1C, 0));
    }
    if ((cap & 2) != 0) w32(rec + 20, hda_verb(cad, nid, 0xF00, 13));
    if ((cap & 4) != 0) w32(rec + 24, hda_verb(cad, nid, 0xF00, 18));
    if ((cap & 0x100) != 0 || wt == 2 || wt == 3 || wt == 4) {
      int cl_raw = hda_verb(cad, nid, 0xF00, 14);
      w32(rec + 32, cl_raw);
      int is_long = (cl_raw >>> 7) & 1;
      int nent = cl_raw & 127;
      int step = 4; if (is_long != 0) step = 2;
      int prev = 0; int rw_i = 0;
      for (int off = 0; off < nent; off = off + step) {
        int cw = hda_verb(cad, nid, 0xF02, off);
        if (rw_i < 6) { w32(rec + 104 + rw_i * 4, cw); rw_i = rw_i + 1; }
        for (int k = 0; k < step && off + k < nent; k++) {
          int entry = 0; int is_rng = 0; int tgt = 0;
          if (is_long != 0) {
            entry = (cw >>> (k * 16)) & 65535;
            is_rng = (entry >>> 15) & 1;
            tgt = entry & 32767;
          } else {
            entry = (cw >>> (k * 8)) & 255;
            is_rng = (entry >>> 7) & 1;
            tgt = entry & 127;
          }
          if (is_rng != 0) {
            if (PC_HDA_NO_RANGE == 0 && prev > 0 && tgt >= prev) {
              for (int rn = prev + 1; rn <= tgt; rn++) w_add_conn(rec, rn);
            }
          } else if (tgt != 0) {
            w_add_conn(rec, tgt);
          }
          prev = tgt;
        }
      }
    }
    g_hda_wcnt = g_hda_wcnt + 1;
  }
}

// BFS backward from pin_nid to an Audio Output (DAC, wt == 0).
// Writes path[0..len-1] from DAC (index 0) to Pin (index len-1). Returns len (0 if none).
int hda_find_path(int pin_nid, int out_path) {
  hal_memset(g_hda_bfs_vis, 0, 256);
  hal_memset(g_hda_bfs_par, 0, 256);
  int qh = 0; int qt = 0;
  w32(g_hda_bfs_q + qt * 4, pin_nid); qt = qt + 1;
  w8(g_hda_bfs_vis + (pin_nid & 127), 1);
  w32(g_hda_bfs_par + (pin_nid & 127) * 4, 0);
  int found_dac = 0;
  while (qh < qt) {
    int cur = r32(g_hda_bfs_q + qh * 4); qh = qh + 1;
    int rec = w_find(cur);
    if (rec == 0) continue;
    int wt = (r32(rec + 4) >>> 20) & 15;
    if (wt == 0 && cur != pin_nid) { found_dac = cur; break; }
    int cc = r32(rec + 36);
    for (int i = 0; i < cc; i++) {
      int nxt = r32(rec + 40 + i * 4);
      if (nxt <= 0 || nxt >= 128) continue;
      if (r8(g_hda_bfs_vis + nxt) != 0) continue;
      int nrec = w_find(nxt);
      if (nrec == 0) continue;
      int nwt = (r32(nrec + 4) >>> 20) & 15;
      // Only traverse DAC (0), Mixer (2), or Selector (3)
      if (nwt != 0 && nwt != 2 && nwt != 3) continue;
      w8(g_hda_bfs_vis + nxt, 1);
      w32(g_hda_bfs_par + nxt * 4, cur);
      w32(g_hda_bfs_q + qt * 4, nxt); qt = qt + 1;
      if (nwt == 0) { found_dac = nxt; break; }
    }
    if (found_dac != 0) break;
  }
  if (found_dac == 0) return 0;
  int plen = 0; int n = found_dac;
  while (n != 0 && plen < 16) {
    w32(out_path + plen * 4, n); plen = plen + 1;
    if (n == pin_nid) break;
    n = r32(g_hda_bfs_par + (n & 127) * 4);
  }
  return plen;
}

int hda_pin_priority(int def_cfg) {
  int conn = (def_cfg >>> 30) & 3;
  if (conn == 1) return 99; // No physical connection -> skip
  int dev = (def_cfg >>> 20) & 15;
  if (dev == 1) return 0; // Internal Speaker
  if (dev == 2) return 1; // Headphone Out
  if (dev == 0) return 2; // Line Out
  return 3;               // Other connected output
}

int hda_amp_step(int amp_cap, int vol_pct) {
  int steps = (amp_cap >>> 8) & 127;
  if (steps == 0) return 0;
  int st = (steps * vol_pct) / 100;
  if (st > 127) st = 127;
  return st;
}

void hda_program_path(int path, int plen, int vol_pct, int muted, int enable_out) {
  if (plen <= 0) return;
  for (int i = 0; i < plen; i++) {
    int nid = r32(path + i * 4);
    int rec = w_find(nid);
    if (rec == 0) continue;
    int cap = r32(rec + 4);
    int wt = (cap >>> 20) & 15;
    // Power D0
    if ((cap & 0x400) != 0) hda_verb(g_hda_cad, nid, 0x705, 0);
    // Select connection index if i > 0 and widget has >1 connection (selector or pin)
    int prev_nid = 0; int cidx = 0;
    if (i > 0) {
      prev_nid = r32(path + (i - 1) * 4);
      int cc = r32(rec + 36);
      for (int c = 0; c < cc; c++) { if (r32(rec + 40 + c * 4) == prev_nid) { cidx = c; break; } }
      if (cc > 1 && wt != 2) hda_verb(g_hda_cad, nid, 0x701, cidx);
    }
    // Output amp
    if ((cap & 4) != 0) {
      int pay = 0xB080;
      if (enable_out != 0 && muted == 0 && vol_pct > 0) {
        int st = hda_amp_step(r32(rec + 24), vol_pct);
        pay = 0xB000 | st;
      }
      hda_verb(g_hda_cad, nid, 3, pay);
    }
    // Input amp (unmute input cidx on mixers/selectors)
    if ((cap & 2) != 0 && i > 0) {
      int ipay = 0x7080 | ((cidx & 15) << 8);
      if (enable_out != 0 && muted == 0 && vol_pct > 0) {
        int ist = hda_amp_step(r32(rec + 20), 100);
        ipay = 0x7000 | ((cidx & 15) << 8) | ist;
      }
      hda_verb(g_hda_cad, nid, 3, ipay);
    }
    // Pin Widget Control & EAPD
    if (wt == 4) {
      int pc = r32(rec + 16);
      int pctl = 0;
      if (enable_out != 0) {
        pctl = 0x40;
        if ((pc & 8) != 0) pctl = pctl | 0x80; // HP drive enable
      }
      hda_verb(g_hda_cad, nid, 0x707, pctl);
      if (PC_HDA_NO_EAPD == 0 && (pc & 0x10000) != 0) {
        int eapd = 0; if (enable_out != 0) eapd = 2;
        hda_verb(g_hda_cad, nid, 0x70C, eapd);
        if (enable_out != 0) g_hda_eapd_on = 1;
      }
    }
  }
  // Program DAC stream=1 ch=0 and format
  int dac = r32(path);
  int fmt = 0x4011; if (g_hda_rate == 48000) fmt = 0x0011;
  hda_verb(g_hda_cad, dac, 0x706, 0x10);
  hda_verb(g_hda_cad, dac, 2, fmt);
}

void hda_apply_vol(int vol_pct, int muted) {
  if (vol_pct < 0) vol_pct = 0; if (vol_pct > 100) vol_pct = 100;
  g_hda_vol = vol_pct; g_hda_muted = muted;
  if (g_hda_active == 0) return;
  if (g_hda_hp_pin != 0 && g_hda_spk_pin != 0) {
    if (g_hda_hp_plugged != 0) {
      // Mute speaker ONLY when jack sense reports headphones plugged in
      hda_program_path(g_hda_spk_path, g_hda_spk_plen, 0, 1, 0);
      hda_program_path(g_hda_hp_path, g_hda_hp_plen, vol_pct, muted, 1);
    } else {
      // Drive every connected output pin (speaker AND headphone, EAPD on each that has it)
      hda_program_path(g_hda_hp_path, g_hda_hp_plen, vol_pct, muted, 1);
      hda_program_path(g_hda_spk_path, g_hda_spk_plen, vol_pct, muted, 1);
    }
  } else {
    hda_program_path(g_hda_path, g_hda_plen, vol_pct, muted, 1);
  }
}

void hda_poll_jack_sense() {
  if (g_hda_active != 0 && g_hda_sd0 != 0) {
    int sts = sys(33, 6, g_hda_sd0 + 0x03, 0);
    if ((sts & 8) != 0) { g_hda_underruns = g_hda_underruns + 1; sys(33, 9, g_hda_sd0 + 0x03, 8); }
  }
  if (g_hda_active == 0 || g_hda_hp_pin == 0 || g_hda_spk_pin == 0) return;
  int now = hal_time();
  if (now - g_hda_last_js_ms < 250) return;
  g_hda_last_js_ms = now;
  int sense = hda_verb(g_hda_cad, g_hda_hp_pin, 0xF09, 0);
  int plugged = (sense >>> 31) & 1;
  if (plugged != g_hda_hp_plugged) {
    g_hda_hp_plugged = plugged;
    if (plugged != 0) {
      g_hda_pin_nid = g_hda_hp_pin;
      g_hda_dac_nid = r32(g_hda_hp_path);
      g_hda_plen = g_hda_hp_plen;
      hal_memcpy(g_hda_path, g_hda_hp_path, g_hda_plen * 4);
    } else {
      g_hda_pin_nid = g_hda_spk_pin;
      g_hda_dac_nid = r32(g_hda_spk_path);
      g_hda_plen = g_hda_spk_plen;
      hal_memcpy(g_hda_path, g_hda_spk_path, g_hda_plen * 4);
    }
    hda_apply_vol(g_hda_vol, g_hda_muted);
    hda_sync_info();
  }
}

void hda_init() {
  g_hda_active = 0; g_hda_codec_id = 0; g_hda_pin_nid = 0; g_hda_dac_nid = 0;
  g_hda_hp_pin = 0; g_hda_spk_pin = 0; g_hda_hp_plugged = 0; g_hda_plen = 0;
  g_hda_eapd_on = 0; g_hda_rate = 0; g_hda_stage = 0; g_hda_vol = 50; g_hda_muted = 0;
  if (HDA_ENABLE == 0 || hal_info(0) != 2 || (hal_audio_info(0) != 0 && g_hda_corb == 0)) return;
  int hdl = sys(29, 4, 3, 0);
  if (hdl < 0) { g_hda_stage = 1; return; }
  g_hda_pci_id = sys(30, hdl, 0);
  int mm = sys(32, hdl, 0, 0);
  if (mm == 0 || mm == -1) { g_hda_stage = 2; return; }
  sys(31, hdl, 4, sys(30, hdl, 4) | 6);
  g_hda_mmio = mm;

  int gcap = sys(33, 7, mm + 0, 0);
  int iss = (gcap >>> 8) & 15;
  g_hda_sd0 = mm + 0x80 + iss * 0x20;

  // 1. Controller reset (GCTL.CRST 0 -> 1)
  sys(33, 11, mm + 8, 0);
  for (int t0 = 0; t0 < 5000; t0++) { if ((sys(33, 8, mm + 8, 0) & 1) == 0) break; }
  sys(33, 11, mm + 8, 1);
  for (int t1 = 0; t1 < 5000; t1++) { if ((sys(33, 8, mm + 8, 0) & 1) != 0) break; }
  if ((sys(33, 8, mm + 8, 0) & 1) == 0) { g_hda_stage = 3; return; }

  // 2. Poll STATESTS
  int st = 0; int t_st = hal_time();
  for (int sw = 0; sw < 20000; sw++) {
    st = sys(33, 7, mm + 0x0E, 0) & 0x7FFF;
    if (st != 0 && (hal_time() - t_st >= 1 || sw > 500)) break;
    if (hal_time() - t_st > 15) break;
  }
  g_hda_statests = st;
  if (st == 0) { g_hda_stage = 4; return; }

  // 3. Allocate aligned DMA rings + work tables (reuse if already allocated)
  if (g_hda_corb == 0) {
    int raw = abi_heap_alloc(36864);
    if (raw == 0) { g_hda_stage = 5; return; }
    int al = (raw + 127) & (~127);
    g_hda_corb = al; g_hda_rirb = al + 1024; g_hda_bdl = al + 3072; g_hda_pcm = al + 3584;
  }
  int al = g_hda_corb;
  hal_memset(al, 0, 3584);

  // CORB setup
  sys(33, 9, mm + 0x4C, 0);
  for (int tc = 0; tc < 2000; tc++) { if ((sys(33, 6, mm + 0x4C, 0) & 2) == 0) break; }
  int csz_cap = sys(33, 6, mm + 0x4E, 0);
  int csz_sel = 2; g_hda_corb_mask = 255;
  if ((csz_cap & 0x40) != 0) { csz_sel = 2; g_hda_corb_mask = 255; }
  else if ((csz_cap & 0x20) != 0) { csz_sel = 1; g_hda_corb_mask = 15; }
  else if ((csz_cap & 0x10) != 0) { csz_sel = 0; g_hda_corb_mask = 1; }
  sys(33, 9, mm + 0x4E, csz_sel);
  sys(33, 11, mm + 0x40, sys(33, 12, g_hda_corb, 0));
  sys(33, 11, mm + 0x44, 0);
  sys(33, 10, mm + 0x4A, 0x8000);
  for (int tr1 = 0; tr1 < 2000; tr1++) { if ((sys(33, 7, mm + 0x4A, 0) & 0x8000) != 0) break; }
  sys(33, 10, mm + 0x4A, 0);
  for (int tr2 = 0; tr2 < 2000; tr2++) { if ((sys(33, 7, mm + 0x4A, 0) & 0x8000) == 0) break; }
  sys(33, 10, mm + 0x48, 0);
  g_hda_corbwp = 0;
  sys(33, 9, mm + 0x4C, 2);

  // RIRB setup
  sys(33, 9, mm + 0x5C, 0);
  for (int trs = 0; trs < 2000; trs++) { if ((sys(33, 6, mm + 0x5C, 0) & 2) == 0) break; }
  int rsz_cap = sys(33, 6, mm + 0x5E, 0);
  int rsz_sel = 2; g_hda_rirb_mask = 255;
  if ((rsz_cap & 0x40) != 0) { rsz_sel = 2; g_hda_rirb_mask = 255; }
  else if ((rsz_cap & 0x20) != 0) { rsz_sel = 1; g_hda_rirb_mask = 15; }
  else if ((rsz_cap & 0x10) != 0) { rsz_sel = 0; g_hda_rirb_mask = 1; }
  sys(33, 9, mm + 0x5E, rsz_sel);
  sys(33, 11, mm + 0x50, sys(33, 12, g_hda_rirb, 0));
  sys(33, 11, mm + 0x54, 0);
  sys(33, 10, mm + 0x58, 0x8000);
  sys(33, 10, mm + 0x5A, 1);
  g_hda_rirbrp = 0;
  sys(33, 9, mm + 0x5C, 3);

  // 4. Enumerate codecs from STATESTS to find first AFG with a valid output path
  int found_ok = 0;
  for (int cad = 0; cad < 15 && found_ok == 0; cad++) {
    if ((st & (1 << cad)) == 0) continue;
    int vid = hda_verb(cad, 0, 0xF00, 0);
    if (vid == 0 || vid == -1) continue;
    g_hda_cad = cad; g_hda_codec_id = vid;
    int fgsub = hda_verb(cad, 0, 0xF00, 4);
    int fgs = (fgsub >>> 16) & 255; int fgn = fgsub & 255;
    for (int f = 0; f < fgn && found_ok == 0; f++) {
      int fgnid = fgs + f;
      int fgt = hda_verb(cad, fgnid, 0xF00, 5) & 255;
      if (fgt != 1) continue; // Only Audio Function Group
      g_hda_afg_nid = fgnid;
      hda_verb(cad, fgnid, 0x705, 0); // AFG power D0
      hda_verb(cad, fgnid, 0x7FF, 0);

      g_hda_afg_rst = g_hda_verb_acked;

      for (int rt = 0; rt < 500; rt++) {}

      hda_enum_widgets(cad, fgnid);

      // Select best output pin, plus speaker & HP pins for jack sense
      int best_pri = 99; int best_pin = 0; int best_dev = 0;
      int tmp_path = abi_heap_alloc(64);
      for (int wi = 0; wi < g_hda_wcnt; wi++) {
        int rec = g_hda_wtab + wi * W_STRIDE;
        int nid = r32(rec + 0);
        int wt = (r32(rec + 4) >>> 20) & 15;
        if (wt != 4) continue;
        int pc = r32(rec + 16);
        int pd = r32(rec + 28);
        if (PC_HDA_FIRST_PIN == 1) {
          int pl0 = hda_find_path(nid, tmp_path);
          if (pl0 > 0 && best_pin == 0) {
            best_pin = nid; best_pri = 0; best_dev = (pd >>> 20) & 15;
            g_hda_plen = pl0; hal_memcpy(g_hda_path, tmp_path, pl0 * 4);
          }
          continue;
        }
        if ((pc & 0x10) == 0) continue; // Not output capable
        int pri = hda_pin_priority(pd);
        if (pri >= 99) continue; // Port Connectivity == 1 (no physical conn)
        int pl = hda_find_path(nid, tmp_path);
        if (pl <= 0) continue;
        if (pri == 0 && g_hda_spk_pin == 0) {
          g_hda_spk_pin = nid; g_hda_spk_plen = pl; hal_memcpy(g_hda_spk_path, tmp_path, pl * 4);
        }
        if (pri == 1 && (pc & 4) != 0 && g_hda_hp_pin == 0) {
          g_hda_hp_pin = nid; g_hda_hp_plen = pl; hal_memcpy(g_hda_hp_path, tmp_path, pl * 4);
        }
        if (pri < best_pri || (pri == best_pri && nid < best_pin)) {
          best_pri = pri; best_pin = nid; best_dev = (pd >>> 20) & 15;
          g_hda_plen = pl; hal_memcpy(g_hda_path, tmp_path, pl * 4);
        }
      }
      abi_heap_free(tmp_path);
      if (best_pin != 0) {
        g_hda_pin_nid = best_pin;
        g_hda_pin_dev = best_dev;
        g_hda_dac_nid = r32(g_hda_path);
        found_ok = 1;
      }
    }
  }
  if (found_ok == 0) { g_hda_stage = 6; return; }

  // Determine supported PCM rate (prefer 44100 if DAC or AFG advertises bit 5, else 48000)
  int drec = w_find(g_hda_dac_nid);
  int dpcm = 0; if (drec != 0) dpcm = r32(drec + 8);
  if (dpcm == 0) dpcm = hda_verb(g_hda_cad, g_hda_afg_nid, 0xF00, 10);
  int fmt = 0x0011; g_hda_rate = 48000;
  if (dpcm != 0 && (dpcm & 0x40) == 0) { fmt = 0x4011; g_hda_rate = 44100; }

  // Check initial headphone jack sense if both speaker and HP pins exist
  if (g_hda_hp_pin != 0 && g_hda_spk_pin != 0) {
    int sense = hda_verb(g_hda_cad, g_hda_hp_pin, 0xF09, 0);
    g_hda_hp_plugged = (sense >>> 31) & 1;
    if (g_hda_hp_plugged != 0) {
      g_hda_pin_nid = g_hda_hp_pin; g_hda_dac_nid = r32(g_hda_hp_path);
      g_hda_plen = g_hda_hp_plen; hal_memcpy(g_hda_path, g_hda_hp_path, g_hda_plen * 4);
    }
  }

  // Program chosen path & mute alternate jack-sense path
  g_hda_active = 1;
  hda_apply_vol(50, 0);

  // Configure Output Stream 0 DMA (2 x 16 KB BDL entries)
  int sd = g_hda_sd0;
  sys(33, 9, sd + 0, 1);
  for (int tsr = 0; tsr < 2000; tsr++) { if ((sys(33, 6, sd + 0, 0) & 1) != 0) break; }
  sys(33, 9, sd + 0, 0);
  for (int tsr2 = 0; tsr2 < 2000; tsr2++) { if ((sys(33, 6, sd + 0, 0) & 1) == 0) break; }
  int pcm_phys = sys(33, 12, g_hda_pcm, 0);
  int ioc = 1; if (PC_HDA_NO_IOC == 1) ioc = 0;
  w32(g_hda_bdl + 0, pcm_phys); w32(g_hda_bdl + 4, 0); w32(g_hda_bdl + 8, 16384); w32(g_hda_bdl + 12, ioc);
  w32(g_hda_bdl + 16, pcm_phys + 16384); w32(g_hda_bdl + 20, 0); w32(g_hda_bdl + 24, 16384); w32(g_hda_bdl + 28, ioc);
  sys(33, 11, sd + 0x18, sys(33, 12, g_hda_bdl, 0));
  sys(33, 11, sd + 0x1C, 0);
  sys(33, 11, sd + 0x08, 32768);
  sys(33, 10, sd + 0x0C, 1);
  int sd_fmt = fmt; if (PC_HDA_BAD_CH == 1) sd_fmt = (fmt & 0xFFF0) | 0;
  sys(33, 10, sd + 0x12, sd_fmt);
  sys(33, 9, sd + 2, 0x10);
  sys(33, 13, g_hda_sd0, g_hda_rate, g_hda_bdl, g_hda_pcm);
  sys(33, 14, PC_HDA_NO_IOC, 0);
  g_hda_stage = 9;
}

void hda_sync_info() {
  if (g_hda_info_ptr == 0) return;
  w32(g_hda_info_ptr + 0, g_hda_active);
  w32(g_hda_info_ptr + 4, g_hda_codec_id);
  w32(g_hda_info_ptr + 8, g_hda_dac_nid);
  w32(g_hda_info_ptr + 12, g_hda_plen);
  w32(g_hda_info_ptr + 16, g_hda_pin_nid);
  w32(g_hda_info_ptr + 20, g_hda_rate);
  w32(g_hda_info_ptr + 24, g_hda_eapd_on);
  w32(g_hda_info_ptr + 28, g_hda_stage);
  w32(g_hda_info_ptr + 32, g_hda_hp_plugged);
  w32(g_hda_info_ptr + 36, g_hda_path);
}

int app_hex(int dst, int p, int val) {
  hal_itoa(val, NUM_STR_BUF, 16);
  return abi_srrp_app_str(dst, p, NUM_STR_BUF);
}

int hda_print_status() {
  int ob = abi_heap_alloc(128);
  if (g_hda_active == 0) {
    if (g_hda_stage == 0) { abi_heap_free(ob); return 0; }
    int p = abi_srrp_app_str(ob, 0, "no audio (hda stage=");
    p = abi_srrp_app_int(ob, p, g_hda_stage);
    if (g_hda_stage == 1) p = abi_srrp_app_str(ob, p, " (no PCI 04:03)");
    else if (g_hda_stage == 4) p = abi_srrp_app_str(ob, p, " (no codec)");
    else if (g_hda_stage == 6) p = abi_srrp_app_str(ob, p, " (no output path)");
    w8(ob + p, 0); abi_shell_print(ob); abi_heap_free(ob);
    return 1;
  }
  int p0 = app_hex(ob, abi_srrp_app_str(ob, 0, "HDA "), g_hda_codec_id);
  p0 = abi_srrp_app_int(ob, abi_srrp_app_str(ob, p0, " D"), g_hda_dac_nid);
  p0 = abi_srrp_app_int(ob, abi_srrp_app_str(ob, p0, "->P"), g_hda_pin_nid);
  p0 = abi_srrp_kv(ob, abi_srrp_kv(ob, p0, " Hz=", g_hda_rate), " stage=", g_hda_stage);
  w8(ob + p0, 0); abi_shell_print(ob);
  int p1 = abi_srrp_app_str(ob, 0, "HDA PCI=");
  p1 = app_hex(ob, p1, g_hda_pci_id & 65535); w8(ob + p1, 58); p1 = p1 + 1;
  p1 = app_hex(ob, p1, (g_hda_pci_id >>> 16) & 65535);
  p1 = abi_srrp_app_str(ob, p1, " codec="); p1 = app_hex(ob, p1, g_hda_codec_id);
  w8(ob + p1, 0); abi_shell_print(ob);

  int p2 = abi_srrp_app_str(ob, 0, "pin="); p2 = abi_srrp_app_int(ob, p2, g_hda_pin_nid);
  if (g_hda_pin_dev == 1) p2 = abi_srrp_app_str(ob, p2, "(Spk)");
  else if (g_hda_pin_dev == 2) p2 = abi_srrp_app_str(ob, p2, "(HP)");
  else if (g_hda_pin_dev == 0) p2 = abi_srrp_app_str(ob, p2, "(Line)");
  p2 = abi_srrp_app_str(ob, p2, " path=");
  for (int i = 0; i < g_hda_plen; i++) {
    p2 = abi_srrp_app_int(ob, p2, r32(g_hda_path + i * 4));
    if (i + 1 < g_hda_plen) p2 = abi_srrp_app_str(ob, p2, "->");
  }
  p2 = abi_srrp_kv(ob, p2, " Hz=", g_hda_rate);
  p2 = abi_srrp_kv(ob, p2, " EAPD=", g_hda_eapd_on);
  w8(ob + p2, 0); abi_shell_print(ob);
  abi_heap_free(ob);
  return 1;
}


int hda_pager_step(int vk) {
  if (g_pg_buf == 0) { w32(0x047D54, 0); return 0; }
  if (vk == 27) {
    abi_heap_free(g_pg_buf); g_pg_buf = 0; g_pg_len = 0; g_pg_pos = 0;
    w32(0x047D54, 0); abi_shell_print("-- stopped --");
    return 1;
  }
  int line = abi_heap_alloc(128);
  int lcnt = 0;
  while (g_pg_pos < g_pg_len && lcnt < 7) {
    int lp = 0;
    while (g_pg_pos < g_pg_len && r8(g_pg_buf + g_pg_pos) != 10) {
      if (lp < 126) { w8(line + lp, r8(g_pg_buf + g_pg_pos)); lp = lp + 1; }
      g_pg_pos = g_pg_pos + 1;
    }
    if (g_pg_pos < g_pg_len && r8(g_pg_buf + g_pg_pos) == 10) g_pg_pos = g_pg_pos + 1;
    w8(line + lp, 0);
    abi_shell_print(line);
    lcnt = lcnt + 1;
  }
  abi_heap_free(line);
  if (g_pg_pos < g_pg_len) {
    abi_shell_print("-- more (key, Esc=quit) --");
  } else {
    abi_heap_free(g_pg_buf); g_pg_buf = 0; g_pg_len = 0; g_pg_pos = 0;
    w32(0x047D54, 0);
  }
  return 1;
}

int hda_selftest() {
  if (g_hda_active == 0 || g_hda_pcm == 0 || g_hda_bdl == 0) { abi_shell_print("selftest: no HDA"); return 0; }
  int b = abi_heap_alloc(128);
  int pcm_phys = sys(33, 12, g_hda_pcm, 0);
  int bdl_phys = sys(33, 12, g_hda_bdl, 0);
  int contig = 1;
  for (int pg = 0; pg < 8; pg++) {
    int pp = sys(33, 12, g_hda_pcm + pg * 4096, 0);
    if (pp != pcm_phys + pg * 4096) contig = 0;
    for (int i = 0; i < 2048; i++) {
      w16(g_hda_pcm + pg * 4096 + i * 2, ((pg + 1) << 12) | (i & 0x0FFF));
    }
  }
  int dma_addr = pcm_phys;
  if (PC_HDA_BDL_OFF4K != 0) dma_addr = pcm_phys + 4096;
  w32(g_hda_bdl + 0, dma_addr); w32(g_hda_bdl + 4, 0);
  w32(g_hda_bdl + 8, 4096); w32(g_hda_bdl + 12, 1);
  int bdl_a = r32(g_hda_bdl + 0); int bdl_l = r32(g_hda_bdl + 8); int bdl_i = r32(g_hda_bdl + 12);
  int vm_off = pcm_phys - g_hda_pcm;
  int rb_vm = bdl_a - vm_off;
  int rb_ok = 1;
  if (contig == 0 || bdl_a != pcm_phys) rb_ok = 0;
  for (int k = 0; k < 16; k++) {
    if (r16(rb_vm + k * 2) != (0x1000 | k)) rb_ok = 0;
  }
  sys(33, 9, g_hda_sd0 + 0, 0);
  sys(33, 11, g_hda_sd0 + 0x18, bdl_phys); sys(33, 11, g_hda_sd0 + 0x1C, 0);
  sys(33, 11, g_hda_sd0 + 0x08, 4096); sys(33, 10, g_hda_sd0 + 0x0C, 0);
  int fmt = 0x4011; if (g_hda_rate == 48000) fmt = 0x0011;
  sys(33, 10, g_hda_sd0 + 0x12, fmt);
  sys(33, 11, g_hda_sd0 + 0, 0x00100006);
  int l0 = sys(33, 8, g_hda_sd0 + 4, 0);
  for (int d = 0; d < 200; d++) {}
  int l1 = sys(33, 8, g_hda_sd0 + 4, 0);
  int sts = sys(33, 6, g_hda_sd0 + 3, 0);
  sys(33, 9, g_hda_sd0 + 0, 0);

  int p = abi_srrp_app_str(b, 0, "ST vm="); p = app_hex(b, p, g_hda_pcm);
  p = abi_srrp_app_str(b, p, " phys="); p = app_hex(b, p, pcm_phys);
  p = abi_srrp_app_str(b, p, " bdl="); p = app_hex(b, p, bdl_phys);
  p = abi_srrp_app_str(b, p, " cg="); p = abi_srrp_app_int(b, p, contig);
  w8(b + p, 0); abi_shell_print(b);

  p = abi_srrp_app_str(b, 0, "BDL0="); p = app_hex(b, p, bdl_a);
  p = abi_srrp_app_str(b, p, " len="); p = app_hex(b, p, bdl_l);
  p = abi_srrp_app_str(b, p, " ioc="); p = abi_srrp_app_int(b, p, bdl_i);
  p = abi_srrp_app_str(b, p, " LPIB="); p = app_hex(b, p, l0);
  w8(b + p, 44); p = p + 1; p = app_hex(b, p, l1);
  p = abi_srrp_app_str(b, p, " STS="); p = app_hex(b, p, sts);
  if (rb_ok != 0) p = abi_srrp_app_str(b, p, " PASS");
  else p = abi_srrp_app_str(b, p, " FAIL");
  w8(b + p, 0); abi_shell_print(b);
  abi_heap_free(b);
  return rb_ok;
}

int hda_dump_file(int path_arg) {
  if (path_arg != 0 && r8(path_arg) == 45 && r8(path_arg + 1) == 114) {
    hda_init(); hda_sync_info();
    return 1;
  }
  if (g_hda_mmio == 0 || g_hda_statests == 0) return 0;
  int buf = abi_heap_alloc(12288);
  if (buf == 0) return 0;
  int p = abi_srrp_app_str(buf, 0, "# SpiralOS HDA Codec Dump v1\nPCI=");
  p = app_hex(buf, p, g_hda_pci_id);
  p = abi_srrp_app_str(buf, p, " STATESTS="); p = app_hex(buf, p, g_hda_statests);
  w8(buf + p, 10); p = p + 1;

  for (int cad = 0; cad < 15; cad++) {
    if ((g_hda_statests & (1 << cad)) == 0) continue;
    int vid = hda_verb(cad, 0, 0xF00, 0);
    int rev = hda_verb(cad, 0, 0xF00, 2);
    int fgsub = hda_verb(cad, 0, 0xF00, 4);
    int fgs = (fgsub >>> 16) & 255; int fgn = fgsub & 255;
    p = abi_srrp_app_str(buf, p, "CODEC "); p = abi_srrp_app_int(buf, p, cad);
    p = abi_srrp_app_str(buf, p, " VID="); p = app_hex(buf, p, vid);
    p = abi_srrp_app_str(buf, p, " REV="); p = app_hex(buf, p, rev);
    p = abi_srrp_app_str(buf, p, " FGS="); p = app_hex(buf, p, fgsub);
    w8(buf + p, 10); p = p + 1;
    for (int f = 0; f < fgn; f++) {
      int fgnid = fgs + f;
      int fgt = hda_verb(cad, fgnid, 0xF00, 5);
      int fgcap = hda_verb(cad, fgnid, 0xF00, 8);
      int fgpcm = hda_verb(cad, fgnid, 0xF00, 10);
      int fgfmt = hda_verb(cad, fgnid, 0xF00, 11);
      int wsub = hda_verb(cad, fgnid, 0xF00, 4);
      p = abi_srrp_app_str(buf, p, "FG "); p = abi_srrp_app_int(buf, p, fgnid);
      p = abi_srrp_app_str(buf, p, " TYPE="); p = app_hex(buf, p, fgt);
      p = abi_srrp_app_str(buf, p, " CAP="); p = app_hex(buf, p, fgcap);
      p = abi_srrp_app_str(buf, p, " PCM="); p = app_hex(buf, p, fgpcm);
      p = abi_srrp_app_str(buf, p, " FMT="); p = app_hex(buf, p, fgfmt);
      p = abi_srrp_app_str(buf, p, " NODES="); p = app_hex(buf, p, wsub);
      w8(buf + p, 10); p = p + 1;
      int ws = (wsub >>> 16) & 255; int wn = wsub & 255;
      if (wn > 64) wn = 64;
      for (int i = 0; i < wn && p < 11500; i++) {
        int nid = ws + i;
        int wcap = hda_verb(cad, nid, 0xF00, 9);
        int wpcm = hda_verb(cad, nid, 0xF00, 10);
        int wfmt = hda_verb(cad, nid, 0xF00, 11);
        int wpc  = hda_verb(cad, nid, 0xF00, 12);
        int wia  = hda_verb(cad, nid, 0xF00, 13);
        int woa  = hda_verb(cad, nid, 0xF00, 18);
        int wpd  = hda_verb(cad, nid, 0xF1C, 0);
        int wcl  = hda_verb(cad, nid, 0xF00, 14);
        p = abi_srrp_app_str(buf, p, "W "); p = abi_srrp_app_int(buf, p, nid);
        p = abi_srrp_app_str(buf, p, " CAP="); p = app_hex(buf, p, wcap);
        p = abi_srrp_app_str(buf, p, " PCM="); p = app_hex(buf, p, wpcm);
        p = abi_srrp_app_str(buf, p, " FMT="); p = app_hex(buf, p, wfmt);
        p = abi_srrp_app_str(buf, p, " PCAP="); p = app_hex(buf, p, wpc);
        p = abi_srrp_app_str(buf, p, " IN="); p = app_hex(buf, p, wia);
        p = abi_srrp_app_str(buf, p, " OUT="); p = app_hex(buf, p, woa);
        p = abi_srrp_app_str(buf, p, " DEF="); p = app_hex(buf, p, wpd);
        p = abi_srrp_app_str(buf, p, " CLEN="); p = app_hex(buf, p, wcl);
        int nent = wcl & 127; int is_l = (wcl >>> 7) & 1;
        int stp = 4; if (is_l != 0) stp = 2;
        if (nent > 0) {
          p = abi_srrp_app_str(buf, p, " CL=");
          for (int off = 0; off < nent; off = off + stp) {
            if (off > 0) { w8(buf + p, 44); p = p + 1; }
            p = app_hex(buf, p, hda_verb(cad, nid, 0xF02, off));
          }
        }
        w8(buf + p, 10); p = p + 1;
      }
    }
  }
  if (path_arg != 0 && r8(path_arg) == 45 && r8(path_arg + 1) == 0) {
    if (g_pg_buf != 0) abi_heap_free(g_pg_buf);
    g_pg_buf = buf; g_pg_len = p; g_pg_pos = 0;
    w32(0x047D54, 1);
    hda_pager_step(0);
    return 1;
  }
  int dst = path_arg;
  if (dst == 0 || r8(dst) == 0) {
    abi_fat_select_path("/store");
    if (abi_fat_ensure() == 0) dst = "/store/hda.txt";
    else dst = "/home/hda.txt";
  }
  int rc = -1;
  int is_fat = 0;
  if (r8(dst) == 47 && r8(dst + 1) == 115 && r8(dst + 2) == 104 && r8(dst + 3) == 101 && r8(dst + 4) == 108 && r8(dst + 5) == 102 && r8(dst + 6) == 47) is_fat = 1;
  if (r8(dst) == 47 && r8(dst + 1) == 115 && r8(dst + 2) == 116 && r8(dst + 3) == 111 && r8(dst + 4) == 114 && r8(dst + 5) == 101 && r8(dst + 6) == 47) is_fat = 1;
  if (is_fat != 0) {
    abi_fat_select_path(dst);
    if (abi_fat_ensure() == 0) rc = abi_fat_write(dst, buf, p);
    else rc = -5;
  } else {
    rc = abi_fs_write(dst, buf, p);
  }
  abi_heap_free(buf);
  if (rc >= 0) abi_shell_print(dst);
  else abi_shell_print("hdadump write err");
  return 1;
}

int hda_print_info() {
  if (g_hda_active == 0) { abi_shell_print("hdainfo: no HDA"); return 0; }
  int b = abi_heap_alloc(128);
  int ctl = 0; int lpib = 0;
  if (PC_HDAINFO_FAKE == 0 && g_hda_sd0 != 0) {
    ctl = sys(33, 8, g_hda_sd0 + 0x00, 0);
    lpib = sys(33, 8, g_hda_sd0 + 0x04, 0);
  }
  int p = 0;
  p = abi_srrp_app_str(b, p, "HDA VID="); p = app_hex(b, p, g_hda_codec_id);
  int sts = (ctl >>> 24) & 0xFF;
  p = abi_srrp_app_str(b, p, " CTL="); p = app_hex(b, p, ctl & 0xFFFFFF);
  p = abi_srrp_app_str(b, p, " STS="); p = app_hex(b, p, sts);
  p = abi_srrp_app_str(b, p, " LPIB="); p = app_hex(b, p, lpib);
  w8(b + p, 0); abi_shell_print(b);
  p = 0;
  p = abi_srrp_app_str(b, p, "AFG_RST="); p = abi_srrp_app_int(b, p, g_hda_afg_rst);
  p = abi_srrp_app_str(b, p, " FIFOE="); p = abi_srrp_app_int(b, p, (sts >>> 3) & 1);
  p = abi_srrp_app_str(b, p, " DESE="); p = abi_srrp_app_int(b, p, (sts >>> 4) & 1);
  p = abi_srrp_app_str(b, p, " BCIS="); p = abi_srrp_app_int(b, p, (sts >>> 2) & 1);
  p = abi_srrp_app_str(b, p, " underruns="); p = abi_srrp_app_int(b, p, g_hda_underruns);
  w8(b + p, 0); abi_shell_print(b);

  int gcnt = 0; int gdat = 0; int gmsk = 0; int gdir = 0;
  if (PC_HDAINFO_FAKE == 0) {
    gcnt = hda_verb(g_hda_cad, g_hda_afg_nid, 0xF00, 0x11);
    gdat = hda_verb(g_hda_cad, g_hda_afg_nid, 0xF15, 0);
    gmsk = hda_verb(g_hda_cad, g_hda_afg_nid, 0xF16, 0);
    gdir = hda_verb(g_hda_cad, g_hda_afg_nid, 0xF17, 0);
  }
  p = 0;
  p = abi_srrp_app_str(b, p, "GPIO CNT="); p = app_hex(b, p, gcnt);
  p = abi_srrp_app_str(b, p, " DATA="); p = app_hex(b, p, gdat);
  p = abi_srrp_app_str(b, p, " MASK="); p = app_hex(b, p, gmsk);
  p = abi_srrp_app_str(b, p, " DIR="); p = app_hex(b, p, gdir);
  w8(b + p, 0); abi_shell_print(b);

  for (int i = 0; i < g_hda_plen; i++) {
    int nid = r32(g_hda_path + i * 4);
    int ol = 0; int orr = 0; int il = 0; int ir = 0;
    if (PC_HDAINFO_FAKE == 0) {
      ol = hda_verb(g_hda_cad, nid, 0xB, 0xA000) & 0xFF;
      orr = hda_verb(g_hda_cad, nid, 0xB, 0x8000) & 0xFF;
      il = hda_verb(g_hda_cad, nid, 0xB, 0x2000) & 0xFF;
      ir = hda_verb(g_hda_cad, nid, 0xB, 0x0000) & 0xFF;
    } else {
      ol = 0x1F; orr = 0x1F;
    }
    p = 0;
    p = abi_srrp_app_str(b, p, "NODE "); p = abi_srrp_app_int(b, p, nid);
    p = abi_srrp_app_str(b, p, " OL="); p = app_hex(b, p, ol);
    p = abi_srrp_app_str(b, p, " OR="); p = app_hex(b, p, orr);
    p = abi_srrp_app_str(b, p, " IL="); p = app_hex(b, p, il);
    p = abi_srrp_app_str(b, p, " IR="); p = app_hex(b, p, ir);
    w8(b + p, 0); abi_shell_print(b);
  }

  for (int wi = 0; wi < g_hda_wcnt; wi++) {
    int rec = g_hda_wtab + wi * W_STRIDE;
    int nid = r32(rec + 0);
    int wtype = (r32(rec + 4) >>> 20) & 15;
    int pcap = r32(rec + 16);
    int dcfg = r32(rec + 28);
    if (wtype == 4 && ((dcfg >>> 30) & 3) != 1 && (pcap & 0x10) != 0) {
      int pctl = 0x40; int peapd = 2; int psense = 0;
      if (PC_HDAINFO_FAKE == 0) {
        pctl = hda_verb(g_hda_cad, nid, 0xF07, 0) & 0xFF;
        peapd = hda_verb(g_hda_cad, nid, 0xF0C, 0) & 0xFF;
        psense = hda_verb(g_hda_cad, nid, 0xF09, 0);
      }
      int dev = (dcfg >>> 20) & 15;
      p = 0;
      p = abi_srrp_app_str(b, p, "PIN "); p = abi_srrp_app_int(b, p, nid);
      p = abi_srrp_app_str(b, p, " CTL="); p = app_hex(b, p, pctl);
      p = abi_srrp_app_str(b, p, " EAPD="); p = app_hex(b, p, peapd);
      p = abi_srrp_app_str(b, p, " JS="); p = app_hex(b, p, (psense >>> 31) & 1);
      p = abi_srrp_app_str(b, p, " DEF="); p = app_hex(b, p, dcfg);
      p = abi_srrp_app_str(b, p, " DEV="); p = abi_srrp_app_int(b, p, dev);
      w8(b + p, 0); abi_shell_print(b);
    }
  }
  abi_heap_free(b);
  return 1;
}

void app_init(int abi, int arg0) {
  if (arg0 == -1) return;
  g_hda_info_ptr = arg0;
  if (hal_info(0) != 2) { g_hda_stage = 0; hda_sync_info(); return; }
  g_hda_wtab = abi_heap_alloc(MAX_WIDGETS * W_STRIDE);
  g_hda_path = abi_heap_alloc(64);
  g_hda_hp_path = abi_heap_alloc(64);
  g_hda_spk_path = abi_heap_alloc(64);
  g_hda_bfs_q = abi_heap_alloc(512);
  g_hda_bfs_vis = abi_heap_alloc(256);
  g_hda_bfs_par = abi_heap_alloc(512);
  hda_init();
  hda_sync_info();
}
void app_draw(int x, int y, int w, int h) {}
void app_click(int wid, int rx, int ry) {}
void app_tick() { hda_poll_jack_sense(); }
int app_key(int op, int a, int b) {
  // Backwards-compatible call from audio_apply_hw: icall(vol, mute, 0, g_hda_mod_fn)
  // Distinguish our new opcodes (10=audio status, 11=hdadump, 12=jack sense poll) via b == 0x5A5A or op == 10..12 when a/b match
  // Wait: vol is 0..100 and mute is 0..1, so in audio.sp let's pass b = 0 for vol, or use op = 1000+ for new ops!
  if (op == 1010) return hda_print_status();
  if (op == 1011) return hda_dump_file(a);
  if (op == 1012) { hda_poll_jack_sense(); return g_hda_hp_plugged; }
  if (op == 1013) return hda_print_info();
  if (op == 1014) return hda_pager_step(a);
  if (op == 1015) return hda_selftest();
  hda_apply_vol(op, a);
  hda_sync_info();
  return 1;
}
