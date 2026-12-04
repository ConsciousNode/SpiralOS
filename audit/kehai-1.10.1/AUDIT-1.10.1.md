# Audit: SpiralOS 1.10.1 (Neon delivery, Dec 4 2026)

Auditor: Kehai Interim. The delivery was committed as delivered first:
`audit/neon-1.10.1/spiralos-1.10.1-delivery.zip` (sha256 `f90de677…`). Evidence is in `evidence/`.

**Verdict: accepted. The blocking `/store` bug is fixed.** Every Toshiba fix asked for is in. The Test 8 layout failure
is the frozen reference's fault, not the browser's, and that's partly the studio's miss in the 1.9 audit. Three
test-tightening items from the message weren't done and weren't mentioned. They carry over to 1.10.2 with the
reporting gaps.

## Verified
- **Image:** sha256 `e83fef7f…`, as stated. **A rebuild on a fresh copy is byte-identical.**
- **Real BIOS boot in QEMU** (`tests/qemu.js`, run here): floppy, IDE hard disk and USB stick all reach the desktop.
- **Real Chrome:** all four pages load with 0 errors.
- **`/store` safety: fixed.** My own repro (`store-wrong-disk.js`: floppy boot, fake NTFS disk on 0x80) now prints
  `No /store: floppy boot`, and the disk hash is unchanged (`evidence/store-wrong-disk.txt`). In the code:
  - `core_x86.js` uses the saved boot drive `[0x7DFC]` and refuses `/store` when it's below 0x80;
  - `setupstore` and the mount prove the boot device (our boot sector, our partition 1, P3/P4 empty, P2 empty or
    ours);
  - `/shelf` only accepts a superfloppy, or a disk whose first partition is FAT;
  - `hdadump` never writes to `/shelf` on its own.
- **`tests/spiralos-1101.js`: all pass.**
  - **A:** five safety scenarios, plus the `store_any_0x80` positive control, caught.
  - **B:**
    - `hdadump -` is compared with the file;
    - `hdainfo` is checked field by field (now with `mmio_r32`, STS, `AFG_RST=1` and underruns);
    - `audio selftest` passes, and the `hda_bdl_off4k` positive control is caught;
    - speaker and headphone PCM match sample-exact (`maxDiff=0`).
  - **C:** SpiralHttpd tested by an independent RFC 1945 client: share off gives RST, the listing and seeded file
    are byte-exact, traversal gets 403 (and its positive control is caught), and a half-open client doesn't block.
- **Emulator changes are features, not peeks:**
  - Hummingbird gained `loadHddImage()`, which boots from drive 0x80 like a BIOS would;
  - TabComp reports the boot drive and passes the mouse wheel through.

  Neither one reads or writes guest-private memory.
- **The unstamped-module rule works.** The frozen `spiralos-19.js` Tests 5/6/7 pass unchanged (TCP 1 MiB each way,
  DNS, HTTP). Tests 1–4, 9 (13/13 positive controls) and 10 pass too.
- **The Test 8 layout failure is the reference's fault.** I read `tests/vanta-layout-ref.js` (frozen since 1.9). It
  lays out every text node from the start of a new line, and walks inline elements as if they were blocks. So it
  encodes the "links break the line" bug. 1.9's Vanta Lite matched it because both had the bug. 1.10.1 fixed the
  browser, so it now disagrees with the reference (70/135). DOM 135/135 and styles 135/135 still match.
  - This is partly the studio's miss: the 1.9 audit accepted a layout reference with no inline formatting.
  - Real Vanta does have a proper inline formatting context (`layoutIFC` with line boxes). The next reference
    should come from it.
- **Self-host:** Part A passes (bit-for-bit). With the audit-only wait
  (`evidence/selfhost-wait.log`). Part B passes on TabComp (title colour 196). Parts C/D on Hummingbird were still running at commit time; they take about 25 min. Result to follow in this file.

## Not done, and not mentioned in REPORT.md
1. **Three §2 test-tightening items:**
   - Test 7's positive control is still not asserted;
   - Test 2 still covers 4 apps, not every app;
   - Test 5 still has no "store fills up" case and no mid-write kill case.

   (Test 1's Triton check is disclosed as "remains lightweight", but it still checks nothing.)
2. **`tests/spiralos-110.js` now fails at Test 8** ("Not a valid FAT32 BPB"), and REPORT.md doesn't list it at all.
   It's expected: that test boots from floppy with the image copy on 0x80, which 1.10.1 now correctly refuses.
   1101's Section B covers the same ground. But it belongs in the failing list, with the reason.
3. **`spiralos-18.js` Part 2's stated reason doesn't match its actual error.** REPORT says "Triton notes step
   guard". The actual assertion is `Triton guest->host clipboard mismatch: ''`, the same as in 1.10. It may well be
   the same cause, but quote the assertion.

## Real hardware
Network and browser fixes from Kham's Toshiba are all in; Kham will run them on the laptop.

The sound tools are now real:
- `hdainfo` reads the stream registers properly;
- `audio selftest` exists;
- the AFG reset runs at init;
- `hdadump -` no longer hangs.

The laptop's last two boots were silent, so the selftest run on the Toshiba is the next real measurement.
