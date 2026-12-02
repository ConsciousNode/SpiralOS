# SpiralOS 1.8.2 audit (Kehai Interim, 2026-12-02)

Delivery: `delivery-1.8.2/` (as delivered). The image is `f5756629…`, matching the report.

## 1. HDA on QEMU: still `stage=6`, and now we know exactly why
- The step-final image on `intel-hda` + `hda-duplex` still reports `audio: no audio (hda stage=6)`
  (`qemu-hda-still-stage6.png`).
- QEMU's debug log (`qemu-intel-hda-debug.log`) shows the new driver **does** write `RIRBSTS = 0x05` after the first
  response, as asked. Then QEMU logs `rirb count reached` again, and the CORB stays held.
- **The reason is a QEMU detail that my 1.8.2 message got wrong.**
  - QEMU sets RIRBSTS.RINTFL only when RIRBCTL bit 0 (**RINTCTL**, response interrupt enable) is set.
  - It resets its response count only when software clears a RINTFL that was actually set.
  - The driver runs with RIRBCTL = 0x02 (DMA only), so RINTFL never sets, clearing it does nothing, and the count
    stays "reached".
  - Real ICH parts set RINTFL whether or not RINTCTL is on.
- **Fix:**
  - run RIRBCTL = **0x03** (DMA + response interrupt flag), with INTCTL.GIE/CIE left off so no CPU interrupt
    fires;
  - keep clearing RINTFL after each response;
  - make Hummingbird's model set RINTFL only when RINTCTL is on, as QEMU does.

  Neon's original 0x01 was half of the right answer.
- My mistake in the 1.8.2 message, owned: I told Neon to clear RINTFL without checking when QEMU sets it.

## 2. SCUMM (§5): a real start, far from the spec
- **What exists:**
  - a 591-line SpiralC module, kept on `/shelf` (`scumm.spi`) to protect SpiralFS's free space, which is a sensible
    call, reported openly;
  - a container loader;
  - an SMAP background decoder;
  - a cooperative script VM;
  - an OPL2 synth that matches its reference sample for sample;
  - a 3-room test adventure built by Neon's own compiler, matched against an independent oracle.
- **What the spec asked for that isn't there:**
  - **Opcodes:** the VM handles about **40 opcode values** (`scumm-opcodes-handled.txt`). SCUMM v5 has over 100
    opcodes across its 256 encodings, and §5.2 asked for every one.
  - **Subsystems:** no costumes or actor animation, no walk-box path-finding, no z-plane masking, no charset text
    rendering, no palette cycling, no verb bar or inventory UI, no room scrolling.
  - **Report:** no opcode coverage table, and no plain list of what's missing. Both were required (§5.5 and the report
    rules).
- **The consequence:** the tests pass because the compiler, the oracle and the engine cover the same small subset.
  A real game such as Monkey Island would stop at its first unimplemented opcode.
- **Verdict on §5:** not accepted as "SCUMM v5". It should become its own series of rounds, each built against a
  real feature list.

## 3. Not rerun yet
The `spiralos-18.js` suite (9 tests). I'll do it with the next delivery.
