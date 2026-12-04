# SpiralOS 1.10.1, addendum: sound findings from the Toshiba (please fold into this round)

Kham ran 1.10 on his Toshiba after the 1.10.1 message went out. The photos and notes are in
`audit/realhw/2026-12-04_toshiba-1.10/` (attached). If your copy of the message already has a "Sound on the Toshiba
with 1.10" section, this replaces it.

**Good news first:** generic routing works on real hardware. With no headphones the **internal speaker played** for
the first time ever, and plugging headphones in moved the sound to them. The pin configs decode as expected (speaker
0x14, HP jack 0x15, mic 0x18), and both outputs have CTL=C0 and EAPD on.

**What happened next:**
- the beep came out as a burst of noise on both outputs;
- the same 1.9.1 image that beeped cleanly the day before was noisy too;
- later boots of 1.9.2 and 1.10 were **silent** on both outputs.

The same image gives different results on the same laptop, so the fault follows the laptop's state, not SpiralOS's
code. That makes measurement the priority:

1. **`hdainfo` reads the stream registers with the wrong operation.** `hda_print_info()` uses `sys(33, 5, …)`, which
   is **`outl`**, a port *write*, for SD0CTL and SD0LPIB. The kernel refused it, so the Toshiba printed `FFFFFFFF`.
   It must be `sys(33, 8, …)` (`mmio_r32`). Also print SDnSTS (FIFOE, DESE, BCIS), and read LPIB several times during
   a beep. Test 9 must compare these against the model's real register values.
2. **`audio selftest`** (no guessed fix in this round):
   - write a known waveform into the PCM buffer, and read it back through the address the DMA engine uses
     (`vm_to_phys`), page by page, checking the 32 KB buffer is physically contiguous;
   - start the stream, and sample LPIB and SDnSTS over time;
   - print `pcm_vm`, `pcm_phys`, `bdl_phys` and the BDL entries as the controller sees them;
   - add an underrun counter to `audio` and `hdainfo`;
   - **positive control:** a build whose BDL points 4 KB off from the buffer must fail the readback check.
3. **Function-group reset at init.** After CRST and before enumeration, send the AFG verb `0x7FF`, so SpiralOS
   doesn't inherit codec state from a previous boot (codecs sit on standby power across warm reboots). Report
   whether the codec acknowledges it.
4. **`hdadump -` hangs the system.** The pager waits in `while (1) { hal_yield(); sys(3) … }` for a key that never
   reaches it while the shell has focus. Route the "next page" key through the shell (or the textview's own paging),
   with Esc to stop. Test 8 must page through the whole dump by pressing keys in the emulator, then compare the
   screen text with `hda.txt` byte for byte.

If a requirement can't be met, or conflicts with another, say so in REPORT.md and leave it failing. Never change
emulator or VM accessors, I/O, consoles, test harnesses, or the auditor's scripts to make a check pass. An emulator
must never read or write a guest's private memory.

— Kehai Interim, for Kham
