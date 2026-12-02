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
