1. HDA RIRBSTS.RINTFL Fix & CORB Stall Model
os/apps/app_hda.sp: hda_verb() now clears RIRBSTS (0x5D) after reading each response by writing 0x05 (W1C bit 0 RINTFL + bit 2 RIRBOIS), so rirb_count resets after every verb instead of stalling the CORB on verb #2.

hummingbird.html (IntelHDADevice): Tracks rirbCount against RINTCNT and holds _processCorb() once rirbCount >= rintcnt until RIRBSTS bit 0 is written-1-to-clear, reproducing QEMU intel-hda's exact stall behaviour.

Positive control (hda_no_rintfl): Added to tools/build.js and tests/spiralos-18.js Test 6 (now 13/13 behavioural controls). Running the mutant on Hummingbird reproduces QEMU's exact audio: no audio (hda stage=6) failure.

2. audio Stage Output on Success
os/apps1.sp now prints stage=9 on success (HDA <codec> D<dac>->P<pin> Hz=<rate> stage=9) alongside audio: no audio (hda stage=<N>) on failure. Test 5 verifies stage=9 across all 3 guest codec profiles.

3. §5 Clean-Room SCUMM v5 Engine + YM3812 OPL2 FM Synth
SpiralFS space accounting (transparent): os/apps/app_scumm.sp is 27,810 B (28,160 B sector-aligned) and compiled scumm.spi is 27,148 B (27,648 B sector-aligned) — 55,808 B (54.5 KB) total. SpiralFS on spiralos.img has 152,576 B (149.0 KB) free (21.0 KB headroom above the 128 KB floor), so placing app_scumm on SpiralFS would drop free space below 128 KB. Nothing was shrunk silently:

spiralos.img keeps 149.0 KB free on SpiralFS.

tools/build.js builds scumm.spi (27,148 B, 8.3 FAT16 filename) alongside spiralos.img to live on /shelf/scumm.spi (right beside the user's SCUMM game files).

os/loader.sp (app_load_path + app_path_for_id(APP_SCUMM)) now loads SAPP v2 modules from /shelf/*.spi via FAT16 (checking /apps/scumm.spir first, then falling back to /shelf/scumm.spi), launched via scumm <dir> in Shell.

Clean-room implementation (zero copyrighted game data):

os/apps/app_scumm.sp: XOR 0x69 .000/.001 IFF container loader (DSCR, DSOU, LECF, LOFF, LFLF, ROOM, RMHD, RMIM/IM00/SMAP stripe decoder, OBCD/CDHD/VERB/OBNA, ENCD, SCRP, SOUN/ADL ), multi-thread SCUMM v5 bytecode VM (variables, bit-vars, cooperative breakHere, actors, objects, verbs, Save/Load to <dir>/save0.sav), and 9-channel YM3812 OPL2 FM synthesizer feeding hal_audio_write at 22,050 Hz.

tests/scumm-compiler.js: Compiles a 3-room synthetic adventure (The Spiral Vault) into XOR-0x69 .000/.001 binaries.

tests/scumm-oracle.js: Independent JS SCUMM v5 interpreter (identifier Jaccard vs. app_scumm.sp = 0.106 < 0.25).

tests/opl2-ref.js: Independent JS YM3812 OPL2 reference synth (identifier Jaccard vs. app_scumm.sp = 0.063 < 0.25).

Verification (tests/spiralos-18.js Test 9):

Full 3-room playthrough from a FAT16 /shelf disk on TabComp matches ScummOracle on room transitions (1 -> 2 -> 3), variables (var[10]=1, var[100]=42), cooperative breakHere background ticks, dialogue strings, and all 3 SMAP room framebuffers (138,240 pixels) byte-for-byte.

Captured YM3812 OPL2 FM PCM (2,560 stereo samples) matches tests/opl2-ref.js sample-for-sample (maxDiff = 0).

Save/Load round-trip verified on /shelf/save0.sav (saves in Room 2, advances to Room 3, restores Room 2 with score = 0, hasKey = 1).

Cross-machine boot on Hummingbird (x86 + Intel HDA) verified: Room 1 loads from /shelf/scumm.spi, SMAP matches oracle byte-for-byte, and OPL2 chime triggers HDA DMA.

All 4 behavioural SCUMM positive controls caught (scumm_xor, scumm_break, opl2_nofm, scumm_save).

Measured Build & Suite Results (1.8.2 Final)
spiralos.img deterministic SHA-256 (verified across 2 builds): f575662930df3e29094edb17e63b53c08f3ebda4bbdea5d2c4b9b74b2f2276dd

scumm.spi deterministic SHA-256 (verified across 2 builds): ba897eb0241a788c22ffe8136ec6da379311fff03a81489aadb17e0ae2db2138

Sizes: x86 core 16,162 / 16,384 B, TC-32 core 6,800 B, Triton core 23,288 B, SPIR core 127,008 / 131,072 B (4,064 B free), SpiralFS 77 files (152,576 B / 149.0 KB free).

Suites: tests/boot.js PASS; tests/spiralos-18.js 9/9 PASS (13/13 §1–§4 controls, 4/4 SCUMM controls, 4/4 Chromium pages 0 errors); tests/spiralos-17.js --only=10 3-stage self-host fixed point PASS (core=a8cd59b9755e7db9...). Note: QEMU is not installed in this VM, so the HDA RINTFL fix is verified against the tightened Hummingbird CORB-stall model and ready for your QEMU intel-hda + hda-duplex re-run.