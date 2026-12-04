# SpiralOS 1.10 "Capsule Corp": a 1.44 MB image that unpacks into the whole stick

ConsciousNode SoftWorks. Xinu rules: from-scratch, zero dependencies, offline, MIT from the bottom up. Inline
everything, and label every inline. Spec by Kehai Interim, from Kham's design (Dec 3 2026).
Attached: the accepted 1.9.2 tree (`spiralos.img` sha256 `00c2d9c2…`), including `audit/realhw/`, the notes and
photos from Kham's Toshiba.

## The idea
The image stays a 1.44 MB floppy that boots on every machine. Like a Capsule Corp capsule, it carries the design and
not the bulk:
- **Apps ship as source, not prebuilt.** SpiralC builds each one the first time it's opened, and keeps the result.
- **The rest of the boot medium becomes storage.** On a USB stick or a hard disk, everything past the image is a
  data partition SpiralOS can use: the build cache, saves, downloads, wallpapers, the user's files.

Measured in the studio before this spec (1.8.4 build): every app is on the disk twice, as `/src/app_*.sp` and as a
prebuilt `/apps/*.spir`. The 21 prebuilt modules total about 237 KB. 1.10 removes most of that duplication.

## 1. Build on demand
- **A small prebuilt bootstrap set** stays on the image: whatever is needed to boot, use the shell and Files, show
  build progress, and build everything else. Name the set and justify each member in `APPS.md`.
- **Every other app ships only as source.** The first launch builds it, with a progress window and a cancel button;
  later launches load the cached module.
- **The cache can never serve a stale module.** Each cached module is keyed by a hash of its source, the compiler's
  own hash and the app ABI version, recorded in the module. Any mismatch rebuilds. The 1.6 checksum check still runs
  on every load.
- **Where the cache lives:** the storage partition (§2) when there is one, otherwise SpiralFS, otherwise RAM for that
  session only. Say what happens when it's full (evict least-recently-used, never a half-written module).
- **`build all`** in the shell prebuilds everything; **`build clean`** empties the cache.
- **Self-host still holds:** modules built on demand are byte-identical to `compiler/spiralc.js` output, and the
  three-stage fixed point holds on TabComp and Hummingbird.
- **Measure, don't claim:** first-launch build time for every app on TabComp, Hummingbird, Triton and QEMU, in
  REPORT.md. Zork (about 59 KB of source) is the one to watch.

## 2. The storage partition
- **The image's first sector carries a partition table** (classic MBR layout) alongside the loader, with the image
  as the first, active partition. Check first that the loader leaves room for the table; if it doesn't, say so and
  propose the fix. **Booting must still work as a floppy, as a hard disk and as a USB stick**, as since 1.1.
- **A "Set up storage" tool** finds the unused space after the image on the same device, and on request (with a
  plain confirmation that names the device and size) creates a second partition and formats it **FAT32**, so other
  computers can read and write it too. It never touches anything outside that unused space, and does nothing
  without the confirmation.
- **SpiralOS mounts it** (e.g. `/store`) with read and write, subdirectories and long file names, using the existing
  FAT code from 1.7 grown to FAT32. Files, Edit, Viewer, the browser's downloads and the build cache all use it.
- **Limits** are FAT32's (state them) and the 4 MB VM window's (big files are streamed, never loaded whole).
- **The browser machines** (TabComp, Hummingbird, Triton pages) get a virtual storage disk that persists like their
  current disks, so everything behaves the same there.

## 3. Tests (the 1.9 rules apply: positive controls, independence, no harness edits)
1. The image is exactly 1,474,560 bytes and boots as floppy, hard disk and USB stick in QEMU and on all three pages.
2. Every app builds on first launch and its module is byte-identical to `spiralc.js` output; a second launch builds
   nothing. Positive control: a cache key that ignores the compiler hash must be caught by a test that changes the
   compiler.
3. Changing one byte of an app's source rebuilds that app and no other.
4. Storage setup on a seeded test device: the partition table is checked by an independent JS MBR/FAT32 reader written
   under `tests/`, files written by SpiralOS read back byte for byte there and vice versa, and every byte outside the
   new partition is unchanged (hash before and after). Positive control: a setup that writes one sector past the end
   must be caught.
5. Filling the store, power loss mid-build (kill the machine mid-write), and a corrupt cached module all end in a
   clean rebuild or a clear error, never a crash or a wrong module running.
6. All existing suites, self-host, and a real-browser load of every page.

## 4. Carried over from 1.9 and from the real laptop
Kham ran 1.9.1 on his Toshiba (GM45/ICH9M, Realtek ALC268 codec, RTL8101E). Photos and notes are in
`audit/realhw/2026-12-03_toshiba-1.9.1.md`. What happened there:
- **Sound:** `audio` reports `HDA 10EC0268 D2->P20 Hz=48000 stage=9`, path `2->15->20`, EAPD=1. `beep` plays
  through the **headphone jack**. The **internal speaker is silent.** Left-only/mono through the headphones is
  possible but unconfirmed (the cord may be faulty).
- **`/shelf`:** `ls /shelf` gives `FAT read error`. On x86, `/shelf` is BIOS drive 0x81, and on this laptop that's the
  internal SATA disk. A second USB stick isn't reachable at all.
- **`hdadump`:** `hdadump write err`, so the dump can't be brought back.

Do these in 1.10:
1. **`/shelf` only accepts a drive that really is FAT.** Otherwise it says `No disk in /shelf (drive 0x81: not FAT)`.
   Never write to a drive that isn't FAT. `/store` (§2) is where real storage lives from now on.
2. **Getting `hdadump` out:**
   - it writes to `/store` when there is one;
   - `hdadump -` prints the dump to the screen a page at a time (any key for the next page), so it can be
     photographed with no disk at all;
   - find out why writing to `/home` failed on real hardware and fix it. Write the cause in REPORT.md, measured on
     QEMU booted as a USB/hard disk, not guessed.
3. **`hdainfo`, a readback command.** It reads back from the codec what the driver set, rather than printing what it
   meant to set:
   - for every node on the chosen path: amp gain and mute, both channels;
   - for every pin: pin widget control, the pin's default configuration (location, device and connection decoded),
     EAPD, and jack-sense state;
   - the codec's GPIO data, direction and mask;
   - the stream's DMA position.
   Test it against the codec models in the emulators.
4. **Generic output routing:** drive every output pin whose default configuration says it's connected (speaker *and*
   headphone), with EAPD on each one that has it. Mute the speaker only when jack sense says headphones are in,
   which is how other generic HDA drivers behave.
   - **Don't invent laptop-specific fixes** (a GPIO bit, a magic verb). If the real dump later shows one is needed,
     it comes in its own round, from measured data.
   - The hardware checklist gets a step for Kham: run `hdainfo`, try speaker and headphones, photograph both.
5. **Vanta Lite: unitless `line-height`** (e.g. `1.5`) must multiply the element's font size, as Vanta does. This is a
   §6 property, so reference page 11's disagreement is a §6 bug. Add seeded pages that use unitless `line-height`.

## 5. Tests for §4
7. `/shelf` on a non-FAT second disk gives the new message and writes nothing (hash the disk before and after).
   Positive control: a build that writes anyway must be caught.
8. `hdadump -` output, captured from the screen, matches the file version byte for byte. `hdadump` to `/store` reads
   back in the independent FAT32 reader.
9. `hdainfo` matches the emulator codec models' real state, including a model whose pins say "speaker + headphone".
   Positive control: an `hdainfo` that prints the driver's intended values instead of reading them back must be
   caught (make the model refuse one verb, so the two differ).
10. Routing: on the laptop-style model, with no headphones, the speaker pin plays (PCM captured, compared sample for
    sample). Headphones in: the headphone pin plays and the speaker is muted.
11. Seeded Vanta pages with unitless `line-height` agree with Vanta (styles and layout).

## Not this round
AOT translation to x86 (its own round, next), Wi-Fi, TLS, SCUMM.

If a requirement can't be met, or conflicts with another, say so in REPORT.md and leave it failing. Never change
emulator or VM accessors, I/O, consoles, test harnesses, or the auditor's scripts to make a check pass. An emulator
must never read or write a guest's private memory.
