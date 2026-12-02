1. HDA Failure on QEMU intel-hda + hda-duplex (Root Cause & Fixes)
QEMU isn't installed in this VM, so the diagnosis comes from auditing os/apps/app_hda.sp, core/core_x86.js, and hummingbird.html against Intel HDA 1.0a. Six spec violations were found and fixed:

Primary root cause — RIRBCTL (0x5C) bit bug: app_hda.sp wrote 0x01 (RINTCTL, interrupt enable) instead of 0x02 (RIRBDMAEN, bit 1 = RIRB DMA Enable). On QEMU intel-hda and real ICH9, RIRB DMA never ran, every CORB verb timed out, and codec discovery returned 0 (audio: no audio). Hummingbird's IntelHDADevice._processCorb() hadn't checked (this.rirbctl & 0x02) either, which hid the bug.

CORBSIZE (0x4E), RIRBSIZE (0x5E), RINTCNT (0x5A): Now read SZCAP bits [7:4], wait for CORBCTL/RIRBCTL DMA Run bits to clear before reconfiguring, select the supported ring size (256/16/2 entries), and set RINTCNT = 1.

CORBRP (0x4A) reset handshake (§3.3.20): Now writes 0x8000, polls until bit 15 reads 1, writes 0, and polls until bit 15 reads 0.

STATESTS (0x0E) post-reset wait (§4.3): Added a >= 521 µs wait loop after GCTL.CRST = 1 before reading STATESTS.

Dynamic Output Stream 0 offset: Replaced hardcoded mmio + 0x100 with g_hda_sd0 = mmio + 0x80 + ISS * 0x20 read from GCAP (0x00), passed into core/core_x86.js SYS_HW_IO op 13.

2-entry BDL (§3.3.37) & rate query: core/core_x86.js a27_try_hda now clears SD0STS W1C bits and populates both BDL[0] and BDL[1] (splitting the resampled frame buffer into two frame-aligned halves for SD0LVI = 1). Fixed SYS_AUDIO_INFO (a26_try_hda) so query 0 returns 7 (caps) and query 1 returns 22050 (the API input rate before resampling). Added a diagnostic hda stage=N suffix to audio: no audio in os/apps1.sp if init stops early on real hardware/QEMU.

IntelHDADevice in hummingbird.html: Tightened to require (this.rirbctl & 0x02) !== 0, implement CORBSIZE/RIRBSIZE/RINTCNT and CORBRPRST bit 15 readback, walk all sd0lvi + 1 BDL entries, and support setCodecProfile('default' | 'laptop_eapd' | 'mic_first').

2. Real Test 5 (Sample-for-Sample BDL PCM + 3 Guest Codec Graphs)
Removed the tautological dmaCount >= 1 || expected48k.length > 0 assertion.

Test 5 runs beep inside the Hummingbird guest, captures the PCM directly from IntelHDADevice's 2-entry BDL (dmaCount === 6, lastBdlEntries === 2, lastBdlIoc === 1, SD0STS BCIS === 1), and compares every sample against refResampleStereo16: 11,514 samples at 48,000 Hz (maxDiff = 0) and 10,584 samples at 44,100 Hz (maxDiff = 0).

All three codec graphs (default Desktop 1AF41800 D2->P4 Hz=48000, laptop_eapd 1AF41801 D2->P4 Hz=44100, and mic_first 1AF41802 D4->P6 Hz=48000) now run through the guest app_hda.sp driver.

3. Behavioural Positive Controls + arp_mac
All 12/12 positive controls in Test 6 are now behavioural:

tv_copy: executes clear + pwd in Shell on TabComp, performs a real mouse drag across /home + Ctrl+C; real build copies "/home", mutant loses the last character ("/hom").

hwio_open and hwio_mmio_open: loads a guest SAPP probe (/apps/ioprobe.spir via optional opts.extraApps, not in the release image) calling sys(33, 0, 0x3F8, 0) and sys(33, 6, 0x000B8000, 0); real build returns -1 for both, while each mutant allows its respective unclaimed access (0..255).

hda_no_ioc: runs beep on Hummingbird and asserts hb.hda.lastBdlIoc === 0 and (hb.hda.sd0sts & 4) === 0 directly on the HDA device.

arp_mac: injects an ARP request for 10.0.2.15 from aa:bb:cc:dd:ee:01 and inspects the guest's transmitted ARP reply; real build replies to aa:bb:cc:dd:ee:01, mutant replies to the wrong MAC.

Remaining 7 (tv_drop, pci0, r8139_rx, r8169_own, icmp_len, hda_bad_ch, hda_corbwp) all pass behaviourally.

4. SPEC-1.8 Test Upgrades & Triton Bugs Caught
Zork Stream 2 byte-for-byte vs. oracle on all 3 machines: Verified exact byte-for-byte equality of /home/zs2.txt (script -> look -> unscript) against StoryMachine (tests/zmachine-oracle.js) on TabComp, Hummingbird, and Triton.

Triton guest clipboard + RAM guard: Wired clipboard ports 33..35 into TritonWASM (triton/spiralos-triton.html) and verified real guest Ctrl+A/Ctrl+C -> host clipboard -> Ctrl+V -> guest NOTES_CLIP_BUF + 4,096 B RAM guard untouched. Testing this caught and fixed two real Triton bugs:

AudioTrig/AudioDmaAddr/AudioCount at 82432..82440 collided with alu_tritwise scratch (82432..82800), leaving -1 in AudioTrig and stalling the WASM loop; relocated them to 83344..83352.

TAB_PAL_LUT in core/core_triton.js started at 9750 and overwrote the second half of sys_34 (9714..9790) during palette init; moved TAB_PAL_LUT to 9800 (9800..10055, still < 9841 and disjoint from ADDR_FONT_SERIF at 10100).

Guest-originated StudioNet over Ethernet (0x88B5): Two Hummingbird instances (rtl8139 + rtl8169) with StudioNetHub unregistered run share on, emit 0x88B5 frames from their own os/net.sp stacks, and discover each other in peers.

Drop counters: Asserted ifconfig reports err >= 3 after injecting runt (10 B), oversized (9,000 B), and bad-checksum IP frames on both RTL8139 and RTL8169.

5. SYS_HW_IO MMIO BAR Restriction (Ops 6–11)
Unified the claimed-PCI BAR check in core/core_x86.js sys_33 so ops 0..5 require a matching I/O BAR (raw & 1 == 1) and ops 6..11 require a matching memory BAR (raw & 1 == 0) on a claimed PCI device (bit 31 of +0x0C), returning -1 otherwise. Documented in VM.md and verified with hwio_mmio_open.

Measured Build & Verification Results (Step 5)
spiralos.img deterministic SHA-256 (verified across two consecutive builds): 6225d89347b29060f990f76f49eda07daad39a7c031073e6bf55489c00aa9a7d

Sizes: x86 core 16,162 / 16,384 B (222 B free), TC-32 core 6,800 B, Triton core 23,288 B, SPIR core 126,528 / 131,072 B (4,544 B free), SpiralFS 77 files (152,576 B / 149.0 KB free).

Suites passed: tests/boot.js PASS, tests/spiralos-18.js 8/8 PASS (including real Chromium file:// load of all 4 HTML pages with 0 errors), and tests/spiralos-17.js --only=10 3-stage self-host fixed point PASS (core=59d53118e1ee9353...).

Not Yet Done
Step 6 (§5 SCUMM v5 engine + YM3812 OPL2 FM synth + compiler/oracle/tests): Not started yet; ready to build next. Note that SpiralFS currently has 149.0 KB free (128 KB minimum required free space leaves ~21 KB headroom for app_scumm.spir + /src/app_scumm.sp, so we should keep the SCUMM module compact or check volume budgeting when starting Step 6).