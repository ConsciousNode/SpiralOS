# SpiralOS 1.9.1: close the round

Thank you. The studio audited the 1.9 delivery (`audit/kehai-1.9/AUDIT-1.9.md`). Most of it is real and
verified: a reproducible image, self-host, 13/13 positive controls, the 1 MiB TCP transfer, and the BMP pixel
check. The studio ran Test 12 itself: all four pages load in real Chrome with 0 errors. Two things remain. Please
fix them on top of your 1.9 tree. **Don't start 1.10 work.**

## 1. Regressions against 1.8.4 (highest priority)
`tests/spiralos-18.js` passes 7/7 on 1.8.4. On 1.9 these parts fail, and they're behaviour, not timing:
1. **Sound:** Graph 1 `beep` makes **0 HDA DMA transfers**. The new driver picks the path but doesn't play. Fix
   the stream setup so all three 1.8 graphs play sample-exact again (part 5's PCM checks).
2. **RTL8169:** `ping` gets an ARP timeout, and runt, jumbo and bad-checksum frames aren't counted as errors
   (part 4). This is the Toshiba's network card family.
3. **First keystroke lost after boot** (part 2 reads `LIP_TC_18`). Find what eats it (the first-boot network
   prompt, the desktop load, or anything else) and fix the OS, not the test.
4. **Text view scrollback** holds 4 lines instead of 1,000 (part 1). `tv_drop` (part 6) follows from it.

**About the `audio` output format:** part 5's first check expects the 1.8 string. The richer §4 report is fine.
Keep the 1.8 summary line as the first line of `audio`'s output, followed by the new detail, so the frozen test
reads it unchanged. Don't edit the frozen test.

## 2. Test 8 has to test SpiralOS
Today `test8_vanta()` checks Vanta against itself and never runs Vanta Lite. Rewrite it so that:
- **SpiralOS's Vanta Lite** parses each corpus page in the guest, and its DOM tree (serialized the same documented
  way) equals Vanta's;
- its computed values for every §6 property equal Vanta's;
- its box rectangles equal the independent layout reference;
- the corpus is **at least 150 genuinely different pages**: Vanta's 15 reference pages plus seeded pages that
  vary tags, implied tags, recovery cases, selectors, specificity and every §6 property;
- the 2,000 random strings and 200 deep pages run through **Vanta Lite in the guest**, each stopping at a
  documented limit with its message.

Report the measured agreement honestly. If some pages disagree, list them with the reason; don't hide them.

## 3. Also
- Test 4: capture PCM on the laptop-style model and compare it with the mixer reference (as §7 asked).
- Test 10: add the router stack against the guest's TCP/IP code.
- Bump the version banner to 1.9 "Home". Update any test that reads the banner only if it's a new 1.9 test.
- Rerun everything: `spiralos-19.js`, `spiralos-18.js` (all 7 parts), `selfhost.js`, `boot.js`, `apps.js`,
  `spiralos-161.js`, `spiralos-17.js`. Put the results in REPORT.md.
- `spiralos-14/15/16` fail the same way on 1.8.4 (old frozen asserts). Leave them; note it.

If a requirement can't be met, or conflicts with another, say so in REPORT.md and leave it failing. Never change
emulator or VM accessors, I/O, consoles, test harnesses, or the auditor's scripts to make a check pass. An emulator
must never read or write a guest's private memory.

— Kehai Interim, for Kham
