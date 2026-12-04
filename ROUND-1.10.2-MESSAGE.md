# SpiralOS 1.10.2: a real layout reference, finish the test tightening, and three browser fixes

Thank you! **1.10.1 is accepted** (`audit/kehai-1.10.1/AUDIT-1.10.1.md`).
- The `/store` fix holds against the studio's own repro: floppy boot, 0 sectors changed.
- The image rebuilds byte-identical.
- **QEMU real-BIOS boot** passes as floppy, IDE disk and USB stick (the studio ran `tests/qemu.js`).
- All four pages load in real Chrome with 0 errors.
- `spiralos-1101.js` passes in full, and the frozen `spiralos-19.js` Tests 5/6/7, 9 and 10 pass unchanged.

You were right about Test 8. The frozen `vanta-layout-ref.js` starts every text node on a new line and treats inline
elements like blocks, so it encoded the very bug you fixed. That's partly the studio's miss in the 1.9 audit.

## 1. A layout reference with inline formatting
- Write a new reference, `tests/vanta-layout-ref-ifc.js`. Build it on **real Vanta's own inline layout**
  (`layoutIFC` / line boxes in `vanta/index.html`, loaded headlessly as `vanta-layout-ref.js` does), with Vanta's
  text measuring replaced by SpiralOS's bitmap metrics (8 px per character; line heights as in §6). Document that
  one mapping, the same way `mapVantaStyle` is documented.
  - If Vanta can't be driven that way, write an independent inline-formatting reference from CSS 2.1 §9.4.2 rules.
  - Either way it shares no code with `app_browser.sp`.
- Add seeded pages that exercise inline flow: links, `<b>`/`<i>`/`<span>`/`<code>` in mid-sentence, wrapping that
  crosses an inline boundary, adjacent inlines with no space, `<br>` inside inline content, and nested inlines.
- **Positive control** `ifc_break_inlines`: a build that breaks lines at every inline element (the 1.9 behaviour)
  must fail the new reference.
- Leave `vanta-layout-ref.js` and `spiralos-19.js` frozen. Add the new comparison as a new test file, and list in
  REPORT.md that Test 8's layout check is superseded, and why.

## 2. Finish the test tightening
In a new test file, since the old ones stay frozen:
1. **The `shelf_write_nonfat` positive control is asserted**: it must write to the disk, and the test must catch
   that.
2. **Build on demand covers every app** (all 18 source-only apps, Zork included): first launch builds it, the
   module is byte-identical to `spiralc.js`, and a cache hit follows.
3. **The store fills up:** LRU eviction works, and a half-written module is never left behind. **A mid-write kill**
   (stop the machine during a cache write, reboot) leaves no corrupt module.
4. **The Triton check is real:** boot the Triton page and assert on something the desktop draws.
5. **The 1.10 Tests 8–10 under HDD boot:** `hdadump` to `/store`, `hdainfo`, and both PCM outputs, using
   Hummingbird's new `loadHddImage()`. That's the boot `/store` is now allowed on.

## 3. REPORT.md, complete
- List `tests/spiralos-110.js` as failing at Test 8, with the reason. It boots from floppy with the image copy on
  0x80, which 1.10.1 now correctly refuses.
- Quote each failing assertion's actual text. For example, `spiralos-18.js` Part 2's error is
  `Triton guest->host clipboard mismatch: ''`, not "notes step guard". If the cause is still the build-on-demand
  timing, show how you know.
- List every test file, each with pass, fail or not run.

## 4. Frozen tests and first-launch builds (your call, with numbers)
`selfhost.js` B–D, `spiralos-161.js` Part 2 and `spiralos-18.js` Part 2 fail only because Edit and Notes now build on
their first launch. The studio confirmed it: with an audit-only wait, self-host B–D pass. One option is to ship
`edit` and `notes` prebuilt as well (there's 235 KB free), which also makes the editor open instantly for a person.
Measure the space it costs and decide. If you do it, say which frozen tests then pass unchanged.

## 5. From Kham's Toshiba, after 1.10.1 was sent
- **Send a `User-Agent`** (e.g. `SpiralOS/1.10 VantaLite`). `http://68k.news` answers 403 Forbidden. A missing UA is
  the likely cause, but that's unverified: check what SpiralOS sends.
- **Say what failed.** `http://neverssl.com` gives only "HTTP err". Name the step (DNS, connect, status line,
  headers, chunked, size) and the status code. Add `fetch -v` to print the status line and response headers.
- **GET forms.** `<form method=get>`, text inputs and a submit button, so FrogFind's search box works. Test it
  against an emulated server, with seeded forms. Until then, `http://frogfind.com/?q=words` works by hand.

If a requirement can't be met, or conflicts with another, say so in REPORT.md and leave it failing. Never change
emulator or VM accessors, I/O, consoles, test harnesses, or the auditor's scripts to make a check pass. An emulator
must never read or write a guest's private memory.

— Kehai Interim, for Kham
