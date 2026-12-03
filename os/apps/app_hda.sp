import "/src/app_abi.sp";
int g_hda_info_ptr; int g_hda_cad; int g_hda_amp_steps;
// Intel High Definition Audio (HDA 1.0a) — PCI Class 04:03 (SB16 probed first)
// Supports ICH6 (8086:2668 / QEMU), ICH9 (Toshiba), and Hummingbird HDA.
const HDA_ENABLE         = 1;
const PC_HDA_NO_IOC      = 0;
const PC_HDA_BAD_CH      = 0;
const PC_HDA_CORBWP_OFF1 = 0;
const PC_HDA_NO_RINTFL   = 0;

int g_hda_active; int g_hda_mmio; int g_hda_sd0; int g_hda_corb; int g_hda_rirb; int g_hda_bdl; int g_hda_pcm;
int g_hda_corbwp; int g_hda_corb_mask; int g_hda_rirbrp; int g_hda_rirb_mask;
int g_hda_cad; int g_hda_codec_id;
int g_hda_pin_nid; int g_hda_mix_nid; int g_hda_dac_nid; int g_hda_eapd_on; int g_hda_rate; int g_hda_stage;

int hda_verb(int cad, int nid, int verb, int param) {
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
      if (PC_HDA_NO_RINTFL == 0) sys(33, 9, g_hda_mmio + 0x5D, 5); // W1C RINTFL (bit 0) + RIRBOIS (bit 2)
      return resp;
    }
  }
  return 0;
}

void hda_apply_vol(int vol_pct, int muted) {
  if (g_hda_dac_nid == 0) return;
  if (vol_pct < 0) vol_pct = 0; if (vol_pct > 100) vol_pct = 100;
  int pay = 0xB080; // Output Amp L+R, Mute=1
  if (muted == 0 && vol_pct > 0) {
    int st = (g_hda_amp_steps * vol_pct) / 100;
    if (st > 127) st = 127;
    pay = 0xB000 | st;
  }
  hda_verb(g_hda_cad, g_hda_dac_nid, 3, pay);
  if (g_hda_mix_nid != 0) hda_verb(g_hda_cad, g_hda_mix_nid, 3, pay);
  if (g_hda_pin_nid != 0) hda_verb(g_hda_cad, g_hda_pin_nid, 3, pay);
}

void hda_init() {
  g_hda_active = 0; g_hda_codec_id = 0; g_hda_pin_nid = 0; g_hda_mix_nid = 0; g_hda_dac_nid = 0;
  g_hda_eapd_on = 0; g_hda_rate = 0; g_hda_stage = 0;
  if (HDA_ENABLE == 0 || hal_info(0) != 2 || hal_audio_info(0) != 0) return;
  int hdl = sys(29, 4, 3, 0);
  if (hdl < 0) { g_hda_stage = 1; return; }
  int mm = sys(32, hdl, 0, 0);
  if (mm == 0 || mm == -1) { g_hda_stage = 2; return; }
  // Claim HDA controller: enable Memory Space (bit 1) + Bus Master (bit 2)
  sys(31, hdl, 4, sys(30, hdl, 4) | 6);
  g_hda_mmio = mm;

  // Dynamic Output Stream 0 offset from GCAP (0x00): 0x80 + ISS * 0x20
  int gcap = sys(33, 7, mm + 0, 0);
  int iss = (gcap >>> 8) & 15;
  g_hda_sd0 = mm + 0x80 + iss * 0x20;

  // 1. Controller reset (GCTL.CRST 0 -> 1)
  sys(33, 11, mm + 8, 0);
  for (int t0 = 0; t0 < 5000; t0++) { if ((sys(33, 8, mm + 8, 0) & 1) == 0) break; }
  sys(33, 11, mm + 8, 1);
  for (int t1 = 0; t1 < 5000; t1++) { if ((sys(33, 8, mm + 8, 0) & 1) != 0) break; }
  if ((sys(33, 8, mm + 8, 0) & 1) == 0) { g_hda_stage = 3; return; }

  // 2. Wait >= 521 us (poll STATESTS up to 10 ms) for codecs to assert presence
  int st = 0;
  int t_st = hal_time();
  for (int sw = 0; sw < 20000; sw++) {
    st = sys(33, 7, mm + 0x0E, 0) & 0x7FFF;
    if (st != 0 && (hal_time() - t_st >= 1 || sw > 500)) break;
    if (hal_time() - t_st > 15) break;
  }
  int cad = -1;
  for (int c = 0; c < 15; c++) { if ((st & (1 << c)) != 0) { cad = c; break; } }
  if (cad < 0) { g_hda_stage = 4; return; }
  g_hda_cad = cad;

  // 3. Allocate 128-byte aligned CORB (1K), RIRB (2K), BDL (128B), PCM DMA buffer (32K)
  int raw = abi_heap_alloc(36864);
  if (raw == 0) { g_hda_stage = 5; return; }
  int al = (raw + 127) & (~127);
  g_hda_corb = al; g_hda_rirb = al + 1024; g_hda_bdl = al + 3072; g_hda_pcm = al + 3584;
  hal_memset(al, 0, 3584);

  // Stop CORB & wait for DMA stop, configure CORBSIZE (0x4E)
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
  // Proper CORBRP reset handshake (HDA 1.0a §3.3.20)
  sys(33, 10, mm + 0x4A, 0x8000);
  for (int tr1 = 0; tr1 < 2000; tr1++) { if ((sys(33, 7, mm + 0x4A, 0) & 0x8000) != 0) break; }
  sys(33, 10, mm + 0x4A, 0);
  for (int tr2 = 0; tr2 < 2000; tr2++) { if ((sys(33, 7, mm + 0x4A, 0) & 0x8000) == 0) break; }
  sys(33, 10, mm + 0x48, 0);
  g_hda_corbwp = 0;
  sys(33, 9, mm + 0x4C, 2); // CORBDMAEN (bit 1)

  // Stop RIRB & wait for DMA stop, configure RIRBSIZE (0x5E) and RINTCNT (0x5A)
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
  sys(33, 10, mm + 0x5A, 1);      // RINTCNT = 1
  sys(33, 10, mm + 0x58, 0x8000); // RIRBWPRST
  g_hda_rirbrp = 0;
  sys(33, 11, mm + 0x20, 0);      // INTCTL = 0 (GIE/CIE off: polled, no CPU IRQ)
  sys(33, 9, mm + 0x5C, 3);       // RIRBDMAEN (bit 1) | RINTCTL (bit 0, sets RINTFL on QEMU)

  // 4. Query Codec Vendor/Device ID & AFG
  g_hda_codec_id = hda_verb(cad, 0, 0xF00, 0);
  if (g_hda_codec_id == 0 || g_hda_codec_id == -1) { g_hda_stage = 5; return; }
  int rs = hda_verb(cad, 0, 0xF00, 4);
  int fs = (rs >>> 16) & 255; int fc = rs & 255; int afg = 0;
  for (int fi = 0; fi < fc; fi++) { if ((hda_verb(cad, fs + fi, 0xF00, 5) & 255) == 1) { afg = fs + fi; break; } }
  if (afg == 0) { g_hda_stage = 6; return; }
  hda_verb(cad, afg, 0x705, 0);
  int afg_pcm = hda_verb(cad, afg, 0xF00, 10);

  // 5. Widget graph walk: pick best output pin (Speaker/HP first, then Line Out)
  int ws = hda_verb(cad, afg, 0xF00, 4);
  int w0 = (ws >>> 16) & 255; int wc = ws & 255;
  int bp = 0; int bpr = 0; int bpc = 0; int bdv = 0;
  for (int wi = 0; wi < wc; wi++) {
    int nid = w0 + wi;
    if (((hda_verb(cad, nid, 0xF00, 9) >>> 20) & 15) != 4) continue;
    int pc = hda_verb(cad, nid, 0xF00, 12);
    if ((pc & 16) == 0) continue; // Must support output
    int cf = hda_verb(cad, nid, 0xF1C, 0);
    if (((cf >>> 30) & 3) == 1) continue; // No physical connection
    int dv = (cf >>> 20) & 15; int pr = 0;
    if (dv == 1 || dv == 2) pr = 3; // Speaker or Headphone
    else if (dv == 0) pr = 2;       // Line Out
    if (pr > bpr) { bpr = pr; bp = nid; bpc = pc; bdv = dv; }
  }
  if (bp == 0) { g_hda_stage = 7; return; }

  // Walk upstream from bp along connection list(s) to a DAC (type 0)
  int cur = bp; int mix = 0; int dac = 0;
  for (int hp = 0; hp < 4; hp++) {
    int clen = hda_verb(cad, cur, 0xF00, 14) & 127;
    if (clen == 0) break;
    int clist = hda_verb(cad, cur, 0xF02, 0);
    int found_nx = 0;
    for (int ci = 0; ci < clen && ci < 4; ci++) {
      int nx = (clist >>> (ci * 8)) & 127;
      if (nx == 0) continue;
      int nt = (hda_verb(cad, nx, 0xF00, 9) >>> 20) & 15;
      if (nt == 0) { dac = nx; found_nx = nx; break; }
      if (found_nx == 0 && (nt == 2 || nt == 3)) { mix = nx; found_nx = nx; }
    }
    if (dac != 0 || found_nx == 0) break;
    cur = found_nx;
  }
  if (dac == 0) { g_hda_stage = 8; return; }
  g_hda_pin_nid = bp; g_hda_mix_nid = mix; g_hda_dac_nid = dac;

  // 6. Power up, set safe ~50% amp gain (from Output Amp Caps), enable Pin + EAPD
  g_hda_cad = cad;
  int acap = hda_verb(cad, dac, 0xF00, 0x12);
  if (acap == 0) acap = hda_verb(cad, afg, 0xF00, 0x12);
  g_hda_amp_steps = (acap >>> 8) & 0x7F;
  if (g_hda_amp_steps <= 0) g_hda_amp_steps = 63;
  hda_verb(cad, dac, 0x705, 0);
  if (mix != 0) hda_verb(cad, mix, 0x705, 0);
  hda_verb(cad, bp, 0x705, 0);
  hda_apply_vol(50, 0);
  int pctl = 0x40; if (bdv == 2) pctl = 0xC0;
  hda_verb(cad, bp, 0x707, pctl);
  if ((bpc & 0x10000) != 0) { hda_verb(cad, bp, 0x70C, 2); g_hda_eapd_on = 1; }

  // 7. Pick supported rate (48,000 Hz or 44,100 Hz) & program stream format
  int dpcm = hda_verb(cad, dac, 0xF00, 10);
  if (dpcm == 0) dpcm = afg_pcm;
  int rate = 48000; int fmt = 0x0011;
  if ((dpcm & 64) == 0 && (dpcm & 32) != 0) { rate = 44100; fmt = 0x4011; }
  if (PC_HDA_BAD_CH == 1) fmt = fmt & (~15);
  g_hda_rate = rate;
  hda_verb(cad, dac, 0x706, 0x10);
  hda_verb(cad, dac, 2, fmt);
  sys(33, 10, g_hda_sd0 + 0x12, fmt);
  // Register SD0 base address (mmio + 0x80 + ISS*0x20) with x86 core
  sys(33, 13, g_hda_sd0, rate, g_hda_bdl, g_hda_pcm);
  sys(33, 14, PC_HDA_NO_IOC, 0);
  g_hda_stage = 9;
  g_hda_active = 1;
}

void app_init(int abi, int arg0) {
  g_hda_info_ptr = arg0;
  hda_init();
  if (g_hda_info_ptr != 0) {
    w32(g_hda_info_ptr + 0, g_hda_active);
    w32(g_hda_info_ptr + 4, g_hda_codec_id);
    w32(g_hda_info_ptr + 8, g_hda_dac_nid);
    w32(g_hda_info_ptr + 12, g_hda_mix_nid);
    w32(g_hda_info_ptr + 16, g_hda_pin_nid);
    w32(g_hda_info_ptr + 20, g_hda_rate);
    w32(g_hda_info_ptr + 24, g_hda_eapd_on);
    w32(g_hda_info_ptr + 28, g_hda_stage);
  }
}
void app_draw(int x, int y, int w, int h) {}
void app_click(int wid, int rx, int ry) {}
void app_tick() {}
void app_key(int vol_pct, int muted, int c) { if (g_hda_active != 0) hda_apply_vol(vol_pct, muted); }
