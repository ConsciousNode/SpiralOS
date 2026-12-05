# SpiralOS 2.0 wishlist

Started 2026-12-02 by Kham, to follow 1.9.

## 1. Speedster, native
- Port Speedster (the studio's clean-room Flash-style animation studio, accepted at round 2.2) to run natively on
  SpiralOS as an app: drawing, the timeline, tweens and playback.
- Speedster today is one HTML file of JavaScript. A native port means rewriting it in SpiralC, or giving SpiralOS a
  way to run it. Decide which when the round opens.

## 2. A Speedster player inside Vanta
- Once Vanta is SpiralOS's native browser (1.9 wishlist §2), give it a **built-in Speedster player**, so a page can
  embed a Speedster animation and it plays inline, the way browsers once played Flash.
- It plays Speedster's own document format. There's no third-party plug-in code, and no Flash `.swf` support unless
  that's specced separately and clean-room.

## 3. A spreadsheet
Added 2026-12-03 by Kham. SpiralOS has a calendar (Clock & Calendar) but no spreadsheet. TritOS has one: "Sheet",
app 9 of the Triton desktop 1.1, with a 10×30 grid, formulas, `SUM`/`MIN`/`MAX`, and `#DIV/0!` and `#CYCLE!` errors.
- A native SpiralOS spreadsheet app, written in SpiralC and loaded as a SAPP. Built on demand like every app after
  1.10.
- At least TritOS Sheet's features: a cell grid, formulas with cell references, `SUM`/`MIN`/`MAX`, cycle and
  divide-by-zero errors, and saving.
- Files open from `/store` and `/shelf`. Plain CSV in and out would let other computers read them too.
- Consider lifting TritOS Sheet's formula evaluator (labelled, per the inline rule) rather than writing a second one.
  Its 100-sheet test can come along as a differential check.

## 4. A MUD client
Added 2026-12-03 by Kham. MUDs (multi-user dungeons) are text worlds that run on someone else's server. They're
still active in 2026: BatMUD and MUME are even on Steam. To play, SpiralOS only needs a client, not an engine.
- **Already there:** TCP and DNS (1.9), and the scrolling text view with scrollback and copy (1.8).
- **To add:**
  - telnet option negotiation (the IAC bytes; politely refusing what we don't support is fine);
  - ANSI colour and the common text attributes;
  - a host/port prompt and a saved list of worlds;
  - line input with history;
  - optional logging to `/store`.
- **Nice later:** the common MUD protocols (GMCP/MSDP status data, MCCP compression), triggers and aliases.
- No TLS needed for most MUDs: they speak plain telnet. A world that requires TLS waits for the TLS round.
- On real hardware it needs a wired connection until Wi-Fi exists. Test transmit on the Toshiba first.
- Tests: a local test server (in the router, like 1.9's HTTP) that plays scripted sessions with negotiation and
  colour edge cases, plus an independent telnet/ANSI parser in `tests/` to compare against.

## 5. Installing apps, browser comforts, and a Downloads folder
Added 2026-12-05 by Kham, after 1.10.2 browsed the real internet on the Toshiba.
- **Already there:** `fetch [-v] <url> [file]` saves to disk (1.10.2); 18 apps ship as `/src/app_*.sp` and build on
  first launch, rebuilding when their source changes (1.10); `cc` rebuilds the OS from source.
- **An installer.** A command (e.g. `install <url>`) that fetches an app's source, compiles it with the in-OS
  compiler, and registers it so the launcher shows it. The launcher list stays a file, not a hard-coded table.
  Also: `uninstall`, and a list of what's installed and from where (URL and source hash).
  Failure must be safe: a source that doesn't compile is refused and nothing in the launcher changes.
- **Big downloads.** `fetch` keeps at most 32 KB of a response today (`http_get_url(..., 32768)` in `app_eth.sp`),
  so most Z-machine games (Zork I is 86 KB) can't be fetched whole. Stream the body to disk in chunks up to the
  free space, show progress, and refuse (not truncate) when it won't fit. Test: a 500 KB file whose hash must match.
- **A `/downloads` folder.** `fetch` with no file name, and anything saved from the browser, goes there by default.
- **Browser comforts:** back and forward, mouse-wheel and PgUp/PgDn scrolling, text selection and copy,
  a visible loading/progress line, bookmarks, history, "save page/link as" into `/downloads`, and clear error pages
  (403/404/connection refused/DNS failure) instead of a bare "HTTP err".
- Plain HTTP only until a TLS round. On real hardware, test from a plain-HTTP server on the wired link first.
- Tests: a local server in the router that serves an app source (good, broken and oversized), plus pages that
  exercise each browser comfort; the installer's positive control is a source with a compile error that must be refused.

## 6. HTTPS, real page rendering, and JavaScript
Added 2026-12-05 by Kham. Probably best as their own rounds, in this order: TLS, then layout, then scripting.
- **TLS (HTTPS):** TLS 1.2 and 1.3 client. That needs:
  - the ciphers: ChaCha20-Poly1305 first (fast without AES hardware; the Core 2 has no AES-NI), AES-GCM second;
  - key exchange: X25519;
  - certificate checks: RSA and ECDSA (P-256) signatures, the chain up to a bundled root store, hostname and dates
    (the RTC gives the date);
  - randomness: no RDRAND on the Core 2, so an entropy pool from timer jitter and interrupt timing, documented
    honestly.
  - Tests: published test vectors for every primitive (RFC 8439, RFC 7748, NIST), plus an independent second
    implementation in `tests/` to compare against. Positive controls that must fail: an expired cert, a wrong
    hostname, a self-signed cert, a broken chain, a tampered record. A connection that fails verification is refused
    and says why; there is no silent "accept anyway".
- **General rendering:** grow the 1.10.2 IFC layout into block and inline layout, the CSS box model, the common
  selectors and cascade, images (at least GIF/PNG), and tables. The Vanta layout reference stays the oracle, as it
  was for 1.10.2.
- **JavaScript:** a small interpreter for a defined subset first (no JIT), with a minimal DOM: enough for forms,
  menus and simple page scripts. The subset is written down; anything outside it fails visibly, not silently.
  Tests: a conformance corpus per feature, compared against a reference engine on the host.
- Budget: say up front if any of this can't fit the module or memory limits, and leave it failing rather than
  trimming checks to fit.

## 7. North star: the studio's own web, in the studio's own OS
Added 2026-12-05 by Kham: one day the browser renders the studio website and the whole catalogue.
This is a goal to measure against, not a spec. Suggested ladder, each rung a real test corpus (saved copies of the
actual pages, hashed):
1. **The website:** consciousnode.github.io, the Neocities site, Kehai's Studio index, the org README pages.
   Mostly HTML and CSS; needs §6 TLS and layout. Score: pages that render, compared with Vanta.
2. **Text and form apps from the catalogue:** pages that are DOM, forms and plain script. Needs the §6 JS subset.
3. **Canvas apps:** Canvas 2D, typed arrays, `requestAnimationFrame`, timers. Most of Kehai's Studio lives here.
4. **Sound apps:** Web Audio (the music family). Needs the HDA driver behind it.
5. **The heavy end:** WebGL/Three.js, WASM, workers. Stated as out of reach until it isn't.
Each round reports how many pages on each rung work, from a script, never typed by hand.
