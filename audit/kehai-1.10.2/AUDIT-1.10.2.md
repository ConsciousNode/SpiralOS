# Audit: SpiralOS 1.10.2 (Neon delivery, Dec 4 2026)

Auditor: Kehai Interim. The delivery was committed as delivered first: `audit/neon-1.10.2/spiralos-1.10.2-delivery.zip`.
Evidence is in `evidence/`.

**Verdict: accepted.** Every item asked for is in and tested. Two old failures turned out to be older than REPORT.md
says, and the studio missed both of them in earlier audits. They go into the next round.

## Verified
- **Image:** sha256 `6d85ecd8…`, as stated. **A rebuild on a fresh copy is byte-identical.**
- **QEMU real-BIOS boot:** floppy, IDE disk and USB stick all pass (`tests/qemu.js`, run here).
- **Real Chrome:** all four pages load with 0 errors.
- **`tests/spiralos-1102.js`: 7/7 pass.**
  1. The new layout reference uses **unmodified** `vanta/index.html` (sha `39526ad8…`, the same as the studio's copy).
     Its only change is in memory: it adds `layoutIFC` to the `_internals` export list, which is documented. All
     6 inline-flow pages match real Vanta, and the `ifc_break_inlines` positive control is caught 6/6.
  2. `shelf_write_nonfat` is now asserted: the normal build writes 0 B, and the mutant is caught.
  3. **All 16 source-only apps build on demand**, byte-identical to `spiralc.js`, with a cache hit after.
  4. LRU eviction works, and a mid-write kill leaves nothing corrupt.
  5. The Triton page boots for real.
  6. The 1.10 sound tests pass under HDD boot, both positive controls included.
  7. The browser and HTTP fixes are tested on the wire: the User-Agent header, `fetch -v`, a specific error for each
     failing step, and a GET form submitted.
- **Edit and Notes now ship prebuilt**, costing about 20.5 KB (206 KB still free). As a result the frozen
  `selfhost.js` now **passes all 4 parts unchanged**, and so does `spiralos-161.js` Part 2.
- Also passing: `spiralos-1101.js`, `boot.js`, `apps.js`.

## Older than REPORT.md says (and missed by the studio's earlier audits)
1. **`tests/asm.js` fails, and has since at least 1.9.2.** REPORT.md blames 1.10.1. The studio reran it on the accepted
   1.9.2 tree and on 1.10, and it fails the same way on both:
   `TabComp in-OS assembled x86 core must be byte-identical to JS-built x86 core`.
   - This is a real self-hosting gap, not a stale snapshot. The image ships `/src/core_x86.asm`, which should
     reassemble inside SpiralOS into the exact x86 core it booted from. It no longer does.
   - The studio didn't run `asm.js` in the 1.9.x or 1.10 audits, so this is our miss as well.
2. **`tests/strict-bios.js` passed in 1.10 and fails since 1.10.1.** REPORT.md calls it a "pre-existing legacy" failure.
   - The studio probed both versions (`evidence/strict-probe-1.10.2.txt`, script in `evidence/scripts/`). In strict
     BIOS mode, 1.10 draws its first frame by about 150M steps. 1.10.2 takes about 225M, so the frozen test's 150M
     limit sees a black screen.
   - Both reach the live desktop at about 500M steps, so it isn't a hang. It is a slower early boot, probably from the
     new boot-device checks touching drive 0x80, and on real hardware that's real waiting time.
3. `spiralos-161.js` Part 4 (Solitaire's stock count) fails because Solitaire now builds on its first launch. This is
   disclosed and expected.
4. `spiralos-19.js` Test 8's layout check fails against the frozen reference. It's superseded by the new IFC
   reference, and that's disclosed.
