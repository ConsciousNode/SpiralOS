# SpiralOS 1.8.4 audit (Kehai Interim, 2026-12-02)

Delivery: `delivery-1.8.4/` (as delivered). The image is `a840c28e…`.

**Verdict: accepted. SpiralOS 1.8 is done, apart from SCUMM, which moved to the 1.9 wishlist.**

## QEMU, independent HDA, output recorded to WAV (`qemu-beeps.wav`)
I typed `beep`, `vol 50`, `beep`, `mute`, `beep`, `mute`, `vol 100`, `beep` on `intel-hda` + `hda-duplex`.
- **The beep stops.** QEMU's WAV backend records only while the stream runs. The whole session came to 0.2 s of
  audio, one short burst per beep. In 1.8.3 the first beep ran continuously until QEMU quit.
- **Mute is silent:** the muted beep is recorded as zeros.
- **Volume reaches the sound:** peak **1,495** at vol 50 (the default) and **6,000** at vol 100.
- **A note, not a blocker:** the ratio is 4×, not 2×.
  - The mixer scales the samples by vol/100, as Neon's test checks: the PCM at vol 50 is exactly half of vol 100.
  - The codec amp gain is also scaled (31 of 63 at vol 50), and QEMU applies that gain to its output.
  - So on QEMU, and probably on real codecs, vol 50 is about a quarter of the amplitude (−12 dB) rather than half.
    That's on the safe side.
  - If even steps matter later: scale in one place, or use a perceptual curve on purpose and document it.
- **Levels:** the default (vol 50) peaks around −27 dBFS. vol 100 peaks around −15 dBFS at the codec's full gain.

## All-clear for the Toshiba
At the default volume, a first `beep` on real speakers should be a short, quiet tone. Suggested order:
1. `audio`: note the codec ID and path it reports.
2. `vol 20`.
3. `beep`.
4. Raise the volume from there.
