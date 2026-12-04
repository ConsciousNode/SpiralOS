# Toshiba network test, attempt 1 (Dec 3 2026, 23:37 ET, SpiralOS 1.9.2)
Setup: a direct cable from the Toshiba (RTL8101E) to the potato's USB adapter (ASUS, Realtek USB GbE). Windows
Internet Connection Sharing was meant to share the potato's Wi-Fi.

## What SpiralOS showed
- `ifconfig`: `RTL8169 00:1E:33:9D:27:15 spd=100 ip=0.0.0.0 gw=0.0.0.0 rx=29 err=0`.
- `ping 192.168.137.1` and `ping 1.1.1.1`: `ARP timeout` ×3 each.
- Link lights are green on both ends.

## Why
The potato's ICS was switched on in the **Ethernet** adapter's properties, with "Home networking connection" set to
**Tailscale**. That shares the Ethernet side (no internet) to Tailscale, so nothing ran a DHCP server on the cable.
That matches `ip=0.0.0.0`, and the ARP timeouts follow from it. Receive works (rx=29, err=0). Transmit still
untested: the DHCP requests may have gone out and simply had nothing to answer them.

Next: turn sharing on in the **Wi-Fi** adapter's Sharing tab with Home networking = Ethernet, then reboot
SpiralOS (or retry DHCP) and rerun the ladder.

## 2026-12-04 00:16 — first real-hardware TX confirmed (SpiralOS 1.9, Toshiba RTL8101E)

Setup: ICS did not assign an address, so static on both ends. Potato Ethernet
`New-NetIPAddress 192.168.137.1/24`. Toshiba Network app Static: IP 192.168.137.2,
GW 192.168.137.1, DNS 192.168.137.1.

- First attempt had operator typos (IP 192.168.77.2, mask typed in GW box):
  "Gateway did not answer ARP", state 4; ping → ARP timeout. Correct behaviour. (06, 07)
- After fixing: `ping 192.168.137.1` → reply seq=1..3 ms=0. **ARP and ICMP round trip
  work on real hardware: TX + RX both proven.** (08)
- `ping 1.1.1.1` → plain `timeout` (ARP for gateway OK). The potato isn't routing/NAT-ing
  yet (ICS not actually active on Ethernet). Not a SpiralOS finding. (09)

Queued for audit (not blocking):
- Top bar still reads "no net" while pings succeed: status indicator doesn't track
  static config / link state.
- Network app labels the NIC "RTL8101E"; `ifconfig` labels it "RTL8169" (same family/driver).
- Network app has no netmask field (assumes /24); the GW box invites typing the mask.
- `ms=0` on LAN: timer resolution coarser than ~1 ms round trip; fine, but consider µs or "<1".

## 2026-12-04 00:20 — on the internet

After the potato's ICS got kicked (Wi-Fi sharing re-ticked), same static config: (10)
- `ping 1.1.1.1` → reply seq=1..3, ms=80/70/60. **Routed through the potato's NAT to the internet.**
- `nslookup google.com` → `DNS A: 173.194.219.101` (a Google address range).
- `nslookup consciousnodesoftworks.neocities.org` → `DNS A: 23.143.32.81`.
- DNS via 192.168.137.1 (ICS DNS proxy) works, so UDP send/receive works too.

Queued:
- `ping google.com` → "NO REPLY" (different wording from IP-ping's "timeout"). Looks like ping
  doesn't resolve hostnames, or its resolve path differs from nslookup's. Check in 1.10.
- `ping http://www.google.com` → "NO REPLY": should reject a URL with a usage error.

## 2026-12-04 00:23 — TCP + HTTP over the internet (11)
- `fetch http://example.com` → `HTTP 200 bytes=577`. TCP handshake, request, response, close all
  work on real hardware through NAT.
- `fetch http://wikipedia.org` → "HTTPS needs TLS (next round)": the site redirects to https and
  SpiralOS says so honestly instead of failing silently.

Ladder complete: link → ARP → ICMP (LAN) → ICMP (internet) → DNS/UDP → TCP/HTTP.

## 2026-12-04 00:29 — first web page rendered: http://info.cern.ch (12)
The first website SpiralOS's browser (Vanta Lite, window still titled "SpiralWeb") loaded on real
hardware was the first website ever. Status line "OK"; heading and "From here you can:" render.

Bugs (Kham's report):
- Not a freeze: **arrow keys scroll** (Kham, 00:31). Mouse-wheel scrolling (and scrollbar drag,
  untested) didn't scroll. §6 asks for wheel + keys + scrollbar: wheel is the gap.
- Can't highlight text: selection was never specified; wishlist, not a defect.
- Big vertical gaps between heading lines and before "From here you can:" (UA margins at bitmap
  font size?): check against Vanta.
- Window title "SpiralWeb" though the engine is Vanta Lite.

## 2026-12-04 00:35 — links followed, FrogFind, three rendering bugs (13–15)
Works:
- First link followed on the real web: info.cern.ch → /hypertext/WWW/TheProject.html ("World Wide
  Web"). Links render in link colour; forward/back buttons active. (13)
- http://frogfind.com/news loads a live news page (FrogFind proxies https sites as plain HTML).
  Status line "Max size": the page passed the browser's size limit, and it showed what it could and
  said why, as §6 asks. Not a hang. (14)

Bugs for 1.10:
1. **Inline links break the line.** "The WorldWideWeb (W3) is a wide-area <a>hypermedia</a>
   information retrieval initiative…" renders as separate lines before/after the link: inline `<a>`
   laid out like a block, or line boxes reset at each inline element. (13)
2. **Scrolled content paints over the toolbar.** Scrolling down, the first line of the page is
   drawn across the back/forward/reload buttons and the address bar: content not clipped to the
   page viewport. (15)
3. **Missing apostrophe:** "the party s majority": probably U+2019 (’) in UTF-8, or `&rsquo;`,
   which the bitmap font/entity subset can't show. Map common typographic punctuation to ASCII. (14)
4. "Max size" limit is small for real pages (FrogFind news hits it): document the number and
   consider raising it now there's /store.
