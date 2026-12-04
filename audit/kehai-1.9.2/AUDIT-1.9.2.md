# Audit: SpiralOS 1.9.2 (Neon delivery, Dec 3 2026)

Auditor: Kehai Interim. The delivery was committed as delivered first: `audit/neon-1.9.2/spiralos-1.9.2-delivery.zip`
(sha256 `188515d5…`). Evidence is in `evidence/`.

**Verdict: accepted. SpiralOS 1.9 "Home" is done.** The 1.9.2 tree is merged into the repo.

## Verified
- **Reproducible build:** rebuilding the delivered tree gives sha256 `00c2d9c2…`, byte-identical to the delivered
  image and REPORT.md.
- **Scope held:** only `os/apps/app_browser.sp`, `tests/spiralos-19.js`, `APPS.md`, `REPORT.md` and screenshots
  changed against 1.9.1. The kernel, the other apps, the emulators, the build scripts and the frozen tests are all
  untouched, as the round message asked. The core still has 1,968 B free.
- **The shorthand bug is fixed:** `apply_box4()` handles the 1-, 2-, 3- and 4-value forms, and all eight longhands
  exist.
- **Test 8 now compares all 23 §6 properties for every element, with no per-tag skips.** Vanta's values go through
  one mapping function that applies to every element and is documented in APPS.md §5.5. The layout reference is now
  fed Vanta's mapped styles.
- **Studio control: an audit-only mutation was caught.** In a copy of the tree, I made 4-value shorthands copy the
  bottom value into `margin-left`. Test 8 failed: seeded styles 100/135 and layout 100/135, with the first diff
  `Seed_0_m0: <p> margin-left g=10 v=6`. The comparison is live. (The copy was deleted.)
- **Suites rerun in the studio:**
  - `spiralos-19.js`: 10/10. Test 8: seeded DOM, styles and layout 135/135 each; the full 150-page corpus scores
    149, 142 and 147. Both new controls are caught.
  - `selfhost.js`: Parts A–D pass.
  - `spiralos-18.js`: 7/7. The script's final exit 1 is the studio's missing `/usr/bin/chromium`, as in 1.9.1.
- **Real Chrome:** all four pages load with 0 errors.

## Carried forward (not blocking)
- **Unitless `line-height` is a §6 bug, not an out-of-§6 feature.** Reference page 11 fails because `line-height: 1.5`
  isn't multiplied by the font size. REPORT.md lists it honestly, but files it with the features outside §6. The
  seeded corpus never uses unitless `line-height`, so 135/135 doesn't exercise it. Fix it in the next round and add
  seeded pages that use it.
- **Real-hardware items from Kham's Toshiba** (`audit/realhw/2026-12-03_toshiba-1.9.1.md`):
  - the internal speaker is silent while the headphone jack plays;
  - `/shelf` is the internal SATA disk;
  - `hdadump` has no way to get the dump off the machine without a disk.
