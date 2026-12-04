int g_abi_p;
void abi_add(int f) { w32(g_abi_p, f); g_abi_p = g_abi_p + 4; }
int g_desk_mod_base; int g_desk_mod_fn; int g_desk_shm;
int g_bod_mod_base; int g_bod_mod_fn;
const VM_HEAP_BASE    = 0x370000;
const HEAP_BLK_MAGIC  = 0x48454150; // "HEAP"
const ABI_TABLE_ADDR  = 0x04DD80;
const SAPP_HDR_MAGIC  = 0x50504153; // "SAPP"
const SAPP_FMT_VER    = 2;
int g_heap_total;
int g_heap_head;
int g_loader_last_err;
int win_mod_base[16];
int win_mod_draw[16];
int win_mod_click[16];
int win_mod_key[16];
int win_mod_tick[16];
int win_mod_init[16];
int g_abi_state[32];
void heap_update_stats() {
int free_b = 0;
int used_b = 0;
int p = g_heap_head;
while (p != 0) {
if (r32(p) != HEAP_BLK_MAGIC) break;
int sz = r32(p + 4);
if (r32(p + 8) != 0) free_b = free_b + sz;
else used_b = used_b + sz;
p = r32(p + 12);
}
w32(VMRAM_STATUS + 0x40, free_b);
w32(VMRAM_STATUS + 0x44, used_b);
w32(VMRAM_STATUS + 0x48, g_heap_total);
}
void heap_init() {
int ram_sz = hal_info(1);
if (ram_sz < 0x00400000) ram_sz = 0x00400000;
int avail = (ram_sz - VM_HEAP_BASE) & (~15);
if (avail < 65536) avail = 65536;
g_heap_total = avail;
g_heap_head = VM_HEAP_BASE;
w32(g_heap_head + 0, HEAP_BLK_MAGIC);
w32(g_heap_head + 4, avail);
w32(g_heap_head + 8, 1);
w32(g_heap_head + 12, 0);
heap_update_stats();
}
int heap_alloc(int req_bytes) {
if (req_bytes <= 0) req_bytes = 16;
int need = ((req_bytes + 15) & (~15)) + 16;
int p = g_heap_head;
while (p != 0) {
if (r32(p) != HEAP_BLK_MAGIC) return 0;
int sz = r32(p + 4);
int is_free = r32(p + 8);
if (is_free == 1 && sz >= need) {
int rem = sz - need;
if (rem >= 32) {
int nxt = p + need;
w32(nxt + 0, HEAP_BLK_MAGIC);
w32(nxt + 4, rem);
w32(nxt + 8, 1);
w32(nxt + 12, r32(p + 12));
w32(p + 4, need);
w32(p + 12, nxt);
}
w32(p + 8, 0);
heap_update_stats();
return p + 16;
}
p = r32(p + 12);
}
return 0;
}
void heap_free(int ptr) {
if (ptr < VM_HEAP_BASE + 16) return;
int blk = ptr - 16;
if (r32(blk) != HEAP_BLK_MAGIC) return;
w32(blk + 8, 1);
int p = g_heap_head;
while (p != 0) {
if (r32(p) != HEAP_BLK_MAGIC) break;
int nxt = r32(p + 12);
if (r32(p + 8) == 1 && nxt != 0 && r32(nxt) == HEAP_BLK_MAGIC && r32(nxt + 8) == 1) {
int sz = r32(p + 4);
if (p + sz == nxt) {
w32(p + 4, sz + r32(nxt + 4));
w32(p + 12, r32(nxt + 12));
w32(nxt, 0);
continue;
}
}
p = nxt;
}
heap_update_stats();
}
int heap_free_bytes() {
heap_update_stats();
return r32(VMRAM_STATUS + 0x40);
}
int heap_used_bytes() {
heap_update_stats();
return r32(VMRAM_STATUS + 0x44);
}
void loader_set_err(int msg_str) {
hal_memset(LOADER_ERR_BUF, 0, 128);
int n = hal_strlen(msg_str);
if (n > 126) n = 126;
hal_memcpy(LOADER_ERR_BUF, msg_str, n);
g_loader_last_err = 1;
}
int app_abi_state_sync() {
g_abi_state[0] = thm_taskbar_bg;
g_abi_state[1] = thm_win_bg;
g_abi_state[2] = thm_title_active;
g_abi_state[3] = thm_taskbar_fg;
g_abi_state[4] = thm_accent;
g_abi_state[5] = g_machine_id;
g_abi_state[6] = g_local_node_id;
g_abi_state[7] = g_has_snet;
g_abi_state[8] = g_uptime_frames;
g_abi_state[9] = g_win_count;
g_abi_state[10] = g_focused_win;
g_abi_state[11] = r32(VMRAM_STATUS + 0x08);
g_abi_state[12] = r32(VMRAM_STATUS + 0x0C);
g_abi_state[13] = r32(VMRAM_STATUS + 0x10);
g_abi_state[14] = g_notes_dirty;
g_abi_state[15] = g_notes_len;
g_abi_state[16] = g_edit_dirty;
g_abi_state[17] = g_edit_len;
g_abi_state[18] = g_paint_dirty;
g_abi_state[19] = g_dlg_active;
g_abi_state[20] = g_dlg_owner_app;
return &g_abi_state;
}
int bod_call(int op, int a, int b) {
  if (g_bod_mod_fn == 0) {
    g_bod_mod_base = app_load_path("/apps/build.spir", 0);
    if (g_bod_mod_base != 0) g_bod_mod_fn = g_bod_mod_base + r32(g_bod_mod_base + 0x34);
  }
  if (g_bod_mod_fn == 0) return 0;
  return icall(op, a, b, g_bod_mod_fn);
}
int app_load_path(int path_str, int arg0) {
g_loader_last_err = 0; w8(LOADER_ERR_BUF, 0); w32(VMRAM_STATUS + 0x7C, 0);
int from_shelf = 0; int fptr = 0; int fsz = 0; int cksum_ok = 0;
if (is_shelf_path(path_str)) {
  fat_select_path(path_str); fat_ensure_mounted(); fsz = fat_stat(path_str);
  if (fsz < 64) { loader_set_err("App not found"); return 0; }
  fptr = heap_alloc(fsz + 16); if (fptr == 0) { loader_set_err("Out of heap"); return 0; }
  fat_read_file(path_str, fptr, fsz); from_shelf = 1;
} else if (match_prefix(path_str, "/apps/") && hal_strcmp(path_str, "/apps/build.spir") == 0) {
  int info = 0x047D40; w32(info, 0); w32(info + 4, 0); w32(info + 8, 0);
  fptr = bod_call(1001, path_str, info);
  if (fptr == 0) { if (r8(LOADER_ERR_BUF) == 0) loader_set_err("App not found"); return 0; }
  fsz = r32(info); from_shelf = r32(info + 4); cksum_ok = r32(info + 8);
} else {
  int idx = fs_find(path_str);
  if (idx < 0) { loader_set_err("App not found"); return 0; }
  fptr = fs_entry_data_ptr(idx); fsz = fs_entry_size(idx);
}
if (fsz < 64) {
loader_set_err("Corrupt app: file too small");
return 0;
}
int magic = r32(fptr + 0x00);
if (magic != SAPP_HDR_MAGIC) {
loader_set_err("Corrupt app: bad SAPP magic");
return 0;
}
int ver = r32(fptr + 0x04);
if (ver < SAPP_FMT_VER) {
loader_set_err("Unsupported older app format version");
return 0;
}
if (ver > SAPP_FMT_VER) {
loader_set_err("Unsupported newer app format version");
return 0;
}
int code_off  = r32(fptr + 0x0C);
int code_sz   = r32(fptr + 0x10);
int bss_sz    = r32(fptr + 0x1C);
int reloc_off = r32(fptr + 0x20);
int reloc_cnt = r32(fptr + 0x24);
if (code_off < 64 || code_sz < 0 || reloc_off < code_off + code_sz || reloc_cnt < 0) {
loader_set_err("Corrupt app: invalid header layout");
return 0;
}
if (reloc_off + reloc_cnt * 4 > fsz) {
loader_set_err("Corrupt app: truncated relocation table");
return 0;
}
if (cksum_ok == 0) {
int want_hash = r32(fptr + 0x3C); w32(fptr + 0x3C, 0);
int h = cc_fnv1a(fptr, fsz); w32(fptr + 0x3C, want_hash);
if (h != want_hash) {
loader_set_err("Corrupt app: checksum mismatch");
return 0;
}
}
int total_mem = reloc_off + bss_sz;
int base = heap_alloc(total_mem);
if (base == 0) {
loader_set_err("Out of heap memory loading app");
return 0;
}
if (base + reloc_off >= 0x007F0000) {
heap_free(base);
loader_set_err("Executable code address out of range");
return 0;
}
hal_memcpy(base, fptr, reloc_off);
if (bss_sz > 0) hal_memset(base + reloc_off, 0, bss_sz);
int bss_base = base + reloc_off;
for (int r = 0; r < reloc_cnt; r++) {
int ent = r32(fptr + reloc_off + r * 4);
int rtype = (ent >>> 24) & 0xFF;
int off = ent & 0x00FFFFFF;
if (off + 4 > reloc_off) {
heap_free(base);
loader_set_err("Corrupt app: relocation out of bounds");
return 0;
}
if (rtype == 1) {
int w = r32(base + off);
int tgt = (w & 0x007FFFFF) + base;
w32(base + off, (w & 0xFF800000) | (tgt & 0x007FFFFF));
} else if (rtype == 2 || rtype == 3) {
if (off + 8 > reloc_off) {
heap_free(base);
loader_set_err("Corrupt app: ptr32 reloc out of bounds");
return 0;
}
int lo = r32(base + off) & 0xFFFF;
int hi = r32(base + off + 4) & 0xFFFF;
int val = ((hi << 16) | lo) + base;
if (rtype == 3) val = ((hi << 16) | lo) + bss_base;
w32(base + off, (OP_PUSH_U16 << 24) | (val & 0xFFFF));
w32(base + off + 4, (OP_PUSH_HI << 24) | ((val >>> 16) & 0xFFFF));
}
}
if (from_shelf != 0) heap_free(fptr);
int init_off = r32(base + 0x28);
if (init_off != 0) {
app_abi_state_sync();
icall(ABI_TABLE_ADDR, arg0, base + init_off);
}
return base;
}
void app_unload_base(int base) {
if (base == 0) return;
int init_off = r32(base + 0x28);
if (init_off != 0) {
icall(ABI_TABLE_ADDR, -1, base + init_off);
}
heap_free(base);
}
void app_unload_win(int wid) {
if (wid < 0 || wid >= 16) return;
if (win_mod_base[wid] != 0) {
app_unload_base(win_mod_base[wid]);
win_mod_base[wid] = 0;
win_mod_init[wid] = 0;
win_mod_draw[wid] = 0;
win_mod_click[wid] = 0;
win_mod_key[wid] = 0;
win_mod_tick[wid] = 0;
}
}
int app_path_for_id(int app_id) {
if (app_id == APP_ABOUT)     return "/apps/about.spir";
if (app_id == APP_CALC)      return "/apps/calc.spir";
if (app_id == APP_CLOCK)     return "/apps/clock.spir";
if (app_id == APP_SNAKE)     return "/apps/snake.spir";
if (app_id == APP_BLOCKS)    return "/apps/blocks.spir";
if (app_id == APP_SOLITAIRE) return "/apps/solitaire.spir";
if (app_id == APP_PAINT)     return "/apps/paint.spir";
if (app_id == APP_NOTES)     return "/apps/notes.spir";
if (app_id == APP_EDIT)      return "/apps/edit.spir";
if (app_id == APP_CHAT)      return "/apps/chat.spir";
if (app_id == APP_BROWSER)   return "/apps/browser.spir";
if (app_id == APP_TRANSFER)  return "/apps/transfer.spir";
if (app_id == APP_THEME)     return "/apps/theme.spir";
if (app_id == APP_VIEWER)    return "/apps/viewer.spir";
if (app_id == APP_SYSMON)    return "/apps/sysmon.spir";
if (app_id == APP_FILES)     return "/apps/files.spir";
if (app_id == APP_BUILD)     return "/apps/build.spir";
if (app_id == APP_ZORK)      return "/apps/zork.spir";
if (app_id == APP_TRACKER)   return "/apps/tracker.spir";
if (app_id == APP_SCUMM) { if (fs_find("/apps/scumm.spir") >= 0) return "/apps/scumm.spir"; return "/shelf/scumm.spi"; }
if (app_id == APP_GAMES) return "/apps/games.spir";
if (app_id == APP_NETCFG) return "/apps/netcfg.spir";
return 0;
}
int app_attach_to_win(int wid, int app_id, int arg0) {
if (wid < 0 || wid >= 16) return 0;
if (win_mod_base[wid] != 0) return 1;
int p = app_path_for_id(app_id);
if (p == 0) return 0;
int base = app_load_path(p, arg0);
if (base == 0) return -1;
win_mod_base[wid] = base;
int o = r32(base + 0x28); if (o != 0) win_mod_init[wid] = base + o;
o = r32(base + 0x2C);     if (o != 0) win_mod_draw[wid] = base + o;
o = r32(base + 0x30);     if (o != 0) win_mod_click[wid] = base + o;
o = r32(base + 0x34);     if (o != 0) win_mod_key[wid] = base + o;
o = r32(base + 0x38);     if (o != 0) win_mod_tick[wid] = base + o;
return 1;
}
int sns_peer_count() {
int c = 0;
for (int i = 0; i < 8; i++) {
int pe = SNS_PEER_TAB + i * 64;
if (r32(pe) != 0 && sns_peer_is_stale(pe) == 0) c = c + 1;
}
return c;
}
int sns_peer_name(int idx) {
int seen = 0;
for (int i = 0; i < 8; i++) {
int pe = SNS_PEER_TAB + i * 64;
if (r32(pe) != 0 && sns_peer_is_stale(pe) == 0) { if (seen == idx) return pe + 50; seen = seen + 1; }
}
return "Broadcast";
}
int sns_peer_node(int idx) {
int seen = 0;
for (int i = 0; i < 8; i++) {
int pe = SNS_PEER_TAB + i * 64;
if (r32(pe) != 0 && sns_peer_is_stale(pe) == 0) { if (seen == idx) return r32(pe); seen = seen + 1; }
}
return 0xFFFF;
}
void abi_init() {
for (int i = 0; i < 16; i++) {
win_mod_base[i] = 0;
win_mod_init[i] = 0;
win_mod_draw[i] = 0;
win_mod_click[i] = 0;
win_mod_key[i] = 0;
win_mod_tick[i] = 0;
}
g_abi_p = ABI_TABLE_ADDR;
abi_add(fn_addr(fs_find));
abi_add(fn_addr(fs_count));
abi_add(fn_addr(fs_nth_index));
abi_add(fn_addr(fs_entry_ptr));
abi_add(fn_addr(fs_entry_flags));
abi_add(fn_addr(fs_entry_data_ptr));
abi_add(fn_addr(fs_entry_size));
abi_add(fn_addr(fs_write));
abi_add(fn_addr(fs_delete));
abi_add(fn_addr(fs_free_bytes));
abi_add(fn_addr(fs_used_bytes));
abi_add(fn_addr(gui_set_win));
abi_add(fn_addr(gui_reg_ctl));
abi_add(fn_addr(gui_button));
abi_add(fn_addr(wbtn));
abi_add(fn_addr(wstr));
abi_add(fn_addr(wnum));
abi_add(fn_addr(gui_str_clip));
abi_add(fn_addr(gui_caret_on));
abi_add(fn_addr(gui_draw_vscroll));
abi_add(fn_addr(gui_blit_clipped));
abi_add(fn_addr(wm_open));
abi_add(fn_addr(wm_close));
abi_add(fn_addr(heap_alloc));
abi_add(fn_addr(heap_free));
abi_add(fn_addr(heap_free_bytes));
abi_add(fn_addr(shell_print));
abi_add(fn_addr(shell_open_file));
abi_add(fn_addr(dlg_open));
abi_add(fn_addr(dlg_draw));
abi_add(fn_addr(dlg_click));
abi_add(fn_addr(dlg_key));
abi_add(fn_addr(clip_copy_bytes));
abi_add(fn_addr(clip_paste_buf));
abi_add(fn_addr(theme_select));
abi_add(fn_addr(cc_rebuild_os_image));
abi_add(fn_addr(asm_rebuild_native_cores));
abi_add(fn_addr(net_send_chat));
abi_add(fn_addr(net_send_file));
abi_add(fn_addr(net_http_get));
abi_add(fn_addr(sns_peer_count));
abi_add(fn_addr(sns_peer_name));
abi_add(fn_addr(sns_peer_node));
abi_add(fn_addr(os_version_str));
abi_add(fn_addr(app_load_path));
abi_add(fn_addr(app_unload_base));
abi_add(fn_addr(open_app_by_id));
abi_add(fn_addr(field_key_common));
abi_add(fn_addr(os_machine_name));
abi_add(fn_addr(app_abi_state_sync));
abi_add(fn_addr(heap_used_bytes));
abi_add(fn_addr(app_register_tick));
abi_add(fn_addr(theme_select));
abi_add(fn_addr(net_send_snake_state));
abi_add(fn_addr(srrp_append_str));
abi_add(fn_addr(srrp_append_int));
abi_add(fn_addr(srrp_kv));
abi_add(fn_addr(sns_resolve));
abi_add(fn_addr(web_set_page_buf));
abi_add(fn_addr(fat_mount));
abi_add(fn_addr(fat_ensure_mounted));
abi_add(fn_addr(fat_stat));
abi_add(fn_addr(fat_read_file));
abi_add(fn_addr(fat_write_file));
abi_add(fn_addr(fat_append_file));
abi_add(fn_addr(fat_mkdir));
abi_add(fn_addr(fat_delete));
abi_add(fn_addr(fat_rename));
abi_add(fn_addr(fat_list_dir));
abi_add(fn_addr(audio_caps));
abi_add(fn_addr(audio_rate));
abi_add(fn_addr(audio_reset));
abi_add(fn_addr(audio_ch_play));
abi_add(fn_addr(audio_ch_stop));
abi_add(fn_addr(audio_ch_set_vol_pan));
abi_add(fn_addr(audio_ch_set_step));
abi_add(fn_addr(audio_mix_render));
abi_add(fn_addr(audio_mix_submit));
abi_add(fn_addr(audio_tone));
abi_add(fn_addr(tv_create));
abi_add(fn_addr(tv_clear));
abi_add(fn_addr(tv_append_char));
abi_add(fn_addr(tv_append_line));
abi_add(fn_addr(tv_scroll_by));
abi_add(fn_addr(tv_draw));
abi_add(fn_addr(tv_mouse));
abi_add(fn_addr(tv_copy_sel));
abi_add(fn_addr(tv_save_transcript));
abi_add(fn_addr(tv_line_count));
abi_add(fn_addr(tv_set_sel));
abi_add(fn_addr(desk_call));
abi_add(fn_addr(audio_vol_op));
abi_add(fn_addr(eth_call));
abi_add(fn_addr(hda_call));
abi_add(fn_addr(win_info_abi));
abi_add(fn_addr(open_app_with_arg));
g_abi_p = 0x047D80;
abi_add(fn_addr(cc_compile_app));
abi_add(fn_addr(cc_fnv1a));
abi_add(fn_addr(cc_stamp_cack));
abi_add(fn_addr(fat_select_path));
}

int desk_call(int op, int a, int b) {
  if (g_desk_mod_fn == 0) return 0;
  return icall(op, a, b, g_desk_mod_fn);
}
void desk_init_drv() {
  g_desk_shm = heap_alloc(512);
  if (g_desk_shm != 0) hal_memset(g_desk_shm, 0, 512);
  g_desk_mod_base = app_load_path("/apps/desk.spir", g_desk_shm);
  if (g_desk_mod_base != 0) g_desk_mod_fn = g_desk_mod_base + r32(g_desk_mod_base + 0x34);
}
