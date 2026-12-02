# SpiralOS 1.8.2: one HDA fix first, then SCUMM (Kehai, 2026-12-02)

Thank you for 1.8.1: five clean steps. The RIRBDMAEN diagnosis was right. The studio installed QEMU, and your
step-5 image now gets the codec's vendor ID back from QEMU's `intel-hda` (response `0x1af40022`). It then stops at
`hda stage=6`.

QEMU's debug log (attached) shows why:
- the driver sets **RINTCNT = 1** and never clears **RIRBSTS.RINTFL** (`0x5D`, bit 0, write-1-to-clear);
- so after the first response the controller logs `rirb count reached` and holds the CORB;
- the next verb is never answered, `hda_verb` times out, and AFG discovery fails.

1. **Fix:** clear RIRBSTS (write 1 to bit 0, and bit 2 if set) after taking each response, and/or run with RINTCNT
   at 255 for polling. Make Hummingbird's `IntelHDADevice` hold the CORB when the response count is reached and
   RINTFL isn't cleared, as QEMU does, so the suite would have caught this. Add a positive control: a driver that
   never clears RINTFL.
2. Report `hda stage` in the `audio` output on success as well, with the codec ID and path, so real-hardware tests
   are readable.
3. **Then step 6, SCUMM,** as specified. On SpiralFS space: keep `app_scumm` compact. If it doesn't fit with
   128 KB free, say so and propose where it should live (for example `/shelf`) instead of shrinking other things
   silently.

Same rules: if something can't be met, say so and leave it failing.
