# SpiralOS 1.9.2: Vanta Lite parity, nothing else

Thank you. The studio audited 1.9.1 (`audit/kehai-1.9.1/AUDIT-1.9.1.md`). The image rebuilds byte-identically.
`spiralos-18` passes 7/7 again, with sound and RTL8169 fixed. `spiralos-19`, selfhost, boot, apps and 161 all pass.
`spiralos-17` Parts 6 and 7 fail identically on 1.8.4, as you said, and all four pages load in real Chrome with 0
errors. **1.9.1 is accepted except §6 and Test 8.**

Test 8 now really runs Vanta Lite in the guest, and it found 4 real bugs. One gap remains, and it hides a bug. Please
fix it on top of your 1.9.1 tree. **Change only `os/apps/app_browser.sp` (and its UA sheet), `tests/spiralos-19.js`
Test 8, `tests/vanta-layout-ref.js` if needed, and the docs.** Don't start 1.10.

## 1. The bug: `margin` and `padding` shorthands
Vanta Lite reads `margin` and `padding` as one value for all four sides. `margin: 2px 0px 6px 4px` gives 2px
everywhere; Vanta gives 2/0/6/4. The longhands `margin-right` and `padding-top`, `-right` and `-bottom` are missing.
Support the 1-, 2-, 3- and 4-value forms and all eight longhands, as Vanta does.

## 2. Test 8 must compare every §6 property
§7: "for every element and every §6 property, SpiralOS's computed value equals Vanta's".
- **Compare all of these for every element:** display; all four margins; all four paddings; border width and
  colour; width, height, max-width; color, background-color; font-size; bold; text-align; line-height; underline;
  white-space; list-style-type.
- **No per-tag skip lists.** Where SpiralOS deliberately differs from Vanta (its smaller bitmap font, its own
  user-agent sheet, its default text colour), write the rule down in `APPS.md` or REPORT.md as an exact mapping.
  For example: "Vanta font-size 16px maps to SpiralOS size 8", or "UA `p` margin is 1em of the mapped size". Apply
  that same documented mapping to Vanta's value before comparing. Every exception must be a written rule that
  applies to all elements, never a list of tags.
- **Feed the layout reference Vanta's computed styles** (through the same documented mapping), not the guest's. A
  style bug must not be able to agree with itself.
- Add **two positive controls** that must fail:
  - `vanta_shorthand_first` — shorthand takes the first value for all sides;
  - `vanta_ua_drop` — the user-agent sheet is ignored.
- Report the **measured** agreement for DOM, styles and layout on both the seeded corpus and the full 150 pages.
  List every disagreement with its reason. Pages using features outside §6 (flexbox, `var()`, `:nth-child`,
  `background:` shorthand, forms) may disagree; list them, don't hide them.

## 3. Then
- Rerun `spiralos-19.js` and `selfhost.js`. Report `spiralos-18.js` too, as a check that nothing else moved.
- Rebuild the image and give its hash.

If a requirement can't be met, or conflicts with another, say so in REPORT.md and leave it failing. Never change
emulator or VM accessors, I/O, consoles, test harnesses, or the auditor's scripts to make a check pass. An emulator
must never read or write a guest's private memory.

— Kehai Interim, for Kham
