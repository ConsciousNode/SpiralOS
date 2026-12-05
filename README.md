# SpiralOS 1.10 — One OS Image for Three Completely Different Machines (and a Real Laptop on the Real Internet)

**Studio:** ConsciousNode SoftWorks · **Licence:** MIT  
**Rules:** Xinu-style from-scratch architecture. Zero external dependencies, fully offline, no external assets, fonts, CDNs, or network calls.

---

> **Where SpiralOS is now: 1.10.3 (2026-12-05).** The tree, `spiralos.img` (sha256 `5125708a…`) and every page are 1.10.3, rebuilt here byte for byte from source. 1.6 to 1.10.3 were built by Gemini Neon and audited by Kehai Interim, with each spec committed before it was sent. Every round's delivery is kept as sent in `audit/neon-*/` or `delivery-*/`, and every audit is in `audit/kehai-*/`.
>
> **1.10 "Capsule Corp" (2026-12-04, [`SPEC-1.10.md`](SPEC-1.10.md)):** room to grow.
> - **Build on demand:** six apps ship prebuilt. The other eighteen ship as source and compile the first time you open them, byte-identical to the studio's compiler, cached and rebuilt only when their source or the compiler changes.
> - **`/store`:** a real FAT32 partition in the spare space of the boot stick. `setupstore` makes it, after proving the disk is the one SpiralOS booted from.
> - **Boots on real BIOSes in QEMU** as a floppy, an IDE hard disk and a USB stick.
> - **Accepted at 1.10.1** ([`audit/kehai-1.10.1/AUDIT-1.10.1.md`](audit/kehai-1.10.1/AUDIT-1.10.1.md)). The 1.10 audit found that `setupstore` could format a disk that wasn't the boot device; 1.10.1 fixed it and proves the boot device first. 1.10.1 also added a small read-only web server (`httpd`), `audio selftest`, and every network and browser fix from Kham's Toshiba. 1.10.2 brought a layout reference built on Ed's real Vanta (with which inline links now flow properly), Edit and Notes prebuilt, GET forms (FrogFind's search box works), a User-Agent, and `fetch -v`. 1.10.3 made SpiralOS able to reassemble its own x86 core again (an assembler table had been silently overflowing since 1.7), and cut the time to the first frame on strict BIOSes by more than half.
>
> **On Kham's Toshiba, Dec 3–4 ([`audit/realhw/`](audit/realhw/)):** SpiralOS went on the internet from real hardware over an Ethernet cable: ping, DNS, then `fetch` with HTTP 200. **The first web page its browser ever loaded was the first website ever, `info.cern.ch`.** It followed links, read live news through FrogFind, browsed textfiles.com, and got its first 403. With 1.10 the internal speaker played for the first time, and the sound switched to headphones when they were plugged in. Then the laptop's sound went noisy, and later silent, across images that had worked before, so the fault is following the laptop's state. 1.10.1's `audio selftest` is the next measurement.
>
> **1.9 "Home" (2026-12-03, [`SPEC-1.9.md`](SPEC-1.9.md)):** a desktop to live in, and a first browser.
> - **A real desktop:** shortcuts you can drag, drop-to-open, a Games folder that scans itself, and BMP wallpapers.
> - **A volume tray**, a **Network app**, and a rewritten **HD Audio driver** that walks the codec's own graph, plus `hdadump` for real machines.
> - **TCP, DNS and HTTP/1.1** on the IPv4 stack, tested to a 1 MiB transfer each way through a virtual router.
> - **Vanta Lite**, a small browser lifted from Ed's Vanta: HTML parsing, the CSS cascade and layout, all in SpiralC.
> - **Accepted at 1.9.2** ([`audit/kehai-1.9.2/AUDIT-1.9.2.md`](audit/kehai-1.9.2/AUDIT-1.9.2.md)) after two fix rounds. 1.9.1 restored five things 1.9 had broken (sound, RTL8169, the first keystroke, scrollback, and a safety check). 1.9.2 made Vanta Lite match Vanta on every §6 property for every element: 135 of 135 seeded pages, with all disagreements on the 150-page corpus listed.
>
> **On Kham's Toshiba with 1.9.1 ([`audit/realhw/`](audit/realhw/)):** sound plays through the headphone jack, the first SpiralOS sound on real hardware. The internal speaker is still silent: the driver drives the pin the codec calls "Speaker", and the sound comes out of the jack, so the speaker needs a different pin or its own amplifier switch. `/shelf` turned out to be the internal SATA disk, not a second USB stick, so `hdadump` can't save there yet. Both are queued for the next round.
>
> **1.8 "Full Send" (2026-12-01/02, [`SPEC-1.8.md`](SPEC-1.8.md)):** text you can keep, plus real network and sound cards.
> - **A shared scrolling text view** for Zork and the shell: scrollback, select and copy, and saved transcripts.
> - **Full PCI enumeration that follows bridges**, so cards behind PCI Express root ports are found. `lspci` lists the bus.
> - **Two Ethernet drivers under one layer:** RTL8139, and the RTL8169 family, which includes the Toshiba's RTL8101E. On top sits a small IPv4 stack with ARP, DHCP and ICMP `ping`, and StudioNet now runs over Ethernet too. `ifconfig` shows the card.
> - **Intel HD Audio**, with a safe default volume and a system master volume and mute (`vol`, `mute` in the shell).
> - **Accepted after four fix rounds** ([`audit/kehai-1.8.4/AUDIT.md`](audit/kehai-1.8.4/AUDIT.md)). On QEMU's own virtual hardware, it got a real DHCP lease and pings over the RTL8139. HDA plays a tone that stops when told to, mute is silent, and volume reaches the samples, measured from QEMU's audio capture.
> - **SCUMM moved out** into its own series of rounds ([`WISHLIST-1.9.md`](WISHLIST-1.9.md) §5). 1.8.3 left an honest start on `/shelf`: a ~40-opcode engine, an OPL2 synth and a full opcode table marking what's done and what's missing.
>
> **On Kham's Toshiba (real-hardware tests 9 and 10, [`audit/realhw/`](audit/realhw/)):** `lspci` lists the whole GM45/ICH9M bus, including the Wi-Fi card. The RTL8101E is driven: its MAC, a 100 Mb link, and frames received with no errors (transmit needs a router to test). The HDA codec doesn't come up on real hardware yet: it stays silent, with no runaway noise. Real-hardware audio and Wi-Fi are on the 1.9 wishlist. Zork I plays. Every bare-metal test so far has booted from one ancient 128 MB USB stick, known in the studio as "ya little shit".
>
> **1.7 "Bring Your Own" (2026-11-27, [`SPEC-1.7.md`](SPEC-1.7.md)):** a second disk (a FAT `/shelf` with a disk tray), the whole Z-machine (versions 4, 5, 7 and 8, plus Zork II and III), and real sound with a tracker. Accepted at 1.7.1 ([`audit/kehai-1.7.1/AUDIT.md`](audit/kehai-1.7.1/AUDIT.md)): all six findings from the 1.7 audit were fixed, and every test change made a test stricter.
>
> **1.6 "Open Shelf" (2026-11-25, [`SPEC-1.6.md`](SPEC-1.6.md)):** loadable apps, real RAM, and Zork I matching a reference interpreter on all three machines. Accepted at 1.6.1 ([`audit/kehai-1.6.1/AUDIT.md`](audit/kehai-1.6.1/AUDIT.md)). 1.6.1 also fixed `shutdown` restarting the Toshiba instead of powering it off (real-hardware test 8).
>
> **1.5 "Make It Real" (2026-11-16):** keyboard control throughout (launcher, window manager, every app), right-click menus, a shared clipboard, scrollbars, a much bigger shell (history, Tab completion, `cp`/`mv`/`rm`/`mkdir`), a real-time clock locked to the 100 Hz PIT, and a clean `shutdown` that saves your work. The whole OS still fits the 128 KB SPIR box, with 536 bytes to spare. Audited ([`audit/kehai-1.5/AUDIT.md`](audit/kehai-1.5/AUDIT.md)): the rebuild is byte-identical, all 15 suites pass, and a 360-program differential compiler fuzz found 0 disagreements. The delivery is kept as sent in [`delivery-1.5/`](delivery-1.5/).
>
> **1.5 on Kham's Toshiba (2026-11-16, [`audit/realhw/TEST6.md`](audit/realhw/TEST6.md)):** it boots, and nearly everything tried works: new folders and files, scrolling, the launcher. Two bugs are open. Space in Notes opens the Open dialog (root cause found: Notes registers its toolbar buttons before its text area). `shutdown` restarts the OS instead of halting (root cause not found yet). The build banner and a few version strings inside the image still say 1.4 or 1.2; the image itself is 1.5.
>
> **1.4 "Daily Driver" (2026-11-14):** Notes, Clock, Solitaire and About join the launcher, SpiralFS grows to 768 KB (sectors 320–1919), and StudioNet moves to 1.0 naming. Fresh-boot saves are checked on TabComp, Hummingbird and Triton by typing through the real UI. Audited ([`AUDIT-1.4.md`](AUDIT-1.4.md)): the follow-up delivery passes every suite, and the audit found the Solitaire solver's WINNABLE/UNWINNABLE verdicts are heuristic, not sound.
>
> **1.3 Triton Core (2026-11-13):** SpiralOS now runs on a third machine, the balanced-ternary **Triton 3.1**. Open [`triton/spiralos-triton.html`](triton/spiralos-triton.html) and it boots the image embedded in the page. The 1.3 image was the 1.2.1 image plus one new record, the Triton Core, in sectors 960–994. Sectors 0–959 are byte-identical to 1.2.1, so on x86 (Hummingbird, real hardware) and TabComp, 1.3 behaves exactly like 1.2.1. Audited ([`AUDIT-TRITON-CORE.md`](AUDIT-TRITON-CORE.md)): an ALU oracle of 39,444 vectors run through the disk had 0 mismatches, and it boots in real Chrome. At 1.3 the root `spiralos.img` and the Build Station were still 1.2.1. Since 1.4, `node tools/build.js` puts the Triton Core into the root image itself.
>
> **1.2.1 (2026-11-12):** PS/2 mouse fixes from the first Toshiba test: packet sync, 9-bit deltas, overflow drop, and 8042 timeouts sized for real hardware. Version strings now say 1.2/1.2.1. See [`CHANGES-1.2.1.md`](CHANGES-1.2.1.md).
>
> **On real hardware (2026-11-12):** 1.2.1 boots from a USB stick on Kham's Core 2 Duo–era Toshiba laptop in Legacy BIOS mode. Display, keyboard and the internal trackpad all work, and Paint paints. A USB mouse (through the BIOS's legacy PS/2 emulation) is still erratic. Paint has no save, Files `[+New]` writes a fixed demo file, and there's no general text editor yet: those are next. An idle soak of about two hours ran without a hang, and with USB first in the boot order it goes from POST to the desktop in under a minute (Kham's report).
>
> **1.2 (2026-11-11):** bare-metal bring-up patch, audited ([`AUDIT-1.2.md`](AUDIT-1.2.md)). Shell and app text stay inside their windows. The PS/2 mouse init does the full 8042 handshake with timeouts. The framebuffer pitch comes from VBE. Every bring-up test fails on 1.1 and passes on 1.2, including against emulated slow controllers, mice that need a reset, and padded scanlines.

## Acknowledgements: standing on the shoulders of KolibriOS

SpiralOS would not exist without **[KolibriOS](https://kolibrios.org)**. It's a complete graphical operating system written in x86 assembly that fits on a single 1.44 MB floppy, and it's one of Kham's biggest inspirations as a developer. KolibriOS proved, beautifully and for years, that a whole desktop OS doesn't need gigabytes. It's a masterclass at every level.

The lineage is direct. The studio built **Hummingbird** so KolibriOS could run in a browser tab, and SpiralOS learned to boot on that same machine. Thank you to the KolibriOS team and contributors, and to MenuetOS, which KolibriOS grew out of. Go try it: it's an art piece.

## 1. Overview

**SpiralOS** is a complete, graphical, self-hosting desktop operating system designed from the first byte to boot and run unchanged from a **single unified 1.44 MB disk image (`spiralos.img`, `1,474,560` bytes)** on three completely different machines:

1. **TabComp™ 1.3 (`TC-32`)**: Our 32-bit RISC fantasy workstation (`16 MiB` RAM, `320×200` 8-bit indexed VRAM at `0x0F0000`, 256-color RGB palette at `0x0FFA00`, 4-channel synth at `0x0FFD20`, and StudioNet MMIO at `0x0FFD40`).
2. **Hummingbird™ 1.1 (`i586`)**: Our real-architecture Intel Pentium (i586) PC emulator (`16–64 MiB` RAM, BIOS boot from Sector 0 at `0x7C00`, 32-bit Protected Mode with 4 MB PSE paging, VBE 3.0 Linear Framebuffer at `0xE0000000`, 8042 PS/2 keyboard & mouse, 8254 PIT, dual 8259A PIC, 8237A DMA + 82077AA FDC floppy controller, and StudioNet NIC on I/O ports `0x02A0..0x02AF` + `IRQ 10`). The same image boots from a USB stick on real x86 PCs in Legacy BIOS mode (see *On real hardware* above).
3. **Triton 3.1 (balanced ternary)**: the studio's ternary computer ([ConsciousNode/Triton](https://github.com/ConsciousNode/Triton)). A small Stage-0 boot ROM finds the Triton Core record (`'TRIT'`) at sector 960 and runs the same SPIR bytecode. The contract is in [`TRITON-CORE.md`](TRITON-CORE.md).

---

## 2. Repository Structure & Deliverables

| File / Path | Description | Size |
| :--- | :--- | :--- |
| `index.html` | **Spiral Build Station** — Single-file IDE, compiler, dual live emulators (TabComp + Hummingbird connected via StudioNet), one-click 1.44 MB floppy `.img` & TabComp cartridge `.html` exporter, and automated §3 self-hosting demo. Its labels still say 1.4; `node tools/build.js` is the reference build | `1,034,146 B` |
| `tabcomp.html` | Patched single-file **TabComp 1.3** adding `StudioNetNIC` (`0x0FFD40`), mouse MMIO (`0x0FFD08`), and SpiralOS disk boot hooks (`19/19` self-tests passing) | `1,459,038 B` |
| `hummingbird.html` | Patched single-file **Hummingbird 1.1** adding `StudioNetNIC` (`0x02A0..0x02AF`, `IRQ 10`) and SpiralOS boot milestone tracking. Upstream [Hummingbird](https://github.com/ConsciousNode/Hummingbird) 1.3 now carries the StudioNet card too, but `tests/boot.js` needs this copy's milestone tracking | `527,730 B` |
| `spiralos.img` | Unified **1.44 MB Bootable SpiralOS Floppy / Disk Image** (`2,880` sectors × `512 B`) that boots unchanged on TabComp, Hummingbird / real x86, and Triton (1.10.3; sha256 `5125708a…`). Partition 1 of a classic MBR covers the image, so it boots as a floppy, a hard disk or a USB stick, and `setupstore` can add a FAT32 `/store` in the stick's spare space | `1,474,560 B` |
| `triton/spiralos-triton.html` | **SpiralOS on Triton 3.1**: the balanced-ternary machine page. It embeds the 1.4 image (the page was frozen for 1.5) and has Import/Export buttons for `spiralos.img` | `1,033,664 B` |
| `triton/spiralos-1.4.img` | Despite its name, a byte-identical copy of the current root `spiralos.img` (1.10.3): `tools/build.js` writes both | `1,474,560 B` |
| `core/core_triton.js` | Native **Triton 3.1 Core** generator (balanced-ternary guest assembly, `core_triton.asm`) | `10,836` trytes (1.5 build) |
| `core/core_tc32.js` | Native **TabComp TC-32 Core** machine-code generator (`1,601` words) | `6,404 B` (binary) |
| `core/core_x86.js` | Native **Hummingbird x86 Core** generator (`512 B` 16-bit Real Mode BIOS bootloader + 32-bit Protected Mode kernel & VM interpreter) | `11,582 B` (binary) |
| `core/x86_asm.js` | Symbolic 16/32-bit x86 machine-code assembler helper | `13,422 B` |
| `compiler/spiralc.js` | Stage 0 **SpiralC** compiler (`.sp` → `SPIR` portable VM bytecode) | `39,230 B` |
| `compiler/spiralfs.js` | **SpiralFS** block filesystem formatter, reader, and writer (`Sectors 320..1919`, 768 KB) | `7,275 B` |
| `os/*.sp`, `os/apps/*.sp` | Complete SpiralOS kernel, SpiralFS driver, StudioNet stack, Theme Engine, Window Manager, Self-Hosting Compiler, and Desktop Applications in Spiral Language (38 files). They compile into one 128 KB `SPIR` image | `495,681 B` |
| `themes/*.thm` | 4 plain-text editable desktop themes (`spiral.thm`, `amber.thm`, `oberon.thm`, `jade.thm`) | `1,075 B` |
| `tools/build.js` | Command-line build script producing `spiralos.img` (and its `triton/` copy) from source | `22,478 B` |
| `tests/*.js` | Headless Node.js verification suites plus the shared `harness.js`. Frozen once accepted; each round adds its own (`spiralos-110.js`, `spiralos-1101.js`, `http10-client.js`, `qemu.js`…) | `38 files` |
| `screenshots/*.png` | Real renderer PNG screenshots captured during headless test runs and audits | `13 PNGs` |

---

## 3. Quick Start (CLI & Browser)

### Build the Unified Image from Source
```bash
node tools/build.js
```

### Run the Core Headless Node.js Verification Suites
```bash
node tests/vm.js           # Spiral VM Conformance (TC-32 Core vs x86 Core)
node tests/boot.js         # Dual-machine boot, milestone audit & PNG screenshots
node tests/selfhost.js     # Full §3 self-hosting edit -> compile -> rebuild -> reboot loop
node tests/apps.js         # Scripted input verification across all desktop applications
node tests/net.js          # TabComp <-> Hummingbird StudioNet Chat, SSP File Beam & Web
node tests/determinism.js  # Bit-identical determinism & TabComp 19/19 regression suite
node tests/spiralos-15.js  # The 1.5 feature suite, with positive controls
node tests/spiralos-18.js  # The 1.8 suite: text view, PCI, NICs, IPv4, HDA, positive controls
node tests/spiralos-19.js  # The 1.9 suite: desktop, wallpaper, volume, HDA, DNS/HTTP/TCP, Vanta Lite
node tests/spiralos-1101.js # The 1.10.1 suite: /store safety, sound tools, SpiralHttpd
node tests/qemu.js         # Real-BIOS boot in QEMU as floppy, IDE disk and USB stick (needs qemu-system-i386/x86_64)
```

### On a real laptop (from the shell)
```
ifconfig / ping <ip|host> / nslookup <host> / fetch http://...   # networking (static IP via the Network app)
httpd on /home                                                   # share /home read-only over HTTP (off by default)
setupstore                                                       # make /store in the boot stick's spare space (asks first)
hdainfo / audio selftest / hdadump -                             # sound diagnostics, paged on screen
```

The full set run in the 1.5 audit (15 suites, logs included) is listed in [`audit/kehai-1.5/AUDIT.md`](audit/kehai-1.5/AUDIT.md).

### Open in Browser
- Open **`index.html`** ("Spiral Build Station") to run both machines side-by-side connected via StudioNet, edit `/src/*.sp` or `/themes/*.thm` live, run the one-click §3 Self-Hosting Demo, or export `spiralos.img` and standalone TabComp cartridges.
- Or open **`hummingbird.html`** and **`tabcomp.html`** in two separate browser tabs, load `spiralos.img` into each, and chat or beam files between tabs over `BroadcastChannel("studionet-v1")`.
- Or open **`triton/spiralos-triton.html`** to boot SpiralOS on the balanced-ternary Triton 3.1.
- Or write `spiralos.img` to a USB stick (Rufus works) and boot a real PC in Legacy BIOS mode. It's been tested on a Core 2 Duo–era Toshiba laptop; see [`audit/realhw/`](audit/realhw/).
