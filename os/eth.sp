// SpiralOS 1.8 — Ethernet Driver Proxy (loads /apps/eth.spir SAPP v2 driver module)
int g_eth_mod_base;
int g_eth_mod_fn;
int g_eth_info_buf;

int eth_call(int op, int a, int b) {
  if (g_eth_mod_fn == 0) return 0;
  return icall(op, a, b, g_eth_mod_fn);
}
int eth_type() { if (g_eth_info_buf == 0) return 0; return r32(g_eth_info_buf); }
void eth_poll() { if (g_eth_mod_fn != 0) icall(1, 0, 0, g_eth_mod_fn); }
int eth_snet_tx(int a, int b) { return eth_call(2, a, b); }
int eth_snet_rx(int a, int b) { return eth_call(3, a, b); }
int eth_ping(int ip, int seq) { if (g_eth_mod_fn == 0) return -1; return icall(4, ip, seq, g_eth_mod_fn); }
int eth_parse_ip(int s) { return eth_call(5, s, 0); }
void eth_init_drv() {
  g_eth_info_buf = heap_alloc(128);
  if (g_eth_info_buf != 0) hal_memset(g_eth_info_buf, 0, 128);
  if (hal_info(0) == 2) g_eth_mod_base = app_load_path("/apps/eth.spir", g_eth_info_buf);
  if (g_eth_mod_base != 0) g_eth_mod_fn = g_eth_mod_base + r32(g_eth_mod_base + 0x34);
}
