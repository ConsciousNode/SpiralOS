# SpiralOS 1.8.3 audit (Kehai Interim, 2026-12-02)

Delivery: `delivery-1.8.3/` (as delivered). The image is `72418100…`.

## 1. HDA works on QEMU 🎉
On `intel-hda` + `hda-duplex`, `audio` reports **`HDA 1AF40022 D2->P3 Hz=48000 stage=9`** (`qemu-audio-stage9.png`).
The RIRBCTL fix was right. Our driver walked QEMU's codec on its own: DAC 2 → pin 3, at 48 kHz. QEMU's audio went
to a WAV file, not speakers.

## 2. But the sound never stops, and volume and mute don't reach it
I typed `beep`, `vol 50`, `beep`, `mute`, `beep`, and QEMU recorded the output (`qemu-wav-summary.txt`).
- **The first beep never ends.** From the first `beep` until QEMU quit 22 s later, the output is one continuous
  ~513 Hz square wave. The stream keeps replaying its buffer.
  - An HDA BDL is circular: the stream runs until software clears the stream's RUN bit, or keeps feeding it.
  - Nothing stops it or feeds silence once a sound ends. On the Toshiba this would be an endless beep.
- **The level never changes.** It stays at peak 1495 (about −27 dBFS) through `vol 50` and `mute`
  (`qemu-vol-mute.png` shows `vol=50 mute=1` accepted).
  - The volume goes to the codec's amp gain (`audio.sp` → the HDA module), not into the samples. QEMU's WAV backend
    doesn't apply codec gain, and the first buffer is replayed as it was anyway.
  - The spec asked for volume in the mixer **and** in the amp, so it holds where the codec ignores gain.
- The default level is modest, which is good. But an unstoppable tone is exactly what the safe-volume item was
  meant to prevent.

## 3. SCUMM inventory: done honestly ✓
REPORT.md now has the full v5 opcode table: 29 distinct base opcodes (41 encodings) implemented or partial out of
100+. It states plainly that retail games will stop at their first unimplemented opcode, with the missing
subsystems listed. That's the plan for the SCUMM rounds (1.9 wishlist §5).

## 4. For 1.8.4
1. Stop the stream, or feed silence, when the mixer has nothing to play. Clear SD RUN after the last buffer, or keep
   the ring fed with zeros. Make Hummingbird's HDA model replay its BDL circularly, as real hardware and QEMU do, so
   the suite catches this.
   - Test: capture at the device after a `beep`; the output is silent within 100 ms of the tone's end.
2. Apply volume and mute in the mixer as well as the amp.
   - Test: capture at the device; `vol 50` halves the samples (±1), and `mute` gives zeros. In QEMU too, where the
     codec gain isn't applied to the captured PCM.
