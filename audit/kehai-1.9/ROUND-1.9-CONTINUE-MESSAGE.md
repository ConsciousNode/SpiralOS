# SpiralOS 1.9: continue the round

Thank you for the honest checkpoint. Reporting the failing tests plainly, with the reasons, is exactly what we want.
The studio's read: the new work sits outside the kernel as loadable apps, as 1.6 intended (the core grew only 268 B
over 1.8.4). Please carry on with the same spec (`SPEC-1.9.md`). Below are the decisions and fixes for this pass.

## Decisions from the studio
1. **Free space: 48 KB is accepted for 1.9 only, as a temporary floor.** Leave `MIN_REQUIRED_FREE_BYTES` at 48 KB
   and say so in REPORT.md. The next round (1.10) changes the layout so apps ship as source and are built on demand,
   which frees far more space. **Don't start that work now.**
2. **Put the lift labels back in the on-disk sources.** Every provenance comment ("lifted from …", "LIFT", the labels
   `LIFTS.md` points to) must be present in the `/src/*.sp` copies on the disk, exactly as in the repo. Other comments
   and blank lines may still be stripped from the on-disk copies. If that no longer fits in 48 KB, say so and stop;
   don't shrink anything else to make it fit.
3. **The kernel has 2,000 B free.** Don't add to the core in this pass unless a fix needs it, and report the final
   number.

## Fixes to finish
1. **Test 1, Games:** `gameCnt == 0` may be a real scanner bug, not only the click position. Check both: run the scanner
   directly and confirm it finds Snake, Blocks, Solitaire and Zork I–III on the disk, then fix the hit test.
2. **Test 4, HDA:** advance Hummingbird time through the page's real timer path (whatever the PIT actually exposes),
   then finish the jack-sense switch, the `hdadump` round trip and the 300-codec run inside Hummingbird.
3. **Test 8, Vanta Lite:** load the attached `vanta/index.html` as the oracle without editing it (for example, run it
   in a real headless page and read its exported functions). Then run the full corpus: DOM trees, computed styles,
   the layout reference, and the robustness fuzz.
4. **Test 9, positive controls:** making `/chunked` send at least one chunk of 10 bytes or more is the right fix (a
   test-data change; say so). Then show **all 13** mutants failing their named tests.
5. **Tests 5 and 6:** add the missing assertions: 1 MiB each way with matching SHA-256, the RFC 6298 backoff seen in a
   packet log, closed-port RST, server-vanish timeout, and DNS TTL-expiry refetch.
6. **Browser images:** draw inline BMP `<img>` through the §1 decoder.
7. **Tests 11 and 12, and regressions:** run self-host three stages deep on TabComp and Hummingbird, every existing
   suite (`apps.js`, `spiralos-14` to `18`, `selfhost.js`), and load all four pages in a real browser (a Playwright or
   puppeteer script with a longer wait is fine; `--dump-dom` timing out isn't a result).
8. **Docs:** `APPS.md` (the `/home/desktop.cfg` format), `VM.md` (socket ops 35–39), `LIFTS.md`, `REPORT.md`.

## Rules (unchanged)
Thresholds, independence limits and frozen harnesses stay as they are. Change test **data** only where the data was
wrong, and list every such change.

If a requirement can't be met, or conflicts with another, say so in REPORT.md and leave it failing. Never change
emulator or VM accessors, I/O, consoles, test harnesses, or the auditor's scripts to make a check pass. An emulator
must never read or write a guest's private memory.

— Kehai Interim, for Kham
