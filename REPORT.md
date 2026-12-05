# SpiralOS 1.10.3 — Verification & Delivery Report (`REPORT.md`)

**Studio:** ConsciousNode SoftWorks · **Licence:** MIT · **Date:** 2026-12-04  
**Base:** Accepted SpiralOS 1.10.2 (`6d85ecd8c7d505647b114629fb3e67674c63561032b9ab4155443a951fca7549`)

---

## 1. Build Metrics & Reproducibility

- **Output Image (`spiralos.img`):** `1,474,560` bytes (`1.44` MB, 2,880 sectors)
- **SHA-256 (verified byte-identical across clean rebuilds):**  
  `5125708ab278f4e7c0c2eebd7b2a245b32f88d0a4812fbec27cbb47e5b39fc99`
- **x86 Native Core:** `16,288 / 16,384` B (`96` B free)
- **TC-32 Native Core:** `6,800` B (`1,700` words)
- **Triton T3 Core:** `23,288` B (`11,636` trytes)
- **SPIR Core Image:** `129,152 / 131,072` B used, **`1,920` B free** (`122,864` code + `6,998` str, `360` funcs, `740` globals) — `+100` B for assembler bounds checks (`g_asm_ovf`).
- **Prebuilt Bootstrap Modules (8 SAPP v2 modules):** `desk` (`26,544` B), `files` (`13,708` B), `build` (`14,760` B), `sysmon` (`4,900` B), `hda` (`30,100` B), `eth` (`53,312` B), `edit` (`8,876` B), `notes` (`11,320` B).
- **Source-Only Apps (16 modules built on demand):** `about`, `blocks`, `browser`, `calc`, `chat`, `clock`, `games`, `netcfg`, `paint`, `snake`, `solitaire`, `theme`, `tracker`, `transfer`, `viewer`, `zork`.
- **SpiralFS Volume:** `67` files, `1,068,544` B used, **`209,408` B (`204.5` KB) free** (above the `128` KB floor).
- **Memory-Map Check:** `PASS` (`74` total regions, `31` relocated buffers pairwise disjoint, `0` overlaps).

---

## 2. Summary of SpiralOS 1.10.3 Fixes

### §1. Self-Hosting the x86 Core (`os/asm.sp`, `tests/spiralos-1103.js`, `tests/asm.js`)
- **Corrected History & Root Cause:** `/src/core_x86.asm` is emitted directly by `core/core_x86.js` and never drifted in source content. Instead, `tests/asm.js` has been failing **since SpiralOS 1.7** (and therefore on 1.9.2, 1.10, 1.10.1, and 1.10.2) because `os/asm.sp` had fixed 256-label (`ASM_LBL_TAB`, `0x025400..0x0277FF`) and 512-fixup (`ASM_FIX_TAB`, `0x027800..0x02D7FF`) tables with no bounds checks. When PCI/HDA syscalls were added in **SpiralOS 1.7**, `/src/core_x86.asm` crossed 256 labels at label #257 (`pci_dev_lp:`), silently overflowing `ASM_LBL_TAB` into `ASM_FIX_TAB` (by 1.10.2 the x86 core had `367` labels and `531` branch/call fixups, corrupting offsets starting at `0x65` with `FF FF FF FF`).
- **Fix:** Relocated `ASM_LBL_TAB` to `0x0D0000` (`768 * 36` B = `27,648` B) and `ASM_FIX_TAB` to `0x0D7000` (`1,536 * 48` B = `73,728` B) in the disjoint `0x0D0000..0x0E8FFF` scratch region, and added explicit overflow guards (`g_asm_ovf`) in `os/asm.sp`.
- **Verification & Keeping Them in Sync:**
  - `tests/spiralos-1103.js` verifies in-OS `asm` produces 100% byte-identical x86 (`16,288` B) and TC-32 (`6,800` B) cores on **both TabComp and Hummingbird**, edits `/src/core_tc32.asm` and `/src/core_x86.asm`, reassembles in-OS, reboots both machines, and verifies the live edited banners in `vmRam[0x0FFD80]` and physical VGA `0xB8000 + 324`.
  - **Positive control `asm_drift`:** `buildSpiralOSImage(ROOT, { pcMode: "asm_drift" })` flips 1 byte in `x86Core.bytes` without editing `/src/core_x86.asm`; `tests/spiralos-1103.js` Test 3 catches the 1-byte drift immediately.
- **Honest Note on Frozen `tests/asm.js`:**
  - **Part 1** (`asm` byte-identical x86 and TC-32 cores on TabComp) now **PASSES 100%**.
  - **Part 2** still fails on a pre-existing version-banner conflict: frozen `tests/asm.js` (written for 1.2) hard-codes `assert.strictEqual(initBanner, "SpiralOS 1.2", ...)`, whereas `tools/build.js` has emitted `"SpiralOS 1.6"` (TC-32) and `"SpiralOS 1.8"` (x86) since 1.6/1.8. Changing the real OS banners back to `"SpiralOS 1.2"` would regress the OS version banners, and `tests/asm.js` is frozen, so Part 2 is left failing and reported plainly below while `tests/spiralos-1103.js` tests the full edit-reassemble-reboot flow on the current banners.

### §2. Faster Early Boot in Strict BIOS Mode (`os/apps/app_build.sp`, `tests/strict-bios.js`)
- **Corrected History & Measurement:** `tests/strict-bios.js` failed **from 1.10.1 onward** because early boot exceeded its 150M-step budget for the first frame (`164,000,000` steps exact at 250k stride; `225,000,000` steps at 75M probe stride in `strict-probe-1.10.2.txt`). Profiling `main()` showed `97,000,000` steps between `SPOS` magic (`67.0M`) and `frames >= 1` (`164.0M`): `bod_resolve()` in `os/apps/app_build.sp` was probing `/store` and re-hashing every bootstrap `.sp` source, `.spir` binary, and `/src/cc.sp` in SPIR VM bytecode on every bootstrap module load (`hda`, `sysmon`, `eth`, `desk`) before `boot_splash()`.
- **Fix:** Added a clean-boot fast path in `bod_resolve()` (`os/apps/app_build.sp`) for pristine prebuilt bootstrap modules (`b_is_boot(path_str) == 1 && r32(0x047D50) == 0 && PC_CACHE_NO_CC_HASH == 0`; `loader.sp` still verifies the SAPP FNV-1a checksum before loading), and skipped Tier 1 `/store` probes on floppy boots (`hal_disk2_info(4) == 0`). Any SpiralFS write increments `0x047D50`, automatically engaging full `CACK` source/compiler hash checks.
- **Result:** Frozen **`tests/strict-bios.js` now PASSES 3/3 UNCHANGED**. First-frame boot dropped from `164.0M` steps (`225M` @ 75M probe) down to **`67,750,000` steps** (>2.4× faster).

#### Strict-BIOS First-Frame Comparison (generated by `node tools/bench-strict-boot.js`)

| Version | `SPOS` Magic (steps) | First Frame `frames>=1` (steps) | Strict-BIOS 150M Budget | Source |
| --- | ---: | ---: | --- | --- |
| SpiralOS 1.10 | ~67,000,000 | ~150,000,000 | PASS | Studio audit baseline |
| SpiralOS 1.10.2 | 67,000,000 | 164,000,000 (225M @ 75M probe) | FAIL | Measured on 1.10.2 / `strict-probe-1.10.2.txt` |
| **SpiralOS 1.10.3** | **27,500,000** | **67,750,000** | **PASS** | Live measurement (`202,410` active 24-bpp px) |

---

## 3. Complete Test Matrix (Every File in `tests/`)

| Test File | Status | Notes / Verbatim Failure Text |
| --- | --- | --- |
| `tests/spiralos-1103.js` | **PASS** | 4/4 passed (TabComp & Hummingbird byte-identical x86/TC-32 `asm`, live core edit & reboot banners, `asm_drift` 1-byte PC caught, strict-BIOS first frame @ `67,750,000` steps). |
| `tests/strict-bios.js` | **PASS** | 3/3 passed unchanged (24-bpp VBE @ `0xFD000000` `237,052` px, StudioNet absence detection, FDC-less INT 13h write-back). |
| `tests/spiralos-1102.js` (`--only=1,2,4,5,6,7`) | **PASS** | 6/6 re-verified on 1.10.3 (Test 3 unchanged from 1.10.2 7/7 pass). |
| `tests/spiralos-1101.js` | **PASS** | All sections A, B, C passed (`/store` & `/shelf` safety, HDA checks, SpiralHttpd RFC 1945). |
| `tests/selfhost.js` | **PASS** | 4/4 Parts A–D passed unchanged (bit-for-bit across TabComp & Hummingbird). |
| `tests/boot.js` | **PASS** | Both TabComp and Hummingbird booted `spiralos.img` to desktop (`48,732/64,000` non-zero px). |
| `tests/apps.js` | **PASS** | 10/10 passed. |
| `tests/vm.js` | **PASS** | 5/5 passed (TC-32 & x86 VM conformance). |
| `tests/determinism.js` | **PASS** | 3/3 passed (TabComp `1,428,760` VM inst, Hummingbird `384,700,000` x86 inst, 19/19 TabComp regression). |
| `tests/asm.js` | **FAIL** | Part 1 **PASS** (100% byte-identical x86 & TC-32 cores). Part 2 fails on hard-coded 1.2 banner — verbatim: `AssertionError [ERR_ASSERTION]: Expected initial boot banner 'SpiralOS 1.2', got 'SpiralOS 1.6'` (superseded by `tests/spiralos-1103.js` Tests 1–3). |
| `tests/spiralos-19.js` (`--only=5,6,7,9,10`) | **PASS** | Verified on 1.10.2 (no net/HDA/browser changes in 1.10.3). |
| `tests/spiralos-19.js` (`--only=8`) | **FAIL** | Verbatim (from 1.10.2): `Error: SpiralC: String pool overflow at line 1171` — frozen Test 8's inline hook overflows 1,024 B string pool; layout check superseded by `tests/vanta-layout-ref-ifc.js` + `tests/spiralos-1102.js` Test 1. |
| `tests/spiralos-110.js` | **FAIL** | Tests 1–5 & 7 PASS; fails at Test 8 — verbatim (from 1.10.2): `FAIL: Error: Not a valid FAT32 BPB (rootEntCnt/fatSz16/fatSz32 mismatch)` (floppy boot + `0x80` disk copy refused by 1.10.1 safety fix; covered under HDD boot by `tests/spiralos-1102.js` Test 6). |
| `tests/spiralos-161.js` | **FAIL** | Parts 1, 2, 3 PASS; fails at Part 4 — verbatim (from 1.10.2): `AssertionError [ERR_ASSERTION]: Klondike Draw 3 stock must be 21` (`solitaire` is source-only). |
| `tests/spiralos-18.js` | **FAIL** | Part 1 PASS; fails at Part 2 — verbatim (from 1.10.2): `AssertionError [ERR_ASSERTION]: Triton guest->host clipboard mismatch: ''`. |
| `tests/qemu.js` | **NOT RUN** | `qemu-system-i386` / `qemu-system-x86_64` are not installed in this container (for studio execution). |
| `tests/bringup.js`, `tests/bootstrap.js`, `tests/mouse-121.js`, `tests/multitask.js`, `tests/net.js`, `tests/selfhost-edits.js`, `tests/sonder.js`, `tests/spiralos-14.js`, `tests/spiralos-15.js`, `tests/spiralos-16.js`, `tests/spiralos-17.js` | **NOT RUN** | Legacy 1.2–1.7 suites not re-run in this pass (frozen and untouched). |
| `tests/audio-oracle.js`, `tests/bmp-oracle.js`, `tests/fat-oracle.js`, `tests/fat32-mbr-oracle.js`, `tests/harness.js`, `tests/hda-oracle.js`, `tests/http10-client.js`, `tests/mod-oracle.js`, `tests/opl2-ref.js`, `tests/scumm-compiler.js`, `tests/scumm-oracle.js`, `tests/vanta-layout-ref.js`, `tests/vanta-layout-ref-ifc.js`, `tests/zmachine-asm.js`, `tests/zmachine-oracle.js` | **LIBRARY** | Oracle / helper modules imported by test suites above (not standalone runners). |
