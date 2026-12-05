# SpiralOS 1.6 Loadable Application Format (`APPS.md`)

SpiralOS 1.6 ("Open Shelf") moves 18 desktop applications out of the 128 KB resident SPIR core into self-contained, relocatable `.spir` binary modules stored under `/apps/*.spir` in SpiralFS and loaded on demand into the dynamic VM heap.

## 1. Design Rationale: What Stays in Core vs. Loadable Modules

- **Resident in SPIR Core (`93,616 / 131,072` bytes used, `37,456` bytes free):**
  - Kernel, HAL wrappers, preemptive round-robin task scheduler (`os/kernel.sp`)
  - SpiralFS 127-entry filesystem driver (`os/fs.sp`)
  - GUI widget primitives, clipping, window manager, launcher, shared file dialogs, and clipboard (`os/gui.sp`, `os/wm.sp`, `os/os.sp`)
  - StudioNet 1.0 protocol stack (SNS, SDP, SSP, SRRP, SpiralHttpd) (`os/net.sp`)
  - Heap allocator, ABI jump table, and SAPP v2 module loader (`os/loader.sp`)
  - `SpiralSh` shell (`os/apps1.sp`), the self-hosting SpiralC compiler (`os/cc.sp`), and the in-OS x86/TC-32 native assemblers (`os/asm.sp`)
  - **Why SpiralC & the assemblers stay in core:** Keeping `cc.sp`, `asm.sp`, and `SpiralSh` resident guarantees that `rebuild` and `asm` work even if `/apps/*.spir` is damaged or empty, and avoids bootstrapping circularity when recompiling all 18 `/apps/*.spir` modules in place during self-hosting.
- **Loadable `.spir` Modules (`/apps/*.spir`, 18 apps):**
  `about`, `calc`, `clock`, `sysmon`, `theme`, `viewer`, `build`, `transfer`, `snake`, `paint`, `blocks`, `solitaire`, `notes`, `edit`, `files`, `chat`, `browser`, and `zork` (Z-Machine v3 interpreter).

## 2. SAPP v2 Binary Container Format

Every loadable app file begins with a 64-byte little-endian header (`SAPP`, format version `2`), followed by executable SPIR bytecode, string pool, and a relocation table. Global/static data (`.bss`) is zero-allocated immediately after the loaded image in the heap.

| Offset | Size | Field | Description |
| --- | --- | --- | --- |
| `0x00` | 4 B | `magic` | `0x50504153` (`"SAPP"` little-endian) |
| `0x04` | 4 B | `format_version` | `2` (older versions `< 2` or newer `> 2` are refused with a diagnostic) |
| `0x08` | 4 B | `abi_version` | `1` (matches `ABI_TABLE_ADDR = 0x04DD80`) |
| `0x0C` | 4 B | `code_off` | Byte offset of bytecode section (`64` = `0x40`) |
| `0x10` | 4 B | `code_size` | Byte length of SPIR bytecode |
| `0x14` | 4 B | `str_off` | Byte offset of string pool |
| `0x18` | 4 B | `str_size` | Byte length of string pool |
| `0x1C` | 4 B | `bss_size` | Zero-initialized global/BSS byte count (placed at `base + reloc_off`) |
| `0x20` | 4 B | `reloc_off` | Byte offset of relocation table (also loaded image size before BSS) |
| `0x24` | 4 B | `reloc_count` | Number of 32-bit relocation entries |
| `0x28` | 4 B | `init_off` | Relative PC offset of `app_init(abi, arg0)` (`0` if absent) |
| `0x2C` | 4 B | `draw_off` | Relative PC offset of `app_draw(x, y, w, h)` (`0` if absent) |
| `0x30` | 4 B | `click_off` | Relative PC offset of `app_click(wid, rx, ry)` (`0` if absent) |
| `0x34` | 4 B | `key_off` | Relative PC offset of `app_key(ascii, vk, mods)` (`0` if absent) |
| `0x38` | 4 B | `tick_off` | Relative PC offset of `app_tick()` (`0` if absent) |
| `0x3C` | 4 B | `checksum` | FNV-1a 32-bit hash over entire file with bytes `0x3C..0x3F` zeroed |

### Relocation Table Entries (4 bytes each)
Each 32-bit entry encodes `(type << 24) | (offset & 0x00FFFFFF)` where `offset` is relative to the start of the loaded module (`base`):
- `RELOC_JUMP24 = 1`: Adds `base` to the 24-bit jump/call target of a `JMP`, `JZ`, `JNZ`, or `CALL` instruction (preserving the opcode byte and `CALL` drop-return bit 23).
- `RELOC_PTR32 = 2`: Adds `base` to a `PUSH_U16` + `PUSH_HI` 32-bit string/code address immediate pair.
- `RELOC_BSS32 = 3`: Adds `base + reloc_off` to a `PUSH_U16` + `PUSH_HI` 32-bit global/BSS address immediate pair (module globals are compiled relative to `0` and relocated into the module's heap BSS region).

## 3. Core-to-App ABI Table & Indirect Calls (`OP_CALL_IND`)

- **New VM Opcode `0x28` (`OP_CALL_IND`):** Pops a 32-bit target VM PC from the data stack, pushes `(return_pc, saved_fp)` onto the call stack (preserving bit 23 as the drop-return flag, identical to `OP_CALL`), and transfers control to `target_pc`. Implemented identically in `core/core_x86.js`, `core/core_tc32.js`, and `core/core_triton.js`.
- **ABI Table (`0x04DD80`):** Populated at boot by `abi_init()` in `os/loader.sp` with 59 function pointers (SpiralFS operations, GUI widgets, WM open/close, heap alloc/free/stats, shared file dialogs, clipboard, themes, compiler/assembler rebuild hooks, StudioNet chat/file/HTTP/SNS helpers, and OS metadata). Apps include `/src/app_abi.sp` and invoke OS services via `icall(..., r32(ABI_BASE + slot * 4))`.
- **Lifecycle & Zero-Leak Unloading:** Opening a window calls `app_attach_to_win()`, which validates magic, version (`== 2`), bounds, and FNV-1a checksum before allocating `reloc_off + bss_sz` from the coalescing free-list heap (`VM_HEAP_BASE = 0x370000 .. hal_info(1)`). Closing a window calls `app_init(ABI_TABLE_ADDR, -1)` so the app frees any private heap sub-allocations (e.g., Zork's Z-machine RAM/stack/buffers), then calls `heap_free(base)`.

## 4. Measured Module Sizes & Core Headroom (SpiralOS 1.6)

- **SPIR Core:** `93,616 / 131,072` bytes used, **`37,456` bytes free** (up from `536` bytes free in 1.5).
- **18 Loadable Modules (`/apps/*.spir`, total `129,092` bytes on SpiralFS):**
  `about` (`2,760` B), `calc` (`4,948` B), `clock` (`6,584` B), `sysmon` (`2,900` B), `theme` (`3,332` B), `viewer` (`3,272` B), `build` (`3,228` B), `transfer` (`3,488` B), `snake` (`5,972` B), `paint` (`4,824` B), `blocks` (`11,800` B), `solitaire` (`18,008` B), `notes` (`8,736` B), `edit` (`6,280` B), `files` (`5,936` B), `chat` (`3,496` B), `browser` (`8,864` B), `zork` (`25,024` B).

---

## 5. SpiralOS 1.9 "Home" Additions (`/home/desktop.cfg`, ABI Slots `90..95`, New SAPP Modules)

### 5.1 Desktop Shortcut Persistence Format (`/home/desktop.cfg`)
Stored in plain text on SpiralFS by `/apps/desk.spir` (`os/apps/app_desk.sp`), one shortcut per line:
```text
<kind>,<x>,<y>,<icon_id>,<name>,<target>
```
- `kind`: `A` (application shortcut) or `F` (file shortcut).
- `x`, `y`: desktop coordinates (`x` clamped `2..284`, `y` clamped `14..158`).
- `icon_id`: glyph badge index (`0..25`).
- `name`: display label (up to 21 chars; editable via right-click -> Rename).
- `target`: decimal `app_id` when `kind == A`, or full file path (e.g., `/home/readme.txt`, `/shelf/story.z3`) when `kind == F`.
- Removing a shortcut removes only its line from `/home/desktop.cfg` and never deletes the underlying file.

### 5.2 Wallpaper Persistence (`/home/wallpaper.cfg`) & Memory Cost
- Format: `<mode>,<path>\n` (`mode`: `0`=none/theme, `1`=tile, `2`=centre, `3`=stretch nearest-neighbour).
- Decoded once on selection (`.pic` or uncompressed `BITMAPINFOHEADER` BMP 1/4/8/24 bpp, bottom-up & top-down) and mapped via the single documented function `rgb_to_pal(r, g, b)` (nearest squared Euclidean distance in `VMRAM_PALETTE` `0x0FFA00`, lowest index breaks ties, no dithering).
- Cached in a `320×172` (`55,040` bytes / `53.75` KB) heap buffer; blitted per frame without re-decoding.

### 5.3 ABI Table Extension (`0x04DD80`, Slots `90..95`)
- `90`: `abi_desk_call(op, a, b)` — Desktop shortcuts, drag-and-drop, BMP decoder (`op=10`), wallpaper, volume tray.
- `91`: `abi_audio_vol_op(op, val)` — Master volume/mute get & set (shared with `vol`/`mute` & `/etc/audio.conf`).
- `92`: `abi_eth_call(op, a, b)` — Ethernet, DHCP/static, DNS, HTTP/1.1, and Socket API (`ops 35..39`).
- `93`: `abi_hda_call(op, a, b)` — HDA status (`op=1010`), `hdadump` (`op=1011`), jack-sense poll (`op=1012`).
- `94`: `abi_win_info(a, b)` — Window hit-test and geometry/app query.
- `95`: `abi_open_app_arg(app_id, path_or_flag)` — Launch app with initial file path (`APP_LAUNCH_PATH_BUF`) or second Files window (`arg=1`).

### 5.4 Measured 1.9 Module Sizes (All 24 SAPP v2 Modules on Main Disk)
- SPIR Core: `129,104 / 131,072` B used, **`1,968` B free**.
- New/rewritten 1.9 modules: `desk=26,408 B`, `games=8,144 B`, `netcfg=12,076 B`, `hda=22,876 B`, `eth=42,816 B`, `browser=40,324 B` (Vanta Lite).
- Updated 1.9 modules: `theme=7,952 B`, `viewer=7,064 B`, `edit=8,740 B`, `files=13,572 B`.

### 5.5 Vanta Lite (§6) Computed Style & Universal Vanta Mapping Rules
Vanta Lite (`/apps/browser.spir`, `os/apps/app_browser.sp`) lifts Vanta's HTML tokenizer/tree builder, CSS selector/cascade engine, and `UA_STYLESHEET` (`vanta/index.html:4350-4384`). It supports 1-, 2-, 3-, and 4-value `margin`/`padding` shorthands and all 8 longhands (`margin-top/right/bottom/left`, `padding-top/right/bottom/left`). Because SpiralC is 32-bit integer-only and renders on SpiralOS's dark bitmap canvas, every element's computed styles follow these universal, element-agnostic rules (no per-tag exceptions):
- **Integer pixel lengths:** All CSS lengths (`font-size`, `margin-*`, `padding-*`, `border-width`, `width`, `height`, `max-width`, `line-height`) truncate to 32-bit integers (`Math.trunc(px)`).
- **`display`:** `none`→`0`, `block`→`1`, `inline`→`2`, `inline-block`→`3`, `list-item`→`4`. Any non-§6 display value (`table`, `table-row-group`, `table-row`, `table-cell`, `flex`, `grid`, `inline-flex`) maps to `block` (`1`).
- **`width` / `height` / `max-width`:** `auto` / `none` maps to `-1`; explicit lengths map to `Math.trunc(px)`.
- **`line-height`:** `normal` maps to `0` (resolved during bitmap layout to `10 px` if `font-size < 16`, or `16 px` if `font-size >= 16`); explicit pixel lengths map to `Math.trunc(px)`.
- **`border-color`:** When `border-width == 0`, stored as `-1` (no border drawn); when `border-width > 0`, equals `border-top-color` RGB24.
- **`color` & `background-color`:** Exact RGB24 matching Vanta (initial `color = 0x000000`, `background-color = -1` transparent). At paint time (`app_draw`), `color == 0x000000` on a transparent (`-1`) background is drawn in palette white (`15`) for legibility on the dark `#101018` viewport.
- **`font-weight` / `text-decoration` / `white-space` / `text-align` / `list-style-type`:** `font-weight` bold (`>=600` or `bold`)→`1` else `0`; `text-decoration` containing `underline`→`1` else `0` (non-inherited); `white-space: pre`→`1` else `0`; `text-align` `left/center/right`→`0/1/2`; `list-style-type` `none/disc/decimal`→`0/1/2`.

---

## SpiralOS 1.10 "Capsule Corp" — Build-on-Demand & Bootstrap Set

Starting in SpiralOS 1.10, only **6 bootstrap modules** ship prebuilt in `/apps/*.spir` on the 1.44 MB image. All other **18 applications** ship strictly as `/src/app_*.sp` source files and compile on first launch via `/apps/build.spir`.

### Prebuilt Bootstrap Set (6 Modules)
1. **`/apps/desk.spir` (26,544 B):** Desktop compositor, shortcut/wallpaper manager, and drag-and-drop shell needed immediately at boot.
2. **`/apps/files.spir` (13,708 B):** File manager required to browse `/home`, `/src`, `/shelf`, and `/store` before any on-demand build runs.
3. **`/apps/build.spir` (13,384 B):** Build-on-demand cache resolver, progress/cancel UI, `build all`/`build clean`, and `setupstore` MBR/FAT32 partitioner.
4. **`/apps/sysmon.spir` (4,900 B):** Opened automatically on boot alongside Shell (`SpiralSh`) to display live system counters.
5. **`/apps/hda.spir` (26,352 B):** Intel HDA audio driver, multi-pin routing, `hdadump`, and `hdainfo` live codec readback initialized during boot.
6. **`/apps/eth.spir` (42,952 B):** RTL8139/RTL8169 NIC driver and TCP/DNS/HTTP stack initialized during boot.

### Source-Only On-Demand Apps (18 Apps)
`about`, `calc`, `clock`, `theme`, `viewer`, `transfer`, `snake`, `paint`, `blocks`, `solitaire`, `notes`, `edit`, `chat`, `browser`, `zork`, `tracker`, `games`, `netcfg`.

### Cache Key & Tiered Eviction
- **Cache Key (`CACK` 16-byte trailer):** Appended after the SAPP v2 relocation table (`flags |= 1`) with magic `0x4B434143` (`"CACK"`), FNV-1a `srcHash` of `/src/app_<name>.sp`, FNV-1a `ccHash` of `/src/cc.sp`, and `abiVer = 110`. The full-file FNV-1a checksum (`hdr + 0x3C`) still runs on every load. Any mismatch (1-byte source edit, compiler change, ABI bump, truncation, or bit-flip) invalidates the cache and triggers a clean rebuild.
- **Tiered Cache:**
  1. `/store/cache/<name>.spir` on the FAT32 storage partition (when mounted).
  2. SpiralFS `/apps/<name>.spir` with LRU eviction of non-bootstrap cached modules (LRU timestamps live in `app_build.sp` BSS so read-only loads never mutate SpiralFS RAM; deleted sectors are reclaimed by `fs_write()`).
  3. Session RAM cache fallback when both `/store` and SpiralFS are full.
- **Shell commands:** `build all`, `build clean`, `setupstore`, `hdadump [-]`, `hdainfo`.


---

## 7. SpiralOS 1.10.2 Updates: Bootstrap Set, Vanta Lite Forms & HTTP Diagnostics

### 7.1 Updated Prebuilt Bootstrap Set (8 Modules, `163,456` B Total)
SpiralOS 1.10.2 adds `edit` (`8,876` B) and `notes` (`11,320` B) to the prebuilt bootstrap set alongside `desk` (`26,544` B), `files` (`13,708` B), `build` (`14,608` B), `sysmon` (`4,900` B), `hda` (`30,100` B), and `eth` (`53,312` B):
- **Justification:** Code editing (`SpiralEdit`) and plain-text notes (`Notes`) are everyday core tools; prebuilding them costs `~20.5` KB on SpiralFS (`210,944` B / `206.0` KB free, well above the `128` KB floor), makes self-host editing instant, and restores frozen `tests/selfhost.js` (4/4 Parts A–D) and `tests/spiralos-161.js` Part 2 unchanged.
- **Source-Only Apps (16 Modules, built on demand via `app_build.sp`):** `about`, `blocks`, `browser`, `calc`, `chat`, `clock`, `games`, `netcfg`, `paint`, `snake`, `solitaire`, `theme`, `tracker`, `transfer`, `viewer`, `zork`. `build all` skips already-prebuilt bootstrap apps to avoid duplicating them in `/store/cache`.

### 7.2 Vanta Lite (`app_browser.sp`) & HTTP/1.1 (`app_eth.sp`) Real-Hardware Fixes
- **User-Agent:** `http_get_url` sends `User-Agent: SpiralOS/1.10 VantaLite`, resolving `403 Forbidden` rejections on `http://68k.news` and strict hosts.
- **Detailed HTTP Error Reporting & `fetch -v`:** `http_fmt_err` (ABI op `18`) reports the exact failing step (`HTTP err: DNS`, `connect`, `send`, `status`, `headers`, `chunked`, `size`, `redir`, `HTTPS needs TLS`, or `HTTP <code>`) in both shell `fetch` and Vanta Lite's status bar. `fetch -v <url>` prints the HTTP status line and response headers.
- **GET Forms:** Vanta Lite parses and renders `<form method="get">`, `<input type="text">` (click-to-focus, edit, Enter to submit), `<input type="hidden">`, `<input type="submit">`, and `<button>`, URL-encoding parameters into `<action>?k=v&...`. Toolbar buttons render without setting `g_foc_is_btn`, so Enter/Space in the URL bar and form inputs are never hijacked.
- **IFC Word-Boundary Fix:** Fixed inline text wrapping in `layout_node` (`!vl_sp(r8(txt + i))` instead of `r8(txt + i) != 10`) caught by the new real-Vanta `layoutIFC` oracle (`tests/vanta-layout-ref-ifc.js`).
