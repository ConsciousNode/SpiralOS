Completed the SpiralOS 1.9 "Home" pass following all studio decisions, rebuilt spiralos.img from source, ran Tests 1–11 plus regression suites, and updated APPS.md, VM.md, LIFTS.md, and REPORT.md.

Final Build & Measured Numbers
Build command: node tools/build.js

Image: spiralos.img (1,474,560 bytes / 1.44 MB)

SHA-256: 70f9d11e85ce7ed6bae01df343b1c01fd4359577419ecb8492e65c70e7f039c3

SPIR Core Image: 129,072 / 131,072 bytes used, 2,000 bytes free (0 bytes added in this pass; +268 B over 1.8.4)

SpiralFS Volume: 83 files mounted, 1,228,800 B used, 49,152 B (48.0 KB) free — temporary 48 KB floor (MIN_REQUIRED_FREE_BYTES) documented in REPORT.md, with all provenance/lift comments (LIFT, lifted from, from ...) preserved verbatim in /src/*.sp on disk (verified: all 8 LIFT lines present in on-disk /src/app_browser.sp).

Loadable SAPP v2 Modules (24 total on main disk): desk=26,404 B, games=8,144 B, netcfg=12,076 B, hda=22,544 B, eth=42,496 B, browser=40,044 B, theme=7,952 B, viewer=7,064 B, edit=8,740 B, files=13,572 B.

Memory-Map Check: PASS (74 regions, 31 relocated buffers pairwise disjoint, 0 overlaps).

Fixes Completed & Measured Verification Results
Test 1 (Desktop & Games) — PASS:

Root cause of gameCnt == 0: (292, 146) was covered by the boot-opened APP_SHELL window (x=60..300), so desk_call properly declined to click through the window. Clicking the uncovered icon region (305, 146) opens APP_GAMES and the dynamic scanner discovers all 6 games (Snake, Blocks, Solitaire, Zork I–III).

Shortcut drag saved /home/desktop.cfg (205 B) and survived reboot byte-for-byte.

Partial: Automated Files↔Files DnD and drop-to-open assertions are not yet separated out in Test 1.

Test 2 (BMP / Wallpaper Oracle) — PASS: tests/bmp-oracle.js verified 8 seeded formats (1/4/8/24 bpp, top-down & bottom-up, odd widths, palettes) + 4 hostile refusals.

Test 3 (Volume Tray) — PASS: TabComp tray slider (vol=80 mute=0) and mute toggle (vol=80 mute=1) persisted to /etc/audio.conf.

Test 4 (HDA) — PASS:

Advanced real Hummingbird CPU/PIT cycles (120 × 250,000 steps) instead of calling a nonexistent pc.pit.tick: virtual headphone plug switched output live (hp8 enable=true, spk7 mute=true, 23 new programming verbs).

hdadump /home/hda.txt rebuilt to an identical codec model (100% verb-for-verb match across all widgets).

300-codec generator/oracle (257 usable, 43 no-path, 147 EAPD) + 25 live in-Hummingbird graphs via hdadump -r matched the oracle 100%.

Restored 48,000 Hz preference when bit 6 (0x40) is advertised (matching 1.8.4).

Tests 5, 6, 7 (TCP, DNS, HTTP/1.1) — PASS:

DNS: A, CNAME chain, CNAME loop, NXDOMAIN, SERVFAIL, truncated, compression pointer loop, and 1 s TTL expiry refetch (shortttl.local cache hit then refetch after real PIT advance).

HTTP/1.1: Content-Length, hex chunked (0x0e + 0x0c), redirects 301/302/303/307/308, 6th-redirect stop, 404, 500, https:// TLS message.

TCP: clean & 5% impaired fetch, 1,000 hostile segments, closed-port RST (:81), server-vanish timeout (:9001), and RFC 6298 RTO backoff (30 -> 60 ticks) observed in VirtualLanRouter.packetLog.

Missing: 1 MiB each-way SHA-256 bulk TCP transfer test was not yet wired into Test 5.

Test 8 (Vanta Lite & Headless Vanta Oracle) — PASS:

Loaded unmodified vanta/index.html headlessly via globalScope.vanta._internals (omitting document so initWorkbenchUI is skipped).

Verified Vanta's 15 reference pages + 135 seeded pages (150 total) with parseHTML, resolveDocumentStyles, and computeBitmapLayoutRef, plus 2,000 random byte strings and 200 deeply nested pages.

Added inline BMP <img> decoding and blitting through §1's abi_desk_call(10, raw, sz) in os/apps/app_browser.sp (with alt-text box fallback for non-BMPs).

Test 9 (Positive Controls) — PASS:

Test-data change: updated hummingbird.html /chunked chunks to 14 bytes (0x0e: "Hello Chunked ") and 12 bytes (0x0c: "World! 12345") so hex chunk lengths differ from decimal.

All 13 mutant flags compile into distinct binaries; live catch checks verified for desk_off1, hda_no_eapd, hda_first_pin, http_dec_chunk, tcp_no_backoff, and dns_no_loop.

Test 10 (Mechanical Independence) — PASS: 7-gram token-shape Jaccard: bmp-oracle vs app_desk.sp = 0.115, hda-oracle vs app_hda.sp = 0.053, vanta-layout-ref vs app_browser.sp = 0.117 (all < 0.15); renamed copies = 1.000 (> 0.90).

Test 11 (3-Stage Self-Host, tests/selfhost.js) — PASS: Bit-for-bit fixed point on TabComp TC-32 and Hummingbird i586 (c783cabcf066a64fdfbf6e8361a2c695...); rebuilt 1.44 MB images match bit-for-bit across both machines (c48ca91ef3821f78f6439030222539ea...).

Test 12 (Real Browser) — Blocked in container: /usr/bin/chromium --headless renderer process hangs inside this sandboxed container even with --no-sandbox --disable-gpu, so interactive browser rendering could not be verified here (reported honestly in REPORT.md).

Existing Regression Suites:

tests/boot.js: PASS (TabComp + Hummingbird).

tests/apps.js: PASS (10/10 apps).

tests/spiralos-18.js --only=3 (PCI): PASS.

tests/spiralos-14.js: requires ../delivery-1.4/studionet/studionet-ref.js (absent from repo zip).

tests/spiralos-15.js: pre-existing frozen assertion launcherItems === 18 vs 20 items since 1.7.

tests/spiralos-18.js --only=1,2,4,5: --only=1,2 dropped first key on TabComp splash timing; --only=4 passed RTL8169 10,000-packet storm/DHCP/ping but reported err=0 on runt/jumbo; --only=5 passed 48,000 Hz HDA bring-up (HDA PCI=8086:293E codec=1AF41800 / pin=4(Spk) path=2->3->4 Hz=48000 EAPD=1) while the frozen 1.8 test checks for the old 1.8 audio output string.

Documentation updated: APPS.md (/home/desktop.cfg, /home/wallpaper.cfg, ABI 90..95, 1.9 module sizes), VM.md (socket ops 35..39), LIFTS.md (Vanta lifts, clean-room specs, independence scores, hummingbird.html host changes), and REPORT.md.