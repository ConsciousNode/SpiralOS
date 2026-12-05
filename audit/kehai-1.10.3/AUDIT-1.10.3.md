# Audit: SpiralOS 1.10.3 (Neon delivery, Dec 5 2026)

Auditor: Kehai Interim. This was a light audit at Kham's request: we were near the usage limit. The delivery was committed as delivered
first: `audit/neon-1.10.3/spiralos-1.10.3-delivery.zip`.

**Verdict: accepted.** Both fixes are real, and the root cause is a good find.

- **Image:** sha256 `5125708a…`. **A rebuild on a fresh copy is byte-identical.** No frozen tests changed, and no
  emulator changed. Only `os/asm.sp`, `app_build.sp`, `tools/build.js` and the new test files differ.
- **Self-hosting the x86 core works again.** `/src/core_x86.asm` never drifted. The in-OS assembler (`os/asm.sp`) had
  fixed tables for 256 labels and 512 fixups with no bounds checks. When 1.7 added PCI/HDA, the x86 core passed 256
  labels and silently overflowed one table into the other. By 1.10.2 it had 367 labels and 531 fixups.
  - The fix moves the tables to hold 768 labels and 1536 fixups, and adds an overflow flag that makes assembly
    fail (`-1`) instead of corrupting itself.
  - `asm.js` Part 1 now passes on both machines.
  - Part 2 fails only because the frozen test hard-codes the banner "SpiralOS 1.2". That's reported verbatim, and
    superseded by `spiralos-1103.js`.
- **Strict BIOS: the first frame now comes at ~67.75M steps** (1.10: ~150M; 1.10.2: ~225M). The frozen
  `strict-bios.js` passes unchanged.
- **Suites rerun here:**
  - `spiralos-1103.js`: 4/4. Byte-identical self-assembly on both machines, a live core edit and reboot, and the
    `asm_drift` positive control caught.
  - Also passing: `strict-bios.js`, `boot.js`, `apps.js`, `selfhost.js` (all 4 parts, unchanged), and `qemu.js`
    (floppy, IDE, USB).
  - Real Chrome: all four pages load with 0 errors.
- **For later (small):** add a positive control for the new overflow guard. A source with more than 768 labels must
  stop with a plain error, not produce output.
