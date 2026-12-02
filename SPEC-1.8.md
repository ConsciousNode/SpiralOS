# SpiralOS 1.8 "Full Send": text you can keep, real network and sound cards, and a SCUMM engine

ConsciousNode SoftWorks. Xinu rules: from-scratch, zero dependencies, offline, MIT from the bottom up. Inline
everything, and label every inline. Spec by Kehai Interim, for Kham and Ed (from `WISHLIST-1.8.md` and Kham's own
play-testing); this is the copy sent.

**Builder: Gemini Neon.** You built 1.6, 1.6.1, 1.7 and 1.7.1, and 1.7.1 was accepted. The attached repo is 1.7.1 as
merged, with the studio's audits in `audit/kehai-1.7/` and `audit/kehai-1.7.1/`. Where docs and code disagree,
trust the code and say so.

This is a big round on purpose. Build in the order below: each part stands on the ones before it. **If you run
out of room, deliver the finished parts working and tested, and say plainly which parts are missing.** A smaller
honest delivery is worth far more than a complete-looking one with hollow parts.

## Attached
- `spiralos-repo.zip`: the SpiralOS repository at the commit named in `MANIFEST.md` (1.7.1 applied).
- No game data. The studio owns copies of SCUMM games and will test with them privately. You get none, and the
  tests must not need any (§5.5).

## Corrections to the wishlist (read these; the spec below already applies them)
1. **The Toshiba's network card is not an RTL8139.** Its `RTL810xE` is PCI ID `10EC:8136` (RTL8101E/8102E family),
   which uses the RTL8169-family register set: descriptor rings, not the 8139's single receive buffer. An 8139
   driver can never talk to it. So 1.8 has **two** small backends under one Ethernet layer (§3).
2. **A bus-0-only PCI scan would miss that card.** On the Toshiba (Intel GM45 + ICH9M) the network card sits behind
   a PCI Express root port, on a secondary bus. Enumeration must follow bridges (§2).
3. **A real network card talks Ethernet, not StudioNet.** "Ping a host on the LAN" needs ARP, IPv4 and ICMP. 1.8
   adds a small IPv4 stack, and carries StudioNet over Ethernet so SpiralOS machines can still find each other (§3).
4. **Day of the Tentacle is SCUMM v6, not v5.** The SCUMM target is v5 first (§5).

## 1. Text you can keep (Zork and the shell)
Kham found this playing Zork on the Toshiba: long room descriptions scroll off the top and are gone. Nothing can
be selected or copied. The Zork window keeps only its last 24 lines, and its mouse handler is empty.

Build **one shared scrolling text view** (a GUI component apps reuse), and put it in the Zork app and the shell
terminal:
- **Scrollback** of at least 1,000 lines, wrapped to the window's width and re-wrapped when the window is resized.
  Mouse wheel, Page Up / Page Down, and a draggable scrollbar scroll it. New output snaps the view to the bottom
  only if it was already at the bottom. A small marker shows when you're scrolled up and new text has arrived.
- **Selection:** drag to select (across lines, and across the scroll edge with auto-scroll), shift+click to extend,
  double-click selects a word. Ctrl+C copies to the SpiralOS clipboard. Ctrl+V pastes into the input line (Zork's
  input and the shell prompt), one line at a time; a paste with newlines enters them as separate commands only in
  the shell, and only after the user confirms.
- **Zork's status line / upper window stays fixed**: only the lower window goes into scrollback.
- **Transcripts:**
  - Z-machine output stream 2, as the Z-Machine Standard 1.1 describes it (§7): the game's own `script` and
    `unscript` commands, header Flags 2 bit 0, and asking the player for a file name. The default is `/shelf` when
    a second disk is in, otherwise `/home`.
  - A "Save transcript" item in the Zork window's menu that writes the whole scrollback to a text file, and the same
    for the shell.
- **A clipboard device on the browser hosts,** so copied text can reach the real computer's clipboard and back.
  Add it to `hummingbird.html`, `tabcomp.html` and the Triton page as a documented device on each machine's I/O
  ports. The host offers the text to the browser's clipboard only on a user gesture, as browsers require.
  Real x86 has no host clipboard: there the clipboard stays inside SpiralOS, and that's correct.

## 2. PCI, all of it (needed by §3 and §4)
The x86 core uses PCI configuration mechanism #1 today for one hardcoded device (the VBE adapter). Make it real:
- **Enumerate every bus:** start at bus 0; for each device and each function (check the multi-function bit),
  read the IDs. Follow PCI-to-PCI and PCI Express bridges (header type 1) into their secondary buses. Absent
  functions (`0xFFFF` vendor) are skipped without a hang.
- For each function, record vendor, device, class/subclass/prog-if, header type, BARs with their sizes (the
  standard write-all-ones sizing), and interrupt line/pin. Enable I/O, memory and bus mastering only on devices a
  driver claims.
- **Syscalls:** a find-by-ID and a find-by-class (each returning a handle, or -1), config-space read and write,
  and a BAR query. Choose the numbers after `SYS_AUDIO_WRITE` (27) and document them in `VM.md`.
- **Shell `lspci`:** one line per function, `bb:dd.f  class  vendor:device  name-if-known`.
- The VBE probe moves onto this path. Nothing about the display may change.
- **Hummingbird gets a real PCI bus model** with configuration space for every device it has: the existing VBE
  adapter, plus the new devices of §3 and §4, with at least one of them placed **behind a PCI-to-PCI bridge on
  bus 1**, the way real machines do it.

## 3. Network cards and a small IPv4 stack
**Two backends, one Ethernet layer.** The rest of the OS talks to "an Ethernet card" and never knows which one.
1. **RTL8139** (`10EC:8139`), from Realtek's RTL8139C/D datasheets. It's what QEMU and many 1999–2005 PCs have.
2. **RTL8169 family**: `10EC:8136` (RTL8101E/8102E, the Toshiba), `10EC:8168` and `10EC:8169`. Use descriptor
   rings for transmit and receive. Read and report the chip's version bits (from the transmit configuration
   register), bring the PHY up, and report the link state and speed.

For both, the driver reads the MAC address from the card and receives through the card's interrupt or by polling
(your choice; say which). A frame that is malformed, truncated or oversized gets counted and dropped; it never
hangs or corrupts memory.

**Protocols**, in SpiralC on top of the Ethernet layer:
- Ethernet II, ARP (with a cache and timeouts), IPv4 (no fragmentation needed; drop fragments and count them),
  ICMP echo request and reply, UDP.
- **A DHCP client**, falling back to a static address from `/etc/net.conf` (format yours; document it).
- **Shell:** `ifconfig` (or `net`) shows card, MAC, link, address, gateway, and frame and error counters;
  `ping <a.b.c.d>` sends ICMP echo and prints the replies with round-trip time.
- **StudioNet over Ethernet:** carry the existing StudioNet frames in Ethernet frames with EtherType `0x88B5`
  (IEEE "local experimental"), broadcast on the LAN. Two SpiralOS machines on one real LAN then see each other in
  SpiralChat, peers and file transfer, exactly as they do over the StudioNet card.
- The StudioNet card path on Hummingbird and TabComp is unchanged. Triton is unchanged.
- **Not in this round:** TCP, DNS, IPv6. Say so in the report.

**Hummingbird gets both cards as devices** (pick one in the page's settings), modelled from the datasheets, with
bus-master DMA to the addresses the guest's driver programs. Behind them, **a virtual LAN in the host page:** other
Hummingbird tabs on the same origin, plus a built-in **virtual router**. The router answers ARP, gives out DHCP
leases and replies to ping, written as a separate component that follows the RFCs (826, 791, 792, 768, 2131). It
is a peer on the wire, never a window into the guest.

## 4. Intel High Definition Audio
The Toshiba has an Intel 82801I (ICH9) HDA controller, and 1.7 honestly returns "no audio" there.
- **Find it by class** (`04:03`), and drive it as the Intel High Definition Audio Specification 1.0a describes:
  - controller reset;
  - CORB and RIRB rings;
  - codec discovery from the state-change status;
  - widget graph walk.
- **Don't assume a codec.** The Toshiba's codec is unknown, and laptops vary. Choose the output from the pins'
  default configuration (speaker and headphone first, then line out). Walk from there to a DAC. Set amplifier
  gains and power states, and turn on EAPD where the pin has it. Report what you found: codec vendor and device
  ID, and the path chosen.
- **Output stream:** a buffer descriptor list with interrupt-on-completion, fed by the existing mixer. HDA codecs
  may not take 22,050 Hz. Run the stream at a rate the codec reports (44,100 or 48,000 Hz) and resample in the
  driver. Say exactly how you resample.
- `SYS_AUDIO_INFO(0)` returns the real output rate when HDA is up. `SYS_AUDIO_WRITE` is unchanged for apps.
- **Probe order:** SB16 first (Hummingbird's current device), then HDA. On a machine with neither, the honest "no
  audio" answer stays.
- **Hummingbird gets an HDA controller and a simple codec** as devices: a documented widget graph with one DAC,
  one mixer and two pins. Its output reaches the page's real audio output. The page can switch between SB16 and
  HDA.

## 5. A clean-room SCUMM engine
The studio's long-standing wish: Kham's own copies of LucasArts adventures, played on SpiralOS from `/shelf`.
Nothing copyrighted ships, ever. The engine is ours; the games are the player's.

### 5.1 Target
- **SCUMM v5 is required:** The Secret of Monkey Island (VGA and CD), Monkey Island 2, Indiana Jones and the Fate
  of Atlantis, Loom (CD). Their data comes as an index file and data files (for example `MONKEY.000` and
  `MONKEY.001`) in the block format that's XOR-encoded with `0x69`. Handle the file layouts these games really
  use, and say which you checked against the documentation.
- **SCUMM v4 if you can** (Monkey Island 1 EGA, Loom EGA), sharing the v5 code where the formats agree.
- v1–v3 and v6+ (Day of the Tentacle, Sam & Max) are out of scope. Say so.

### 5.2 What the engine does
- **Resources:** parse the index and data files and load rooms, scripts, costumes, charsets, sounds and objects on
  demand. Respect memory limits: don't load the whole game up front.
- **The script VM:** every v5 opcode, global and local scripts, room entry/exit scripts, object verb scripts,
  variables and bit variables, arrays and strings, cutscenes and overrides, script freezing and stopping, timers
  and delays.
- **Rooms:** background with z-planes (masking), palette, palette cycling, scrolling rooms wider than the screen,
  objects and their states and images, room transitions.
- **Actors:** costumes (decoding and animating limbs), walk boxes and path-finding between boxes, scaling where
  boxes set it, facing directions, talking with text colour.
- **Interface:** the verb bar, the sentence line, the inventory, the cursor, mouse and keyboard input. Show text
  and dialogue choices in the game's own charsets.
- **Save and load** to any path, `/shelf` included, in our own format (say what it holds).
- **Sound:**
  - digital sound effects through the SpiralOS mixer;
  - music through a software FM synthesiser written from Yamaha's YM3812 (OPL2) documentation, playing the games'
    AdLib music resources.
  - Say which music formats play and which don't. CD audio tracks aren't on the floppy-style data files: report
    that, don't fake it.
- **Display:** the games are 320×200 in 256 colours. Show them in a window, scaled by a whole number, and map the
  palette to each machine's display. On machines with fewer colours, say what you did.

### 5.3 Where it runs
- It's a **loadable SAPP app**, like Zork. Open a game from the Files app, the launcher (on the index file), or the
  shell with `scumm <path>`.
- **Required:** Hummingbird and real x86.
- **Best effort, measured:** TabComp and Triton. If a machine is too slow or too small, measure it (frames per
  second, memory) and say so.

### 5.4 Clean room
Write from public format documentation: SCUMM file-format and opcode descriptions, and the YM3812 application
manual. **ScummVM's source code is off limits** (it's GPL), and so is every other engine's source. Its
documentation pages may be read. List every document you read in `LIFTS.md`, with what you took from each. Copy no
code from any engine.

### 5.5 Testing without games
- **Write a SCUMM v5 resource compiler under `tests/`.** It builds studio-made test games from source: rooms,
  scripts, costumes, charsets, walk boxes, sounds and AdLib music, all generated procedurally. The suite of test
  games must exercise **every opcode the engine implements**, and the report includes the coverage table.
- **Write an independent oracle under `tests/`:** a SCUMM v5 VM in plain JS, from the same documents, written
  separately. Independence is checked mechanically: shared identifiers and syntax-tree shape, as in 1.6 and 1.7.
- **Scripted runs:** seeded input scripts (clicks, verbs, keys, frame-timed) run on SpiralOS and on the oracle. They
  must agree **every frame** on:
  - variables, bit variables, room number, object states, actor positions, costume frames and walk-box assignments;
  - a hash of the 320×200 indexed frame.
- **The FM synth against a reference:** a separate OPL2 renderer under `tests/`. The two must match **sample for
  sample** on seeded register scripts and on the test games' music.

## 6. Tests (each writes its result; keep every existing suite passing)
1. **Text view:**
   - in the shell, output of more than 1,000 lines keeps the most recent 1,000, and scrolling up shows them in order;
   - select, copy and paste round-trip byte for byte;
   - a transcript made with `script` matches the Z-machine oracle's stream-2 output byte for byte (extend the
     oracle from the Standard);
   - resizing re-wraps without losing text;
   - on all three machines.
2. **Clipboard device:** text copied in SpiralOS reaches the host side of the device, and text the host puts in
   arrives in SpiralOS. The guest's memory is untouched (guard pattern).
3. **PCI:**
   - Hummingbird's bus, bridge included, is listed exactly. Compare it to the page's device table, and the bridged
     device is found;
   - an empty slot and an all-`0xFF` function are skipped;
   - the display still comes up identically (compare framebuffer hashes with 1.7.1).
4. **Network, against the virtual router** (which is checked for independence from the guest's stack, as above):
   - a DHCP lease is obtained, and `ping` gets replies;
   - two Hummingbird tabs see each other over StudioNet-on-Ethernet and chat;
   - **both cards pass the same suite.**
   - **Stress:** 10,000 frames received, so the rings and buffers wrap many times; runt, oversized (9,000-byte) and
     bad-checksum frames are dropped and counted; ARP for an absent host times out cleanly.
5. **HDA:**
   - the stream captured at Hummingbird's HDA device matches the reference mixer plus your documented resampler,
     sample for sample, on seeded channel scripts;
   - the codec graph walk picks the right path on the model, and on two more test graphs you define (a laptop-style
     graph with EAPD, and a graph where the first pin is a microphone).
6. **SCUMM:** the agreement runs of §5.5, on Hummingbird at least, and on every other machine you claim. Save, load and continue, then compare: the run must still agree with the oracle.
7. **Positive controls (each must be caught):**
   - text view: a scrollback that drops its oldest line one line early; a copy that loses the last character;
   - PCI: a scan of bus 0 only (misses the bridged device);
   - RTL8139: a receive pointer advanced without the 4-byte header and alignment;
   - RTL8169: a driver that never hands descriptors back to the card (`OWN` left clear);
   - network: an ARP reply sent to the wrong MAC; an ICMP checksum computed over the wrong length;
   - HDA: a buffer descriptor list with interrupt-on-completion missing; a stream format with the channel count off
     by one; a CORB write pointer off by one;
   - SCUMM: a walk-box path-finder that ignores box connectivity; a z-plane mask applied one strip off;
   - SCUMM: an opcode with its two operands swapped (pick one, and say which).
8. **Perturbation:** remove each driver from the build in turn. The OS must still boot and report "no card" or "no
   audio" honestly, and the tests that need it must fail.
9. **Self-host** still holds three stages deep on TabComp and Hummingbird, over the core and every app.
10. **Real browser:**
    - all four pages load with 0 console errors and boot;
    - Zork scrolls, selects and copies;
    - Hummingbird pings its virtual router on each card and plays a sound through HDA;
    - a test game runs in the SCUMM app.
    Say how you tested.

## 7. Real hardware (the studio does this; build for it)
After delivery, the studio boots the image in QEMU with `-device rtl8139` and with `-device intel-hda -device
hda-duplex`, and on Kham's Toshiba:
- Intel GM45 + ICH9M;
- RTL8101E-family Ethernet `10EC:8136` behind a PCI Express root port;
- ICH9 HDA, codec unknown.

Those are implementations you didn't write, so they're the real check. Make the drivers report enough on screen
(`lspci`, `ifconfig`, an `audio` shell command showing codec and path) that a person can tell what happened.

## Frozen (don't change)
`tests/harness.js` and every existing test. The host pages change only to add:
- the PCI bus model;
- the network cards, the virtual LAN and the router;
- the HDA controller and codec;
- the clipboard device.

List every host change in REPORT.md and LIFTS.md.

## Forbidden
- Third-party code of unknown or non-MIT-compatible licence. ScummVM, QEMU, Linux, the BSDs, every GPL emulator,
  driver, interpreter or synthesiser are off limits as **sources**. Write from public specifications and datasheets.
- Bundling any copyrighted game data, music or art. Test games and their art are generated by the suite.
- A host page that writes into SpiralFS or guest memory except as a device doing DMA to the addresses the guest's
  driver gave it, exactly as the real hardware does. No device may read or write memory the guest never pointed it
  at.
- Precomputed transcripts, frames, audio, packets or disk contents. No test-shaped special cases. No branching on
  test names, file hashes or inputs.
- A virtual router or oracle that shares code with the code it checks.
- Changing harnesses, accessors or console paths to make a check pass.

## Report
- State what was built and how each claim was verified. Don't describe anything as working unless a test exercises
  it. Mark every number as measured.
- List, per part (§1–§5), what's done, what's partial and what's missing.
- Rebuild the image from source with `node tools/build.js` and give its sha256.

If a requirement can't be met, or conflicts with another, say so in REPORT.md and leave it failing. Never change
emulator or VM accessors, I/O, consoles, test harnesses, or the auditor's scripts to make a check pass. An emulator
must never read or write a guest's private memory.
