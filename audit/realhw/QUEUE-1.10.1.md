# Queued for the round after 1.10 (1.10.1)

Collected from the Toshiba network session, 2026-12-03/04 (`2026-12-03_net/NOTES.md`, photos 06–15).
These go into the 1.10.1 message after 1.10 is delivered and audited. Nothing here has been sent to Neon yet.

## New feature (Kham asked for it, 00:45)
1. **SpiralHttpd over real TCP/IP.** Today the internet stack (`eth.sp`) is client-only (GET, DNS, ping), and
   SpiralHttpd only speaks StudioNet framing, so a normal PC can't reach it. Add a small HTTP/1.0 server on the
   real stack: port 80, GET only, **read-only**, serving a share the user turns on (default off; `/home` and
   `/store` selectable). There should be a directory listing and correct `Content-Length`/`Content-Type`
   (`text/plain` for `.txt`). Limits are documented and enforced: concurrent connections, file size, timeouts.
   Use: from the potato's own browser, `http://192.168.137.2/hda.txt`. It's the way to get `hdadump`, logs,
   Paint pictures etc. off the machine.
   - Tests: an independent HTTP client in plain JS under `tests/` (written from RFC 1945, sharing no code with
     the guest) fetches files of seeded sizes and checks them byte for byte. With the share off, the result is
     refused. Path traversal (`/../`, `%2e%2e`, absolute paths) is refused, and a positive control must show
     that the traversal test catches a server that allows it. A slow or half-open client can't hang the OS.
   - Real hardware: Kham fetches a file from the Toshiba with the potato's browser.

## Bugs
2. **Top bar says "no net"** while ping, DNS and HTTP all work (static config). The indicator should track the
   real link and IP state.
3. **Browser: mouse-wheel doesn't scroll** (arrow keys do). §6 asked for wheel, keys and scrollbar. Scrollbar
   drag is untested on real hardware.
4. **Browser: inline links break the line.** `wide-area <a>hypermedia</a> information retrieval…` renders on
   separate lines. Inline elements must share line boxes. Check against Vanta on info.cern.ch's
   `/hypertext/WWW/TheProject.html`.
5. **Browser: scrolled content paints over the toolbar** and address bar. The page must be clipped to its
   viewport.
6. **Browser: typographic punctuation vanishes** ("the party s majority"). Map UTF-8 / entity ’ ‘ “ ” – — …
   and NBSP to ASCII before drawing.
7. **Browser: "Max size" is too small** for real pages (FrogFind news hits it). Document the number. Consider
   raising it, or streaming the page into `/store`.
8. **Browser window is titled "SpiralWeb"**, and so are the launcher entry and the shell message, even though
   it's been Vanta Lite since 1.9.
9. **NIC name mismatch:** the Network app says RTL8101E and `ifconfig` says RTL8169. Use one name, the one from
   the PCI ID.
10. **Network app has no netmask field** (it assumes /24), so the GW box invites typing the mask. Add a mask
    field, or validate that the GW is inside the IP's subnet and say so in plain words.
11. **`ping <hostname>`** gives "NO REPLY", while `nslookup` resolves the same name. Ping should resolve names,
    and `ping http://…` should give a usage error.
12. `ping` shows `ms=0` on the LAN: the timer is coarser than the round trip. Show `<1` or finer.

## Added after 1.10.1 was sent (for 1.10.2), from Toshiba 1.10, Dec 4 04:54
13. **Send a `User-Agent` header** (e.g. `SpiralOS/1.10 VantaLite`). `68k.news` answers 403 Forbidden; a missing UA is
    the likely cause (unverified).
14. **Say what failed.** `neverssl.com` gives only "HTTP err". Name the step (DNS, connect, status line, headers,
    chunked, size limit) and the status code. Add `fetch -v` to print the status line and response headers.
15. **GET forms** (`<form method=get>`, text inputs, submit). FrogFind's search box is the first target. Until then,
    `http://frogfind.com/?q=words` works by hand.
