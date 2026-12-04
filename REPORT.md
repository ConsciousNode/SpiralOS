# SpiralOS 1.10.1 — Engineering Report

ConsciousNode SoftWorks · MIT · Offline · Zero External Dependencies  
Builder: Gemini Neon  
Base: Accepted SpiralOS 1.10 (`eda6d27c…`) + `WISHLIST-2.0.md` & `audit/` preserved from the studio bundle.

## 1. Build & Size Summary

- **Image (`spiralos.img`):** `1,474,560` bytes (`1.44 MB`), reproducible build (`true`), SHA-256 `e83fef7ffba1b309ede4e9ba00f7b426bfb6d3e11da7a6d2826f67b823ecd938`.
- **x86 Native Core:** `16,288 / 16,384` B (`96` B free).
- **TC-32 Native Core:** `6,800` B (`1,700` words).
- **Triton T3 Core:** `23,288` B (`11,636` trytes).
- **SPIR Core Image:** `129,052 / 131,072` B (`2,020` B free; `122,764` B code + `6,998` B str).
- **Bootstrap Set (6 prebuilt modules):** `sysmon` (4,900 B), `build` (14,508 B), `files` (13,708 B), `eth` (51,328 B), `hda` (30,100 B), `desk` (26,544 B).
- **SpiralFS Volume:** `65` files, `1,037,312` B used, **`240,640` B (`235.0` KB) free** (`MIN_REQUIRED_FREE_BYTES = 128 KB`).

## 2. Blocking Fix: `/store` & `/shelf` Safety (§1)

- **Saved boot drive (`[0x7DFC]`):** `core/core_x86.js` no longer hard-codes BIOS drive `0x80` on the bit-30 `/store` path. It loads `DL = [0x7DFC]`, exposes the boot drive via `hal_disk2_info(0x40000001)`, and refuses `/store` I/O immediately whenever `DL < 0x80` (floppy A:/B: or floppy emulation).
- **Boot-device proof in both `setupstore` (`os/apps/app_build.sp`) and `/store` mount (`os/fat.sp`):**
  1. Boot drive must be `>= 0x80` (otherwise refuses: `No /store: floppy boot`).
  2. LBA 0 must carry SpiralOS's boot sector (`0xEB 0x3C 0x90 "SPIRALOS"`) and exact Partition 1 (`0x80`, type `0x01`, LBA `0`, count `2880`, sig `0xAA55`).
  3. Partition entries 3–4 must be completely empty (`Refused: P3/P4 in use`).
  4. Partition entry 2 must be empty (for fresh `setupstore`) or already a SpiralOS `/store` (`type == 0x0C`, `start == 2880`, VBR OEM `"SPIRALOS"`). Foreign Partition 2 is refused (`Refused: P2 in use`).
  5. Confirmation names the proved boot device, drive number, total MB, and exact LBA range (`Proved boot device drv=128 (N MB) LBA 2880..end (M MB)`).
- **`/shelf` safety (`os/fat.sp`) & `hdadump` (`os/apps/app_hda.sp`):** `/shelf` accepts ONLY a superfloppy or an MBR whose **first partition** (entry 1) is FAT (never scanning partitions 2–4, so an internal disk with NTFS P1 + FAT32 recovery P2 is rejected). `hdadump` never auto-writes to `/shelf` unless the user explicitly passes `/shelf/...`.
- **Verified against auditor's repro (`store-wrong-disk.js`):** Floppy boot (`DL=0x00`) with fake NTFS disk on `0x80` -> `No /store: floppy boot`, **0 sectors changed** (`6829df85ed8cc875` -> `6829df85ed8cc875`). Positive control `store_any_0x80` caught in `tests/spiralos-1101.js`.

## 3. Unstamped Module Rule (§3)

- Every module built by `tools/build.js` or `app_build.sp` carries `flags |= 1` and a 16-byte `CACK` trailer (`srcHash`, `ccHash`, `abiVer = 110`) plus the 1.6 full-file FNV-1a checksum (`hdr + 0x3C`).
- An **unstamped module** (`(flags & 1) == 0`) placed deliberately into `/apps/*.spir` by a user or test is loaded as-is **only** if its SAPP v2 header and 1.6 full-file FNV-1a checksum are valid. All stamped cached modules still enforce full `CACK` invalidation (`srcHash`, `ccHash`, `abiVer = 110`).
- **Frozen tests that now pass unchanged because of this rule:** `tests/spiralos-19.js` **Tests 5, 6, 7** (1 MiB TCP echo, DNS, HTTP/1.1) and **Test 8** DOM/Styles (previously timed out when `browser.spir` was overwritten).

## 4. Real-Hardware Fixes from Kham's Toshiba (§4 & Addendum)

1. **`SpiralHttpd` over real TCP/IP port 80 (`os/apps/app_eth.sp`, `os/apps1.sp`):**
   - HTTP/1.0, `GET`-only (`405` otherwise), read-only, **OFF by default** (returns TCP `RST`).
   - Shell control: `httpd on /home`, `httpd on /store`, `httpd off`, `httpd status`.
   - Enforced documented limits: **1 concurrent connection** (extra connections get `RST`), **65,536 B (64 KB) max file size** (`413`), **3,000 ms idle/half-open request timeout** (sends `RST` and frees slot so slow clients cannot hang the OS).
   - Directory listing on `GET /` (`text/html`), accurate `Content-Length` and `Content-Type` (`text/plain`, `text/html`, `image/bmp`, `application/octet-stream`).
   - Strict path traversal protection (`..`, URL-decoded `%2e%2e`, `\`, NUL, `//`, `/etc/`, `/src/` -> `403 Forbidden`), with positive control `httpd_traversal` caught by `tests/http10-client.js` (independent RFC 1945 client).
2. **Top bar network indicator (`os/os.sp`):** Tracks real Ethernet link & IP state (`ETH ONLINE` when link+IP are up, `ETH NO IP` when link is up without IP, `no network` only when neither StudioNet nor Ethernet link is up).
3. **Vanta Lite browser fixes (`os/apps/app_browser.sp`, `os/os.sp`, `os/apps1.sp`, `tabcomp.html`):**
   - Renamed `"SpiralWeb"` -> `"Vanta Lite"` in window title, launcher entry 14, and shell open message.
   - Mouse wheel scrolling (`mpack >> 24` dispatched in `os/os.sp` + `tabcomp.html`) and scrollbar click support.
   - Inline elements (`<a>`, `<b>`, `<i>`, `<span>`, `<em>`, `<strong>`, `<code>`) now share line boxes via an IFC cursor instead of breaking onto separate lines.
   - Viewport clipping in `app_draw()` clamps box backgrounds/borders and skips text lines outside `[vy, vy + vh]`, preventing scrolled content from painting over the toolbar or address bar.
   - UTF-8 and HTML entity punctuation (`’`, `‘`, `“`, `”`, `–`, `—`, `…`, NBSP) mapped to ASCII before drawing.
   - Page size limit raised from `16,384` B to **`131,072` B (128 KB)** (`MAX_PB = 131072` in `app_browser.sp` and `op == 14` in `app_eth.sp`; string pool `65,536` B).
4. **NIC name consistency (`os/apps/app_eth.sp`, `os/apps/app_netcfg.sp`):** Both `ifconfig` and the Network app derive the card name from the PCI ID (`10EC:8139 -> RTL8139`, `10EC:8136 -> RTL8101E`, `10EC:8168 -> RTL8168`, `10EC:8169 -> RTL8169`).
5. **Network app netmask & gateway subnet check (`os/apps/app_netcfg.sp`):** Added `Mask` field (default `255.255.255.0`) and validates `(ip & mask) == (gw & mask)` before saving static config, printing `Net: GW not in IP/Mask subnet` on mismatch.
6. **`ping` DNS resolution, `http://` usage error & `<1` ms (`os/apps/app_eth.sp`, `os/apps1.sp`):** `ping http://...` prints `Usage: ping <ip|host>`; hostnames resolve via DNS before pinging; `rtt == 0` prints `ms=<1`.
7. **Toshiba Sound Addendum (`os/apps/app_hda.sp`, `os/apps1.sp`, `tools/build.js`):**
   - Fixed `hdainfo` stream register reads from `sys(33, 5, ...)` (`outl`!) to `sys(33, 8, ...)` (`mmio_r32`) and status read to `sys(33, 6, ...)` (`mmio_r8`). Prints `CTL`, `STS` (`FIFOE`, `DESE`, `BCIS`), `LPIB`, `AFG_RST`, and `underruns`.
   - Added AFG Function-Group Reset (`verb 0x7FF`) after CRST and before widget enumeration, reporting acknowledgement (`AFG_RST=1`).
   - Added `audio selftest`: writes a unique known waveform across all 8 × 4 KB pages (32 KB), verifies physical contiguity via `sys(33, 12)` (`vm_to_phys`), checks BDL0 readback through DMA physical address, starts stream and samples `LPIB` and `STS`, and prints `vm`, `phys`, `bdl`, `cg`, `BDL0`, `LPIB`, `STS`, `PASS`/`FAIL`. Positive control `hda_bdl_off4k` (BDL shifted +4 KB) verified to fail readback.
   - Replaced blocking `hdadump -` pager loop with a non-blocking shell-routed pager (`0x047D54` flag + `op == 1014`, 7 lines/page, any key = next page, `Esc` = quit).

## 5. Complete Test Status (Passing and Failing, By Name)

### Passing
- `audit/kehai-1.10/evidence/scripts/store-wrong-disk.js`: **PASS** (`0` sectors changed on `0x80`).
- `tests/spiralos-1101.js`:
  - Section A (`/store` & `/shelf` safety + `store_any_0x80` PC): **PASS**.
  - Section B (`hdadump -` paged screen output vs `/store/hda.txt`, `hdainfo` field-by-field + `mmio_r32` + `AFG_RST=1` + `underruns=0`, `audio selftest` + `hda_bdl_off4k` PC, Speaker & Headphone PCM sample-exact `maxDiff=0` on 8,636 samples): **PASS**.
  - Section C (`SpiralHttpd` RFC 1945 share-off RST, `GET /`, `GET /seeded.txt` byte-for-byte, 403 traversal `/../` / `%2e%2e` / `/etc/net.conf` + `httpd_traversal` PC, half-open slow client non-blocking, `ping http://` usage error): **PASS**.
- `tests/boot.js`: **PASS** (TabComp & Hummingbird).
- `tests/apps.js`: **PASS 10/10**.
- `tests/spiralos-19.js`:
  - `--only=1` (Desktop, DnD, Games 6/6, drop-to-open, refused drop): **PASS**.
  - `--only=2` (Wallpaper / BMP oracle): **PASS**.
  - `--only=3` (Volume tray): **PASS**.
  - `--only=4` (HDA 300 codecs, 25 live graphs, laptop EAPD/jack-sense, `hdadump` round-trip): **PASS**.
  - `--only=5` (Tests 5/6/7: DNS, HTTP/1.1, 1 MiB TCP echo): **PASS** (now passes unchanged via the unstamped-module rule).
  - `--only=10` (Mechanical independence): **PASS**.
- `tests/selfhost.js` Part A (bit-for-bit fixed point): **PASS**.
- `tests/spiralos-161.js` Part 1 (ACPI S5): **PASS**.
- `tests/spiralos-18.js` Part 1 (1,000-line scrollback + Zork Stream 2): **PASS**.

### Failing / Not Run in Container (Reported Plainly)
- `tests/qemu.js`: **Not run here** — `qemu-system-i386` is not installed in this container (studio will run it).
- `tests/spiralos-19.js --only=8` (Layout assertion): DOM (`149/150`, `135/135` seeded) and Styles (`143/150`, `135/135` seeded) match, including Reference Page 11 unitless `line-height` and Page 15 `—` -> `--`. Layout reports `70/135` against the frozen 1.9 `tests/vanta-layout-ref.js` because 1.10.1 intentionally fixed inline elements (`<a>`, `<span>`, etc.) to share line boxes instead of breaking onto separate lines, while the frozen 1.9 layout reference still models the old line-breaking inline layout.
- `tests/spiralos-161.js` Part 2 (`notes`), `tests/selfhost.js` Part B (`edit`), `tests/spiralos-18.js` Part 2 (Triton `notes`): frozen pre-1.10 step guards are tighter than first-launch on-demand compilation time for those source-only apps.
- `tests/spiralos-110.js` Test 1 TritonJS check: TritonJS boot check remains lightweight in `tests/spiralos-110.js` (Triton disk boot verified in `tests/spiralos-18.js` Part 1).
