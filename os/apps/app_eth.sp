// ============================================================================
// SpiralOS 1.9 "Home" — Ethernet, IPv4, ARP, ICMP, DHCP, TCP, DNS & HTTP/1.1
// (/src/app_eth.sp) · Studio: ConsciousNode SoftWorks · Licence: MIT
//
// Protocols written from scratch from RFCs:
// - ARP (RFC 826), IPv4 (RFC 791), ICMP (RFC 792), UDP (RFC 768), DHCP (RFC 2131)
// - TCP client (RFC 9293) + RTO/backoff (RFC 6298), in-order delivery (no OOO buf)
// - DNS A-record resolver (RFC 1035) w/ CNAME limit, compression loop check, TTL cache
// - HTTP/1.1 GET client (RFC 9110/9112) w/ Content-Length, chunked, redirects (max 5)
// - Socket ABI (ops 35..39: connect, send, recv, close, poll)
// ============================================================================
import "/src/app_abi.sp";

const ETH_ENABLE_RTL8139   = 1;
const ETH_ENABLE_RTL8169   = 1;
const PC_RTL8139_BAD_RXPTR = 0;
const PC_RTL8169_NO_OWN    = 0;
const PC_ARP_WRONG_MAC     = 0;
const PC_ICMP_BAD_LEN      = 0;
const PC_TCP_NO_BACKOFF    = 0;
const PC_TCP_NO_FIN_ACK    = 0;
const PC_TCP_BAD_WIN       = 0;
const PC_DNS_NO_LOOP_CHK   = 0;
const PC_HTTP_DEC_CHUNK    = 0;
const PC_HTTPD_ALLOW_TRAVERSAL = 0;
const HTTPD_MAX_FILE = 65536;
const HTTPD_TIMEOUT_MS = 3000;

// Network Status Enum (documented for Network App §3)
const NET_ST_OK            = 0;
const NET_ST_NO_CARD       = 1;
const NET_ST_NO_LINK       = 2;
const NET_ST_NO_DHCP       = 3;
const NET_ST_GW_NO_ARP     = 4;
const NET_ST_GW_NO_PING    = 5;
const NET_ST_DNS_TIMEOUT   = 6;
const NET_ST_DNS_NXDOMAIN  = 7;
const NET_ST_HTTP_FAIL     = 8;

int g_eth_info_ptr;
int g_eth_type; int g_eth_pci_hdl; int g_eth_pci_id; int g_wifi_pci_id;
int g_eth_io_base; int g_eth_mmio_base;
int g_eth_chip_ver; int g_eth_link; int g_eth_speed; int g_eth_mac_buf;
int g_eth_rx_cnt; int g_eth_tx_cnt; int g_eth_err_cnt; int g_ip_frag_drops;
int g_r8139_rx_buf; int g_r8139_tx_buf; int g_r8139_rx_off; int g_r8139_tx_slot;
int g_r8169_rx_desc; int g_r8169_tx_desc; int g_r8169_rx_bufs; int g_r8169_tx_bufs;
int g_r8169_rx_idx; int g_r8169_tx_idx;
int g_eth_frame_tx; int g_eth_frame_rx; int g_arp_tab;
int g_ip_addr; int g_ip_mask; int g_ip_gw; int g_ip_dns; int g_dhcp_ok; int g_dhcp_state;
int g_dhcp_xid; int g_dhcp_offer_ip; int g_dhcp_srv_ip; int g_net_mode;
int g_ping_wait_seq; int g_ping_got_reply; int g_ping_t0; int g_ping_rtt;
int g_eth_snet_rx_buf; int g_eth_snet_rx_len;

// DNS state
int g_dns_txid; int g_dns_got; int g_dns_rx_buf; int g_dns_rx_len; int g_dns_cache;
int g_dns_last_err;

// TCP state (4 client sockets, stride 96 B, each has 16 KB RX ring + 2 KB unacked TX copy)
const SOCK_MAX = 4;
const SOCK_STRIDE = 96;
const SOCK_RX_CAP = 16384;
// Offsets: 0:state 4:rip 8:rport 12:lport 16:snd_una 20:snd_nxt 24:rcv_nxt 28:snd_wnd
// 32:mss 36:srtt 40:rttvar 44:rto 48:rtx_at 52:rtx_cnt 56:rx_buf 60:rx_head 64:rx_tail
// 68:tx_buf 72:tx_len 76:tx_seq 80:tx_flags 84:err 88:t_send 92:tw_until
int g_socks;
int g_httpd_on; int g_httpd_root; int g_httpd_t0; int g_httpd_req_cnt; int g_httpd_busy;
int g_tcp_next_port;
int g_tcp_bad_drops;
int g_tcp_rtx_total;
int g_http_last_status; int g_http_hdr_buf; int g_http_hdr_len;
int g_http_last_len;
int g_http_last_err;

int e_r16(int p) { return (r8(p) << 8) | r8(p + 1); }
void e_w16(int p, int v) { w8(p, (v >>> 8) & 255); w8(p + 1, v & 255); }
int e_r32(int p) { return (r8(p) << 24) | (r8(p + 1) << 16) | (r8(p + 2) << 8) | r8(p + 3); }
void e_w32(int p, int v) { w8(p, (v >>> 24) & 255); w8(p + 1, (v >>> 16) & 255); w8(p + 2, (v >>> 8) & 255); w8(p + 3, v & 255); }

int eth_cksum16(int ptr, int len) {
  int sum = 0; int i = 0;
  while (i + 1 < len) { sum = sum + ((r8(ptr + i) << 8) | r8(ptr + i + 1)); i = i + 2; }
  if ((len & 1) != 0) sum = sum + (r8(ptr + len - 1) << 8);
  while ((sum >>> 16) != 0) sum = (sum & 65535) + (sum >>> 16);
  return (~sum) & 65535;
}

int tcp_cksum(int sip, int dip, int tcp_ptr, int tcp_len) {
  int sum = ((sip >>> 16) & 65535) + (sip & 65535) + ((dip >>> 16) & 65535) + (dip & 65535) + 6 + tcp_len;
  int i = 0;
  while (i + 1 < tcp_len) { sum = sum + ((r8(tcp_ptr + i) << 8) | r8(tcp_ptr + i + 1)); i = i + 2; }
  if ((tcp_len & 1) != 0) sum = sum + (r8(tcp_ptr + tcp_len - 1) << 8);
  while ((sum >>> 16) != 0) sum = (sum & 65535) + (sum >>> 16);
  return (~sum) & 65535;
}

void rtl8139_init(int hdl) {
  int io = sys(32, hdl, 0, 0); if (io <= 0) return;
  sys(31, hdl, 4, sys(30, hdl, 4) | 5);
  g_eth_pci_hdl = hdl; g_eth_io_base = io; g_eth_type = 1;
  g_eth_pci_id = sys(30, hdl, 0);
  sys(33, 3, io + 0x52, 0); sys(33, 3, io + 0x37, 0x10);
  for (int t = 0; t < 2000; t++) { if ((sys(33, 0, io + 0x37, 0) & 0x10) == 0) break; }
  for (int m = 0; m < 6; m++) w8(g_eth_mac_buf + m, sys(33, 0, io + m, 0));
  g_r8139_rx_buf = abi_heap_alloc(12288); g_r8139_tx_buf = abi_heap_alloc(8192);
  hal_memset(g_r8139_rx_buf, 0, 12288); hal_memset(g_r8139_tx_buf, 0, 8192);
  sys(33, 5, io + 0x30, sys(33, 12, g_r8139_rx_buf, 0));
  sys(33, 4, io + 0x3C, 0x0005); sys(33, 5, io + 0x44, 0x0000000F);
  sys(33, 5, io + 0x40, 0x03000000); sys(33, 3, io + 0x37, 0x0C);
  g_r8139_rx_off = 0; g_r8139_tx_slot = 0;
  int bm = sys(33, 1, io + 0x64, 0);
  g_eth_link = (bm & 4) != 0; if (g_eth_link == 0) g_eth_link = 1;
  int msr = sys(33, 0, io + 0x58, 0);
  if ((msr & 8) != 0) g_eth_speed = 10; else g_eth_speed = 100;
}

void rtl8169_init(int hdl) {
  int mm = 0;
  for (int bi = 0; bi < 6; bi++) {
    int tp = sys(32, hdl, bi, 2); int ba = sys(32, hdl, bi, 0);
    if (tp == 0 && ba != 0 && ba != -1) { mm = ba; break; }
  }
  if (mm == 0) return;
  sys(31, hdl, 4, sys(30, hdl, 4) | 6);
  g_eth_pci_hdl = hdl; g_eth_mmio_base = mm; g_eth_type = 2;
  g_eth_pci_id = sys(30, hdl, 0);
  sys(33, 9, mm + 0x37, 0x10);
  for (int t = 0; t < 2000; t++) { if ((sys(33, 6, mm + 0x37, 0) & 0x10) == 0) break; }
  int tx_cfg = sys(33, 8, mm + 0x40, 0);
  g_eth_chip_ver = ((tx_cfg >>> 26) & 0x1F) | ((tx_cfg >>> 16) & 0xE0);
  for (int m = 0; m < 6; m++) w8(g_eth_mac_buf + m, sys(33, 6, mm + m, 0));
  int raw = abi_heap_alloc(1280); g_r8169_rx_desc = (raw + 255) & (~255);
  g_r8169_tx_desc = g_r8169_rx_desc + 512;
  g_r8169_rx_bufs = abi_heap_alloc(32 * 2048); g_r8169_tx_bufs = abi_heap_alloc(4 * 2048);
  hal_memset(g_r8169_rx_desc, 0, 1024);
  for (int i = 0; i < 32; i++) {
    int d = g_r8169_rx_desc + i * 16; int fl = 0x80000640; if (i == 31) fl = fl | 0x40000000;
    w32(d + 0, fl); w32(d + 4, 0); w32(d + 8, sys(33, 12, g_r8169_rx_bufs + i * 2048, 0)); w32(d + 12, 0);
  }
  for (int j = 0; j < 4; j++) {
    int td = g_r8169_tx_desc + j * 16; int tfl = 0; if (j == 3) tfl = 0x40000000;
    w32(td + 0, tfl); w32(td + 4, 0); w32(td + 8, sys(33, 12, g_r8169_tx_bufs + j * 2048, 0)); w32(td + 12, 0);
  }
  sys(33, 9, mm + 0x50, 0xC0); sys(33, 10, mm + 0xDA, 0x0800); sys(33, 9, mm + 0xEC, 0x3F);
  sys(33, 11, mm + 0xE4, sys(33, 12, g_r8169_rx_desc, 0)); sys(33, 11, mm + 0xE8, 0);
  sys(33, 11, mm + 0x20, sys(33, 12, g_r8169_tx_desc, 0)); sys(33, 11, mm + 0x24, 0);
  sys(33, 11, mm + 0x44, 0x0000E70F); sys(33, 11, mm + 0x40, 0x03000700);
  sys(33, 10, mm + 0x3C, 0x0005); sys(33, 9, mm + 0x37, 0x0C); sys(33, 9, mm + 0x50, 0x00);
  g_r8169_rx_idx = 0; g_r8169_tx_idx = 0;
  int ps = sys(33, 6, mm + 0x6C, 0); g_eth_link = (ps & 2) != 0;
  if ((ps & 0x10) != 0) g_eth_speed = 1000; else if ((ps & 0x08) != 0) g_eth_speed = 100; else g_eth_speed = 10;
}

int eth_tx_raw(int buf, int len) {
  if (g_eth_type == 0 || len < 14 || len > 1514) return 0;
  int txlen = len; if (txlen < 60) txlen = 60;
  if (g_eth_type == 1) {
    int sl = g_r8139_tx_slot; int dst = g_r8139_tx_buf + sl * 2048;
    hal_memset(dst, 0, txlen); hal_memcpy(dst, buf, len);
    sys(33, 5, g_eth_io_base + 0x20 + sl * 4, sys(33, 12, dst, 0));
    sys(33, 5, g_eth_io_base + 0x10 + sl * 4, txlen & 0x1FFF);
    g_r8139_tx_slot = (sl + 1) & 3; g_eth_tx_cnt = g_eth_tx_cnt + 1; return 1;
  }
  if (g_eth_type == 2) {
    int sl = g_r8169_tx_idx; int td = g_r8169_tx_desc + sl * 16;
    if ((r32(td) & 0x80000000) != 0) return 0;
    int dst = g_r8169_tx_bufs + sl * 2048;
    hal_memset(dst, 0, txlen); hal_memcpy(dst, buf, len);
    int fl = 0x30000000 | (txlen & 0xFFFF);
    if (PC_RTL8169_NO_OWN == 0) fl = fl | 0x80000000;
    if (sl == 3) fl = fl | 0x40000000;
    w32(td, fl); sys(33, 9, g_eth_mmio_base + 0x38, 0x40);
    g_r8169_tx_idx = (sl + 1) & 3; g_eth_tx_cnt = g_eth_tx_cnt + 1; return 1;
  }
  return 0;
}

int eth_rx_raw(int dst, int max_len) {
  if (g_eth_type == 1) {
    if ((sys(33, 0, g_eth_io_base + 0x37, 0) & 1) != 0) return 0;
    int o = g_r8139_rx_off; int rb = g_r8139_rx_buf;
    int st = r8(rb + (o & 8191)) | (r8(rb + ((o + 1) & 8191)) << 8);
    int flen = r8(rb + ((o + 2) & 8191)) | (r8(rb + ((o + 3) & 8191)) << 8);
    if ((st & 1) == 0 || flen < 18 || flen > 1522) {
      g_eth_err_cnt = g_eth_err_cnt + 1;
      g_r8139_rx_off = (o + ((flen + 7) & (~3))) & 8191;
      sys(33, 4, g_eth_io_base + 0x38, (g_r8139_rx_off - 16) & 65535); return -1;
    }
    int plen = flen - 4; if (plen > max_len) plen = max_len;
    int so = (o + 4) & 8191; int tl = 8192 - so;
    if (plen <= tl) hal_memcpy(dst, rb + so, plen);
    else { hal_memcpy(dst, rb + so, tl); hal_memcpy(dst + tl, rb, plen - tl); }
    if (PC_RTL8139_BAD_RXPTR == 1) g_r8139_rx_off = (o + flen) & 8191;
    else g_r8139_rx_off = (o + ((flen + 7) & (~3))) & 8191;
    sys(33, 4, g_eth_io_base + 0x38, (g_r8139_rx_off - 16) & 65535);
    sys(33, 4, g_eth_io_base + 0x3E, 1); g_eth_rx_cnt = g_eth_rx_cnt + 1; return plen;
  }
  if (g_eth_type == 2) {
    int idx = g_r8169_rx_idx; int d = g_r8169_rx_desc + idx * 16;
    int st = r32(d); if ((st & 0x80000000) != 0) return 0;
    int flen = st & 0x3FFF; int plen = flen - 4;
    if ((st & 0x00200000) != 0 || flen < 18 || flen > 1522) { g_eth_err_cnt = g_eth_err_cnt + 1; plen = -1; }
    else { if (plen > max_len) plen = max_len; hal_memcpy(dst, g_r8169_rx_bufs + idx * 2048, plen); g_eth_rx_cnt = g_eth_rx_cnt + 1; }
    int fl = 0x640; if (idx == 31) fl = fl | 0x40000000;
    if (PC_RTL8169_NO_OWN == 0) fl = fl | 0x80000000;
    w32(d, fl); g_r8169_rx_idx = (idx + 1) & 31;
    sys(33, 10, g_eth_mmio_base + 0x3E, 1); return plen;
  }
  return 0;
}

void arp_cache_put(int ip, int mp) {
  for (int i = 0; i < 16; i++) {
    int e = g_arp_tab + i * 16;
    if (r32(e) == 0 || r32(e + 4) == ip) {
      w32(e, 1); w32(e + 4, ip); hal_memcpy(e + 8, mp, 6); return;
    }
  }
  w32(g_arp_tab, 1); w32(g_arp_tab + 4, ip); hal_memcpy(g_arp_tab + 8, mp, 6);
}

int arp_cache_get(int ip, int out_mac) {
  for (int i = 0; i < 16; i++) {
    int e = g_arp_tab + i * 16;
    if (r32(e) != 0 && r32(e + 4) == ip) {
      hal_memcpy(out_mac, e + 8, 6); return 1;
    }
  }
  return 0;
}

void eth_send_arp(int oper, int dmac, int tip) {
  int f = g_eth_frame_tx; hal_memset(f, 0, 60);
  if (dmac == 0) hal_memset(f, 255, 6); else hal_memcpy(f, dmac, 6);
  hal_memcpy(f + 6, g_eth_mac_buf, 6);
  e_w16(f + 12, 0x0806); e_w16(f + 14, 1); e_w16(f + 16, 0x0800);
  w8(f + 18, 6); w8(f + 19, 4); e_w16(f + 20, oper);
  hal_memcpy(f + 22, g_eth_mac_buf, 6);
  if (PC_ARP_WRONG_MAC == 1) { w8(f + 5, r8(f + 5) ^ 1); w8(f + 37, r8(f + 37) ^ 1); }
  e_w32(f + 28, g_ip_addr);
  if (dmac != 0) hal_memcpy(f + 32, dmac, 6);
  e_w32(f + 38, tip); eth_tx_raw(f, 60);
}

int eth_resolve_mac(int dst_ip, int out_mac) {
  int nh = dst_ip;
  if (g_ip_gw != 0 && (dst_ip & g_ip_mask) != (g_ip_addr & g_ip_mask)) nh = g_ip_gw;
  if (arp_cache_get(nh, out_mac) != 0) return 1;
  for (int t = 0; t < 3; t++) {
    eth_send_arp(1, 0, nh);
    int t0 = hal_time();
    while (hal_time() - t0 < 250) {
      eth_poll();
      if (arp_cache_get(nh, out_mac) != 0) return 1;
    }
  }
  return 0;
}

void eth_send_udp(int dst_ip, int sport, int dport, int pay, int plen) {
  int dmac = g_eth_frame_tx + 1600;
  if (dst_ip == -1) hal_memset(dmac, 255, 6);
  else if (eth_resolve_mac(dst_ip, dmac) == 0) return;
  int f = g_eth_frame_tx;
  int ulen = 8 + plen; int itot = 20 + ulen;
  hal_memset(f, 0, 42);
  hal_memcpy(f, dmac, 6); hal_memcpy(f + 6, g_eth_mac_buf, 6); e_w16(f + 12, 0x0800);
  w8(f + 14, 0x45); e_w16(f + 16, itot); w8(f + 22, 64); w8(f + 23, 17);
  e_w32(f + 26, g_ip_addr); e_w32(f + 30, dst_ip);
  e_w16(f + 24, eth_cksum16(f + 14, 20));
  e_w16(f + 34, sport); e_w16(f + 36, dport); e_w16(f + 38, ulen); e_w16(f + 40, 0);
  if (plen > 0) hal_memcpy(f + 42, pay, plen);
  eth_tx_raw(f, 42 + plen);
}

// ============================================================================
// TCP Client (RFC 9293 + RFC 6298)
// ============================================================================
int sock_ptr(int fd) {
  if (fd < 0 || fd >= SOCK_MAX) return 0;
  return g_socks + fd * SOCK_STRIDE;
}

int sock_rx_avail(int s) {
  return (r32(s + 60) - r32(s + 64)) & (SOCK_RX_CAP - 1);
}

int sock_rx_free(int s) {
  return (SOCK_RX_CAP - 1) - sock_rx_avail(s);
}

void tcp_send_seg(int s, int seq, int ack, int flags, int pay, int plen, int add_mss) {
  int dmac = g_eth_frame_tx + 1600;
  if (eth_resolve_mac(r32(s + 4), dmac) == 0) return;
  int f = g_eth_frame_tx;
  int optl = 0; if (add_mss != 0) optl = 4;
  int thdr = 20 + optl; int tlen = thdr + plen; int itot = 20 + tlen;
  hal_memset(f, 0, 34 + thdr);
  hal_memcpy(f, dmac, 6); hal_memcpy(f + 6, g_eth_mac_buf, 6); e_w16(f + 12, 0x0800);
  w8(f + 14, 0x45); e_w16(f + 16, itot); w8(f + 22, 64); w8(f + 23, 6);
  e_w32(f + 26, g_ip_addr); e_w32(f + 30, r32(s + 4));
  e_w16(f + 24, eth_cksum16(f + 14, 20));
  int t = f + 34;
  e_w16(t + 0, r32(s + 12)); e_w16(t + 2, r32(s + 8));
  e_w32(t + 4, seq); e_w32(t + 8, ack);
  w8(t + 12, (thdr / 4) << 4); w8(t + 13, flags & 63);
  int rwnd = sock_rx_free(s); if (rwnd > 16383) rwnd = 16383;
  e_w16(t + 14, rwnd);
  if (add_mss != 0) { w8(t + 20, 2); w8(t + 21, 4); e_w16(t + 22, 1460); }
  if (plen > 0) hal_memcpy(t + thdr, pay, plen);
  e_w16(t + 16, tcp_cksum(g_ip_addr, r32(s + 4), t, tlen));
  eth_tx_raw(f, 34 + tlen);
}

void tcp_update_rtt(int s, int rtt_ms) {
  if (rtt_ms < 1) rtt_ms = 1;
  int srtt = r32(s + 36);
  int rttvar = r32(s + 40);
  if (srtt == 0) {
    srtt = rtt_ms;
    rttvar = rtt_ms / 2;
  } else {
    int diff = srtt - rtt_ms; if (diff < 0) diff = 0 - diff;
    rttvar = (3 * rttvar + diff) / 4;
    srtt = (7 * srtt + rtt_ms) / 8;
  }
  int g = 50;
  int k4 = 4 * rttvar; if (k4 < g) k4 = g;
  int rto = srtt + k4;
  if (rto < 200) rto = 200;
  if (rto > 60000) rto = 60000;
  w32(s + 36, srtt); w32(s + 40, rttvar); w32(s + 44, rto);
}

void tcp_on_segment(int f, int ihl, int tlen) {
  if (tlen < 20) { g_tcp_bad_drops = g_tcp_bad_drops + 1; return; }
  int sip = e_r32(f + 26); int dip = e_r32(f + 30);
  int t = f + 14 + ihl;
  if (tcp_cksum(sip, dip, t, tlen) != 0) { g_tcp_bad_drops = g_tcp_bad_drops + 1; return; }
  int sport = e_r16(t + 0); int dport = e_r16(t + 2);
  int seq = e_r32(t + 4); int ack = e_r32(t + 8);
  int doff = ((r8(t + 12) >>> 4) & 15) * 4;
  int fl = r8(t + 13); int wnd = e_r16(t + 14);
  if (doff < 20 || doff > tlen) { g_tcp_bad_drops = g_tcp_bad_drops + 1; return; }
  // Reject bogus flag combinations (SYN+RST, SYN+FIN)
  if (((fl & 6) == 6) || ((fl & 3) == 3)) { g_tcp_bad_drops = g_tcp_bad_drops + 1; return; }
  int pay = t + doff; int plen = tlen - doff;

  int s = 0;
  for (int i = 0; i < SOCK_MAX; i++) {
    int c = g_socks + i * SOCK_STRIDE;
    if (r32(c) != 0 && r32(c + 4) == sip && r32(c + 8) == sport && r32(c + 12) == dport) { s = c; break; }
  }
  if (s == 0) {
    if ((fl & 2) != 0 && dport == 80) {
      arp_cache_put(sip, f + 6);
      int hs = g_socks + 3 * SOCK_STRIDE;
      if (g_httpd_on != 0 && r32(hs) == 0) {
        int rbuf = r32(hs + 56); int tbuf = r32(hs + 68);
        hal_memset(hs, 0, SOCK_STRIDE);
        if (rbuf == 0) rbuf = abi_heap_alloc(SOCK_RX_CAP);
        if (tbuf == 0) tbuf = abi_heap_alloc(2048);
        w32(hs + 56, rbuf); w32(hs + 68, tbuf);
        int iss = 0x20000000 + (hal_time() * 1103515245 & 0x0FFFFFFF);
        w32(hs + 0, 2); w32(hs + 4, sip); w32(hs + 8, sport); w32(hs + 12, 80);
        w32(hs + 16, iss + 1); w32(hs + 20, iss + 1); w32(hs + 24, seq + 1);
        int hw = wnd; if (hw <= 0) hw = 4096; w32(hs + 28, hw); w32(hs + 32, 1024);
        w32(hs + 44, 300);
        g_httpd_t0 = hal_time();
        tcp_send_seg(hs, iss, seq + 1, 0x12, 0, 0, 1);
        return;
      } else {
        // Share OFF or busy (max 1 concurrent connection): send TCP RST|ACK
        int rs = abi_heap_alloc(SOCK_STRIDE);
        if (rs != 0) {
          hal_memset(rs, 0, SOCK_STRIDE);
          w32(rs + 4, sip); w32(rs + 8, sport); w32(rs + 12, 80);
          tcp_send_seg(rs, 0, seq + 1, 0x14, 0, 0, 0);
          abi_heap_free(rs);
        }
        return;
      }
    }
    g_tcp_bad_drops = g_tcp_bad_drops + 1; return;
  }
  int st = r32(s);

  // RST handling
  if ((fl & 4) != 0) {
    if (st == 1 && (fl & 16) != 0 && ack == r32(s + 20)) { w32(s, 0); w32(s + 84, -104); return; }
    if (st >= 2 && seq == r32(s + 24)) { w32(s, 0); w32(s + 84, -104); return; }
    g_tcp_bad_drops = g_tcp_bad_drops + 1; return;
  }

  // SYN_SENT
  if (st == 1) {
    if ((fl & 18) == 18 && ack == r32(s + 20)) {
      // Parse MSS option if present
      if (doff >= 24 && r8(t + 20) == 2 && r8(t + 21) == 4) {
        int pmss = e_r16(t + 22); if (pmss >= 536 && pmss <= 1460) w32(s + 32, pmss);
      }
      w32(s + 16, ack); w32(s + 24, seq + 1); w32(s + 28, wnd);
      w32(s + 48, 0); w32(s + 52, 0);
      if (r32(s + 88) != 0) tcp_update_rtt(s, hal_time() - r32(s + 88));
      w32(s, 2); // ESTABLISHED
      tcp_send_seg(s, r32(s + 20), r32(s + 24), 0x10, 0, 0, 0);
    } else {
      g_tcp_bad_drops = g_tcp_bad_drops + 1;
    }
    return;
  }

  // Window check on seq (RFC 9293)
  int rcv_nxt = r32(s + 24);
  int rwnd = sock_rx_free(s);
  int seq_diff = seq - rcv_nxt;
  if (PC_TCP_BAD_WIN == 0) {
    if (seq_diff < 0 || (plen > 0 && seq_diff >= rwnd && rwnd > 0) || (rwnd == 0 && plen > 0)) {
      g_tcp_bad_drops = g_tcp_bad_drops + 1;
      tcp_send_seg(s, r32(s + 20), rcv_nxt, 0x10, 0, 0, 0);
      return;
    }
  }

  // Process ACK
  if ((fl & 16) != 0) {
    int snd_una = r32(s + 16); int snd_nxt = r32(s + 20);
    int adv = ack - snd_una; int max_adv = snd_nxt - snd_una;
    if (adv > 0 && adv <= max_adv) {
      w32(s + 16, ack); w32(s + 28, wnd);
      if (ack == snd_nxt) {
        if (r32(s + 52) == 0 && r32(s + 88) != 0) tcp_update_rtt(s, hal_time() - r32(s + 88));
        w32(s + 48, 0); w32(s + 52, 0); w32(s + 72, 0);
        if (st == 3) w32(s, 4); // FIN_WAIT_1 -> FIN_WAIT_2
        else if (st == 6) w32(s, 0); // LAST_ACK -> CLOSED
      }
    } else {
      w32(s + 28, wnd);
    }
  }

  // In-order payload delivery
  if (plen > 0) {
    if (seq == rcv_nxt || PC_TCP_BAD_WIN == 1) {
      int take = plen; if (take > rwnd) take = rwnd;
      int rbuf = r32(s + 56); int hd = r32(s + 60);
      for (int k = 0; k < take; k++) {
        w8(rbuf + hd, r8(pay + k));
        hd = (hd + 1) & (SOCK_RX_CAP - 1);
      }
      w32(s + 60, hd);
      rcv_nxt = rcv_nxt + take;
      w32(s + 24, rcv_nxt);
      tcp_send_seg(s, r32(s + 20), rcv_nxt, 0x10, 0, 0, 0);
    } else {
      tcp_send_seg(s, r32(s + 20), rcv_nxt, 0x10, 0, 0, 0);
    }
  }

  // FIN handling
  if ((fl & 1) != 0 && (seq + plen == rcv_nxt || PC_TCP_BAD_WIN == 1)) {
    rcv_nxt = rcv_nxt + 1;
    w32(s + 24, rcv_nxt);
    if (PC_TCP_NO_FIN_ACK == 0) {
      tcp_send_seg(s, r32(s + 20), rcv_nxt, 0x10, 0, 0, 0);
    }
    if (st == 2) w32(s, 5); // CLOSE_WAIT
    else if (st == 3 || st == 4) { w32(s, 7); w32(s + 92, hal_time() + 1000); } // TIME_WAIT
  }
}

void tcp_timer_tick() {
  int now = hal_time();
  for (int i = 0; i < SOCK_MAX; i++) {
    int s = g_socks + i * SOCK_STRIDE;
    int st = r32(s);
    if (st == 0) continue;
    if (st == 7 && now >= r32(s + 92)) { w32(s, 0); continue; }
    int rtx_at = r32(s + 48);
    if (rtx_at != 0 && now >= rtx_at) {
      int rc = r32(s + 52) + 1;
      if (rc > 6) { w32(s, 0); w32(s + 84, -110); continue; } // Timeout
      w32(s + 52, rc);
      int rto = r32(s + 44);
      if (PC_TCP_NO_BACKOFF == 0) { rto = rto * 2; if (rto > 60000) rto = 60000; w32(s + 44, rto); }
      w32(s + 48, now + rto);
      g_tcp_rtx_total = g_tcp_rtx_total + 1;
      int tfl = r32(s + 80);
      int add_m = 0; if ((tfl & 2) != 0) add_m = 1;
      tcp_send_seg(s, r32(s + 76), r32(s + 24), tfl, r32(s + 68), r32(s + 72), add_m);
    }
  }
}

int sock_connect(int rip, int rport) {
  int fd = -1;
  for (int i = 0; i < SOCK_MAX; i++) { if (r32(g_socks + i * SOCK_STRIDE) == 0) { fd = i; break; } }
  if (fd < 0) return -1;
  int s = sock_ptr(fd);
  int rbuf = r32(s + 56); int tbuf = r32(s + 68);
  hal_memset(s, 0, SOCK_STRIDE);
  if (rbuf == 0) rbuf = abi_heap_alloc(SOCK_RX_CAP);
  if (tbuf == 0) tbuf = abi_heap_alloc(2048);
  w32(s + 56, rbuf); w32(s + 68, tbuf);
  g_tcp_next_port = g_tcp_next_port + 1; if (g_tcp_next_port > 60000) g_tcp_next_port = 40000;
  int iss = (hal_time() * 2654435761) ^ (g_tcp_next_port << 12);
  w32(s + 0, 1); w32(s + 4, rip); w32(s + 8, rport); w32(s + 12, g_tcp_next_port);
  w32(s + 16, iss); w32(s + 20, iss + 1); w32(s + 28, 4096); w32(s + 32, 1024);
  w32(s + 44, 300); w32(s + 76, iss); w32(s + 80, 0x02); w32(s + 72, 0);
  int now = hal_time(); w32(s + 88, now); w32(s + 48, now + 300);
  tcp_send_seg(s, iss, 0, 0x02, 0, 0, 1);
  int t0 = hal_time();
  while (hal_time() - t0 < 4000) {
    eth_poll();
    int st = r32(s);
    if (st == 2) return fd;
    if (st == 0) { int er = r32(s + 84); if (er < 0) return er; return -110; }
  }
  w32(s, 0); return -110;
}

int sock_send(int fd, int buf, int len) {
  int s = sock_ptr(fd); if (s == 0 || r32(s) != 2) return -1;
  int sent = 0;
  while (sent < len) {
    if (r32(s) != 2) return -1;
    int chunk = len - sent; int mss = r32(s + 32); if (mss > 1024) mss = 1024;
    if (chunk > mss) chunk = mss;
    int wnd = r32(s + 28);
    if (wnd == 0) {
      int tw = hal_time();
      while (r32(s + 28) == 0 && r32(s) == 2 && hal_time() - tw < 2000) eth_poll();
      if (r32(s + 28) == 0) return -110;
      wnd = r32(s + 28);
    }
    if (chunk > wnd) chunk = wnd;
    int seq = r32(s + 20);
    hal_memcpy(r32(s + 68), buf + sent, chunk);
    w32(s + 72, chunk); w32(s + 76, seq); w32(s + 80, 0x18);
    w32(s + 20, seq + chunk);
    int now = hal_time(); w32(s + 88, now); w32(s + 48, now + r32(s + 44)); w32(s + 52, 0);
    tcp_send_seg(s, seq, r32(s + 24), 0x18, r32(s + 68), chunk, 0);
    int t0 = hal_time();
    while (r32(s + 16) != r32(s + 20)) {
      eth_poll();
      if (r32(s) == 0) { int er = r32(s + 84); if (er < 0) return er; return -110; }
      if (hal_time() - t0 > 6000) { w32(s, 0); return -110; }
    }
    sent = sent + chunk;
  }
  return sent;
}

int sock_recv(int fd, int dst, int max_len) {
  int s = sock_ptr(fd); if (s == 0) return -1;
  eth_poll();
  int av = sock_rx_avail(s);
  if (av == 0) {
    int st = r32(s);
    if (st == 0 || st == 5 || st == 7) return 0; // EOF
    return -11; // EAGAIN
  }
  int n = av; if (n > max_len) n = max_len;
  int rbuf = r32(s + 56); int tl = r32(s + 64);
  for (int i = 0; i < n; i++) {
    w8(dst + i, r8(rbuf + tl));
    tl = (tl + 1) & (SOCK_RX_CAP - 1);
  }
  w32(s + 64, tl);
  return n;
}

int sock_close(int fd) {
  int s = sock_ptr(fd); if (s == 0) return 0;
  int st = r32(s);
  if (st == 2 || st == 5) {
    int seq = r32(s + 20);
    w32(s + 20, seq + 1);
    if (st == 2) w32(s, 3); else w32(s, 6);
    tcp_send_seg(s, seq, r32(s + 24), 0x11, 0, 0, 0);
    int t0 = hal_time();
    while (r32(s) != 0 && r32(s) != 7 && hal_time() - t0 < 500) eth_poll();
  }
  w32(s, 0);
  return 0;
}

int sock_poll(int fd) {
  int s = sock_ptr(fd); if (s == 0) return 0;
  eth_poll();
  int m = 0;
  if (sock_rx_avail(s) > 0) m = m | 1;
  int st = r32(s);
  if (st == 2) m = m | 2;
  if (st == 0 || st == 5 || st == 7) m = m | 4;
  return m;
}

// ============================================================================
// Packet Polling (ARP, ICMP, DHCP, DNS, TCP, StudioNet)
// ============================================================================

int h_hex(int c) {
  if (c >= 48 && c <= 57) return c - 48;
  if (c >= 65 && c <= 70) return c - 55;
  if (c >= 97 && c <= 102) return c - 87;
  return -1;
}

int h_ctype(int p) {
  int l = hal_strlen(p);
  if (l >= 4 && r8(p + l - 4) == 46) {
    int c1 = r8(p + l - 3) | 32; int c2 = r8(p + l - 2) | 32; int c3 = r8(p + l - 1) | 32;
    if ((c1 == 116 && c2 == 120 && c3 == 116) || (c1 == 99 && c2 == 102 && c3 == 103) || (c1 == 108 && c2 == 111 && c3 == 103)) return "text/plain";
    if (c1 == 104 && c2 == 116 && (c3 == 109 || c3 == 115)) return "text/html";
    if (c1 == 98 && c2 == 109 && c3 == 112) return "image/bmp";
  }
  if (l >= 5 && r8(p + l - 5) == 46 && (r8(p + l - 4) | 32) == 104 && (r8(p + l - 1) | 32) == 108) return "text/html";
  if (l >= 3 && r8(p + l - 3) == 46 && (r8(p + l - 2) | 32) == 115 && (r8(p + l - 1) | 32) == 112) return "text/plain";
  return "application/octet-stream";
}

void httpd_send_resp(int code_str, int ctype, int body, int blen) {
  int hdr = abi_heap_alloc(256);
  int hp = abi_srrp_app_str(hdr, 0, "HTTP/1.0 ");
  hp = abi_srrp_app_str(hdr, hp, code_str);
  hp = abi_srrp_app_str(hdr, hp, "\r\nContent-Type: ");
  hp = abi_srrp_app_str(hdr, hp, ctype);
  hp = abi_srrp_app_str(hdr, hp, "\r\nContent-Length: ");
  hp = abi_srrp_app_int(hdr, hp, blen);
  hp = abi_srrp_app_str(hdr, hp, "\r\nConnection: close\r\n\r\n");
  sock_send(3, hdr, hp);
  abi_heap_free(hdr);
  if (body != 0 && blen > 0) {
    int off = 0;
    while (off < blen) {
      int ch = blen - off; if (ch > 1024) ch = 1024;
      if (sock_send(3, body + off, ch) <= 0) break;
      off = off + ch;
    }
  }
  int s3 = sock_ptr(3); if (s3 != 0) { tcp_send_seg(s3, r32(s3 + 20), r32(s3 + 24), 0x11, 0, 0, 0); w32(s3, 0); }
  g_httpd_busy = 0;
}

void httpd_poll() {
  if (g_httpd_on == 0 || g_httpd_busy != 0) return;
  int s = g_socks + 3 * SOCK_STRIDE;
  int st = r32(s);
  if (st == 0) return;
  if (hal_time() - g_httpd_t0 > HTTPD_TIMEOUT_MS) {
    tcp_send_seg(s, r32(s + 20), r32(s + 24), 0x04, 0, 0, 0);
    w32(s, 0);
    return;
  }
  int rlen = sock_rx_avail(s); int rbuf = r32(s + 56);
  if (rlen <= 0 || rbuf == 0) return;
  int rx = abi_heap_alloc(520);
  int rl2 = rlen; if (rl2 > 512) rl2 = 512;
  int rt = r32(s + 64);
  for (int ri = 0; ri < rl2; ri++) w8(rx + ri, r8(rbuf + ((rt + ri) & (SOCK_RX_CAP - 1))));
  w8(rx + rl2, 0); rlen = rl2;
  int done = 0;
  for (int i = 0; i + 1 < rlen; i++) {
    if (r8(rx + i) == 10 && r8(rx + i + 1) == 10) { done = 1; break; }
    if (i + 3 < rlen && r8(rx + i) == 13 && r8(rx + i + 1) == 10 && r8(rx + i + 2) == 13 && r8(rx + i + 3) == 10) { done = 1; break; }
  }
  if (done == 0 && rlen < 512) { abi_heap_free(rx); return; }
  w32(s + 64, r32(s + 60)); g_httpd_busy = 1;
  g_httpd_req_cnt = g_httpd_req_cnt + 1;

  // Enforce GET only
  if (rlen < 5 || r8(rx) != 71 || r8(rx + 1) != 69 || r8(rx + 2) != 84 || r8(rx + 3) != 32) {
    httpd_send_resp("405", "text/plain", "405\n", 9); return;
  }
  int raw = abi_heap_alloc(256); int dec = abi_heap_alloc(256);
  int rp = 0; int p = 4;
  while (p < rlen && rp < 200) {
    int c = r8(rx + p);
    if (c == 32 || c == 13 || c == 10 || c == 63) break;
    w8(raw + rp, c); rp = rp + 1; p = p + 1;
  }
  w8(raw + rp, 0); abi_heap_free(rx);

  // URL-decode %XX and check path traversal
  int dp = 0; int bad = 0;
  if (rp == 0 || r8(raw) != 47) bad = 1;
  if (rp >= 2 && r8(raw) == 47 && r8(raw + 1) == 47) bad = 1;
  for (int i = 0; i < rp && dp < 200; i++) {
    int c = r8(raw + i);
    if (c == 37 && i + 2 < rp) {
      int h1 = h_hex(r8(raw + i + 1)); int h2 = h_hex(r8(raw + i + 2));
      if (h1 >= 0 && h2 >= 0) { c = (h1 << 4) | h2; i = i + 2; }
    }
    if (c == 0 || c == 92) bad = 1;
    w8(dec + dp, c); dp = dp + 1;
  }
  w8(dec + dp, 0);
  for (int i = 0; i + 1 < dp; i++) {
    if (r8(dec + i) == 46 && r8(dec + i + 1) == 46) bad = 1;
  }
  // Reject explicit absolute escape paths like /etc/... or /src/... when serving /home or /store
  if (dp >= 5 && r8(dec) == 47 && ((r8(dec + 1) == 101 && r8(dec + 2) == 116 && r8(dec + 3) == 99 && r8(dec + 4) == 47) || (r8(dec + 1) == 115 && r8(dec + 2) == 114 && r8(dec + 3) == 99 && r8(dec + 4) == 47))) bad = 1;

  if (bad != 0 && PC_HTTPD_ALLOW_TRAVERSAL == 0) {
    abi_heap_free(raw); abi_heap_free(dec);
    httpd_send_resp("403 Forbidden", "text/plain", "403\n", 10);
    return;
  }

  // Directory listing for GET /
  if (dp == 1 && r8(dec) == 47) {
    int html = abi_heap_alloc(4096);
    int hp = abi_srrp_app_str(html, 0, "<html><body><ul>\n");
    if (g_httpd_root == 1) hp = abi_srrp_app_str(html, hp, "/store"); else hp = abi_srrp_app_str(html, hp, "/home");
    hp = abi_srrp_app_str(html, hp, "");
    if (g_httpd_root == 1) {
      abi_fat_select_path("/store");
      if (abi_fat_ensure() == 0) {
        int lst = abi_heap_alloc(1536);
        int cnt = abi_fat_list("/store", lst, 24);
        for (int i = 0; i < cnt && hp < 3800; i++) {
          int nm = lst + i * 64;
          hp = abi_srrp_app_str(html, hp, "<li><a href=\"/"); hp = abi_srrp_app_str(html, hp, nm);
          hp = abi_srrp_app_str(html, hp, "\">"); hp = abi_srrp_app_str(html, hp, nm);
          hp = abi_srrp_app_str(html, hp, "</a></li>\n");
        }
        abi_heap_free(lst);
      }
    } else {
      int n = abi_fs_count();
      for (int i = 0; i < n && hp < 3800; i++) {
        int idx = abi_fs_nth(i); int fp = abi_fs_entry_ptr(idx);
        if (r8(fp) == 47 && r8(fp + 1) == 104 && r8(fp + 2) == 111 && r8(fp + 3) == 109 && r8(fp + 4) == 101 && r8(fp + 5) == 47) {
          hp = abi_srrp_app_str(html, hp, "<li><a href=\"/"); hp = abi_srrp_app_str(html, hp, fp + 6);
          hp = abi_srrp_app_str(html, hp, "\">"); hp = abi_srrp_app_str(html, hp, fp + 6);
          hp = abi_srrp_app_str(html, hp, "</a></li>\n");
        }
      }
    }
    hp = abi_srrp_app_str(html, hp, "</ul></body></html>\n");
    httpd_send_resp("200 OK", "text/html", html, hp);
    abi_heap_free(html); abi_heap_free(raw); abi_heap_free(dec);
    return;
  }

  // Build target path under share root (or raw path if PC_HTTPD_ALLOW_TRAVERSAL == 1)
  int fpath = abi_heap_alloc(256); int fp0 = 0;
  if (PC_HTTPD_ALLOW_TRAVERSAL != 0 && bad != 0) {
    // Strip leading /.. if present for traversal positive control
    int tp = dec;
    if (dp >= 4 && r8(dec) == 47 && r8(dec + 1) == 46 && r8(dec + 2) == 46 && r8(dec + 3) == 47) tp = dec + 3;
    fp0 = abi_srrp_app_str(fpath, 0, tp);
  } else {
    if (g_httpd_root == 1) fp0 = abi_srrp_app_str(fpath, 0, "/store");
    else fp0 = abi_srrp_app_str(fpath, 0, "/home");
    fp0 = abi_srrp_app_str(fpath, fp0, dec);
  }
  w8(fpath + fp0, 0);

  if (g_httpd_root == 1 && (PC_HTTPD_ALLOW_TRAVERSAL == 0 || bad == 0)) {
    abi_fat_select_path("/store");
    if (abi_fat_ensure() != 0) {
      httpd_send_resp("404 Not Found", "text/plain", "404\n", 10);
    } else {
      int fsz = abi_fat_stat(fpath);
      if (fsz < 0) httpd_send_resp("404 Not Found", "text/plain", "404\n", 10);
      else if (fsz > HTTPD_MAX_FILE) httpd_send_resp("413", "text/plain", "413\n", 10);
      else {
        int fb = abi_heap_alloc(fsz + 16);
        int rd = abi_fat_read(fpath, fb, fsz);
        if (rd >= 0) httpd_send_resp("200 OK", h_ctype(fpath), fb, rd);
        else httpd_send_resp("500", "text/plain", "500\n", 9);
        abi_heap_free(fb);
      }
    }
  } else {
    int fi = abi_fs_find(fpath);
    if (fi < 0) httpd_send_resp("404 Not Found", "text/plain", "404\n", 10);
    else {
      int fsz = abi_fs_size(fi);
      if (fsz > HTTPD_MAX_FILE) httpd_send_resp("413", "text/plain", "413\n", 10);
      else httpd_send_resp("200 OK", h_ctype(fpath), abi_fs_data(fi), fsz);
    }
  }
  abi_heap_free(fpath); abi_heap_free(raw); abi_heap_free(dec);
}

int httpd_cmd(int arg) {
  if (r8(arg) == 111 && r8(arg + 1) == 110) { // "on ..."
    g_httpd_on = 1; g_httpd_root = 0;
    if (r8(arg + 2) == 32 && r8(arg + 3) == 47 && r8(arg + 4) == 115) g_httpd_root = 1;
    if (g_httpd_root == 1) abi_shell_print("httpd: ON /store");
    else abi_shell_print("httpd: ON /home");
    return 1;
  }
  if (r8(arg) == 111 && r8(arg + 1) == 102 && r8(arg + 2) == 102) { // "off"
    g_httpd_on = 0;
    abi_shell_print("httpd: OFF");
    return 1;
  }
  if (g_httpd_on != 0) {
    if (g_httpd_root == 1) abi_shell_print("httpd: ON /store");
    else abi_shell_print("httpd: ON /home");
  } else abi_shell_print("httpd: OFF");
  return 1;
}

void eth_poll() {
  if (g_eth_type == 0) return;
  tcp_timer_tick();
  httpd_poll();
  for (int burst = 0; burst < 32; burst++) {
    int f = g_eth_frame_rx; int n = eth_rx_raw(f, 1522);
    if (n == 0) return;
    if (n < 14) continue;
    int et = e_r16(f + 12);
    if (et == 0x88B5 && n >= 16) {
      int plen = e_r16(f + 14); if (plen > 0 && plen <= 1480 && 16 + plen <= n) {
        hal_memcpy(g_eth_snet_rx_buf, f + 16, plen); g_eth_snet_rx_len = plen;
      }
      continue;
    }
    if (et == 0x0806 && n >= 42) {
      int oper = e_r16(f + 20); int sip = e_r32(f + 28); int tip = e_r32(f + 38);
      arp_cache_put(sip, f + 22);
      if (oper == 1 && g_ip_addr != 0 && tip == g_ip_addr) eth_send_arp(2, f + 22, sip);
      continue;
    }
    if (et == 0x0800 && n >= 34) {
      int ihl = (r8(f + 14) & 15) * 4; int tot = e_r16(f + 16); int flg = e_r16(f + 20);
      if ((flg & 0x3FFF) != 0) { g_ip_frag_drops = g_ip_frag_drops + 1; continue; }
      if (ihl < 20 || tot < ihl || 14 + tot > n) { g_eth_err_cnt = g_eth_err_cnt + 1; continue; }
      if (eth_cksum16(f + 14, ihl) != 0) { g_eth_err_cnt = g_eth_err_cnt + 1; continue; }
      int proto = r8(f + 23); int po = 14 + ihl; int pl = tot - ihl;
      if (proto == 1 && pl >= 8) {
        if (r8(f + po) == 0 && e_r16(f + po + 6) == g_ping_wait_seq) {
          g_ping_got_reply = 1; g_ping_rtt = hal_time() - g_ping_t0;
        }
      } else if (proto == 6 && pl >= 20) {
        tcp_on_segment(f, ihl, pl);
      } else if (proto == 17 && pl >= 8) {
        int sp = e_r16(f + po); int dp = e_r16(f + po + 2);
        if (sp == 67 && dp == 68 && pl >= 248) {
          int d = f + po + 8;
          if (e_r32(d + 4) == g_dhcp_xid && r8(d) == 2) {
            int yi = e_r32(d + 16); int mt = 0; int si = 0; int mk = 0xFFFFFF00; int gw = 0; int dn = 0;
            int p = 240; int dl = pl - 8;
            while (p + 2 < dl && r8(d + p) != 255) {
              int c = r8(d + p); int l = r8(d + p + 1);
              if (c == 53 && l >= 1) mt = r8(d + p + 2);
              else if (c == 1 && l == 4) mk = e_r32(d + p + 2);
              else if (c == 3 && l == 4) gw = e_r32(d + p + 2);
              else if (c == 6 && l >= 4) dn = e_r32(d + p + 2);
              else if (c == 54 && l == 4) si = e_r32(d + p + 2);
              p = p + 2 + l;
            }
            if (mt == 2 && g_dhcp_state == 1) { g_dhcp_offer_ip = yi; g_dhcp_srv_ip = si; g_dhcp_state = 2; }
            else if (mt == 5 && g_dhcp_state == 2) {
              g_ip_addr = yi; g_ip_mask = mk; g_ip_gw = gw;
              if (dn != 0) g_ip_dns = dn; else g_ip_dns = gw;
              g_dhcp_ok = 1; g_dhcp_state = 3;
            }
          }
        } else if (sp == 53 && pl >= 20) {
          int d = f + po + 8; int dl = pl - 8;
          if (e_r16(d) == g_dns_txid && (r8(d + 2) & 0x80) != 0) {
            if (dl > 512) dl = 512;
            hal_memcpy(g_dns_rx_buf, d, dl); g_dns_rx_len = dl; g_dns_got = 1;
          }
        }
      }
    }
  }
}

int eth_snet_tx(int buf, int len) {
  if (g_eth_type == 0 || len <= 0 || len > 1480) return 0;
  int f = g_eth_frame_tx; hal_memset(f, 255, 6); hal_memcpy(f + 6, g_eth_mac_buf, 6);
  e_w16(f + 12, 0x88B5); e_w16(f + 14, len); hal_memcpy(f + 16, buf, len);
  return eth_tx_raw(f, 16 + len);
}
int eth_snet_rx(int dst, int max_len) {
  eth_poll(); if (g_eth_snet_rx_len <= 0) return 0;
  int n = g_eth_snet_rx_len; if (n > max_len) n = max_len;
  hal_memcpy(dst, g_eth_snet_rx_buf, n); g_eth_snet_rx_len = 0; return n;
}

void eth_send_dhcp(int mt, int rip, int sip) {
  int f = g_eth_frame_tx; hal_memset(f, 0, 342);
  hal_memset(f, 255, 6); hal_memcpy(f + 6, g_eth_mac_buf, 6); e_w16(f + 12, 0x0800);
  w8(f + 14, 0x45); e_w16(f + 16, 328); w8(f + 22, 64); w8(f + 23, 17);
  e_w32(f + 30, -1); e_w16(f + 24, eth_cksum16(f + 14, 20));
  e_w16(f + 34, 68); e_w16(f + 36, 67); e_w16(f + 38, 308);
  int d = f + 42; w8(d, 1); w8(d + 1, 1); w8(d + 2, 6);
  e_w32(d + 4, g_dhcp_xid); e_w16(d + 10, 0x8000); hal_memcpy(d + 28, g_eth_mac_buf, 6);
  w8(d + 236, 99); w8(d + 237, 130); w8(d + 238, 83); w8(d + 239, 99);
  int q = d + 240; w8(q, 53); w8(q + 1, 1); w8(q + 2, mt); q = q + 3;
  if (mt == 3) {
    w8(q, 50); w8(q + 1, 4); e_w32(q + 2, rip); q = q + 6;
    w8(q, 54); w8(q + 1, 4); e_w32(q + 2, sip); q = q + 6;
  }
  w8(q, 55); w8(q + 1, 3); w8(q + 2, 1); w8(q + 3, 3); w8(q + 4, 6); q = q + 5;
  w8(q, 255); eth_tx_raw(f, 342);
}

int eth_parse_ip(int s) {
  int ip = 0; int p = 0;
  for (int part = 0; part < 4; part++) {
    int v = 0; int dig = 0;
    while (r8(s + p) >= 48 && r8(s + p) <= 57) { v = v * 10 + (r8(s + p) - 48); p = p + 1; dig = 1; }
    if (dig == 0 || v > 255) return 0;
    ip = (ip << 8) | v;
    if (part < 3) { if (r8(s + p) != 46) return 0; p = p + 1; }
  }
  return ip;
}

void eth_load_conf() {
  int fi = abi_fs_find("/etc/net.conf"); if (fi < 0) return;
  int ptr = abi_fs_data(fi); int sz = abi_fs_size(fi); int p = 0;
  g_net_mode = 0;
  while (p < sz) {
    int le = p; while (le < sz && r8(ptr + le) != 10) le = le + 1;
    if (le - p > 4) {
      int c0 = r8(ptr + p); int c1 = r8(ptr + p + 1);
      if (c0 == 109 && c1 == 111 && r8(ptr + p + 5) == 115) g_net_mode = 1; // mode=static
      else if (c0 == 105 && c1 == 112 && r8(ptr + p + 2) == 61) g_ip_addr = eth_parse_ip(ptr + p + 3);
      else if (c0 == 103 && c1 == 119 && r8(ptr + p + 2) == 61) g_ip_gw = eth_parse_ip(ptr + p + 3);
      else if (c0 == 100 && c1 == 110 && r8(ptr + p + 3) == 61) g_ip_dns = eth_parse_ip(ptr + p + 4);
      else if (c0 == 109 && c1 == 97 && r8(ptr + p + 4) == 61) g_ip_mask = eth_parse_ip(ptr + p + 5);
    }
    p = le + 1;
  }
  if (g_ip_addr != 0 && g_ip_mask == 0) g_ip_mask = 0xFFFFFF00;
}

int eth_dhcp_run() {
  if (g_eth_type == 0) return 0;
  g_dhcp_xid = 0x53501900 ^ hal_time(); g_dhcp_state = 1; g_dhcp_ok = 0;
  for (int tries = 0; tries < 2 && g_dhcp_ok == 0; tries++) {
    eth_send_dhcp(1, 0, 0);
    int t0 = hal_time();
    while (g_dhcp_state == 1 && hal_time() - t0 < 800) eth_poll();
    if (g_dhcp_state == 2) {
      eth_send_dhcp(3, g_dhcp_offer_ip, g_dhcp_srv_ip);
      int t1 = hal_time();
      while (g_dhcp_state == 2 && hal_time() - t1 < 800) eth_poll();
    }
  }
  return g_dhcp_ok;
}

int eth_ping(int tip, int seq) {
  if (g_eth_type == 0 || g_ip_addr == 0 || tip == 0) return -1;
  int dmac = g_eth_frame_tx + 1600;
  if (eth_resolve_mac(tip, dmac) == 0) return -2;
  int f = g_eth_frame_tx; hal_memset(f, 0, 74);
  hal_memcpy(f, dmac, 6); hal_memcpy(f + 6, g_eth_mac_buf, 6); e_w16(f + 12, 0x0800);
  w8(f + 14, 0x45);
  int itot = 60; if (PC_ICMP_BAD_LEN == 1) itot = 56;
  e_w16(f + 16, itot); w8(f + 22, 64); w8(f + 23, 1);
  e_w32(f + 26, g_ip_addr); e_w32(f + 30, tip); e_w16(f + 24, eth_cksum16(f + 14, 20));
  w8(f + 34, 8); w8(f + 35, 0); e_w16(f + 38, 0x5350); e_w16(f + 40, seq);
  for (int k = 0; k < 32; k++) w8(f + 42 + k, 65 + (k & 15));
  e_w16(f + 36, eth_cksum16(f + 34, 40));
  g_ping_wait_seq = seq; g_ping_got_reply = 0; g_ping_t0 = hal_time();
  eth_tx_raw(f, 74);
  while (g_ping_got_reply == 0 && hal_time() - g_ping_t0 < 1000) eth_poll();
  if (g_ping_got_reply != 0) return g_ping_rtt;
  return -3;
}

// ============================================================================
// DNS Resolver (RFC 1035) with CNAME limit, compression loop check, TTL cache
// ============================================================================
int dns_hash(int name) {
  int h = 0x811C9DC5; int i = 0;
  while (r8(name + i) != 0) {
    int c = r8(name + i); if (c >= 65 && c <= 90) c = c + 32;
    h = (h ^ c) * 0x01000193; i = i + 1;
  }
  return h;
}

// Decode DNS wire name at offset `off` inside `buf[0..len-1]` into `out_str` (if != 0).
// Returns next offset after the name in the stream, or -5 on pointer loop/bounds error.
int dns_decode_name(int buf, int len, int off, int out_str, int max_out) {
  int p = off; int next_off = -1; int hops = 0; int oi = 0;
  while (p < len) {
    int b = r8(buf + p);
    if (b == 0) {
      if (next_off < 0) next_off = p + 1;
      if (out_str != 0) w8(out_str + oi, 0);
      return next_off;
    }
    if ((b & 0xC0) == 0xC0) {
      if (p + 1 >= len) return -5;
      if (next_off < 0) next_off = p + 2;
      int ptr = ((b & 63) << 8) | r8(buf + p + 1);
      if (ptr >= len) return -5;
      hops = hops + 1;
      if (PC_DNS_NO_LOOP_CHK == 0 && hops > 16) return -5;
      p = ptr;
      continue;
    }
    if ((b & 0xC0) != 0) return -5;
    p = p + 1;
    if (p + b > len) return -5;
    if (out_str != 0) {
      if (oi > 0 && oi + 1 < max_out) { w8(out_str + oi, 46); oi = oi + 1; }
      for (int k = 0; k < b && oi + 1 < max_out; k++) { w8(out_str + oi, r8(buf + p + k)); oi = oi + 1; }
    }
    p = p + b;
  }
  return -5;
}

int dns_resolve_single(int qname, int out_cname, int out_ttl) {
  g_dns_last_err = 0;
  if (g_ip_dns == 0) { g_dns_last_err = -1; return 0; }
  int qbuf = abi_heap_alloc(300);
  hal_memset(qbuf, 0, 300);
  g_dns_txid = (g_dns_txid + 1) & 65535; if (g_dns_txid == 0) g_dns_txid = 1;
  e_w16(qbuf + 0, g_dns_txid); e_w16(qbuf + 2, 0x0100); e_w16(qbuf + 4, 1);
  int p = 12; int i = 0;
  while (r8(qname + i) != 0 && p < 250) {
    int ls = i; while (r8(qname + i) != 0 && r8(qname + i) != 46) i = i + 1;
    int ll = i - ls;
    if (ll > 0 && ll <= 63) {
      w8(qbuf + p, ll); p = p + 1;
      for (int k = 0; k < ll; k++) { w8(qbuf + p, r8(qname + ls + k)); p = p + 1; }
    }
    if (r8(qname + i) == 46) i = i + 1;
  }
  w8(qbuf + p, 0); p = p + 1;
  e_w16(qbuf + p, 1); e_w16(qbuf + p + 2, 1); p = p + 4;

  g_dns_got = 0;
  for (int tr = 0; tr < 3 && g_dns_got == 0; tr++) {
    eth_send_udp(g_ip_dns, 53000 + (g_dns_txid & 1023), 53, qbuf, p);
    int t0 = hal_time();
    while (g_dns_got == 0 && hal_time() - t0 < 500) eth_poll();
  }
  abi_heap_free(qbuf);
  if (g_dns_got == 0) { g_dns_last_err = -1; return 0; } // Timeout

  int b = g_dns_rx_buf; int bl = g_dns_rx_len;
  int fl = e_r16(b + 2);
  if ((fl & 0x0200) != 0) { g_dns_last_err = -4; return 0; } // Truncated (TC=1)
  int rcode = fl & 15;
  if (rcode == 3) { g_dns_last_err = -2; return 0; } // NXDOMAIN
  if (rcode == 2) { g_dns_last_err = -3; return 0; } // SERVFAIL
  if (rcode != 0) { g_dns_last_err = -3; return 0; }

  int qd = e_r16(b + 4); int an = e_r16(b + 6);
  int off = 12;
  for (int qi = 0; qi < qd; qi++) {
    off = dns_decode_name(b, bl, off, 0, 0);
    if (off < 0 || off + 4 > bl) { g_dns_last_err = -5; return 0; }
    off = off + 4;
  }
  w8(out_cname, 0);
  int got_ip = 0; int got_ttl = 30;
  for (int ai = 0; ai < an; ai++) {
    off = dns_decode_name(b, bl, off, 0, 0);
    if (off < 0 || off + 10 > bl) { g_dns_last_err = -5; return 0; }
    int rtype = e_r16(b + off); int rttl = e_r32(b + off + 4); int rdlen = e_r16(b + off + 8);
    off = off + 10;
    if (off + rdlen > bl) { g_dns_last_err = -5; return 0; }
    if (rtype == 1 && rdlen == 4 && got_ip == 0) {
      got_ip = e_r32(b + off); got_ttl = rttl;
    } else if (rtype == 5 && r8(out_cname) == 0) {
      int rc = dns_decode_name(b, bl, off, out_cname, 96);
      if (rc < 0) { g_dns_last_err = -5; return 0; }
    }
    off = off + rdlen;
  }
  w32(out_ttl, got_ttl);
  if (got_ip != 0) { g_dns_last_err = 0; return got_ip; }
  return 0;
}

int dns_resolve(int name) {
  int lit = eth_parse_ip(name);
  if (lit != 0) { g_dns_last_err = 0; return lit; }
  int now = hal_time();
  int nh = dns_hash(name);
  for (int i = 0; i < 8; i++) {
    int ce = g_dns_cache + i * 16;
    if (r32(ce) == nh && r32(ce + 4) != 0 && now < r32(ce + 8)) {
      g_dns_last_err = 0; return r32(ce + 4);
    }
  }
  int cur = abi_heap_alloc(128); int cn = abi_heap_alloc(128); int ttl_box = abi_heap_alloc(8);
  int nl = hal_strlen(name); if (nl > 120) nl = 120;
  hal_memcpy(cur, name, nl); w8(cur + nl, 0);
  int ip = 0;
  for (int hop = 0; hop < 8; hop++) {
    w8(cn, 0); w32(ttl_box, 30);
    ip = dns_resolve_single(cur, cn, ttl_box);
    if (ip != 0) break;
    if (g_dns_last_err != 0) break;
    if (r8(cn) == 0) { g_dns_last_err = -2; break; }
    int cl = hal_strlen(cn); if (cl > 120) cl = 120;
    hal_memcpy(cur, cn, cl); w8(cur + cl, 0);
    if (hop == 7) g_dns_last_err = -6; // CNAME loop
  }
  int ttl = r32(ttl_box);
  abi_heap_free(cur); abi_heap_free(cn); abi_heap_free(ttl_box);
  if (ip != 0 && ttl > 0) {
    int slot = (nh & 7);
    int ce = g_dns_cache + slot * 16;
    w32(ce, nh); w32(ce + 4, ip); w32(ce + 8, hal_time() + ttl * 1000);
  }
  return ip;
}

// ============================================================================
// HTTP/1.1 GET Client (RFC 9110/9112)
// ============================================================================
int ci_starts(int s, int pat) {
  int i = 0;
  while (r8(pat + i) != 0) {
    int ca = r8(s + i); int cb = r8(pat + i);
    if (ca >= 65 && ca <= 90) ca = ca + 32;
    if (cb >= 65 && cb <= 90) cb = cb + 32;
    if (ca != cb) return 0;
    i = i + 1;
  }
  return 1;
}

int http_fmt_err(int dst, int blen) {
  int p = 0;
  if (blen == -90) p = abi_srrp_app_str(dst, 0, "HTTPS needs TLS");
  else if (blen >= 0) p = abi_srrp_kv(dst, 0, "HTTP ", g_http_last_status);
  else {
    p = abi_srrp_app_str(dst, 0, "HTTP err: ");
    if (blen == -80) p = abi_srrp_app_str(dst, p, "DNS");
    else if (blen == -81) p = abi_srrp_app_str(dst, p, "send");
    else if (blen == -82) p = abi_srrp_app_str(dst, p, "status");
    else if (blen == -83) p = abi_srrp_app_str(dst, p, "headers");
    else if (blen == -85) p = abi_srrp_app_str(dst, p, "chunked");
    else if (blen == -86) p = abi_srrp_app_str(dst, p, "size");
    else if (blen == -91) p = abi_srrp_app_str(dst, p, "redir");
    else p = abi_srrp_app_str(dst, p, "connect");
  }
  w8(dst + p, 0);
  return p;
}

int http_get_url(int url, int out_buf, int max_out) {
  g_http_last_status = 0; g_http_last_len = 0; g_http_last_err = 0; g_http_hdr_len = 0;
  if (g_http_hdr_buf == 0) g_http_hdr_buf = abi_heap_alloc(2048);
  if (ci_starts(url, "https://") == 1) { g_http_last_err = -90; return -90; }
  int cur_url = abi_heap_alloc(192);
  int host = abi_heap_alloc(96);
  int path = abi_heap_alloc(160);
  int req = abi_heap_alloc(512);
  int raw = abi_heap_alloc(65536);
  int ul = hal_strlen(url); if (ul > 188) ul = 188;
  hal_memcpy(cur_url, url, ul); w8(cur_url + ul, 0);

  int final_len = -1;
  for (int redir = 0; redir <= 5; redir++) {
    if (ci_starts(cur_url, "https://") == 1) { g_http_last_err = -90; final_len = -90; break; }
    int p = 0;
    if (ci_starts(cur_url, "http://") == 1) p = 7;
    int hi = 0; int port = 80;
    while (r8(cur_url + p) != 0 && r8(cur_url + p) != 47 && r8(cur_url + p) != 58 && hi < 90) {
      w8(host + hi, r8(cur_url + p)); hi = hi + 1; p = p + 1;
    }
    w8(host + hi, 0);
    if (r8(cur_url + p) == 58) {
      p = p + 1; port = 0;
      while (r8(cur_url + p) >= 48 && r8(cur_url + p) <= 57) { port = port * 10 + (r8(cur_url + p) - 48); p = p + 1; }
    }
    if (r8(cur_url + p) == 0) { w8(path, 47); w8(path + 1, 0); }
    else { int pl = hal_strlen(cur_url + p); if (pl > 152) pl = 152; hal_memcpy(path, cur_url + p, pl); w8(path + pl, 0); }

    int ip = dns_resolve(host);
    if (ip == 0) { g_http_last_err = -80; final_len = -80; break; }
    int fd = sock_connect(ip, port);
    if (fd < 0) { g_http_last_err = fd; final_len = fd; break; }

    int rp = abi_srrp_app_str(req, 0, "GET ");
    rp = abi_srrp_app_str(req, rp, path);
    rp = abi_srrp_app_str(req, rp, " HTTP/1.1\r\nHost: ");
    rp = abi_srrp_app_str(req, rp, host);
    rp = abi_srrp_app_str(req, rp, "\r\nUser-Agent: SpiralOS/1.10 VantaLite\r\nConnection: close\r\n\r\n");
    if (sock_send(fd, req, rp) < 0) { sock_close(fd); g_http_last_err = -81; final_len = -81; break; }

    int got = 0; int t0 = hal_time();
    while (got < 65400 && hal_time() - t0 < 5000) {
      int r = sock_recv(fd, raw + got, 65400 - got);
      if (r > 0) { got = got + r; t0 = hal_time(); }
      else if (r == 0) break;
    }
    sock_close(fd);
    if (got < 12) { g_http_last_err = -82; final_len = -82; break; }
    w8(raw + got, 0);

    // Find end of headers (\r\n\r\n)
    int hend = -1;
    for (int i = 0; i + 3 < got; i++) {
      if (r8(raw + i) == 13 && r8(raw + i + 1) == 10 && r8(raw + i + 2) == 13 && r8(raw + i + 3) == 10) { hend = i; break; }
    }
    if (hend < 0) { g_http_last_err = -83; final_len = -83; break; }

    // Save status line + headers for fetch -v
    if (g_http_hdr_buf != 0) {
      int hl0 = hend; if (hl0 > 2000) hl0 = 2000;
      hal_memcpy(g_http_hdr_buf, raw, hl0);
      w8(g_http_hdr_buf + hl0, 0);
      g_http_hdr_len = hl0;
    }

    // Parse status line (HTTP/1.x NNN)
    if (r8(raw) != 72 || r8(raw + 1) != 84 || r8(raw + 2) != 84 || r8(raw + 3) != 80 || r8(raw + 4) != 47) {
      g_http_last_err = -82; final_len = -82; break;
    }
    int sp = 0; while (sp < hend && r8(raw + sp) != 32) sp = sp + 1;
    while (sp < hend && r8(raw + sp) == 32) sp = sp + 1;
    int code = 0;
    for (int d = 0; d < 3 && sp + d < hend; d++) {
      int c = r8(raw + sp + d); if (c >= 48 && c <= 57) code = code * 10 + (c - 48);
    }
    if (code < 100 || code > 599) { g_http_last_err = -82; final_len = -82; break; }
    g_http_last_status = code;

    // Parse headers (Content-Length, Transfer-Encoding: chunked, Location)
    int is_chunked = 0; int clen = -1; int loc = abi_heap_alloc(128); w8(loc, 0);
    int hp = 0;
    while (hp < hend) {
      int hl = hp; while (hl < hend && r8(raw + hl) != 13) hl = hl + 1;
      if (ci_starts(raw + hp, "transfer-encoding:") == 1) {
        for (int k = hp + 18; k + 6 < hl; k++) { if (ci_starts(raw + k, "chunked") == 1) is_chunked = 1; }
      } else if (ci_starts(raw + hp, "content-length:") == 1) {
        int q = hp + 15; while (q < hl && r8(raw + q) == 32) q = q + 1;
        int v = 0; while (q < hl && r8(raw + q) >= 48 && r8(raw + q) <= 57) { v = v * 10 + (r8(raw + q) - 48); q = q + 1; }
        clen = v;
      } else if (ci_starts(raw + hp, "location:") == 1) {
        int q = hp + 9; while (q < hl && r8(raw + q) == 32) q = q + 1;
        int ll = hl - q; if (ll > 120) ll = 120;
        hal_memcpy(loc, raw + q, ll); w8(loc + ll, 0);
      }
      hp = hl + 2;
    }

    // Redirects (301, 302, 303, 307, 308; at most 5)
    if ((code == 301 || code == 302 || code == 303 || code == 307 || code == 308) && r8(loc) != 0) {
      if (redir == 5) { abi_heap_free(loc); g_http_last_err = -91; final_len = -91; break; }
      if (r8(loc) == 47) {
        int np = abi_srrp_app_str(cur_url, 0, "http://");
        np = abi_srrp_app_str(cur_url, np, host);
        np = abi_srrp_app_str(cur_url, np, loc);
        w8(cur_url + np, 0);
      } else {
        int ll = hal_strlen(loc); if (ll > 188) ll = 188;
        hal_memcpy(cur_url, loc, ll); w8(cur_url + ll, 0);
      }
      abi_heap_free(loc);
      continue;
    }
    abi_heap_free(loc);

    int bstart = hend + 4; int blen = got - bstart;
    if (clen > 65400) { g_http_last_err = -86; final_len = -86; break; }
    if (is_chunked != 0) {
      int oi = 0; int bp = bstart; int cerr = 0;
      while (bp < got) {
        int csz = 0; int gdig = 0;
        while (bp < got && r8(raw + bp) != 13 && r8(raw + bp) != 59) {
          int ch = r8(raw + bp); int d = -1;
          if (ch >= 48 && ch <= 57) d = ch - 48;
          else if (PC_HTTP_DEC_CHUNK == 0 && ch >= 65 && ch <= 70) d = ch - 55;
          else if (PC_HTTP_DEC_CHUNK == 0 && ch >= 97 && ch <= 102) d = ch - 87;
          if (d >= 0) {
            gdig = 1;
            if (PC_HTTP_DEC_CHUNK == 1) csz = csz * 10 + d;
            else csz = (csz << 4) | d;
          }
          bp = bp + 1;
        }
        if (gdig == 0) { cerr = 1; break; }
        while (bp < got && r8(raw + bp) != 10) bp = bp + 1;
        bp = bp + 1;
        if (csz == 0) break;
        if (bp + csz > got) { cerr = 1; break; }
        for (int k = 0; k < csz && bp < got; k++) {
          if (out_buf != 0 && oi < max_out) w8(out_buf + oi, r8(raw + bp));
          oi = oi + 1; bp = bp + 1;
        }
        if (bp + 1 < got && r8(raw + bp) == 13) bp = bp + 2;
      }
      if (cerr != 0) { g_http_last_err = -85; final_len = -85; break; }
      final_len = oi;
    } else {
      if (clen >= 0 && clen < blen) blen = clen;
      int cp = blen; if (cp > max_out) cp = max_out;
      if (out_buf != 0 && cp > 0) hal_memcpy(out_buf, raw + bstart, cp);
      final_len = blen;
    }
    g_http_last_len = final_len;
    break;
  }
  abi_heap_free(cur_url); abi_heap_free(host); abi_heap_free(path); abi_heap_free(req); abi_heap_free(raw);
  return final_len;
}

void eth_init() {
  g_eth_type = 0; g_eth_pci_hdl = -1; g_eth_pci_id = 0; g_wifi_pci_id = 0;
  g_eth_link = 0; g_eth_speed = 0;
  g_eth_rx_cnt = 0; g_eth_tx_cnt = 0; g_eth_err_cnt = 0; g_ip_frag_drops = 0;
  g_ip_addr = 0; g_ip_mask = 0; g_ip_gw = 0; g_ip_dns = 0; g_dhcp_ok = 0; g_net_mode = 0;
  g_tcp_next_port = 40000; g_tcp_bad_drops = 0; g_tcp_rtx_total = 0;
  if (hal_info(0) != 2) return;
  g_eth_mac_buf = abi_heap_alloc(8); g_eth_frame_tx = abi_heap_alloc(1700);
  g_eth_frame_rx = abi_heap_alloc(1600); g_arp_tab = abi_heap_alloc(256);
  g_eth_snet_rx_buf = abi_heap_alloc(1500); g_dns_rx_buf = abi_heap_alloc(520);
  g_dns_cache = abi_heap_alloc(128); g_socks = abi_heap_alloc(SOCK_MAX * SOCK_STRIDE);
  hal_memset(g_arp_tab, 0, 256); hal_memset(g_dns_cache, 0, 128); hal_memset(g_socks, 0, SOCK_MAX * SOCK_STRIDE);

  // Detect any Wi-Fi PCI controller (class 02:80 or Atheros 168C:001C)
  int wh = sys(29, 2, 0x80, 0);
  if (wh >= 0) g_wifi_pci_id = sys(30, wh, 0);
  else { int ah = sys(28, 0x168C, 0x001C); if (ah >= 0) g_wifi_pci_id = sys(30, ah, 0); }

  int h = -1;
  if (ETH_ENABLE_RTL8139 == 1) h = sys(28, 0x10EC, 0x8139);
  if (h >= 0) rtl8139_init(h);
  else if (ETH_ENABLE_RTL8169 == 1) {
    h = sys(28, 0x10EC, 0x8136);
    if (h < 0) h = sys(28, 0x10EC, 0x8168);
    if (h < 0) h = sys(28, 0x10EC, 0x8169);
    if (h >= 0) rtl8169_init(h);
  }
  if (g_eth_type != 0) {
    eth_load_conf();
    if (g_net_mode == 0 && g_ip_addr == 0) eth_dhcp_run();
    if (g_ip_addr == 0) eth_load_conf();
  }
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
  w32(g_eth_info_ptr + 48, g_ip_dns);
  w32(g_eth_info_ptr + 52, g_ip_mask);
  w32(g_eth_info_ptr + 56, g_eth_pci_id);
  w32(g_eth_info_ptr + 60, g_wifi_pci_id);
  w32(g_eth_info_ptr + 64, g_tcp_bad_drops);
  w32(g_eth_info_ptr + 68, g_tcp_rtx_total);
  w32(g_eth_info_ptr + 72, g_dns_last_err);
  w32(g_eth_info_ptr + 76, g_http_last_status);
  w32(g_eth_info_ptr + 80, g_http_last_len);
  w32(g_eth_info_ptr + 84, g_http_last_err);
}

int app_ip_str(int dst, int p, int ip) {
  for (int k = 0; k < 4; k++) {
    p = abi_srrp_app_int(dst, p, (ip >>> (24 - k * 8)) & 255);
    if (k < 3) { w8(dst + p, 46); p = p + 1; }
  }
  return p;
}

void app_init(int abi, int arg0) {
  if (arg0 == -1) return;
  g_eth_info_ptr = arg0;
  eth_init();
  eth_sync_info();
}
void app_draw(int x, int y, int w, int h) {}
void app_click(int wid, int rx, int ry) {}
void app_tick() { eth_poll(); eth_sync_info(); }

int eth_sh_ping(int pa) {
  int has_colon = 0; int has_dot = 0;
  for (int i = 0; r8(pa + i) != 0; i++) {
    int c = r8(pa + i);
    if (c == 58) has_colon = 1;
    if (c == 46) has_dot = 1;
  }
  if (has_colon != 0 && r8(pa) == 104 && r8(pa + 1) == 116 && r8(pa + 2) == 116 && r8(pa + 3) == 112) {
    abi_shell_print("Usage: ping <ip|host>"); return 1;
  }
  int tip = eth_parse_ip(pa);
  if (tip == 0 && g_eth_type != 0 && has_dot != 0) {
    tip = dns_resolve(pa);
    if (tip == 0) { abi_shell_print("ping: DNS fail"); return 1; }
  }
  if (tip == 0) return 0;
  if (g_eth_type == 0) { abi_shell_print("ping: no card"); return 1; }
  int ob = abi_heap_alloc(96);
  for (int sq = 1; sq <= 3; sq++) {
    int rtt = eth_ping(tip, sq); int op = 0;
    if (rtt >= 0) {
      op = abi_srrp_kv(ob, op, "reply seq=", sq);
      if (rtt == 0) op = abi_srrp_app_str(ob, op, " ms=<1");
      else op = abi_srrp_kv(ob, op, " ms=", rtt);
    } else if (rtt == -2) op = abi_srrp_app_str(ob, op, "ping: ARP timeout");
    else op = abi_srrp_app_str(ob, op, "ping: timeout");
    w8(ob + op, 0); abi_shell_print(ob);
  }
  abi_heap_free(ob);
  return 1;
}

int app_key(int op, int a, int b) {
  int r = 0;
  if (op == 1) eth_poll();
  else if (op == 2) r = eth_snet_tx(a, b);
  else if (op == 3) r = eth_snet_rx(a, b);
  else if (op == 4) r = eth_ping(a, b);
  else if (op == 5) r = eth_parse_ip(a);
  else if (op == 6) r = eth_dhcp_run();
  else if (op == 7) { eth_load_conf(); r = 1; }
  else if (op == 8) { int dmac = g_eth_frame_tx + 1600; r = eth_resolve_mac(a, dmac); }
  else if (op == 9) r = dns_resolve(a);
  else if (op == 10) { // shell nslookup <name>
    int ip = dns_resolve(a);
    int ob = abi_heap_alloc(96); int p = 0;
    if (ip != 0) { p = abi_srrp_app_str(ob, 0, "DNS A: "); p = app_ip_str(ob, p, ip); }
    else if (g_dns_last_err == -2) p = abi_srrp_app_str(ob, 0, "DNS: NXDOMAIN");
    else if (g_dns_last_err == -3) p = abi_srrp_app_str(ob, 0, "DNS: SERVFAIL");
    else if (g_dns_last_err == -4) p = abi_srrp_app_str(ob, 0, "DNS: truncated");
    else if (g_dns_last_err == -5) p = abi_srrp_app_str(ob, 0, "DNS: ptr loop");
    else if (g_dns_last_err == -6) p = abi_srrp_app_str(ob, 0, "DNS: CNAME loop");
    else p = abi_srrp_app_str(ob, 0, "DNS: timeout");
    w8(ob + p, 0); abi_shell_print(ob); abi_heap_free(ob); r = ip;
  }
  else if (op == 11) { // shell fetch [-v] <url> [file]
    int verb = 0; int off = 0;
    if (r8(a) == 45 && r8(a + 1) == 118 && r8(a + 2) == 32) { verb = 1; off = 3; while (r8(a + off) == 32) off = off + 1; }
    int ubuf = abi_heap_alloc(160); int fbuf = abi_heap_alloc(96);
    int i = 0; while (r8(a + off + i) != 0 && r8(a + off + i) != 32 && i < 152) { w8(ubuf + i, r8(a + off + i)); i = i + 1; }
    w8(ubuf + i, 0); w8(fbuf, 0);
    if (r8(a + off + i) == 32) {
      i = i + 1; int j = 0;
      while (r8(a + off + i) != 0 && j < 90) { w8(fbuf + j, r8(a + off + i)); i = i + 1; j = j + 1; }
      w8(fbuf + j, 0);
    }
    int body = abi_heap_alloc(32768);
    int blen = http_get_url(ubuf, body, 32768);
    int ob = abi_heap_alloc(128);
    if (verb != 0 && g_http_hdr_buf != 0 && g_http_hdr_len > 0) {
      int hp = 0;
      while (hp < g_http_hdr_len) {
        int hs = hp;
        while (hp < g_http_hdr_len && r8(g_http_hdr_buf + hp) != 13 && r8(g_http_hdr_buf + hp) != 10) hp = hp + 1;
        int hl = hp - hs; if (hl > 120) hl = 120;
        if (hl > 0) { hal_memcpy(ob, g_http_hdr_buf + hs, hl); w8(ob + hl, 0); abi_shell_print(ob); }
        while (hp < g_http_hdr_len && (r8(g_http_hdr_buf + hp) == 13 || r8(g_http_hdr_buf + hp) == 10)) hp = hp + 1;
      }
    }
    int p = 0;
    if (blen < 0) p = http_fmt_err(ob, blen);
    else {
      p = abi_srrp_kv(ob, 0, "HTTP ", g_http_last_status);
      p = abi_srrp_kv(ob, p, " bytes=", blen);
      if (r8(fbuf) != 0) abi_fs_write(fbuf, body, blen);
    }
    w8(ob + p, 0); abi_shell_print(ob);
    abi_heap_free(ubuf); abi_heap_free(fbuf); abi_heap_free(body); abi_heap_free(ob);
    r = blen;
  }
  else if (op == 12) { // ifconfig / net
    if (g_eth_type == 0) r = 0;
    else {
      int ob = abi_heap_alloc(128); int op0 = 0;
      int did0 = (g_eth_pci_id >>> 16) & 65535; if (did0 == 0x8139) op0 = abi_srrp_app_str(ob, 0, "RTL8139 "); else if (did0 == 0x8136) op0 = abi_srrp_app_str(ob, 0, "RTL8101E "); else if (did0 == 0x8168) op0 = abi_srrp_app_str(ob, 0, "RTL8168 "); else op0 = abi_srrp_app_str(ob, 0, "RTL8169 ");
      for (int mi = 0; mi < 6; mi++) {
        int mb = r8(g_eth_mac_buf + mi); if (mb < 16) { w8(ob + op0, 48); op0 = op0 + 1; }
        hal_itoa(mb, NUM_STR_BUF, 16); op0 = abi_srrp_app_str(ob, op0, NUM_STR_BUF);
        if (mi < 5) { w8(ob + op0, 58); op0 = op0 + 1; }
      }
      op0 = abi_srrp_kv(ob, op0, " spd=", g_eth_speed); w8(ob + op0, 0); abi_shell_print(ob);
      int op2 = abi_srrp_app_str(ob, 0, "ip="); op2 = app_ip_str(ob, op2, g_ip_addr);
      op2 = abi_srrp_app_str(ob, op2, " gw="); op2 = app_ip_str(ob, op2, g_ip_gw);
      op2 = abi_srrp_kv(ob, op2, " rx=", g_eth_rx_cnt); op2 = abi_srrp_kv(ob, op2, " err=", g_eth_err_cnt);
      w8(ob + op2, 0); abi_shell_print(ob); abi_heap_free(ob); r = 1;
    }
  }
  else if (op == 13) { // lspci
    int cnt = 0; int ob = abi_heap_alloc(96);
    for (int pi = 0; pi < 48; pi++) {
      int h = sys(29, -1, 0, pi); if (h < 0) break;
      int bdf = sys(30, h, -1); int id = sys(30, h, 0); int cc = (sys(30, h, 8) >>> 16) & 65535;
      int ven = id & 65535; int did = (id >>> 16) & 65535;
      int op0 = abi_srrp_app_int(ob, 0, (bdf >>> 16) & 255); w8(ob + op0, 58); op0 = op0 + 1;
      op0 = abi_srrp_app_int(ob, op0, (bdf >>> 8) & 255); w8(ob + op0, 46); op0 = op0 + 1;
      op0 = abi_srrp_app_int(ob, op0, bdf & 7); w8(ob + op0, 32); op0 = op0 + 1;
      hal_itoa(cc, NUM_STR_BUF, 16); op0 = abi_srrp_app_str(ob, op0, NUM_STR_BUF); w8(ob + op0, 32); op0 = op0 + 1;
      hal_itoa(ven, NUM_STR_BUF, 16); op0 = abi_srrp_app_str(ob, op0, NUM_STR_BUF); w8(ob + op0, 58); op0 = op0 + 1;
      hal_itoa(did, NUM_STR_BUF, 16); op0 = abi_srrp_app_str(ob, op0, NUM_STR_BUF);
      if (ven == 0x10EC && did == 0x8139) op0 = abi_srrp_app_str(ob, op0, " RTL8139");
      else if (ven == 0x10EC && did == 0x8136) op0 = abi_srrp_app_str(ob, op0, " RTL8101E");
      else if (ven == 0x168C && did == 0x001C) op0 = abi_srrp_app_str(ob, op0, " WiFi(unsupported)");
      else if (cc == 0x0403) op0 = abi_srrp_app_str(ob, op0, " HDA");
      else if (cc == 0x0300) op0 = abi_srrp_app_str(ob, op0, " VGA");
      else if (cc == 0x0604) op0 = abi_srrp_app_str(ob, op0, " Bridge");
      w8(ob + op0, 0); abi_shell_print(ob); cnt = cnt + 1;
    }
    abi_heap_free(ob); r = cnt;
  }
  else if (op == 14) r = http_get_url(a, b, 131072); // HTTP GET into caller buffer
  else if (op == 15) r = g_eth_info_ptr; // Get info struct pointer
  else if (op == 16) r = eth_sh_ping(a);
  else if (op == 17) r = httpd_cmd(a);
  else if (op == 18) { http_fmt_err(a, b); r = g_http_last_status; }
  else if (op == 35) r = sock_connect(a, b);
  else if (op == 36) r = sock_send(a, r32(b), r32(b + 4));
  else if (op == 37) r = sock_recv(a, r32(b), r32(b + 4));
  else if (op == 38) r = sock_close(a);
  else if (op == 39) r = sock_poll(a);
  eth_sync_info();
  return r;
}
