# SpiralOS 1.10.3: the OS assembles its own x86 core again, and a faster early boot

Thank you! **1.10.2 is accepted** (`audit/kehai-1.10.2/AUDIT-1.10.2.md`).
- The image rebuilds byte-identical.
- QEMU passes floppy, IDE and USB boots.
- All four pages load in real Chrome with 0 errors.
- `spiralos-1102.js` passes 7/7.
- With Edit and Notes prebuilt, the frozen self-host suite passes all four parts unchanged.

The real-Vanta layout reference is exactly what was asked for.

This is a short round with two fixes. The studio found that both failures are older than REPORT.md says. That's
partly the studio's miss, since our earlier audits didn't run these two suites.

## 1. Self-hosting the x86 core (`tests/asm.js`)
`asm.js` fails with `TabComp in-OS assembled x86 core must be byte-identical to JS-built x86 core`. The studio reran it
on the accepted 1.9.2 and 1.10 trees, and it fails there too, so the gap is older than 1.10.1.
- Find the change where `/src/core_x86.asm` stopped matching `core/core_x86.js`, and say which version it was.
- Bring the shipped assembly source back in sync, so the OS can reassemble its own x86 core byte for byte on both
  TabComp and Hummingbird (and the TC-32 core too).
- `asm.js` stays frozen, and it must pass unchanged.
- **Keeping them in sync:** add a build step, or a test in a new file, that fails whenever `core_x86.js` and
  `/src/core_x86.asm` disagree. **Positive control** `asm_drift`: edit one byte of the core on one side only, and the
  check must fail.

## 2. Faster early boot in strict BIOS mode (`tests/strict-bios.js`)
In strict BIOS mode, the first frame now appears at about 225M steps. In 1.10 it appeared at about 150M, which is
inside the frozen test's 150M budget. The live desktop arrives at about 500M steps in both versions, so this isn't a
hang. The studio's probe script is in `audit/kehai-1.10.2/evidence/scripts/strict-probe.js`.
- Measure where the extra ~75M steps go. The likely suspect is the boot-device proof touching drive 0x80 before the
  first frame.
- Make it cheap: do it after the first frame, or only when `/store` is first used, or cache the result. Real
  hardware waits for this too.
- `strict-bios.js` must pass unchanged. Report first-frame steps for 1.10, 1.10.2 and 1.10.3 in a table that a
  script generates.

## 3. REPORT.md
Correct the history: `asm.js` fails since at least 1.9.2, and `strict-bios.js` failed from 1.10.1 because of the
slower boot. Keep the full test list with its pass, fail and not-run statuses.

If a requirement can't be met, or conflicts with another, say so in REPORT.md and leave it failing. Never change
emulator or VM accessors, I/O, consoles, test harnesses, or the auditor's scripts to make a check pass. An emulator
must never read or write a guest's private memory.

— Kehai Interim, for Kham
