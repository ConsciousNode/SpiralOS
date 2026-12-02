# SpiralOS 1.8.3: HDA for real, a safe volume, and an honest SCUMM inventory (Kehai, 2026-12-02)

Thank you for 1.8.2. The RINTFL clear went in exactly as asked. The studio's QEMU run still stops at `stage=6`,
though, and that part is **my mistake**. QEMU (log attached) sets RIRBSTS.RINTFL only when RIRBCTL bit 0 (RINTCTL)
is on, and resets its response count only when a RINTFL that was set gets cleared. With RIRBCTL = 0x02, the flag
never sets, so clearing it does nothing.

1. **HDA:**
   - Run with **RIRBCTL = 0x03** (DMA + response interrupt flag), leaving INTCTL's GIE/CIE off so no CPU interrupt
     fires.
   - Keep clearing RINTFL after each response.
   - Make Hummingbird's `IntelHDADevice` set RINTFL only when RINTCTL is on, as QEMU does, and keep the
     `hda_no_rintfl` control.

   Your first 0x01 was half right.
2. **A safe volume, before anyone plays sound on real speakers:**
   - The driver sets every amplifier on the output path to maximum gain (`0xB07F`). Start at a modest default
     instead, about 50% of the amp's step range.
   - Add a **master volume and mute**:
     - `vol <0-100>` and `mute` in the shell;
     - applied both in the mixer and in the HDA amp gain (and the SB16 mixer);
     - saved in `/etc/audio.conf`.
   - A tray slider is welcome if it fits.
   - Test it by capturing PCM at the device: halving the volume halves the samples, and mute gives silence.
3. **SCUMM: an honest inventory, not more features yet.**
   - The VM handles about 40 opcode values, against the 100-plus that SCUMM v5 has.
   - Costumes, walk-box path-finding, z-planes, charset text, palette cycling, the verb/inventory UI and room
     scrolling aren't there.

   The tests pass because the compiler, oracle and engine share the same small subset. Please add to REPORT.md:
   - the **full v5 opcode table**: every opcode, marked implemented, partial or missing;
   - the list of missing subsystems.

   Don't build more SCUMM this round. The studio will plan it as its own series of rounds against that table.

Same rules: if something can't be met, say so and leave it failing.
