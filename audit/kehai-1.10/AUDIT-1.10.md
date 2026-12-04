# Audit: SpiralOS 1.10 "Capsule Corp" (Neon delivery, Dec 4 2026)

Auditor: Kehai Interim. The delivery was committed as delivered first: `audit/neon-1.10/spiralos-1.10-delivery.zip`
(sha256 `777b161d…`). Evidence and audit-only scripts are in `evidence/`.

**Verdict: not accepted yet. One blocking safety bug: `/store` can format a disk that isn't the boot device.**
Almost everything else is real and works, and it boots on real BIOSes in QEMU three ways. 1.10.1 fixes the
storage safety bug, tightens four tests, and takes the real-hardware queue from Kham's Toshiba.

## Blocking: `/store` targets BIOS drive 0x80, not the boot device
- `core_x86.js`'s disk thunk sends every `/store` request (bit 30) to **drive 0x80, hard-coded**. The boot drive is
  saved at `[0x7DFC]` and goes unused here.
- `setupstore` (`app_build.sp`) never checks that drive 0x80 is the disk SpiralOS booted from, or that the space after
  LBA 2880 is unused. It:
  - takes the disk's size;
  - writes a FAT32 boot sector at LBA 2880 and FATs after it;
  - writes partition entry 2 into that disk's MBR.
- The confirmation says **"Boot disk store: LBA 2880..N (X MB)"** without naming a drive. It says "boot disk" even
  when it isn't one.
- **Demonstrated** (`evidence/store-wrong-disk.txt`, script `evidence/scripts/store-wrong-disk.js`):
  - Hummingbird boots SpiralOS from floppy A: (DL=0x00), with a fake "internal hard disk" on 0x80: an MBR with one
    NTFS partition at LBA 2048 covering the disk.
  - `setupstore`, then `y`: **218 sectors of that disk were overwritten, all inside its NTFS partition**, and its MBR
    gained an overlapping FAT32 partition 2.
  - On a real PC that's data loss. It happens whenever SpiralOS boots from a floppy or from a USB stick in floppy
    emulation and there's an internal disk.
- `fat_mount()` for `/store` has the same blind spot. On drive 0x80, any partition 2 of type 0x0B/0x0C at LBA ≥ 2880
  is mounted as `/store`, and the build cache then writes to it without asking. A FAT32 recovery partition on an
  internal disk would qualify.
- Spec §2 asked for unused space on the same device, a confirmation that names the device, and never touching
  anything outside that space. The 1.10 test passed only because its "stick" always holds a copy of the image.

## Verified
- **Image:** 1,474,560 bytes, sha256 `eda6d27c…`. **The rebuild is byte-identical**: `tools/build.js` on a fresh
  copy gives the same sha.
- **MBR:** partition 1 is active, type 0x01, LBA 0–2879.
- **It boots on real BIOSes in QEMU three ways.** The studio has QEMU, and `tests/qemu.js` passed:
  - floppy: desktop reached;
  - IDE hard disk: desktop reached;
  - USB stick (xHCI): desktop reached.

  So the partition table at sector 0 doesn't break booting (`evidence/qemu.log`).
- **Real Chrome:** `index.html`, `hummingbird.html`, `tabcomp.html` and `triton/spiralos-triton.html` all load with
  0 errors.
- **Frozen tests untouched:** nothing under `tests/` changed except the two new files. The emulators changed only for
  `storeDisk` (drive 0x80) and the HDA model's `refusedVerbs` hook. Both were asked for.
- **Suites rerun in the studio:**
  - `spiralos-110.js`: all pass;
  - `boot.js`: pass;
  - `apps.js`: 10/10;
  - `spiralos-19.js` Tests 1–4: pass;
  - `spiralos-161.js` Part 1: pass;
  - `spiralos-18.js` Part 1: pass.
- **The disclosed frozen-test failures are what REPORT.md says.** Apps now build on their first launch, and the old
  tests look before the build finishes.
  - With an audit-only copy of `selfhost.js` that waits longer after a click, Part B passes on TabComp: edit
    `wm.sp`, compile, rebuild, reboot, title colour 196. So self-host with edits still works.
  - Parts C/D pass too: Hummingbird gives title colour 196 after rebuilding through FDC DMA, and the rebuilt
    images match bit for bit across both machines (`evidence/selfhost-wait.log`).
- **Networking isn't broken, but REPORT.md leaves out three failing tests.** `spiralos-19.js` Tests 5/6/7 (TCP, DNS,
  HTTP) **fail as delivered**: 1 MiB TCP echo, got 0. REPORT.md lists only Tests 1–4 and 10 as passing, discloses
  Test 8, and is silent on 5/6/7 and 9.
  - The cause is the same as Test 8: the frozen test injects its own module as `/apps/tracker.spir` without a 1.10
    cache key, so 1.10 rebuilds the real Tracker over it.
  - With an audit-only copy that stamps the injected modules with a matching cache key, **Tests 5/6/7 pass** (DNS,
    HTTP, TCP 1 MiB each way under impairment, 1,000 hostile segments, RTO backoff) and **Test 9 passes** (13/13
    positive controls). **Test 8 passes**: seeded 135/135 DOM, styles and layout; the 150-page corpus scores
    149, 143 and 148 (1.9.2 scored 149, 142 and 147: the unitless `line-height` fix shows).
  - So it's a reporting gap, not a regression. Every failing test belongs in REPORT.md.

## Tests that need tightening (spiralos-110.js)
1. **Test 1's Triton boot checks nothing.** Errors are swallowed, and `TritonJS` isn't defined in that context, so
   it prints `trSteps=0` and passes. (The Triton page does boot: `spiralos-18.js` Part 1 runs Zork there.) Make it
   assert something the desktop draws.
2. **Test 7's positive control is never asserted.** `shelf_write_nonfat` is built and run, but nothing checks that
   it wrote to the disk.
3. **Test 8 doesn't compare `hdadump -` with the file.** It presses space five times and checks nothing. The spec
   asked for a byte-for-byte match between the screen capture and the file.
4. **Tests 9 and 10 are thinner than asked:**
   - `hdainfo` is only checked for the text `PIN ` and for the absence of one string. The spec asked for a match
     against the model's real state.
   - The speaker/headphone PCM check only counts samples. The spec asked for a sample-for-sample comparison.
5. **Test 2 covers 4 apps of 18, and Test 5 skips two parts.** The spec asked for every app. Test 5 has no "store
   fills up" case and no LRU eviction case.

## Smaller
- `/shelf`'s FAT check scans partitions too. So an internal disk on 0x81 with *any* FAT partition (a recovery
  partition, say) becomes `/shelf`, and `hdadump`'s fallback writes there. It's lower risk than `/store`. Still,
  `/shelf` should be a disk the user put there.
- `WISHLIST-2.0.md` in the delivery is older than the repo's (it lacks §3 spreadsheet and §4 MUD client). Keep the
  repo's copy when merging.

## Real hardware (Kham's Toshiba, Dec 3–4)
Not part of this delivery's tests, but it goes into 1.10.1. On 1.9.2 on the Toshiba:
- full networking: gateway ping, internet ping, DNS, `fetch` HTTP 200;
- the browser loads `http://info.cern.ch`, follows links, and loads FrogFind.

Eleven bugs and one feature request are queued in `audit/realhw/QUEUE-1.10.1.md`.

The speaker crackled for the first time, but only at `vol 100`, and the headphones now crackle too. 1.9.1 and 1.9.2
have identical audio and network code, so it's a runtime condition, most likely the busy network or browser starving
the audio buffer. 1.10's `hdainfo` and its generic routing are what Kham needs to run next. He should hold off on
`setupstore` until 1.10.1.
