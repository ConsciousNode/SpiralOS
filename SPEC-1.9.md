# SpiralOS 1.9 "Home": a desktop you can live on, sound on real laptops, and a browser that reaches the network

ConsciousNode SoftWorks. Xinu rules: from-scratch, zero dependencies, offline, MIT from the bottom up. Inline
everything, and label every inline. Spec by Kehai Interim, for Kham (from `WISHLIST-1.9.md`, `WISHLIST-1.8.md` §5
and Kham's real-hardware tests 9 and 10). This is the copy sent.

**Builder: Gemini Neon.** You built 1.8 through 1.8.4, and 1.8.4 was accepted (`audit/kehai-1.8.4/`). The attached
repo is 1.8.4 as merged. Where docs and code disagree, trust the code and say so.

**This round is one track of four.** The wishlist was split on purpose:
- **1.9 "Home" (this spec):** the desktop, volume, network setup, real-hardware HDA, TCP/DNS/HTTP and a first native
  Vanta browser over plain HTTP.
- **Later, each as its own series of rounds:** Wi-Fi (Atheros + WPA2), TLS, and SCUMM. **Don't start any of them.**

Build in the order below. Each part stands on the ones before it. **If you run out of room, deliver the finished
parts working and tested, and say plainly which parts are missing.** A smaller honest delivery is worth far more
than a complete-looking one with hollow parts.

## Attached
- `spiralos-repo.zip`: the SpiralOS repository at the commit named in `MANIFEST.md` (1.8.4 applied).
- `vanta/index.html`: **Vanta**, the studio's own single-file HTML/CSS engine (MIT, ConsciousNode). It's the
  source to lift from in §6 and the oracle in §7. It has passed a first-look check only (its own 15 reference pages,
  0 console errors), not a full audit against real browsers.
- Nothing else. No game data, no captured hardware dumps.

## Corrections and facts to build on (the spec below already applies them)
1. **Volume persistence and `vol`/`mute` already exist** (1.8.4: `/etc/audio.conf`, the mixer and the amp). §2
   adds only the tray control on top of them. Don't rebuild them.
2. **The existing `browser` app (SpiralWeb) reads local and StudioNet pages.** Vanta Lite (§6) replaces it as the
   browser. SpiralWeb's StudioNet pages keep working through it.
3. **`.pic` files are raw 96×56 palette indices** (Paint, the viewer). Wallpaper adds BMP so people can make
   wallpapers on any other computer.
4. **The Toshiba's HDA codec is still unknown.** On the real machine 1.8.4 says `no audio`, silently. QEMU's
   `hda-duplex` codec is a fixed, friendly layout, so passing on QEMU proves nothing about laptops. §4 fixes the
   driver **and** makes the machine report enough for the next round to model the real codec exactly.

## 1. The desktop, grown up
- **Desktop shortcuts:** put apps and files on the desktop; drag to arrange; right-click to rename, remove or open.
  Removing a shortcut never deletes the file it points to. The layout is kept across reboots in a file under
  `/home` (format yours; document it in `APPS.md`).
- **Drag and drop:**
  - between two Files windows (copy; hold Shift to move);
  - from Files onto the desktop (makes a shortcut);
  - onto an app window or its shortcut: opens the file in that app. At least: a story file onto Zork, an image onto
    the viewer, a `.txt` onto Edit, an `.html` onto the browser.
  - A drop the target can't take shows a short reason and changes nothing.
- **Games:** the desktop "Games" icon opens a **Games folder/launcher** listing every installed game: Snake, Blocks,
  Solitaire, Zork I–III, and anything game-typed found on `/shelf`. The list
  is **built by scanning**, not hardcoded.
- **Wallpaper:** chosen in the Theme app from SpiralFS or `/shelf`, with tile, centre and stretch (nearest-neighbour).
  - Formats: `.pic` and **uncompressed BMP** (`BITMAPINFOHEADER`, 1, 4, 8 and 24 bits per pixel, bottom-up and
    top-down) from Microsoft's published BMP documentation. Compressed BMP (RLE, bitfields) is refused with a
    reason, never mis-drawn.
  - Colour mapping to each machine's display is **one documented function** (say exactly how: nearest palette entry
    by which distance, any dithering). Bad files are refused cleanly: truncated, absurd sizes, wrong magic.
  - The wallpaper is decoded once and kept, not re-decoded every frame. Say what it costs in memory.

## 2. Volume in the tray
A tray icon showing the master volume and mute state. Click opens a slider and a mute toggle. It drives the
**existing** 1.8.4 master volume and mute (same code path as `vol` and `mute`), so all three always agree. The
setting persists exactly as it does now.

## 3. Network settings that tell you what's going on (`WISHLIST-1.8.md` §5)
A **Network** app (and a first-boot prompt when a card has link but no address):
- Shows the card (name and PCI ID), MAC, link and speed, address, gateway, DNS server.
- **DHCP or fixed address** chosen with buttons and fields, written to `/etc/net.conf` for you.
- **A "Test" button** that runs, in order, link → address → gateway ARP → gateway ping → DNS lookup → HTTP fetch of a
  configurable test URL, and reports each step in plain words.
- **Plain-language status for each failure,** driven by a documented state enum (not by string matching). At least:
  no card; card but no cable/link; link but no DHCP answer ("Are you plugged into a router? Set an address by hand
  or use direct link."); address but gateway doesn't answer ARP; DNS server doesn't answer; name not found.
- **Direct-link mode** for a cable between two computers: a fixed address on each end (suggest `192.168.77.1/24`
  and `.2`), with on-screen instructions for what to set on the other machine, including Windows.
- **Wi-Fi:** if a Wi-Fi card is present (e.g. the Toshiba's `168C:001C`), list it honestly as "found, not supported
  yet". Nothing more this round.

## 4. HDA on real laptops
The 1.8.4 driver follows QEMU's layout. Real codecs don't look like that. Rewrite bring-up from the Intel High
Definition Audio Specification 1.0a, **driven entirely by what the codec reports**:
- Enumerate every codec on the link (from STATESTS), and for each: function groups, then every widget with its
  type, capabilities, amplifier capabilities, connection list (short and long form, ranges included), pin
  capabilities and pin default configuration.
- **Choose the output** from pin default configurations: skip pins whose port connectivity says "no physical
  connection"; prefer, in order, an internal speaker, then a headphone jack, then line out. Document the rule.
- **Find a path** from the chosen pin back to a DAC through mixers and selectors (breadth-first, shortest path; ties
  broken by the documented rule). Set every selector on the path, unmute and set gain on every amp on the path, and
  power up every widget on the path (D0).
- **Laptop needs:** turn on EAPD where the pin has it. If both a speaker and a headphone pin exist and the headphone
  pin reports presence detect, use jack sense: headphones in → output to headphones and mute the speaker; out →
  speaker. Polling is fine; say how often.
- Keep 1.8.4's **safe default volume, working stop, and the mixer path** on every output.
- **`audio` prints what it did:** controller, codec vendor/device IDs, chosen pin and why, the full path as node IDs,
  and where it stopped if it failed.
- **`hdadump [file]`** writes a complete, documented text dump of every codec: every widget and every parameter
  above, verbatim values in hex. Default file `/shelf/hda.txt` when a second disk is in. This is how the studio
  will get the Toshiba's real codec layout. The format must be complete enough to **rebuild the codec as a
  Hummingbird model** from the dump alone (test 4 checks exactly that).
- **Hummingbird gets a second codec model**, "laptop-style", documented in the page: a speaker pin with EAPD, a
  headphone pin with presence detect, an unconnected pin, a mic pin, a selector and a mixer between DAC and pins, and
  connection lists that use the long form and a range. The existing simple codec stays. The page can switch between
  them, and can plug and unplug the virtual headphones.

## 5. TCP, DNS and HTTP
On top of 1.8's IPv4 stack, in SpiralC:
- **TCP** from RFC 9293: three-way handshake, sequence and acknowledgement numbers, the MSS option, a receive window
  and flow control, retransmission with an RTO computed and backed off as RFC 6298 says, in-order delivery
  (buffering out-of-order segments is optional; say which), FIN and orderly close, RST handling, TIME-WAIT. Client
  side is required; a listening socket is welcome but optional (say which).
- **A socket-style API for apps** (connect, send, receive, close, poll; numbers after the last 1.8 syscall,
  documented in `VM.md`). Apps never touch frames.
- **DNS** from RFC 1035: an A-record resolver over UDP, using the DHCP-provided server (option 6) or `/etc/net.conf`;
  follows CNAMEs (with a limit); handles name compression **with loop protection**; NXDOMAIN and SERVFAIL reported
  as such; a cache that honours TTLs; retries and a timeout.
- **HTTP/1.1 client** from RFC 9110/9112: `GET` with `Host`, `Content-Length` and `chunked` bodies, redirects
  (301, 302, 303, 307, 308; at most 5), status codes reported. `https://` URLs get a clear "HTTPS needs TLS, which
  comes in its own round" message, never a silent failure.
- **Shell:** `nslookup <name>`, `fetch <url> [file]` (prints status and size, saves the body).
- **Hummingbird's virtual router grows:** a DNS server with a small documented zone, a TCP stack and an HTTP server
  with a few documented pages, plus an **impairment control** (seeded packet loss, duplication, reordering and delay)
  for the tests. All of it written as a separate component from the RFCs, sharing no code with the guest's stack.
  It's a peer on the wire, never a window into the guest.

## 6. Vanta Lite: the native browser
Port the core of Ed's Vanta (attached) into SpiralOS as the **browser app**, over §5's HTTP and over local files
(`/home`, `/shelf`, StudioNet pages as before). It's a SAPP app; it can live on the main disk or `/shelf` (say
which, with sizes).

**Required this round ("Lite"):**
- **HTML:** Vanta's tokenizer and tree builder, lifted (label every lift), covering at least the insertion modes and
  recovery rules needed for ordinary pages: implied tags, auto-closing `p`/`li`, the adoption agency for formatting
  elements, character references (named references may be a documented subset), comments, doctype. Tables may be
  rendered as simple blocks this round (say so).
- **CSS:** `<style>`, `style=""` and a built-in user-agent sheet. Selectors: type, class, id, universal, descendant,
  child, and compound selectors; specificity and source order as Vanta does it. Properties: `display` (block,
  inline, inline-block, none, list-item), `margin`, `padding`, `border` (width, style solid, colour), `width`,
  `height`, `max-width`, `color`, `background-color`, `font-size`, `font-weight` (bold), `text-align`,
  `line-height`, `text-decoration` (underline), `white-space` (normal, pre), `list-style-type` (disc, decimal,
  none). Colours: names Vanta knows, `#rgb`, `#rrggbb`, `rgb()`.
- **Layout:** normal flow, block and inline formatting contexts, line breaking at spaces, inline-block, lists.
  **Text uses SpiralOS's own bitmap font.** Map `font-size` to the sizes the font can draw (document the mapping),
  and bold as the font does it.
- **Images:** BMP through §1's decoder; anything else shows a box with its alt text.
- **The app:** address bar, back/forward, reload, scrolling (wheel, keys, scrollbar), clickable links with a hover
  cursor, status line showing load progress and errors in plain words, and "View source".
- **Limits, documented and enforced:** maximum page size, maximum DOM depth and node count, maximum time per layout.
  Past a limit, the page shows what it could render and says why. Never a hang or a crash.
- **Not this round:** JavaScript, forms, floats, positioning, flexbox, grid, web fonts, cookies, HTTPS. Say so in
  the app's About.

## 7. Tests (each writes its result; keep every existing suite passing)
1. **Desktop:**
   - shortcuts survive a reboot exactly (positions, names, targets);
   - drag-and-drop copy and move round-trip byte for byte; a refused drop changes nothing (hash the filesystem);
   - drop-to-open opens the right app with the right file, for each pair in §1;
   - the Games list matches a scan of the disks: add a game-typed file to `/shelf` and it appears, remove it and it
     goes.
2. **Wallpaper:** an **independent BMP decoder in plain JS under `tests/`**, written separately from the
   documentation, must agree pixel for pixel with SpiralOS on a seeded set of generated BMPs (every supported depth,
   both row orders, odd widths so row padding matters, palettes of every size), before and after the documented
   colour mapping. Tile, centre and stretch match the oracle's geometry exactly. Truncated and hostile files are
   refused without a crash.
3. **Volume tray:** moving the slider and toggling mute changes the captured PCM at Hummingbird's audio device exactly
   as `vol`/`mute` do, and the three controls always show the same state.
4. **HDA:**
   - **Generated codec graphs:** a seeded generator under `tests/` makes at least 300 valid codecs (random widget
     counts, connection lists in short and long form with ranges, pins of every type and connectivity, EAPD and
     presence-detect capabilities, unreachable DACs, cycles through mixers). An **independent path oracle in plain
     JS**, from the specification and §4's documented rules, picks pin and path. SpiralOS's driver, run against each
     graph on Hummingbird, must choose **the same pin, the same path, and program the same verbs**. Graphs with no
     usable output must give an honest "no output path" on both.
   - **The laptop-style model end to end:** PCM captured at the device matches the mixer reference as in 1.8; EAPD
     is on; unplug and plug the virtual headphones and the output switches within the documented polling time.
   - **`hdadump` round trip:** dump each generated codec and the laptop model, rebuild a codec model from the dump
     alone, and the rebuilt model must answer every verb exactly like the original.
5. **TCP:** against the virtual router's server:
   - handshake, then 1 MiB each way with matching SHA-256, on a clean link **and** under each impairment (5% loss,
     duplication, reordering, 200 ms delay; seeded and recorded);
   - retransmissions and RTO backoff observed in a packet log, as RFC 6298 predicts;
   - connect to a closed port gets RST and a clean error; the server vanishing mid-transfer gives a timeout, never a
     hang;
   - 1,000 malformed or hostile segments (bad checksum, wrong sequence numbers, bogus flags, zero window held
     forever) are dropped or handled per the RFC with counters, never a crash.
6. **DNS:** A, CNAME chain, CNAME loop (stops at the limit), NXDOMAIN, SERVFAIL, truncated answer, a compression
   pointer loop (error, not a hang), TTL expiry refetches.
7. **HTTP:** `Content-Length` and chunked bodies match byte for byte; each redirect code, and a sixth redirect stops;
   404 and 500 reported; an `https://` URL gives the TLS message.
8. **Vanta Lite against Vanta:** run the attached JS Vanta headless as the oracle.
   - **DOM trees:** on a corpus of at least 150 pages (Vanta's own reference pages, plus seeded generated pages
     exercising every supported tag, implied tag and recovery rule), SpiralOS's tree must equal Vanta's tree
     (serialize both the same documented way).
   - **Computed styles:** for every element and every §6 property, SpiralOS's computed value equals Vanta's.
   - **Layout:** Vanta's layout uses browser fonts, so it can't be the layout oracle. Write an **independent layout
     reference in plain JS** from §6's rules and SpiralOS's font metrics. Box rectangles (x, y, width, height for
     every box and line box) must match exactly on the corpus.
   - **Robustness:** 2,000 seeded random byte strings and 200 deeply nested pages (past the depth limit) neither
     hang nor crash, and each stops at a documented limit with its message.
9. **Positive controls (each must be caught by the test named):**
   - desktop: shortcut positions saved off by one row (test 1);
   - BMP: row padding ignored; bottom-up rows read top-down (test 2);
   - HDA: connection-list range entries ignored; EAPD never set; the first pin chosen regardless of connectivity
     (test 4);
   - TCP: RTO never backed off; a FIN not acknowledged; an out-of-window segment accepted (test 5);
   - DNS: a compression pointer followed without a loop check (test 6, by hang detection with a timeout);
   - HTTP: chunk sizes read as decimal (test 7);
   - Vanta Lite: specificity of class and id swapped; `p` not auto-closed by a block start tag (test 8).
   Each mutant is switched on by an environment variable in the real code path, not in a copy, and the report shows
   each one failing.
10. **Independence:** the BMP oracle, HDA path oracle, router stack and layout reference share no identifiers or
    syntax-tree shape with the code they check (checked mechanically, as in 1.6 to 1.8), and a renamed copy must
    fail the check.
11. **Self-host** still holds three stages deep on TabComp and Hummingbird, over the core and every app. The core
    still fits its box; report the measured headroom.
12. **Real browser:** all four pages load with 0 console errors and boot. On Hummingbird: put a wallpaper on, drag
    a file to the desktop, open the Games folder, run the Network test to the end, `fetch` a page, browse to a page on
    the virtual router and follow a link, play a sound on the laptop-style codec and switch to headphones. Say how
    you tested.

## 8. Real hardware (the studio does this; build for it)
After delivery the studio boots the image in QEMU (`-device rtl8139` with user networking and a host HTTP server;
`-device intel-hda -device hda-duplex`), and on Kham's Toshiba:
- Intel GM45 + ICH9M; ICH9 HDA (`8086:293E`), codec unknown;
- RTL8101E-family Ethernet `10EC:8136`, tested with a direct cable to another laptop (no router);
- Atheros Wi-Fi `168C:001C` (must show as "found, not supported yet").

The first real-hardware job is `hdadump` to the boot stick's `/shelf`, so the next round can model the real codec.
Make every screen and command in §3 and §4 say enough that a person reading a photo of the screen can tell what
happened.

## Frozen (don't change)
`tests/harness.js` and every existing test. The host pages change only to add: the second codec model and headphone
plug, the router's DNS/TCP/HTTP server and impairment control. List every host change in `REPORT.md` and `LIFTS.md`.

## Forbidden
- Third-party code of unknown or non-MIT-compatible licence. Linux, the BSDs, QEMU, every GPL driver, TCP stack,
  resolver or browser engine are off limits as **sources**. Write from the RFCs, the HDA specification and
  Microsoft's BMP documentation. Vanta is ours: lift from it and label every lift.
- Starting Wi-Fi, TLS or SCUMM work. They have their own rounds.
- A host page that writes into SpiralFS or guest memory except as a device doing DMA to addresses the guest's
  driver gave it. No device may read or write memory the guest never pointed it at.
- Precomputed trees, layouts, frames, packets, audio or disk contents. No test-shaped special cases. No branching on
  test names, file hashes, URLs or inputs.
- An oracle, router or reference that shares code with the code it checks.
- Hardcoding the Games list, the HDA path for any known codec, or the Network app's status text for a test scenario.
- Changing harnesses, accessors or console paths to make a check pass.

## Report
- State what was built and how each claim was verified. Don't describe anything as working unless a test exercises
  it. Mark every number as measured.
- List, per part (§1–§6), what's done, what's partial and what's missing.
- Rebuild the image from source with `node tools/build.js` and give its sha256.

If a requirement can't be met, or conflicts with another, say so in REPORT.md and leave it failing. Never change
emulator or VM accessors, I/O, consoles, test harnesses, or the auditor's scripts to make a check pass. An emulator
must never read or write a guest's private memory.
