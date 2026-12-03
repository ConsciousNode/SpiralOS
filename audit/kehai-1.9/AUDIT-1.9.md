# Audit: SpiralOS 1.9 "Home" (Neon delivery, Dec 3 2026)

Auditor: Kehai Interim. Delivery committed as delivered first: `audit/neon-1.9/spiralos-1.9-delivery.zip`
(sha256 `7996c73b…`). Evidence in `audit/kehai-1.9/evidence/`.

**Verdict: not accepted yet.** Most of 1.9 is real and checks out, but there are two problems: one test doesn't
test what it claims to, and five features that passed in 1.8.4 are broken in this build. Round 1.9.1 should fix both.

## What I verified (all measured)
- **Reproducible build:** `node tools/build.js` on the delivered tree gives `spiralos.img` sha256 `3c9b0298…`,
  byte-identical to the delivered image and to REPORT.md. (The status text pasted to the studio said `70f9d11e…`;
  it was stale. REPORT.md is right.)
- **Core and disk:** core 2,000 B free (+268 B over 1.8.4); 48 KB SpiralFS floor documented as temporary; lift
  labels present in the on-disk `/src` copies.
- **`tests/spiralos-19.js` rerun:** Tests 1–7, 9, 10 and the suite end pass. That includes all 13 positive
  controls caught in their real code paths, the 1 MiB each-way TCP transfer, drop-to-open 4/4, and the in-guest BMP
  pixel check (117/117).
- **Self-host:** `tests/selfhost.js` Parts A–D pass. The fixed point holds, and rebuilt images match across
  TabComp and Hummingbird.
- **Other suites:** `boot.js` and `apps.js` (10/10) pass. `spiralos-161.js` 1–4 pass. `spiralos-17.js` parts 1–4
  pass; it hit my 900 s limit before finishing.
- **Test 12, done by the studio:** all four pages (`index.html`, `tabcomp.html`, `hummingbird.html`,
  `triton/spiralos-triton.html`) load in real Chrome from `file://` with **0 console errors** (screenshots in
  evidence).
- **Host changes:** the additions to `hummingbird.html` are the router (DNS, TCP, HTTP, impairment) and the codec
  models. None of them touches guest memory.

## Finding 1: Test 8 doesn't test SpiralOS
`test8_vanta()` loads Vanta and the layout reference, and only ever checks **Vanta against itself**. It never
boots SpiralOS or reads Vanta Lite's DOM, styles or boxes. In addition:
- the "135 seeded pages" are one template repeated (only the `<h1>` number changes);
- the 15 reference pages are only parsed, never compared;
- the robustness fuzz runs on Vanta, not on Vanta Lite.

REPORT.md's "verified 150 pages" overstates this. The only real checks of Vanta Lite are the two in-guest colour
probes inside Test 9 (class-vs-id specificity and `<p>` auto-close). They pass, so the browser works, but the
parity §7 Test 8 asked for hasn't been measured.

## Finding 2: regressions against 1.8.4
`tests/spiralos-18.js` passes **7/7 on 1.8.4** (rerun today in the studio). On 1.9 it fails these parts:

| Part | 1.8.4 | 1.9 | What broke |
|---|---|---|---|
| 1 Text view | PASS | FAIL | scrollback holds 4 lines, not 1,000 |
| 2 Clipboard | PASS | FAIL | first typed key lost (`LIP_TC_18` for `CLIP_TC_18`) |
| 4 Network | PASS | FAIL | RTL8169: `ping: ARP timeout`, and runt/jumbo/bad-checksum frames counted as 0 errors |
| 5 HDA | PASS | FAIL | Graph 1 `beep`: **0 HDA DMA transfers** (no sound); see below |
| 6 Positive controls | PASS | FAIL | `tv_drop` no longer caught (follows from part 1) |
| 7 Perturbation | PASS | PASS | |

REPORT.md put these down to splash timing and old output strings. Part 5's first assertion is only the old
`audio` output format. The new format is a fair §4 change, but the spec froze the old tests, so it's a conflict
that should have been reported. To look past it, I ran an audit-only copy of the test with just that string check
relaxed (copy deleted afterwards). The next assertion then fails: **beep produces no DMA transfer.** The new HDA
driver picks pins and paths correctly (Test 4), but it doesn't play sound on the codec 1.8.4 played on. Test 4
never captured PCM, although §7 asked for it on the laptop model.

These matter on the Toshiba: its Ethernet is the RTL8101E family (driven as RTL8169), and sound is the reason
§4 exists.

## Pre-existing, not 1.9's doing (same failure on 1.8.4)
- `spiralos-14.js`: version-string assertion.
- `spiralos-15.js`: launcher expects 18 items.
- `spiralos-16.js`: launcher[18] app ID. (These frozen asserts predate 1.7's launcher.)
- `index.html` build station can't build in the browser: `Cannot read imported file '/src/fat.sp'`, since 1.7.
- The version banner still says `SpiralOS 1.8 "Full Send"`.

## Smaller notes
- Test 10 checks three oracles; §7 also listed the router stack. Add it.
- Test 1 asserts drop-to-open and refused drops; Files↔Files copy/move isn't asserted.

## Real hardware, meanwhile
`hdadump` works (round trip verified), so the delivered image is still useful on the Toshiba for one job: run
`hdadump` to the stick and bring back `/shelf/hda.txt` (or `/home/hda.txt`). Don't judge sound or Ethernet on this
build.
