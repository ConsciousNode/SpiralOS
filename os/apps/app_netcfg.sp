// ============================================================================
// SpiralOS 1.9 "Home" — Network Settings App (/src/app_netcfg.sp)
// Studio: ConsciousNode SoftWorks · Licence: MIT
//
// Shows PCI Ethernet card (name + PCI ID), MAC, link/speed, IP/GW/DNS, Wi-Fi
// honest detection ("found, not supported yet"), DHCP/Static/Direct-link config
// saved to /etc/net.conf, and 6-step Test button driven by state enum 0..8.
// ============================================================================
import "/src/app_abi.sp";

// Documented Network Status Enum (matches app_eth.sp)
const NET_ST_OK           = 0;
const NET_ST_NO_CARD      = 1;
const NET_ST_NO_LINK      = 2;
const NET_ST_NO_DHCP      = 3;
const NET_ST_GW_NO_ARP    = 4;
const NET_ST_GW_NO_PING   = 5;
const NET_ST_DNS_TIMEOUT  = 6;
const NET_ST_DNS_NXDOMAIN = 7;
const NET_ST_HTTP_FAIL    = 8;

int g_mode;      // 0=DHCP, 1=Static, 2=Direct
int g_field;     // 0=IP, 1=GW, 2=DNS, 3=TestURL
int g_f_ip; int g_f_mask; int g_f_gw; int g_f_dns; int g_f_url; int g_sub_err;
int g_state;     // NET_ST_*
int g_step_done; // 0..6
int g_tmp;

void nc_strcpy(int d, int s, int m) {
  int n = hal_strlen(s); if (n >= m) n = m - 1;
  if (n > 0) hal_memcpy(d, s, n);
  w8(d + n, 0);
}

int nc_app_ip(int d, int p, int ip) {
  for (int k = 0; k < 4; k++) {
    p = abi_srrp_app_int(d, p, (ip >>> (24 - k * 8)) & 255);
    if (k < 3) { w8(d + p, 46); p = p + 1; }
  }
  w8(d + p, 0);
  return p;
}

int nc_state_msg(int st) {
  if (st == NET_ST_OK) return "Online: all 6 checks passed.";
  if (st == NET_ST_NO_CARD) return "No Ethernet card found.";
  if (st == NET_ST_NO_LINK) return "Card found, no cable/link.";
  if (st == NET_ST_NO_DHCP) return "No DHCP. Plugged into router? Set IP or Direct.";
  if (st == NET_ST_GW_NO_ARP) return "Gateway did not answer ARP.";
  if (st == NET_ST_GW_NO_PING) return "Gateway did not answer ping.";
  if (st == NET_ST_DNS_TIMEOUT) return "DNS server did not answer.";
  if (st == NET_ST_DNS_NXDOMAIN) return "DNS: name not found.";
  return "HTTP fetch failed.";
}

int nc_parse_ip(int s) {
  int v = 0; int part = 0; int dots = 0; int d = 0;
  for (int i = 0; r8(s + i) != 0; i++) {
    int c = r8(s + i);
    if (c >= 48 && c <= 57) { part = part * 10 + c - 48; d = 1; }
    else if (c == 46 && d != 0 && part <= 255) { v = (v << 8) | part; part = 0; d = 0; dots = dots + 1; }
    else return 0;
  }
  if (dots != 3 || d == 0 || part > 255) return 0;
  return (v << 8) | part;
}
void nc_save_conf() {
  g_sub_err = 0;
  if (g_mode != 0) {
    int ip = nc_parse_ip(g_f_ip); int mk = nc_parse_ip(g_f_mask); int gw = nc_parse_ip(g_f_gw);
    if (mk == 0) mk = 0xFFFFFF00;
    if (ip != 0 && gw != 0 && ((ip & mk) != (gw & mk))) {
      g_sub_err = 1;
      abi_shell_print("Net: GW not in IP/Mask subnet");
      return;
    }
  }
  int p = 0;
  if (g_mode == 0) p = abi_srrp_app_str(g_tmp, p, "mode=dhcp\n");
  else p = abi_srrp_app_str(g_tmp, p, "mode=static\n");
  p = abi_srrp_app_str(g_tmp, p, "ip="); p = abi_srrp_app_str(g_tmp, p, g_f_ip); w8(g_tmp + p, 10); p = p + 1;
  p = abi_srrp_app_str(g_tmp, p, "mask="); p = abi_srrp_app_str(g_tmp, p, g_f_mask); w8(g_tmp + p, 10); p = p + 1;
  p = abi_srrp_app_str(g_tmp, p, "gw="); p = abi_srrp_app_str(g_tmp, p, g_f_gw); w8(g_tmp + p, 10); p = p + 1;
  p = abi_srrp_app_str(g_tmp, p, "dns="); p = abi_srrp_app_str(g_tmp, p, g_f_dns); w8(g_tmp + p, 10); p = p + 1;
  abi_fs_write("/etc/net.conf", g_tmp, p);
  abi_eth_call(7, 0, 0);
  if (g_mode == 0) abi_eth_call(6, 0, 0);
}

void nc_run_test() {
  int info = abi_eth_call(15, 0, 0);
  g_step_done = 0;
  if (info == 0 || r32(info + 0) == 0) { g_state = NET_ST_NO_CARD; return; }
  if (r32(info + 32) == 0) { g_state = NET_ST_NO_LINK; return; }
  g_step_done = 1; // 1. link OK
  int ip = r32(info + 12);
  if (ip == 0) { g_state = NET_ST_NO_DHCP; return; }
  g_step_done = 2; // 2. address OK
  int gw = r32(info + 16);
  if (gw == 0 || abi_eth_call(8, gw, 0) == 0) { g_state = NET_ST_GW_NO_ARP; return; }
  g_step_done = 3; // 3. gateway ARP OK
  if (abi_eth_call(4, gw, 1) < 0) { g_state = NET_ST_GW_NO_PING; return; }
  g_step_done = 4; // 4. gateway ping OK
  // Extract host from test URL
  int hbuf = g_tmp + 256; int p = 0;
  if (r8(g_f_url) == 104 && r8(g_f_url + 4) == 58) p = 7; // http://
  int hi = 0;
  while (r8(g_f_url + p) != 0 && r8(g_f_url + p) != 47 && r8(g_f_url + p) != 58 && hi < 60) {
    w8(hbuf + hi, r8(g_f_url + p)); hi = hi + 1; p = p + 1;
  }
  w8(hbuf + hi, 0);
  int dip = abi_eth_call(9, hbuf, 0);
  if (dip == 0) {
    int derr = r32(info + 72);
    if (derr == -2) g_state = NET_ST_DNS_NXDOMAIN;
    else g_state = NET_ST_DNS_TIMEOUT;
    return;
  }
  g_step_done = 5; // 5. DNS OK
  int body = abi_heap_alloc(4096);
  int rc = abi_eth_call(14, g_f_url, body);
  abi_heap_free(body);
  if (rc < 0 || r32(info + 76) >= 400) { g_state = NET_ST_HTTP_FAIL; return; }
  g_step_done = 6; // 6. HTTP OK
  g_state = NET_ST_OK;
}

void app_init(int abi, int arg0) {
  if (arg0 == -1) {
    if (g_f_ip != 0) abi_heap_free(g_f_ip);
    if (g_f_gw != 0) abi_heap_free(g_f_gw);
    if (g_f_dns != 0) abi_heap_free(g_f_dns);
    if (g_f_url != 0) abi_heap_free(g_f_url);
    if (g_tmp != 0) abi_heap_free(g_tmp);
    g_f_ip = 0; return;
  }
  g_f_ip = abi_heap_alloc(32); g_f_gw = abi_heap_alloc(32);
  g_f_dns = abi_heap_alloc(32); g_f_url = abi_heap_alloc(96);
  g_tmp = abi_heap_alloc(512);
  int info = abi_eth_call(15, 0, 0);
  int ip = 0; int gw = 0; int dns = 0;
  if (info != 0) { ip = r32(info + 12); gw = r32(info + 16); dns = r32(info + 48); }
  if (ip != 0) nc_app_ip(g_f_ip, 0, ip); else nc_strcpy(g_f_ip, "192.168.77.1", 30);
  if (gw != 0) nc_app_ip(g_f_gw, 0, gw); else nc_strcpy(g_f_gw, "192.168.77.2", 30);
  if (dns != 0) nc_app_ip(g_f_dns, 0, dns); else nc_strcpy(g_f_dns, "10.0.2.1", 30);
  nc_strcpy(g_f_url, "http://spiral.local/index.html", 90);
  g_mode = 0; g_field = 0; g_step_done = 0;
  if (info == 0 || r32(info + 0) == 0) g_state = NET_ST_NO_CARD;
  else if (r32(info + 32) == 0) g_state = NET_ST_NO_LINK;
  else if (ip == 0) g_state = NET_ST_NO_DHCP;
  else g_state = NET_ST_OK;
}

void app_draw(int x, int y, int w, int h) {
  gui_set_win(x, y, w, h);
  int info = abi_eth_call(15, 0, 0);
  int et = 0; int pid = 0; int lnk = 0; int spd = 0; int wpid = 0;
  if (info != 0) { et = r32(info + 0); pid = r32(info + 56); lnk = r32(info + 32); spd = r32(info + 8); wpid = r32(info + 60); }

  // Line 1: Card + PCI ID + Link/Speed
  int p = 0;
  int did = (pid >>> 16) & 65535;
  if (et != 0 && did == 0x8139) p = abi_srrp_app_str(g_tmp, 0, "RTL8139 ");
  else if (et != 0 && did == 0x8136) p = abi_srrp_app_str(g_tmp, 0, "RTL8101E ");
  else if (et != 0 && did == 0x8168) p = abi_srrp_app_str(g_tmp, 0, "RTL8168 ");
  else if (et != 0) p = abi_srrp_app_str(g_tmp, 0, "RTL8169 ");
  else p = abi_srrp_app_str(g_tmp, 0, "No Eth ");
  if (et != 0) {
    hal_itoa(pid & 65535, NUM_STR_BUF, 16); p = abi_srrp_app_str(g_tmp, p, NUM_STR_BUF); w8(g_tmp + p, 58); p = p + 1;
    hal_itoa((pid >>> 16) & 65535, NUM_STR_BUF, 16); p = abi_srrp_app_str(g_tmp, p, NUM_STR_BUF);
    if (lnk != 0) { p = abi_srrp_app_str(g_tmp, p, " UP "); p = abi_srrp_app_int(g_tmp, p, spd); p = abi_srrp_app_str(g_tmp, p, "M"); }
    else p = abi_srrp_app_str(g_tmp, p, " DOWN");
  }
  w8(g_tmp + p, 0); gui_str_clip(x + 6, y + 14, g_tmp, 33, 14, -1);

  // Line 2: MAC or Wi-Fi notice
  if (et != 0 && r32(info + 4) != 0) {
    int mp = abi_srrp_app_str(g_tmp, 0, "MAC:");
    for (int m = 0; m < 6; m++) {
      int b = r8(r32(info + 4) + m); if (b < 16) { w8(g_tmp + mp, 48); mp = mp + 1; }
      hal_itoa(b, NUM_STR_BUF, 16); mp = abi_srrp_app_str(g_tmp, mp, NUM_STR_BUF);
      if (m < 5) { w8(g_tmp + mp, 58); mp = mp + 1; }
    }
    w8(g_tmp + mp, 0); gui_str_clip(x + 6, y + 24, g_tmp, 33, 11, -1);
  }
  if (wpid != 0) {
    int wp = abi_srrp_app_str(g_tmp, 0, "WiFi ");
    hal_itoa(wpid & 65535, NUM_STR_BUF, 16); wp = abi_srrp_app_str(g_tmp, wp, NUM_STR_BUF); w8(g_tmp + wp, 58); wp = wp + 1;
    hal_itoa((wpid >>> 16) & 65535, NUM_STR_BUF, 16); wp = abi_srrp_app_str(g_tmp, wp, NUM_STR_BUF);
    wp = abi_srrp_app_str(g_tmp, wp, ": found, not supported yet");
    w8(g_tmp + wp, 0); gui_str_clip(x + 6, y + 34, g_tmp, 33, 12, -1);
  }

  // Mode buttons
  wbtn(6, 46, 46, 11, "DHCP", g_mode == 0);
  wbtn(54, 46, 54, 11, "Static", g_mode == 1);
  wbtn(110, 46, 54, 11, "Direct", g_mode == 2);
  wbtn(168, 46, 44, 11, "Save", 0);
  wbtn(216, 46, 48, 11, "Test", 0);

  // Editable fields
  wstr(6, 61, "IP:", 15);  int c0 = 0; if (g_field == 0) c0 = 1; hal_rect(x + 38, y + 60, 124, 10, c0); gui_str_clip(x + 40, y + 61, g_f_ip, 15, 15, -1);
  wstr(6, 73, "GW:", 15);  int c1 = 0; if (g_field == 1) c1 = 1; hal_rect(x + 38, y + 72, 124, 10, c1); gui_str_clip(x + 40, y + 73, g_f_gw, 15, 15, -1);
  wstr(6, 85, "DNS:", 15); int c2 = 0; if (g_field == 2) c2 = 1; hal_rect(x + 38, y + 84, 124, 10, c2); gui_str_clip(x + 40, y + 85, g_f_dns, 15, 15, -1);
  wstr(6, 97, "URL:", 15); int c3 = 0; if (g_field == 3) c3 = 1; hal_rect(x + 38, y + 96, 228, 10, c3); gui_str_clip(x + 40, y + 97, g_f_url, 28, 15, -1);

  if (g_mode == 2) {
    gui_str_clip(x + 6, y + 110, "Peer: 192.168.77.2/24 gw .1", 33, 14, -1);
    gui_str_clip(x + 6, y + 120, "Win: ncpa.cpl -> IPv4 static", 33, 7, -1);
  } else {
    // 6-step progress bar
    wstr(6, 110, "Test steps (0-6):", 11); wnum(148, 110, g_step_done, 14);
    int sc = 12; if (g_state == 0) sc = 10; gui_str_clip(x + 6, y + 122, nc_state_msg(g_state), 33, sc, -1);
  }
  wstr(6, 138, "State enum:", 7); wnum(98, 138, g_state, 14);
}

void app_click(int wid, int rx, int ry) {
  if (ry >= 45 && ry <= 58) {
    if (rx >= 6 && rx < 52) { g_mode = 0; nc_save_conf(); }
    else if (rx >= 54 && rx < 108) { g_mode = 1; }
    else if (rx >= 110 && rx < 164) {
      g_mode = 2;
      nc_strcpy(g_f_ip, "192.168.77.1", 30);
      nc_strcpy(g_f_gw, "192.168.77.2", 30);
      nc_strcpy(g_f_dns, "192.168.77.2", 30);
      nc_save_conf();
    }
    else if (rx >= 168 && rx < 212) { nc_save_conf(); }
    else if (rx >= 216 && rx < 268) { nc_run_test(); }
    return;
  }
  if (ry >= 59 && ry < 71) g_field = 0;
  else if (ry >= 71 && ry < 83) g_field = 1;
  else if (ry >= 83 && ry < 95) g_field = 2;
  else if (ry >= 95 && ry < 107) g_field = 3;
}

void app_key(int ascii, int vk, int mods) {
  if (vk == 9) { g_field = (g_field + 1) & 3; return; }
  int buf = g_f_ip; int ml = 20;
  if (g_field == 1) buf = g_f_gw;
  else if (g_field == 2) buf = g_f_dns;
  else if (g_field == 3) { buf = g_f_url; ml = 88; }
  else if (g_field == 4) { buf = g_f_mask; ml = 15; }
  int l = hal_strlen(buf);
  if (vk == 8 || ascii == 8) { if (l > 0) w8(buf + l - 1, 0); return; }
  if (vk == 13 || ascii == 13) { nc_save_conf(); return; }
  if (ascii >= 32 && ascii < 127 && l < ml) { w8(buf + l, ascii); w8(buf + l + 1, 0); }
}
