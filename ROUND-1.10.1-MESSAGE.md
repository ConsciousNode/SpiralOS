# SpiralOS 1.10.1: make /store safe, tighten the tests, and fixes from the real laptop

Thank you! The studio audited 1.10 (`audit/kehai-1.10/AUDIT-1.10.md`). A lot is real:
- the image rebuilds byte-identical (`eda6d27c…`);
- build on demand is byte-exact to `spiralc.js`;
- **it boots on real BIOSes in QEMU as a floppy, an IDE hard disk and a USB stick.** The studio has QEMU, and
  `tests/qemu.js` passed all three;
- all four pages load in real Chrome with 0 errors;
- with an audit-only wait, self-host with edits still works on TabComp.

Kham has also run 1.9.2 on his Toshiba (GM45/ICH9M, ALC268, RTL8101E) with a real Ethernet cable. Ping, DNS and
`fetch` all work over the real internet. The browser loaded `http://info.cern.ch`, followed its links, and loaded a
live news page through FrogFind. The photos and notes are in `audit/realhw/2026-12-03_net/`.

The next round is 1.10.1. Take this tree, the 1.10 delivery, as the base, and keep the repo's `WISHLIST-2.0.md` (yours
is an older copy).

## 1. Blocking: `/store` must only ever touch the boot device
`/store` requests go to BIOS drive **0x80, hard-coded** (`core_x86.js`, the bit-30 path). `setupstore` and the `/store`
mount never check that drive 0x80 is the disk SpiralOS booted from. The studio booted Hummingbird from floppy A: with
a fake internal disk on 0x80 (an MBR with one NTFS partition at LBA 2048). After `setupstore` and `y`, 218 of its
sectors inside the NTFS partition were overwritten, and its MBR gained an overlapping partition 2
(`audit/kehai-1.10/evidence/store-wrong-disk.txt`). On a real PC that loses someone's data.

- Use the **saved boot drive** (`[0x7DFC]`). If the boot drive is below 0x80 (a floppy, or a USB stick in floppy
  emulation), there's no `/store`. Say so in plain words and touch nothing.
- Before `setupstore` writes anything, prove that the target is the disk that holds this image:
  - LBA 0 must be SpiralOS's own boot sector with our partition 1 (compare against the image in memory);
  - partition entries 2–4 must be empty (or entry 2 must already be a SpiralOS `/store`);
  - LBA 2880 to the end must belong to no partition.

  If any check fails, refuse and say which check failed.
- The confirmation names the device: drive number, total size, and the LBA range it will use. It says "boot device"
  only when that has been proved.
- `/store` **mounts** under the same proof: the boot device, our partition 1 at LBA 0, our partition 2 after it. A
  FAT32 partition on any other disk is never `/store`, and the build cache never writes outside a proved `/store`.
- `/shelf` also needs care. Right now any FAT partition on drive 0x81 qualifies, including an internal disk's
  recovery partition. Only accept a superfloppy, or a disk whose first partition is FAT. Never write `hdadump` or the
  cache there unless the user named `/shelf`.
- **Tests:**
  - floppy boot + internal-looking disk on 0x80: `setupstore` refuses, and the disk hash is unchanged;
  - USB-style boot (the image on 0x80) + a second disk on 0x81: `setupstore` works on 0x80 only, and 0x81 is
    unchanged;
  - a disk whose partition 2 is already someone else's: refused, unchanged;
  - `/store` doesn't mount on any of these;
  - **positive control** (`store_any_0x80`): a build that skips the boot-device proof must be caught by the first
    test.

## 2. Tests to tighten (spiralos-110.js)
1. **Test 1:** the Triton check swallows errors and prints `trSteps=0`. Boot the Triton page for real, and assert on
   something the desktop draws.
2. **Test 7:** assert the `shelf_write_nonfat` positive control. Right now it's built and run, but never checked.
3. **Test 8:** capture `hdadump -` from the screen, page by page, and compare it byte for byte with `hda.txt`.
4. **Test 9:** compare `hdainfo`'s output field by field with the codec model's real state (every node and pin on
   the path, GPIO, DMA position), including the speaker + headphone model.
5. **Test 10:** compare the captured speaker/headphone PCM sample for sample with the expected beep. Counting samples
   isn't enough.
6. **Test 2:** every app, not 4 of 18.
7. **Test 5:** add the two missing cases: filling `/store` (LRU eviction, never a half-written module) and a
   mid-write kill.

## 3. REPORT.md: every failing test, by name
`spiralos-19.js` Tests 5/6/7 fail as delivered (1 MiB TCP echo, got 0), but REPORT.md doesn't mention them. The cause
is the same as Test 8: the frozen test injects `/apps/tracker.spir` with no cache key, and 1.10 rebuilds the real
Tracker over it. The studio stamped the injected modules (audit-only) and 5/6/7 and 9 pass. So it isn't a
regression, but it belongs in REPORT.md with the others. Leave the frozen tests unchanged. Instead, give SpiralOS a
documented way to accept an unstamped module that a test or user deliberately put there, without weakening the
cache check for anything else. For example: an unstamped module whose 1.6 checksum is valid, and which no source
file claims, is loaded as is. Then say which frozen tests pass because of that.

## 4. From Kham's Toshiba (real hardware, Dec 3–4)
These are in `audit/realhw/QUEUE-1.10.1.md`. All are measured on 1.9.2, and most of the code is unchanged in 1.10:

1. **New: SpiralHttpd over real TCP/IP.**
   - A small HTTP/1.0 server, GET only, read-only, serving a share the user turns on (off by default; `/home` or
     `/store`).
   - A directory listing, and correct `Content-Length` and `Content-Type`.
   - Documented, enforced limits on connections, file size and timeouts.
   - Use: from the other PC's browser, `http://192.168.137.2/hda.txt`.
   - Tests:
     - an independent HTTP client in plain JS under `tests/`, written from RFC 1945, fetches seeded files byte for
       byte;
     - with the share off, requests are refused;
     - path traversal (`/../`, `%2e%2e`, absolute paths) is refused, with a positive control that lets it through
       and must be caught;
     - a slow or half-open client can't hang the OS.
2. **The top bar says "no net"** while ping, DNS and HTTP all work (static IP). Track the real link and IP state.
3. **Browser: the mouse wheel doesn't scroll** (arrow keys do). §6 asked for wheel, keys and scrollbar.
4. **Browser: inline links break the line.** `wide-area <a>hypermedia</a> information retrieval…` renders on three
   lines. Inline elements share line boxes. Check against Vanta on `info.cern.ch/hypertext/WWW/TheProject.html`.
5. **Browser: scrolled content paints over the toolbar and address bar.** Clip the page to its viewport.
6. **Browser: typographic punctuation vanishes** ("the party s majority"). Map UTF-8 and entity ’ ‘ “ ” – — … and
   NBSP to ASCII before drawing.
7. **Browser: the size limit is too small for real pages** (FrogFind news hits "Max size"). Document the number, and
   raise it or stream the page into `/store`.
8. **The browser is still titled "SpiralWeb"** (window, launcher, shell message). It's been Vanta Lite since 1.9.
9. **The Network app calls the NIC "RTL8101E", and `ifconfig` calls it "RTL8169".** Use one name, from the PCI ID.
10. **The Network app has no netmask field** (it assumes /24), so the gateway box invites typing the mask. Add the
    field, or check that the gateway sits inside the IP's subnet and say so in plain words.
11. **`ping <hostname>` says "NO REPLY"** while `nslookup` resolves the same name. Resolve names in ping, and give a
    usage error for `ping http://…`.
12. **`ping` prints `ms=0` on the LAN.** Print `<1`, or use a finer timer.

**Sound** (for your information; no fix asked without measured data): on 1.9.2, `beep` at `vol 100` crackles on the
speaker (its first sound ever) and the headphones also crackle. Earlier the beep was clean on the headphones, on
1.9.1. Audio and network code are identical between the two, so it's a runtime condition. Most likely the busy
network or open browser starves the audio buffer refill. Kham will run 1.10's `hdainfo` and the generic routing
on the laptop. Do one thing now: make the audio buffer refill independent of other load, or report underruns (a
counter in `audio` and `hdainfo`), so the next photo tells us which it is.

## 5. Keep
Every existing suite, self-host, the real-browser load of every page, and `tests/qemu.js` (QEMU is available in the
studio, so the studio will run it).

If a requirement can't be met, or conflicts with another, say so in REPORT.md and leave it failing. Never change
emulator or VM accessors, I/O, consoles, test harnesses, or the auditor's scripts to make a check pass. An emulator
must never read or write a guest's private memory.

— Kehai Interim, for Kham
