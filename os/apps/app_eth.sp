import "/src/app_abi.sp";
int g_eth_info_ptr;
// SpiralOS 1.8 — Ethernet Drivers (RTL8139 + RTL8169/8101E) & IPv4 Stack (/src/eth.sp)
// Studio: ConsciousNode SoftWorks · Licence: MIT
const ETH_ENABLE_RTL8139   = 1;
const ETH_ENABLE_RTL8169   = 1;
const PC_RTL8139_BAD_RXPTR = 0;
const PC_RTL8169_NO_OWN    = 0;
const PC_ARP_WRONG_MAC     = 0;
const PC_ICMP_BAD_LEN      = 0;

int g_eth_type; int g_eth_pci_hdl; int g_eth_io_base; int g_eth_mmio_base;
int g_eth_chip_ver; int g_eth_link; int g_eth_speed; int g_eth_mac_buf;
int g_eth_rx_cnt; int g_eth_tx_cnt; int g_eth_err_cnt; int g_ip_frag_drops;
int g_r8139_rx_buf; int g_r8139_tx_buf; int g_r8139_rx_off; int g_r8139_tx_slot;
int g_r8169_rx_desc; int g_r8169_tx_desc; int g_r8169_rx_bufs; int g_r8169_tx_bufs;
int g_r8169_rx_idx; int g_r8169_tx_idx;
int g_eth_frame_tx; int g_eth_frame_rx; int g_arp_tab;
int g_ip_addr; int g_ip_mask; int g_ip_gw; int g_dhcp_ok; int g_dhcp_state;
int g_dhcp_xid; int g_dhcp_offer_ip; int g_dhcp_srv_ip;
int g_ping_wait_seq; int g_ping_got_reply; int g_ping_t0; int g_ping_rtt;
int g_eth_snet_rx_buf; int g_eth_snet_rx_len;

int e_r16(int p) { return (r8(p) << 8) | r8(p + 1); }
void e_w16(int p, int v) { w8(p, (v >>> 8) & 255); w8(p + 1, v & 255); }
int e_r32(int p) { return (r8(p) << 24) | (r8(p + 1) << 16) | (r8(p + 2) << 8) | r8(p + 3); }
void e_w32(int p, int v) { w8(p, (v >>> 24) & 255); w8(p + 1, (v >>> 16) & 255); w8(p + 2, (v >>> 8) & 255); w8(p + 3, v & 255); }

int eth_cksum16(int ptr, int len) {
  int s = 0; int i = 0;
  while (i + 1 < len) { s = s + ((r8(ptr + i) << 8) | r8(ptr + i + 1)); i = i + 2; }
  if ((len & 1) != 0) s = s + (r8(ptr + len - 1) << 8);
  while ((s >>> 16) != 0) s = (s & 65535) + (s >>> 16);
  return (~s) & 65535;
}

void rtl8139_init(int hdl) {
  int io = sys(32, hdl, 0, 0);
  if (io <= 0) return;
  sys(31, hdl, 4, sys(30, hdl, 4) | 7);
  g_eth_io_base = io;
  sys(33, 3, io + 0x52, 0);
  sys(33, 3, io + 0x37, 0x10);
  for (int t = 0; t < 1000; t++) { if ((sys(33, 0, io + 0x37, 0) & 0x10) == 0) break; }
  for (int m = 0; m < 6; m++) w8(g_eth_mac_buf + m, sys(33, 0, io + m, 0));
  g_r8139_rx_buf = abi_heap_alloc(12288);
  g_r8139_tx_buf = abi_heap_alloc(8192);
  hal_memset(g_r8139_rx_buf, 0, 12288);
  g_r8139_rx_off = 0; g_r8139_tx_slot = 0;
  sys(33, 5, io + 0x30, sys(33, 12, g_r8139_rx_buf, 0));
  sys(33, 4, io + 0x3C, 5);
  sys(33, 5, io + 0x44, 0x8F);
  sys(33, 3, io + 0x37, 0x0C);
  g_eth_type = 1; g_eth_link = 1; g_eth_speed = 100;
  g_eth_chip_ver = (sys(33, 2, io + 0x40, 0) >>> 24) & 127;
}

void rtl8169_init(int hdl) {
  int mm = sys(32, hdl, 1, 0);
  if (mm == 0) mm = sys(32, hdl, 2, 0);
  if (mm == 0 || mm == -1) return;
  sys(31, hdl, 4, sys(30, hdl, 4) | 7);
  g_eth_mmio_base = mm;
  sys(33, 9, mm + 0x37, 0x10);
  for (int t = 0; t < 1000; t++) { if ((sys(33, 6, mm + 0x37, 0) & 0x10) == 0) break; }
  for (int m = 0; m < 6; m++) w8(g_eth_mac_buf + m, sys(33, 6, mm + m, 0));
  g_eth_chip_ver = (sys(33, 8, mm + 0x40, 0) >>> 20) & 0x7CF;
  sys(33, 11, mm + 0x60, 0x80001200);
  int ps = sys(33, 6, mm + 0x6C, 0);
  if ((ps & 2) != 0) g_eth_link = 1; else g_eth_link = 0;
  g_eth_speed = 100;
  int raw = abi_heap_alloc(4096 + 40 * 2048);
  int al = (raw + 255) & (~255);
  g_r8169_rx_desc = al; g_r8169_tx_desc = al + 512;
  g_r8169_rx_bufs = al + 1024; g_r8169_tx_bufs = al + 1024 + 32 * 2048;
  hal_memset(al, 0, 1024);
  for (int i = 0; i < 32; i++) {
    int d = g_r8169_rx_desc + i * 16;
    int o = 0x80000640; if (i == 31) o = o | 0x40000000;
    w32(d, o); w32(d + 8, sys(33, 12, g_r8169_rx_bufs + i * 2048, 0));
  }
  for (int j = 0; j < 8; j++) {
    int td = g_r8169_tx_desc + j * 16;
    if (j == 7) w32(td, 0x40000000);
    w32(td + 8, sys(33, 12, g_r8169_tx_bufs + j * 2048, 0));
  }
  g_r8169_rx_idx = 0; g_r8169_tx_idx = 0;
  sys(33, 10, mm + 0xDA, 0x0600);
  sys(33, 11, mm + 0xE4, sys(33, 12, g_r8169_rx_desc, 0));
  sys(33, 11, mm + 0xE8, 0);
  sys(33, 11, mm + 0x20, sys(33, 12, g_r8169_tx_desc, 0));
  sys(33, 11, mm + 0x24, 0);
  sys(33, 11, mm + 0x44, 0xE70F);
  sys(33, 10, mm + 0x3C, 5);
  sys(33, 9, mm + 0x37, 0x0C);
  g_eth_type = 2;
}

int eth_tx_raw(int buf, int len) {
  if (g_eth_type == 0 || len < 14 || len > 1518) return -1;
  int pad = len; if (pad < 60) pad = 60;
  if (g_eth_type == 1) {
    int sl = g_r8139_tx_slot & 3;
    int dst = g_r8139_tx_buf + sl * 2048;
    hal_memcpy(dst, buf, len);
    if (pad > len) hal_memset(dst + len, 0, pad - len);
    sys(33, 5, g_eth_io_base + 0x20 + sl * 4, sys(33, 12, dst, 0));
    sys(33, 5, g_eth_io_base + 0x10 + sl * 4, pad & 0x1FFF);
    g_r8139_tx_slot = (sl + 1) & 3;
  } else {
    int ix = g_r8169_tx_idx & 7;
    int dst2 = g_r8169_tx_bufs + ix * 2048;
    hal_memcpy(dst2, buf, len);
    if (pad > len) hal_memset(dst2 + len, 0, pad - len);
    int opts = 0xB0000000 | (pad & 0x3FFF);
    if (ix == 7) opts = opts | 0x40000000;
    w32(g_r8169_tx_desc + ix * 16, opts);
    sys(33, 9, g_eth_mmio_base + 0x38, 0x40);
    g_r8169_tx_idx = (ix + 1) & 7;
  }
  g_eth_tx_cnt = g_eth_tx_cnt + 1;
  return pad;
}

int eth_rx_raw(int dst, int max_len) {
  if (g_eth_type == 1) {
    int io = g_eth_io_base;
    if ((sys(33, 0, io + 0x37, 0) & 1) != 0) return 0;
    int off = g_r8139_rx_off & 8191;
    int st = r8(g_r8139_rx_buf + off) | (r8(g_r8139_rx_buf + ((off + 1) & 8191)) << 8);
    int pl = r8(g_r8139_rx_buf + ((off + 2) & 8191)) | (r8(g_r8139_rx_buf + ((off + 3) & 8191)) << 8);
    int pay = pl - 4; int ok = 1;
    if ((st & 1) == 0 || pl < 18 || pl > 1522 || pay > max_len) { ok = 0; g_eth_err_cnt = g_eth_err_cnt + 1; }
    else { int p = (off + 4) & 8191; for (int i = 0; i < pay; i++) { w8(dst + i, r8(g_r8139_rx_buf + p)); p = (p + 1) & 8191; } }
    if (PC_RTL8139_BAD_RXPTR == 1) g_r8139_rx_off = (off + pl) & 8191;
    else g_r8139_rx_off = ((off + pl + 7) & (~3)) & 8191;
    sys(33, 4, io + 0x38, (g_r8139_rx_off - 16) & 65535);
    sys(33, 4, io + 0x3E, 1);
    if (ok == 0) return -1;
    g_eth_rx_cnt = g_eth_rx_cnt + 1; return pay;
  }
  if (g_eth_type == 2) {
    int ix = g_r8169_rx_idx & 31;
    int rd = g_r8169_rx_desc + ix * 16;
    int opts = r32(rd);
    if ((opts & 0x80000000) != 0) return 0;
    int pl2 = opts & 0x3FFF; int pay2 = pl2 - 4; int ok2 = 1;
    if (pl2 < 18 || pl2 > 1522 || pay2 > max_len) { ok2 = 0; g_eth_err_cnt = g_eth_err_cnt + 1; }
    else hal_memcpy(dst, g_r8169_rx_bufs + ix * 2048, pay2);
    int re = 0x640; if (ix == 31) re = re | 0x40000000;
    if (PC_RTL8169_NO_OWN == 0) re = re | 0x80000000;
    w32(rd, re);
    g_r8169_rx_idx = (ix + 1) & 31;
    sys(33, 10, g_eth_mmio_base + 0x3E, 1);
    if (ok2 == 0) return -1;
    g_eth_rx_cnt = g_eth_rx_cnt + 1; return pay2;
  }
  return 0;
}

void arp_cache_put(int ip, int mp) {
  int slot = 0;
  for (int i = 0; i < 16; i++) {
    int e = g_arp_tab + i * 16;
    if (r8(e + 10) != 0 && r32(e) == ip) { slot = i; break; }
    if (r8(e + 10) == 0) slot = i;
  }
  int d = g_arp_tab + slot * 16;
  w32(d, ip); hal_memcpy(d + 4, mp, 6); w8(d + 10, 1); w32(d + 12, hal_time());
}

int arp_cache_get(int ip, int out_mac) {
  int now = hal_time();
  for (int i = 0; i < 16; i++) {
    int e = g_arp_tab + i * 16;
    if (r8(e + 10) != 0 && r32(e) == ip) {
      if (now - r32(e + 12) > 60000) { w8(e + 10, 0); return 0; }
      hal_memcpy(out_mac, e + 4, 6); return 1;
    }
  }
  return 0;
}

void eth_send_arp(int oper, int dmac, int tip) {
  int f = g_eth_frame_tx;
  hal_memset(f, 0, 42);
  if (dmac == 0) hal_memset(f, 255, 6); else hal_memcpy(f, dmac, 6);
  hal_memcpy(f + 6, g_eth_mac_buf, 6);
  e_w16(f + 12, 0x0806); e_w16(f + 14, 1); e_w16(f + 16, 0x0800);
  w8(f + 18, 6); w8(f + 19, 4); e_w16(f + 20, oper);
  hal_memcpy(f + 22, g_eth_mac_buf, 6); e_w32(f + 28, g_ip_addr);
  if (dmac != 0) hal_memcpy(f + 32, dmac, 6);
  e_w32(f + 38, tip);
  eth_tx_raw(f, 42);
}

void eth_poll() {
  if (g_eth_type == 0) return;
  for (int k = 0; k < 16; k++) {
    int n = eth_rx_raw(g_eth_frame_rx, 1520);
    if (n == 0) break;
    if (n < 14) continue;
    int f = g_eth_frame_rx;
    int et = e_r16(f + 12);
    if (et == 0x0806 && n >= 42) {
      int sip = e_r32(f + 28); int tip = e_r32(f + 38);
      arp_cache_put(sip, f + 22);
      if (e_r16(f + 20) == 1 && g_ip_addr != 0 && tip == g_ip_addr) {
        int dm = f + 22;
        if (PC_ARP_WRONG_MAC == 1) { dm = g_eth_frame_tx + 1570; w32(dm, 0xEFBEADDE); w16(dm + 4, 1); }
        eth_send_arp(2, dm, sip);
      }
    } else if (et == 0x0800 && n >= 34) {
      int vi = r8(f + 14); int ihl = (vi & 15) * 4;
      if ((vi >>> 4) != 4 || ihl < 20 || 14 + ihl > n || eth_cksum16(f + 14, ihl) != 0) { g_eth_err_cnt = g_eth_err_cnt + 1; continue; }
      if ((e_r16(f + 20) & 0x3FFF) != 0) { g_ip_frag_drops = g_ip_frag_drops + 1; continue; }
      int tot = e_r16(f + 16);
      if (tot < ihl || 14 + tot > n) { g_eth_err_cnt = g_eth_err_cnt + 1; continue; }
      int proto = r8(f + 23); int pay = f + 14 + ihl; int plen = tot - ihl;
      if (proto == 1 && plen >= 8) {
        if (eth_cksum16(pay, plen) != 0) { g_eth_err_cnt = g_eth_err_cnt + 1; continue; }
        if (r8(pay) == 0 && e_r16(pay + 6) == g_ping_wait_seq) {
          g_ping_got_reply = 1; g_ping_rtt = hal_time() - g_ping_t0; if (g_ping_rtt < 0) g_ping_rtt = 0;
        }
      } else if (proto == 17 && plen >= 252 && e_r16(pay) == 67 && e_r16(pay + 2) == 68) {
        int d = pay + 8; int dlen = plen - 8;
        if (r8(d) == 2 && e_r32(d + 4) == g_dhcp_xid && e_r32(d + 236) == 0x63825363) {
          int yi = e_r32(d + 16); int mt = 0; int mk = 0xFFFFFF00; int gw = e_r32(d + 20); int sv = gw;
          int p = 240;
          while (p < dlen) {
            int o = r8(d + p); p = p + 1;
            if (o == 0) continue; if (o == 255 || p >= dlen) break;
            int ol = r8(d + p); p = p + 1;
            if (o == 53 && ol >= 1) mt = r8(d + p);
            else if (o == 1 && ol >= 4) mk = e_r32(d + p);
            else if (o == 3 && ol >= 4) gw = e_r32(d + p);
            else if (o == 54 && ol >= 4) sv = e_r32(d + p);
            p = p + ol;
          }
          if (mt == 2 && g_dhcp_state == 0) { g_dhcp_offer_ip = yi; g_dhcp_srv_ip = sv; g_dhcp_state = 1; }
          else if (mt == 5) { g_ip_addr = yi; g_ip_mask = mk; g_ip_gw = gw; g_dhcp_ok = 1; g_dhcp_state = 2; }
        }
      }
    } else if (et == 0x88B5 && n > 14 && n <= 1034) {
      hal_memcpy(g_eth_snet_rx_buf, f + 14, n - 14);
      g_eth_snet_rx_len = n - 14;
    }
  }
}

int eth_snet_tx(int buf, int len) {
  if (g_eth_type == 0 || len <= 0 || len > 1020) return 0;
  int f = g_eth_frame_tx;
  hal_memset(f, 255, 6); hal_memcpy(f + 6, g_eth_mac_buf, 6);
  e_w16(f + 12, 0x88B5); hal_memcpy(f + 14, buf, len);
  if (eth_tx_raw(f, 14 + len) > 0) return len; return 0;
}

int eth_snet_rx(int dst, int max_len) {
  if (g_eth_type == 0) return 0;
  eth_poll();
  int n = g_eth_snet_rx_len;
  if (n <= 0) return 0;
  if (n > max_len) n = max_len;
  hal_memcpy(dst, g_eth_snet_rx_buf, n);
  g_eth_snet_rx_len = 0;
  return n;
}

void eth_send_dhcp(int mt, int rip, int sip) {
  int f = g_eth_frame_tx;
  int ip_tot = 292;
  hal_memset(f, 0, 14 + ip_tot);
  hal_memset(f, 255, 6); hal_memcpy(f + 6, g_eth_mac_buf, 6);
  e_w16(f + 12, 0x0800); w8(f + 14, 0x45); e_w16(f + 16, ip_tot);
  w8(f + 22, 64); w8(f + 23, 17); e_w32(f + 30, -1);
  e_w16(f + 24, eth_cksum16(f + 14, 20));
  e_w16(f + 34, 68); e_w16(f + 36, 67); e_w16(f + 38, 272);
  int d = f + 42;
  w8(d, 1); w8(d + 1, 1); w8(d + 2, 6); e_w32(d + 4, g_dhcp_xid);
  hal_memcpy(d + 28, g_eth_mac_buf, 6); e_w32(d + 236, 0x63825363);
  int q = d + 240;
  w8(q, 53); w8(q + 1, 1); w8(q + 2, mt); q = q + 3;
  if (mt == 3) {
    w8(q, 50); w8(q + 1, 4); e_w32(q + 2, rip); q = q + 6;
    w8(q, 54); w8(q + 1, 4); e_w32(q + 2, sip); q = q + 6;
  }
  w8(q, 255);
  eth_tx_raw(f, 14 + ip_tot);
}

int eth_parse_ip(int s) {
  int res = 0; int part = 0; int dots = 0; int i = 0;
  while (1) {
    int c = r8(s + i);
    if (c >= 48 && c <= 57) part = part * 10 + (c - 48);
    else if (c == 46 || c == 0 || c == 10 || c == 13 || c == 32) {
      res = (res << 8) | (part & 255); part = 0;
      if (c != 46) break;
      dots = dots + 1;
    } else return 0;
    i = i + 1;
  }
  if (dots != 3) return 0;
  return res;
}

void eth_load_static() {
  int idx = abi_fs_find("/etc/net.conf");
  if (idx < 0) return;
  int d = abi_fs_data(idx); int sz = abi_fs_size(idx); int p = 0;
  while (p < sz) {
    if (r8(d + p) == 'i' && r8(d + p + 1) == 'p' && r8(d + p + 2) == '=') g_ip_addr = eth_parse_ip(d + p + 3);
    else if (r8(d + p) == 'm' && r8(d + p + 4) == '=') g_ip_mask = eth_parse_ip(d + p + 5);
    else if (r8(d + p) == 'g' && r8(d + p + 2) == '=') g_ip_gw = eth_parse_ip(d + p + 3);
    while (p < sz && r8(d + p) != 10) p = p + 1;
    p = p + 1;
  }
}

int eth_dhcp_run() {
  if (g_eth_type == 0) return 0;
  g_dhcp_ok = 0; g_dhcp_state = 0; g_dhcp_xid = 0x53501801 ^ hal_time();
  eth_send_dhcp(1, 0, 0);
  int t0 = hal_time();
  for (int i = 0; i < 60; i++) { eth_poll(); if (g_dhcp_state == 1 || hal_time() - t0 > 1500) break; hal_yield(); }
  if (g_dhcp_state != 1) { eth_load_static(); return 0; }
  eth_send_dhcp(3, g_dhcp_offer_ip, g_dhcp_srv_ip);
  t0 = hal_time();
  for (int j = 0; j < 60; j++) { eth_poll(); if (g_dhcp_state == 2 || hal_time() - t0 > 1500) break; hal_yield(); }
  if (g_dhcp_state != 2) { eth_load_static(); return 0; }
  return 1;
}

int eth_ping(int tip, int seq) {
  if (g_eth_type == 0 || g_ip_addr == 0) return -1;
  int hop = tip;
  if (g_ip_mask != 0 && (tip & g_ip_mask) != (g_ip_addr & g_ip_mask) && g_ip_gw != 0) hop = g_ip_gw;
  int dm = g_eth_frame_tx + 1560;
  if (arp_cache_get(hop, dm) == 0) {
    eth_send_arp(1, 0, hop);
    int t0 = hal_time();
    for (int a = 0; a < 40; a++) { eth_poll(); if (arp_cache_get(hop, dm) != 0 || hal_time() - t0 > 800) break; hal_yield(); }
    if (arp_cache_get(hop, dm) == 0) return -2;
  }
  int f = g_eth_frame_tx;
  hal_memset(f, 0, 50);
  hal_memcpy(f, dm, 6); hal_memcpy(f + 6, g_eth_mac_buf, 6);
  e_w16(f + 12, 0x0800); w8(f + 14, 0x45); e_w16(f + 16, 36);
  e_w16(f + 18, seq); w8(f + 22, 64); w8(f + 23, 1);
  e_w32(f + 26, g_ip_addr); e_w32(f + 30, tip);
  e_w16(f + 24, eth_cksum16(f + 14, 20));
  w8(f + 34, 8); e_w16(f + 38, 0x1801); e_w16(f + 40, seq); e_w32(f + 42, 0x53504952);
  int ckl = 16; if (PC_ICMP_BAD_LEN == 1) ckl = 6;
  e_w16(f + 36, eth_cksum16(f + 34, ckl));
  g_ping_wait_seq = seq; g_ping_got_reply = 0; g_ping_t0 = hal_time();
  eth_tx_raw(f, 50);
  for (int i = 0; i < 40; i++) { eth_poll(); if (g_ping_got_reply != 0) return g_ping_rtt; if (hal_time() - g_ping_t0 > 1000) break; hal_yield(); }
  return -3;
}

void eth_init() {
  g_eth_type = 0; g_eth_pci_hdl = -1; g_eth_rx_cnt = 0; g_eth_tx_cnt = 0;
  g_eth_err_cnt = 0; g_ip_frag_drops = 0; g_ip_addr = 0; g_ip_mask = 0; g_ip_gw = 0;
  g_dhcp_ok = 0; g_eth_snet_rx_len = 0;
  if (hal_info(0) != 2) return;
  g_eth_mac_buf = abi_heap_alloc(16); g_eth_frame_tx = abi_heap_alloc(1600);
  g_eth_frame_rx = abi_heap_alloc(1600); g_arp_tab = abi_heap_alloc(256);
  g_eth_snet_rx_buf = abi_heap_alloc(1024); hal_memset(g_arp_tab, 0, 256);
  int h = -1;
  if (ETH_ENABLE_RTL8139 == 1) {
    h = sys(28, 0x10EC, 0x8139);
    if (h >= 0) { g_eth_pci_hdl = h; rtl8139_init(h); }
  }
  if (g_eth_type == 0 && ETH_ENABLE_RTL8169 == 1) {
    h = sys(28, 0x10EC, 0x8136);
    if (h < 0) h = sys(28, 0x10EC, 0x8168);
    if (h < 0) h = sys(28, 0x10EC, 0x8169);
    if (h >= 0) { g_eth_pci_hdl = h; rtl8169_init(h); }
  }
  if (g_eth_type != 0) eth_dhcp_run();
}

void eth_sync_info() {
  if (g_eth_info_ptr == 0) return;
  w32(g_eth_info_ptr + 0, g_eth_type);
  w32(g_eth_info_ptr + 4, g_eth_mac_buf);
  w32(g_eth_info_ptr + 8, g_eth_speed);
  w32(g_eth_info_ptr + 12, g_ip_addr);
  w32(g_eth_info_ptr + 16, g_ip_gw);
  w32(g_eth_info_ptr + 20, g_eth_rx_cnt);
  w32(g_eth_info_ptr + 24, g_eth_tx_cnt);
  w32(g_eth_info_ptr + 28, g_eth_err_cnt);
  w32(g_eth_info_ptr + 32, g_eth_link);
  w32(g_eth_info_ptr + 36, g_eth_chip_ver);
  w32(g_eth_info_ptr + 40, g_ip_frag_drops);
  w32(g_eth_info_ptr + 44, g_dhcp_ok);
}

void app_init(int abi, int arg0) {
  g_eth_info_ptr = arg0;
  eth_init();
  eth_sync_info();
}
void app_draw(int x, int y, int w, int h) {}
void app_click(int wid, int rx, int ry) {}
void app_tick() { eth_poll(); eth_sync_info(); }
int app_key(int op, int a, int b) {
  int r = 0;
  if (op == 1) eth_poll();
  else if (op == 2) r = eth_snet_tx(a, b);
  else if (op == 3) r = eth_snet_rx(a, b);
  else if (op == 4) r = eth_ping(a, b);
  else if (op == 5) r = eth_parse_ip(a);
  else if (op == 6) r = eth_dhcp_run();
  eth_sync_info();
  return r;
}
