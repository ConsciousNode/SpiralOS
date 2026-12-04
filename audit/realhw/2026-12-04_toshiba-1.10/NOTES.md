# Toshiba, SpiralOS 1.10 "Capsule Corp", Dec 4 2026 (04:15), Kham's photos and report

## hdainfo (01, 02)
```
HDA VID=10EC0268 SD0CTL=FFFFFFFF SD0LPIB=FFFFFFFF
GPIO CNT=40000004 DATA=0 MASK=0 DIR=0
NODE 2  OL=20 OR=20 IL=0 IR=0
NODE 15 OL=0  OR=0  IL=0 IR=0
NODE 20 OL=0  OR=0  IL=0 IR=0
PIN 20 CTL=C0 EAPD=2 JS=0 DEF=99130110 DEV=1   (fixed/internal, Speaker)
PIN 21 CTL=C0 EAPD=2 JS=0 DEF=0221101F DEV=2   (jack, front, HP Out, 1/8", black)
PIN 24 CTL=21 EAPD=0 JS=0 DEF=02A11830 DEV=10  (jack, front, Mic In, pink)
```
- **SD0CTL/SD0LPIB = FFFFFFFF is an hdainfo bug, not a hardware reading.** `hda_print_info()` reads them with
  `sys(33, 5, …)`, which is **`outl`** (an I/O-port *write*), not `sys(33, 8, …)` (`mmio_r32`). The kernel refused it
  because the address isn't a claimed I/O BAR, and it returned -1. So we still can't see whether DMA advances.
- Default configs decode cleanly: internal speaker on 0x14, front HP jack on 0x15, front mic on 0x18. Both outputs
  have pin ctl 0xC0 (out + HP amp) and EAPD on, so the generic routing drives both as specified.
- The AFG has 4 GPIOs, all data/mask/dir 0. Recorded, but no GPIO fix this round (spec rule: only from measured
  need).
- JS=0 on both: the headphones were presumably out when this was taken.

## Sound
- Kham: **"sound splits properly"**: speaker with no headphones, headphones when plugged in. **Generic routing and
  jack sense work on real hardware.** That's the first time the internal speaker has really played.
- **The beep is a noise burst ("like an 8-bit snare"), not a tone**, on both outputs. 1.9.1: a clean beep on the
  headphones (Dec 3 19:06). 1.9.2: a crackle at vol 100 after heavy network use. 1.10: noise. The DMA/stream
  programming code is the same; what changed is where buffers land, what else runs, and (in 1.10) the build-on-demand
  heap layout. Candidates:
  1. DMA reads memory other than what the mixer writes (`vm_to_phys` of the PCM buffer, or the buffer spanning
     non-contiguous physical memory);
  2. buffer underruns (the refill starved);
  3. a format mismatch.

  Needs measurement: LPIB progression, SDnSTS (FIFOE/DESE), and a readback of the PCM through its physical
  address.
- Decisive test for Kham, cheap: boot **1.9.1** again, beep at once (no network, no browser). Clean → it's
  1.9.2+/1.10 state or layout. Noise → something about the laptop's state.

## hdadump -
- **Locks up** the system (Kham, 04:15). The pager waits with `while(1){hal_yield(); sys(3)…}` for a key the shell or
  window manager never hands it, so it never leaves. 1.10's Test 8b pressed space five times and asserted nothing,
  so it couldn't have caught this (as flagged in AUDIT-1.10.md).

## Cross-check (Kham, 04:27)
- **1.9.1 now: noise too.** At 19:06 yesterday the same image gave a clean beep on the headphones.
- Then 1.9.2: no noise. Then 1.10 again: no noise at all, headphones or speaker. (Asked Kham whether that means
  silence or a clean tone.)
- The same image (1.9.1) gives a different result on the same laptop at a different time, so **the change is in the
  laptop's state, not SpiralOS's code.** Kham suspects the Toshiba. Likely: codec/amp state surviving many warm
  reboots tonight (HDA codecs sit on standby power; SpiralOS does a controller CRST and powers the AFG to D0, but
  never sends a function-group reset `0x7FF`), or a marginal speaker/jack connection.
- Next measurement: a full cold start (shut down, unplug the charger, battery out ~30 s), then 1.10 `beep` with
  headphones out and in. The 1.10.1 selftest and the fixed `hdainfo` (LPIB/SDnSTS) still stand. They're what will
  show it next time instead of ears.
- Kham (04:29): "no noise" on the last two boots means **silent** on both outputs, not a clean tone.
- Kham had already sent the 1.10.1 message to Neon before the sound findings were added, so they go as
  `ROUND-1.10.1-ADDENDUM.md`.

## Browser, more sites (04:54) (03–06)
- `http://www.textfiles.com/`: **loads** (the mirror list renders as links).
- `http://68k.news`: **403 Forbidden** from the server. The page rendered fine; the server refused us. Likely
  cause (unverified): no `User-Agent` header, which many sites refuse. Check what SpiralOS sends.
- `http://neverssl.com`: **"HTTP err"**, status "Err". Not specific enough to diagnose. The browser should say which
  step failed (DNS / connect / status line / headers / chunked / size) and what status code came back.
- `http://frogfind.com` (root): shows "Please wait while your request is being…" inside a large bordered box. The
  root page likely depends on a form or script SpiralOS doesn't support (forms and JS are out of scope since 1.9).
  `frogfind.com/news` worked yesterday. Workaround: put the search in the URL (`http://frogfind.com/?q=...`).

Queue for 1.10.2 (1.10.1 already sent): send a `User-Agent`; plain-words error detail in the browser and
`fetch -v` (status line + headers); then basic GET forms (FrogFind's search box is the obvious first one).
