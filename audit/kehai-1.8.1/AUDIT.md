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
