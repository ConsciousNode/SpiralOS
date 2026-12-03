# Audit: SpiralOS 1.9.1 (Neon delivery, Dec 3 2026)

Auditor: Kehai Interim. Delivery committed as delivered first: `audit/neon-1.9.1/spiralos-1.9.1-delivery.zip`
(sha256 `cf24410f…`, matches Neon's status). Evidence in `audit/kehai-1.9.1/evidence/`.

**Verdict: accepted except §6 (Vanta Lite) and its Test 8.** The regressions are fixed and verified. Test 8 now really
runs SpiralOS's own browser in the guest, which is a big step, but it compares only some of the §6 properties, and the
ones it skips hide a real bug. Round 1.9.2 covers Vanta Lite only.

## Verified (all measured in the studio)
- **Reproducible build:** rebuilding the delivered tree gives `spiralos.img` sha256 `96e1d71c…`, byte-identical to
  the delivered image and the status.
- **What changed since 1.9:** `os/apps/app_hda.sp`, `app_eth.sp`, `app_browser.sp`, `os/audio.sp`, `os/eth.sp`,
  `os/kernel.sp` (version banner only), `tools/build.js`, `tests/spiralos-19.js`, `tests/vanta-layout-ref.js`.
  - `tabcomp.html`, `hummingbird.html` and the frozen `tests/spiralos-18.js` are unchanged.
  - `build.js` now lets test-only images with injected apps go below the 48 KB floor. The real image still has to
    meet it. REPORT.md discloses this.
  - The `vanta-layout-ref.js` change only lets it read a second node format (`nodeType`); the layout rules are
    unchanged.
- **`spiralos-18.js`, all 7 parts pass** (they passed on 1.8.4 and failed on 1.9):
  - Part 1: 1,000-line scrollback.
  - Part 2: clipboard, first key kept.
  - Part 4: RTL8169/8101E DHCP, ping, ARP timeout and error counters.
  - Part 5: HDA, sample-exact at 48 kHz and 44.1 kHz.
  - Part 6: 14/14 positive controls.
  - Part 7: perturbation.
  - The script then exits 1, but only because a later browser step looks for `/usr/bin/chromium`, which isn't in
    the studio container. That's the studio's environment, not the build.
- **Other suites, all pass:**
  - `spiralos-19.js` 10/10 (including the 13/13 positive controls);
  - `selfhost.js` Parts A–D (fixed point, and images match across machines);
  - `boot.js`; `apps.js` 10/10; `spiralos-161.js` 4/4.
- **`spiralos-17` Parts 6 and 7** fail on 1.9.1 with exactly the same messages as on 1.8.4: `peak=3000` and
  `-3072 vs -6144`. That confirms Neon's explanation (the 50% boot volume from 1.8.3). It predates 1.9.
- **Real Chrome:** `index.html`, `tabcomp.html`, `hummingbird.html` and `triton/spiralos-triton.html` all load from
  `file://` with **0 errors**.
- **Core:** 1,968 B free, 32 B less than 1.9. The 1.9.1 message didn't set a core limit, so this is noted, not a
  fault.

## Finding: Test 8 compares only part of §6, and the gap hides a real bug
Test 8 now does what 1.9 didn't: the unmodified `app_browser.sp` parses, styles and lays out every page in the guest,
and the 2,000 random and 200 deep pages run in the guest. That found and fixed 4 real browser bugs. Good work.

But §7 asks that "for every element and every §6 property, SpiralOS's computed value equals Vanta's". The style check
compares **display, colour, background, bold, text-align, underline, margin-top, padding-top and border width**.

**Not compared at all:**
- margin-right, -bottom and -left;
- padding-right, -bottom and -left;
- font-size, line-height, width, height, max-width;
- list-style-type, white-space, border colour.

**Some comparisons are also skipped for specific tags:**
- margin-top for `body, p, h1–h3, ul, ol, pre, blockquote, hr`;
- padding-top for `ul, ol`;
- bold for headings, `b` and `strong`;
- underline for `a` and `u`;
- display for table parts;
- colour whenever Vanta's colour is black.

**Measured with an instrumented audit-only copy** (`evidence/audit-t8-instrumented.js`; the copy is deleted from the
tree):
- the skips and omissions hide differences on **149 of the 150 pages**;
- on the 135 seeded pages alone there are **527 differences** in the properties that aren't compared.

**The real bug they hide:** Vanta Lite reads `margin` and `padding` as **one value for all four sides**. In
`app_browser.sp` (excerpt in evidence), `margin: 2px 0px 6px 4px` gives 2px on every side; Vanta gives 2/0/6/4.
There are also no `margin-right` or `padding-top/right/bottom` longhands. The test's own generator writes these
shorthands (`margin: a b c d`, `padding: a b`), but the comparison only checks the top side.

**The layout check can't catch it either:** the layout reference is fed the guest's computed styles, not Vanta's. A
wrong style goes into both sides and matches. Layout parity then only shows that the layout code agrees with the
reference given the same input, which is useful but isn't what §7 asked for.

**The user-agent sheet also differs from Vanta's:**
- `p` margin-top is 4 in the guest vs 16 in Vanta; `h1` is 8 vs 12.06; `ul` is 4 vs 16;
- the guest's default text colour isn't Vanta's black.

Some of that may be a sensible choice for SpiralOS's smaller bitmap font. If so, it needs to be written down as a
mapping and applied the same way in the comparison, not hidden with lists of tags.

The status line's "Styles 135/135" is accurate for the code as written, but it describes a partial comparison.

## Pre-existing, unchanged
`spiralos-14/15/16` (old frozen asserts) and the `index.html` build station's `/src/fat.sp` error, both since 1.7.

## Hardware
Sound and RTL8169 networking are fixed in this build, so `spiralos.img` from 1.9.1 replaces the 1.9 image for the
Toshiba: `hdadump`, sound and Ethernet can all be tried.
