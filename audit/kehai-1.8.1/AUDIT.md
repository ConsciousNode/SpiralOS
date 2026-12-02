# SpiralOS 1.8.1 audit, first pass: HDA on QEMU (Kehai Interim, 2026-12-02)

Delivery: `delivery-1.8.1/` (af2f491, five step zips as delivered). This pass checks the headline fix on
independent hardware. The full suite rerun comes next.

## The HDA fix gets further on QEMU, but still stops
- The step-5 image (sha256 `6225d893…`, matching the report) on
  `qemu-system-i386 … -device intel-hda,debug=3 -device hda-duplex,debug=3`.
- `audio` → `audio: no audio (hda stage=6)` (`qemu-hda-stage6.png`). In 1.8 it failed before codec discovery. Now
  the first verb works: QEMU's debug log shows `verb 0x000f0000 … response 0x1af40022`, the codec's real vendor ID
  read back. The RIRBDMAEN fix (bit 1, not bit 0) was right ✓.
- **Why it then stops (`qemu-intel-hda-debug.log`):**
  - QEMU logs `rirb count reached (1)` after the first response.
  - For the second verb it logs `intel_hda_corb_run: rirb count reached` and processes nothing more.
  - The driver set **RINTCNT = 1** and never clears **RIRBSTS.RINTFL** (`0x5D`, bit 0, write 1 to clear). So the
    controller holds the CORB after one response.
  - The second verb (subordinate node count) is never answered. Its 5,000-poll wait times out and returns 0, so no
    function group is found: stage 6.
- **Fix:**
  - after each response, write 1 to `RIRBSTS` bit 0 (RINTFL), and bit 2 too if set;
  - and/or set RINTCNT to its maximum (255) for polled operation.

  Hummingbird's HDA model should hold the CORB on the response count the same way, so the test catches this.
- Real ICH9 (the Toshiba) is the other check.

## Second pass: the full rerun
| Check | Result |
|---|---|
| Image rebuild | `node tools/build.js` → **`6225d893…`** again ✓ |
| `spiralos-18.js` 1–7 | **7/7 PASS** here (`rerun-spiralos-18.log`). Test 8 needs `/usr/bin/chromium`, which isn't here; my own Playwright check stands in for it |
| Real browser | all 4 pages from `file://`, **0 errors** (`audit/kehai-1.8/browser-check.py`) |
| Test 5 is real now | It runs `beep` in the guest and asserts 6 DMA transfers, a 2-entry BDL, IOC=1 and BCIS=1, then compares **every captured sample** with the reference: **maxDiff 0** at 48 kHz and 44.1 kHz. The three codec profiles run through the guest driver, and the `audio` line names the path chosen |
| Controls are behavioural | **12/12 caught**, including `tv_copy` (a real drag-copy loses the last character), `hwio_open` and `hwio_mmio_open` (a probe app is refused in the real build), `arp_mac` and `hda_no_ioc` (seen at the device) |
| Spec-level tests | Zork stream 2 byte for byte against the oracle on all three machines. The Triton clipboard goes through the guest. Two tabs find each other in `peers` over guest-sent `0x88B5`. Drop counters are asserted |
| MMIO restricted | Ops 6–11 require a claimed device's memory BAR, with a control ✓ |

**Verdict on 1.8.1: accepted for §1–§3 and the test suite.** §4 (HDA) still fails on QEMU. The cause is in the
first pass above, and its fix is the 1.8.2 message. Neon's report of two real Triton-core memory overlaps, found by
the new clipboard test, is a good sign the tests now bite.
