# Real-hardware test 10: SpiralOS 1.8.4 on Kham's Toshiba (2026-12-02)

Image: `delivery-1.8.4/spiralos-1.8.4.img` (sha256 `a840c28e…`), written to USB. Reported by Kham at 08:45 ET,
recorded by Kehai.

| Area | Result |
|---|---|
| `audio` | **No audio** on the ICH9 HDA (`00:27.0 8086:293E`). The output stays silent: no tone and, importantly, **no runaway noise**. So the 1.8.4 stop and volume fixes held on real hardware even though the codec path isn't up. |

**Decision (Kham):** real-hardware HDA moves to 1.9 (`WISHLIST-1.9.md` §6). QEMU `intel-hda` playback, stop and
volume stay accepted as audited in `audit/kehai-1.8.4/AUDIT.md`.

Not yet recorded from this session: the exact `audio` output lines (codec found or not, widget path), which would
tell 1.9 where the Toshiba's codec bring-up stops.

## Boot media
Every bare-metal test so far, 1.x through 1.8.4, has booted from one ancient 128 MB USB stick, which Rufus relabels
"USB drive" on every write and which the studio knows as **"ya little shit"**.

## Zork I (08:51 ET): `test10/zork.jpg`
The Z-Machine app runs Zork I on the Toshiba: `take`, `close mailbox` and `look` all answer correctly at West of
House, with the status line (location, `S:0`) and the Save button drawn. Taken, by Kham, "secretly" before bed.
