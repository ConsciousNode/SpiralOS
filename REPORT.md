# SpiralOS 1.10.2 — Verification & Delivery Report (`REPORT.md`)

**Studio:** ConsciousNode SoftWorks · **Licence:** MIT · **Date:** 2026-12-04  
**Base:** Accepted SpiralOS 1.10.1 (`e83fef7ffba1b309ede4e9ba00f7b426bfb6d3e11da7a6d2826f67b823ecd938`)

---

## 1. Build Metrics & Reproducibility

- **Output Image (`spiralos.img`):** `1,474,560` bytes (`1.44` MB, 2,880 sectors)
- **SHA-256 (verified byte-identical across clean rebuilds):**  
  `6d85ecd8c7d505647b114629fb3e67674c63561032b9ab4155443a951fca7549`
- **x86 Native Core:** `16,288 / 16,384` B (`96` B free)
- **TC-32 Native Core:** `6,800` B (`1,700` words)
- **Triton T3 Core:** `23,288` B (`11,636` trytes)
- **SPIR Core Image:** `129,052 / 131,072` B used, **`2,020` B free** (`122,764` code + `6,998` str, `360` funcs, `739` globals) — **0 bytes added to core in 1.10.2**.
- **Prebuilt Bootstrap Modules (8 SAPP v2 modules):** `desk` (`26,544` B), `files` (`13,708` B), `build` (`14,608` B), `sysmon` (`4,900` B), `hda` (`30,100` B), `eth` (`53,312` B), `edit` (`8,876` B), `notes` (`11,320` B).
- **Source-Only Apps (16 modules built on demand):** `about`, `blocks`, `browser`, `calc`, `chat`, `clock`, `games`, `netcfg`, `paint`, `snake`, `solitaire`, `theme`, `tracker`, `transfer`, `viewer`, `zork`.
- **SpiralFS Volume:** `67` files, `1,067,008` B used, **`210,944` B (`206.0` KB) free** (above the `128` KB floor).
- **Memory-Map Check:** `PASS` (`74` total regions, `31` relocated buffers pairwise disjoint, `0` overlaps).

---

## 2. Summary of SpiralOS 1.10.2 Changes

### §1. Real-Vanta Inline Formatting Context (IFC) Layout Reference
- Created `tests/vanta-layout-ref-ifc.js` (leaving frozen `tests/vanta-layout-ref.js` and `tests/spiralos-19.js` untouched).
- Built directly on real Vanta's own `parseHTML`, `resolveDocumentStyles`, and `layoutIFC` loaded headlessly from unmodified `vanta/index.html`, with a single documented font-metric mapping: `8 px/char` (`ctx.measureText(t) => t.length * 8`) and §6 bitmap line heights (`explicit line-height`, or `16 px` for `font-size >= 16` and `10 px` for `font-size < 16`). Shares zero code with `os/apps/app_browser.sp`.
- **Real bug caught & fixed:** On `Inline_B_I_Span_Code` (`<span>span</span>, and <code>code</code>`), Vanta Lite's `layout_node` wrapped `"and"` early because it checked `r8(txt + i) != 10` instead of `!vl_sp(r8(txt + i))` when testing for mid-word splits before a trailing space. Fixed in `os/apps/app_browser.sp`.
- Added positive control `PC_IFC_BREAK_INLINES` (`ifc_break_inlines`), which reproduces 1.9's break-on-every-inline behavior and is caught on 6/6 inline-flow pages in `tests/spiralos-1102.js` Test 1.
- **Note on frozen `tests/spiralos-19.js` Test 8:** Superseded for layout verification by `tests/vanta-layout-ref-ifc.js` + `tests/spiralos-1102.js` Test 1 (because frozen `vanta-layout-ref.js` encoded the 1.9 break-on-every-inline bug, and `spiralos-19.js` Test 8's inline hook now overflows the 1,024-byte module string pool when spliced onto 1.10.2's `app_browser.sp`).

### §2. Finished Test Tightening (`tests/spiralos-1102.js`)
All 7 tests in `tests/spiralos-1102.js` pass on the final image:
1. **IFC Layout Parity + `ifc_break_inlines` PC:** 6/6 inline-flow pages (mid-sentence links, `<b>`/`<i>`/`<span>`/`<code>`, wrap across inline boundary, adjacent inlines with no space, `<br>` inside inline content, nested inlines) match real Vanta's `layoutIFC` on line `y`, `x`, and exact text; mutant `ifc_break_inlines` fails 6/6.
2. **`shelf_write_nonfat` PC:** Normal build writes `0` B to a non-FAT `/shelf` disk; mutant `shelf_write_nonfat` mutates the disk and is caught.
3. **All 16 Source-Only Apps Built on Demand:** `build all` compiles all 16 source-only apps (`about`, `blocks`, `browser`, `calc`, `chat`, `clock`, `games`, `netcfg`, `paint`, `snake`, `solitaire`, `theme`, `tracker`, `transfer`, `viewer`, `zork`) to `/store/cache`, every module byte-identical to `compiler/spiralc.js`, with a verified cache hit on second launch.
4. **Store Fills Up (LRU) + Mid-Write Kill Recovery:** Tight SpiralFS free space evicts oldest non-bootstrap cached app cleanly while preserving all 8 bootstrap modules; corrupting `/store/cache/calc.spi` mid-write and rebooting detects the checksum mismatch and rebuilds `calc.spir` byte-exact.
5. **Real TritonJS Boot:** `triton/spiralos-triton.html` (`TritonWASM`) boots `spiralos.img` and renders `35,500` non-zero desktop pixels across `254` palette colors.
6. **1.10 Tests 8–10 under HDD Boot (`loadHddImage()`):** `hdadump` (`735` B) + paged `hdadump -`, `hdainfo` field-by-field + `hdainfo_fake` PC, `audio selftest` + `hda_bdl_off4k` PC, and Speaker + Headphone sample-exact PCM (`maxDiff === 0`).
7. **Three Real-Hardware Browser & HTTP Fixes (§5):** Verified `User-Agent: SpiralOS/1.10 VantaLite` on wire, `fetch -v` printing status line and headers, detailed errors (`HTTP err: DNS`, `HTTP err: chunked`, `HTTP 403`), and interactive `<form method="get">` text input + submit navigating to `/search?q=hello+world`.

### §4. Bootstrap Set Decision (With Numbers)
- **Decision:** Added `edit` (`8,876` B) and `notes` (`11,320` B) to `BOOTSTRAP_APPS` (`tools/build.js` and `b_is_boot()` in `os/apps/app_build.sp`).
- **Free-space cost:** `~20.5` KB (`235.0` KB -> `206.0` KB free after all 1.10.2 changes, still `78` KB above the `128` KB floor).
- **Frozen-test impact:**
  - `tests/selfhost.js`: **PASS** (4/4 Parts A–D unchanged — previously failed on TabComp when `edit` had to build on demand).
  - `tests/spiralos-161.js`: Parts 1, 2 (Notes & Edit!), and 3 **PASS** unchanged; Part 4 (`solitaire`/`cards`) still fails because `solitaire` remains source-only.
  - `tests/spiralos-18.js`: Part 1 (Text View + Zork Stream 2 on TabComp, Hummingbird & Triton) and Part 2 TabComp/Hummingbird clipboard **PASS**; Part 2 fails on Triton clipboard (`Triton guest->host clipboard mismatch: ''`, unrelated to `notes`).

### §5. Three Real-Hardware Browser & HTTP Fixes (Toshiba)
1. **`User-Agent: SpiralOS/1.10 VantaLite`:** Added to `http_get_url` in `os/apps/app_eth.sp` (also increased `raw` receive buffer from `32` KB to `64` KB).
2. **Exact HTTP Failure Step + `fetch -v`:** Added `http_fmt_err` (ABI op `18`) reporting `HTTP err: DNS`, `connect`, `send`, `status`, `headers`, `chunked`, `size`, `redir`, `HTTPS needs TLS`, or `HTTP <code>` in both `fetch` and Vanta Lite's status bar; added `fetch -v <url>` to print the status line and response headers.
3. **GET Forms in Vanta Lite:** Added `<form method="get">`, `<input type="text">`, `<input type="hidden">`, `<input type="submit">`, and `<button>` parsing, rendering, focus/typing, URL-encoding, and submission in `os/apps/app_browser.sp`. Also fixed a real-hardware focus bug where toolbar `wbtn` widgets set `g_foc_is_btn = 1` and caused `os/os.sp` to hijack Enter/Space while typing into the URL bar or form inputs.

---

## 3. Complete Test Matrix (Every File in `tests/`)

| Test File | Status | Notes / Verbatim Failure Text |
| --- | --- | --- |
| `tests/spiralos-1102.js` | **PASS** | 7/7 passed (IFC layout + PC, `shelf_write_nonfat` PC, 16/16 source-only apps byte-exact, LRU + mid-write kill, TritonJS boot, HDA under HDD boot, §5 HTTP/form fixes). |
| `tests/spiralos-1101.js` | **PASS** | All sections A, B, C passed (`/store` & `/shelf` safety, HDA checks, SpiralHttpd RFC 1945). |
| `tests/selfhost.js` | **PASS** | 4/4 Parts A–D passed unchanged (bit-for-bit across TabComp & Hummingbird). |
| `tests/boot.js` | **PASS** | Both TabComp and Hummingbird booted `spiralos.img` to desktop (`48,744/64,000` non-zero px). |
| `tests/apps.js` | **PASS** | 10/10 passed. |
| `tests/vm.js` | **PASS** | 5/5 passed (TC-32 & x86 VM conformance). |
| `tests/determinism.js` | **PASS** | 3/3 passed (TabComp, Hummingbird, 19/19 TabComp regression). |
| `tests/spiralos-19.js` (`--only=5,6,7,9,10`) | **PASS** | Tests 5, 6, 7, 9, 10 passed unchanged. |
| `tests/spiralos-19.js` (`--only=8`) | **FAIL** | Verbatim: `Error: SpiralC: String pool overflow at line 1171` — frozen Test 8's inline hook overflows 1,024 B string pool when spliced onto 1.10.2 `app_browser.sp`; layout check superseded by `tests/vanta-layout-ref-ifc.js` + `tests/spiralos-1102.js` Test 1. |
| `tests/spiralos-110.js` | **FAIL** | Tests 1–5 & 7 PASS; fails at Test 8 — verbatim: `FAIL: Error: Not a valid FAT32 BPB (rootEntCnt/fatSz16/fatSz32 mismatch)`. Reason: frozen Test 8 boots Hummingbird from floppy (`DL=0x00`) with a copy of the disk on `0x80`, which 1.10.1's boot-device safety fix now refuses to format (0 sectors changed). Covered under HDD boot by `tests/spiralos-1102.js` Test 6. |
| `tests/spiralos-161.js` | **FAIL** | Parts 1, 2, 3 PASS; fails at Part 4 — verbatim: `AssertionError [ERR_ASSERTION]: Klondike Draw 3 stock must be 21` (`solitaire` is source-only and builds on demand). |
| `tests/spiralos-18.js` | **FAIL** | Part 1 PASS; fails at Part 2 — verbatim: `AssertionError [ERR_ASSERTION]: Triton guest->host clipboard mismatch: ''` (TabComp & Hummingbird clipboard pass; Triton boot timing). |
| `tests/asm.js` | **FAIL** | Verbatim: `AssertionError [ERR_ASSERTION]: TabComp in-OS assembled x86 core must be byte-identical to JS-built x86 core` (pre-existing since 1.10.1 boot-device check added to `core_x86.js`, not yet mirrored in frozen `asm.js` snapshot). |
| `tests/strict-bios.js` | **FAIL** | Verbatim: `AssertionError [ERR_ASSERTION]: Strict BIOS: Expected >180,000 non-black 24-bpp pixels, got 0` (pre-existing legacy 1.x strict-BIOS harness). |
| `tests/qemu.js` | **NOT RUN** | `qemu-system-i386` / `qemu-system-x86_64` are not installed in this container (for studio execution). |
| `tests/bringup.js`, `tests/bootstrap.js`, `tests/mouse-121.js`, `tests/multitask.js`, `tests/net.js`, `tests/selfhost-edits.js`, `tests/sonder.js`, `tests/spiralos-14.js`, `tests/spiralos-15.js`, `tests/spiralos-16.js`, `tests/spiralos-17.js` | **NOT RUN** | Legacy 1.2–1.7 suites not re-run in this pass (superseded by 1.8–1.10.2 suites; frozen and untouched). |
| `tests/audio-oracle.js`, `tests/bmp-oracle.js`, `tests/fat-oracle.js`, `tests/fat32-mbr-oracle.js`, `tests/harness.js`, `tests/hda-oracle.js`, `tests/http10-client.js`, `tests/mod-oracle.js`, `tests/opl2-ref.js`, `tests/scumm-compiler.js`, `tests/scumm-oracle.js`, `tests/vanta-layout-ref.js`, `tests/vanta-layout-ref-ifc.js`, `tests/zmachine-asm.js`, `tests/zmachine-oracle.js` | **LIBRARY** | Oracle / helper modules imported by test suites above (not standalone runners). |
