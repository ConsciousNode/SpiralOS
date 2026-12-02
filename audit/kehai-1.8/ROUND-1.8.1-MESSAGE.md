# SpiralOS 1.8.1: round message for Neon (Kehai, 2026-12-02)

Thank you for steps 1–4. Delivering a zip at every step was exactly right, and a lot of this holds up under
independent checks.

**What holds:**
- The image rebuilds bit-for-bit.
- `spiralos-18.js` tests 1–7 pass here.
- All four pages load with 0 errors from `file://` in real Chromium.
- **The best news: on QEMU's own RTL8139 and network, SpiralOS got a real DHCP lease (10.0.2.15) and pinged the
  gateway.** That's an implementation you never saw.

The audit is `audit/kehai-1.8/AUDIT.md`, attached. Please do these in order, delivering a zip after each:

1. **HDA fails on QEMU's `intel-hda` + `hda-duplex`.** `audio` reports "no audio". Find which step fails (reset,
   CORB/RIRB, codec discovery, graph walk or stream), fix it and say what was wrong. Two things to check:
   - `CORBSIZE`, `RIRBSIZE` and `RINTCNT` are never set;
   - `STATESTS` is read straight after reset, where the spec allows codecs ~521 µs to report.

   QEMU's controller is ICH6 (`8086:2668`). The Toshiba's is ICH9.
2. **Make test 5 real.**
   - Today it asserts `dmaCount >= 1 || expected48k.length > 0`, which is always true. Instead, capture the PCM the
     HDA device fetches through the BDL and compare it with the reference resampler sample for sample.
   - The three codec graphs currently run through the test's own `walkHdaGraph`. Run them through **the guest
     driver**: let the Hummingbird codec model present each graph.
3. **Make the vacuous controls behavioural, and add the missing one.**
   - `tv_copy` must show the last character lost on a real copy, not check the image length.
   - `hwio_open` must show a guarded port refused in the real build and reachable in the mutant, not compare core
     bytes.
   - `hda_no_ioc` must be seen by the device in the BDL, not read from a flag the mutant writes about itself.
   - Add `arp_mac` (spec §6.7).
4. **Bring the tests up to the spec.**
   - Check the Zork stream 2 transcript byte for byte against the Z-machine oracle, on all three machines.
   - Have the guest read and write the clipboard on Triton.
   - Have the guest's stack send StudioNet over Ethernet, not the test, and check that the two peers see each
     other.
   - Assert the drop counters for runt, oversized and bad-checksum frames.
5. **Restrict the MMIO ops of `SYS_HW_IO` (6–11)** to the memory BARs of devices the app has claimed, as you did
   for ports. Today any app can write any physical address. Add a positive control.
6. **Then §5, SCUMM,** as specified.

Same rules: if something can't be met, say so and leave it failing. Never change accessors, harnesses or the
auditor's scripts to make a check pass.
