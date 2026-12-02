# SpiralOS 1.9 wishlist

Started 2026-12-02 by Kham, after real-hardware test 9 on the Toshiba. Baseline: 1.8 / 1.8.1 once accepted.

## 1. Wi-Fi, starting with the Toshiba's Atheros
- The Toshiba's card is `03:00.0 168C:001C`, an Atheros AR242x/AR542x-family PCIe chip. That family has been run by
  open drivers without loadable firmware, so it can stay MIT from the bottom up.
- **Kham's framing:** use this one card to iron out the general Wi-Fi problems once, so later chips reuse them.
  - scanning;
  - joining open and WPA2-PSK networks (the 4-way handshake, CCMP/AES);
  - a driver layer that later chips plug into, the way RTL8139 and RTL8169 share one Ethernet layer.
- It needs the network setup app (`WISHLIST-1.8.md` §5) to pick a network and type a passphrase.
- Licensing note for the spec: write from IEEE 802.11 and public hardware documentation. GPL driver source is off
  limits as a source, as always.

## 2. Vanta as SpiralOS's native browser
- Port Ed's Vanta (our HTML/CSS engine) into SpiralOS as a real browser app, and grow it as needed.
- **Needs underneath it, all new:**
  - TCP;
  - DNS;
  - an HTTP client;
  - TLS, since most of the web is HTTPS. Writing TLS from scratch is a big piece of work. It might be its own round.
- **Kham's earlier plan still stands:** a network render gateway for machines too weak to render, alongside the native
  port.

## 3. The desktop, grown up
- **Desktop shortcuts:** put apps and files on the desktop, then arrange, rename and remove them.
- **Drag and drop:** between Files windows, onto the desktop, and onto apps (drop a story file on Zork, an image on
  the viewer, a game on the SCUMM app).
- **The desktop "Games" icon only opens Snake** (Kham, 2026-12-02, on the Toshiba). It should open a Games folder
  or launcher listing every game: Snake, Blocks, Solitaire, Zork I–III, the SCUMM app and whatever is on `/shelf`.
  This is small enough to slip into 1.8.1 if there's room.
- **Custom wallpaper:** pick an image from SpiralFS or `/shelf`, with tile, centre and stretch options, set in the
  Theme app.

## 4. Volume (asked by Kham, 2026-12-02: "There *are* volume controls in SpiralOS, yeah?")
**There aren't yet.**
- The mixer (`os/audio.sp`) has per-channel volume and pan for apps, but there's no system master volume or mute.
- The HDA driver sets every amplifier on the output path to its maximum gain (`0xB07F`), so the Toshiba's speaker
  will play at full blast once HDA works.

**Want:**
- a **master volume and mute**: a tray icon with a slider, in the mixer and in the hardware amp gain where the device
  has one (HDA output amp steps, SB16 mixer);
- **kept across reboots** (`/etc/audio.conf`);
- a **sensible default** below maximum;
- `vol <0-100>` and `mute` in the shell;
- keyboard volume keys where the machine reports them as normal key codes. Laptop Fn keys often go through the
  embedded controller or ACPI, so they may be a later item.

## 5. SCUMM, as its own series of rounds (moved from 1.8, Kham, 2026-12-02: "SCUMM was a stretch goal anyway")
- 1.8.2 left a real start on `/shelf`: a container loader, an SMAP decoder, a ~40-opcode VM and an OPL2 synth that
  matches its reference (`audit/kehai-1.8.2/AUDIT.md`).
- The 1.8.3 round adds the full v5 opcode table (implemented / partial / missing) and the list of missing
  subsystems. That table is the plan.
- Work through it in its own rounds, like Triton's stages:
  - the opcodes;
  - costumes and actors;
  - walk boxes and path-finding;
  - z-planes;
  - charsets and text;
  - palette and scrolling;
  - the verb bar and inventory;
  - AdLib music.
- Each round is tested against real-game structure via the studio's own compiled test games. Kham tests privately
  with his own copies.
- Target unchanged: SCUMM v5 (Monkey Island 1 VGA/CD, Monkey Island 2, Fate of Atlantis, Loom CD).

## 6. HDA on real hardware (Kham, 2026-12-02, real-hardware test 10)
- 1.8.4 plays, stops and sets the volume on QEMU's `intel-hda`, but the Toshiba's ICH9 HDA (`8086:293E`) gives
  `no audio`: silent, with no runaway noise (`audit/realhw/TEST10.md`).
- **Want:** codec bring-up that works on real HDA hardware:
  - walk the codec's widget graph from the response, not from QEMU's fixed layout;
  - find a pin with an output device (speaker or headphone jack) and power up every widget on the path;
  - handle the jack-sense/EAPD bits laptop amps often need;
  - make `audio` print which codec it found and which path it chose, so the next test report shows where it stops.
- Keep 1.8.4's safe default volume and working stop on every path.
