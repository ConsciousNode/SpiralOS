# Checkpoint 1 — quick check (Kehai, 2026-12-04 01:05). Not an audit; the full audit waits for the delivery.
- Image SHA-256 matches the status: `b26a5f11…26e`. Committed as delivered.
- MBR partition 1 bytes: `80 000101 01 124f00 00000000 400b0000`, sig `55aa`: active, type 0x01, LBA 0,
  2880 sectors, as stated. Note for the full audit: partition 1 starts at LBA 0, so it contains the MBR itself
  (superfloppy-with-MBR). Check it still boots as a floppy *and* as USB-HDD, and that Windows doesn't offer
  to "format" it.
- Reran `tests/boot.js` (PASS, both machines) and `tests/apps.js` (PASS).
- The hdadump root cause it names (`hal_disk2_info(0) > 0` with no FAT check) matches our reading of 1.9's
  `app_hda.sp`.
- Remaining-work list matches SPEC-1.10 (§4 HDA, browser storeDisk, Tests 1–11, docs). The 161 Part 2
  failure is open and disclosed.
