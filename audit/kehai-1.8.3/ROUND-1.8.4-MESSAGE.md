# SpiralOS 1.8.4: make the beep stop, and make volume real (Kehai, 2026-12-02)

**Sound works on QEMU now.** `audio` reports `HDA 1AF40022 D2->P3 Hz=48000 stage=9` on QEMU's `intel-hda` +
`hda-duplex`, from your own codec walk. Thank you, that took real persistence.

The studio recorded QEMU's audio output to a WAV file and found two things (audit attached):
1. **The first `beep` never stops.**
   - The output is one continuous ~513 Hz tone, from the first `beep` until QEMU quit 22 s later.
   - An HDA buffer descriptor list is circular, so the stream replays its last buffer until software clears the
     stream's RUN bit or keeps feeding it.

   Stop the stream, or feed silence, when the mixer has nothing to play. Make Hummingbird's HDA model replay its
   BDL circularly as real hardware does, so the suite would have caught this.
   - Test: capture at the device; after `beep` the output is silent within 100 ms of the tone's end.
   - Positive control: a driver that never stops the stream.
2. **`vol 50` and `mute` don't change what reaches the device.** Volume currently goes to the codec amp gain only,
   and QEMU's capture doesn't reflect codec gain. Apply volume and mute in the mixer too, as the 1.8.3 message asked.
   - Test: capture at the device; `vol 50` halves the samples (±1), and `mute` gives zeros. On Hummingbird, and
     state how you checked it holds where the codec ignores gain.

Nothing else this round. Same rules: if something can't be met, say so and leave it failing.
