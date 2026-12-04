# SpiralOS 2.0 wishlist

Started 2026-12-02 by Kham, to follow 1.9.

## 1. Speedster, native
- Port Speedster (the studio's clean-room Flash-style animation studio, accepted at round 2.2) to run natively on
  SpiralOS as an app: drawing, the timeline, tweens and playback.
- Speedster today is one HTML file of JavaScript. A native port means rewriting it in SpiralC, or giving SpiralOS a
  way to run it. Decide which when the round opens.

## 2. A Speedster player inside Vanta
- Once Vanta is SpiralOS's native browser (1.9 wishlist §2), give it a **built-in Speedster player**, so a page can
  embed a Speedster animation and it plays inline, the way browsers once played Flash.
- It plays Speedster's own document format. There's no third-party plug-in code, and no Flash `.swf` support unless
  that's specced separately and clean-room.

## 3. A spreadsheet
Added 2026-12-03 by Kham. SpiralOS has a calendar (Clock & Calendar) but no spreadsheet. TritOS has one: "Sheet",
app 9 of the Triton desktop 1.1, with a 10×30 grid, formulas, `SUM`/`MIN`/`MAX`, and `#DIV/0!` and `#CYCLE!` errors.
- A native SpiralOS spreadsheet app, written in SpiralC and loaded as a SAPP. Built on demand like every app after
  1.10.
- At least TritOS Sheet's features: a cell grid, formulas with cell references, `SUM`/`MIN`/`MAX`, cycle and
  divide-by-zero errors, and saving.
- Files open from `/store` and `/shelf`. Plain CSV in and out would let other computers read them too.
- Consider lifting TritOS Sheet's formula evaluator (labelled, per the inline rule) rather than writing a second one.
  Its 100-sheet test can come along as a differential check.
