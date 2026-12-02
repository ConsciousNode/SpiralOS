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
