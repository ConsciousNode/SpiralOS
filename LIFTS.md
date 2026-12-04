# SpiralOS 1.7.1 "Bring Your Own" — Provenance & Lifts (LIFTS.md)

**Studio:** ConsciousNode SoftWorks · **Licence:** MIT (from the bottom up, zero third-party runtime dependencies, offline).

## 1. Third-Party Story Files (MIT License)
- **`games/zork1.z3`** & **`games/ZORK-LICENSE`**: Zork I (Infocom / `historicalsource/zork1`, MIT License, Nov 2025). Retained from SpiralOS 1.6.
- **`games/zork2.z3`** (`92,524 B`, sha256 `3ae7d5558943e9721f3e4b273c8a7faec1a03a604e1ae4ee1cde472c21cb24ac`) & **`games/ZORK2-LICENSE`**: Zork II (`historicalsource/zork2`, commit `3da9661098809788a99cef00f00c865c6c204f96`, MIT License, Nov 2025). Shipped on SpiralFS at `/games/zork2.z3` and `/games/ZORK2-LICENSE`; no box art, logos, or trademarks used.
- **`games/zork3.z3`** (`87,984 B`, sha256 `b637a242865d059890184164ce8dec28554cc80901dcbf26c740b2d1ed0d4eb8`) & **`games/ZORK3-LICENSE`**: Zork III (`historicalsource/zork3`, commit `3ec9ed412b5f3cafe65d83c727d07db1fe4a86a8`, MIT License, Nov 2025). Shipped on SpiralFS at `/games/zork3.z3` and `/games/ZORK3-LICENSE`; no box art, logos, or trademarks used.
- **No third-party music shipped:** All `.mod` files used in verification are generated procedurally in `tests/mod-oracle.js`.

## 2. Clean-Room Implementations & Inline Labels (SpiralOS 1.7 / 1.7.1)
All new 1.7/1.7.1 code was written from scratch against public hardware/format specifications (Microsoft FAT32 `fatgen103`, Z-Machine Standards Document 1.1, Creative Sound Blaster 16 Hardware Programming Guide, Intel 8237A DMA Datasheet, ProTracker 2.3D MOD Format Specification):
- **`os/fat.sp`**: Clean-room FAT12/16/32 + VFAT LFN driver.
- **`os/audio.sp`**: Clean-room 8-channel 8/16-bit 22,050 Hz stereo PCM mixer & tone synthesizer.
- **`os/apps/app_tracker.sp`**: Clean-room 4-channel ProTracker MOD player.
- **`os/apps/app_zork.sp`**: Extended from SpiralOS 1.6's clean-room v3 interpreter to full v3/v4/v5/v7/v8 (1.7.1: pristine-story `@verify` checksum computed before header init / dynamic writes).
- **`tools/patch_17_hosts.py` -> Inline additions in `hummingbird.html`, `tabcomp.html`, `triton/spiralos-triton.html`**:
  - Labeled `[INLINE: SpiralOS 1.7 Disk Tray UI & Host FAT Image Builder (tools/patch_17_hosts.py)]` (1.7.1: `walkDir` `DataView` fix for `extractTrayFatFiles`)
  - Labeled `[INLINE: SpiralOS 1.7 Sound Blaster 16 + 8237 Slave DMA]` in `hummingbird.html`
  - Labeled `[INLINE: SpiralOS 1.7 TabComp PCM Audio & Disk 2]` in `tabcomp.html`
  - Labeled `[INLINE: SpiralOS 1.7 Triton Disk 2 (Ports 28-29) & PCM Audio (Ports 30-32)]` in `triton/spiralos-triton.html`
- **Independent Test Oracles (written from specifications without reading OS code):**
  - `tests/fat-oracle.js` (Jaccard vs `os/fat.sp`: `0.100`)
  - `tests/audio-oracle.js` (Jaccard vs `os/audio.sp`: `0.142`)
  - `tests/mod-oracle.js` (Jaccard vs `os/apps/app_tracker.sp`: `0.096`)
  - `tests/zmachine-oracle.js` (Jaccard vs `os/apps/app_zork.sp`: `0.059`)
  - `tests/zmachine-asm.js` (clean-room Z-Machine v4/v5/v7/v8 assembler; 1.7.1: added post-mutation `@verify` test case)

## 3. Host Page Diffs Summary (1.6.1 -> 1.7.1)
- **`index.html`**: Fixed unescaped quotes in `/docs/README.txt`, updated embedded 1.7.1 sources and version strings via `tools/build_station.py`.
- **`hummingbird.html`**: Added 8237 slave 16-bit DMA (`0xC0..0xDF`, page `0x89..0x8B`), Sound Blaster 16 (`0x224..0x22F`, IRQ 5, `pcmCapture`), Disk 2 (`disk2Image`, `INT 13h` `AH=41h/42h/43h/48h` on drive `0x81`), and Disk Tray UI (`window.spiralDiskTray`, 1.7.1 `walkDir` fix).
- **`tabcomp.html`**: Added Disk 2 (`loadDisk2Image`/`ejectDisk2Image`, syscalls `37..39`), PCM audio (`TabCompSound`, syscalls `40..41`, `pcmCapture`), fixed `case 36` reboot copy to `2880*512`, and added Disk Tray UI (`window.spiralDiskTray`, 1.7.1 `walkDir` fix).
- **`triton/spiralos-triton.html`**: Added Disk 2 Unit 1 (`Ports 28..29` + `17..20`) and PCM audio (`Ports 30..32`, `pcmCapture`) in both `TritonCPU` and `TritonWASM` (WAT + JS host triggers), plus Disk Tray UI (`window.spiralDiskTray`, 1.7.1 `walkDir` fix).

---

## 4. SpiralOS 1.8 "Full Send" (§1–§4) Provenance & Host Changes
All 1.8 code was written clean-room from public specifications and datasheets (zero code copied from Linux, BSD, QEMU, or any GPL driver):
- **Specifications referenced:**
  - Z-Machine Standards Document 1.1 (§7 Output Streams, Stream 2 transcript & Header Flags 2 bit 0)
  - PCI Local Bus Specification Rev 2.2/3.0 (Configuration Mechanism #1 `0xCF8`/`0xCFC`, Type 0 & Type 1 bridge headers, write-all-ones BAR sizing)
  - Realtek RTL8139C(L)/RTL8139D(L) Datasheet (single RX ring `RBSTART`/`CAPR`/`CBR`, 4 TX descriptors `TSAD`/`TSD`, `IDR0..5`, `CR`/`RCR`/`IMR`/`ISR`)
  - Realtek RTL8101E/RTL8102E/RTL8169S Datasheet (TX/RX 16-byte descriptor rings `TNPDS`/`RDSAR`/`TPPoll`, `OWN`/`EOR`/`FS`/`LS` flags, `TCR` chip version XID, `PHYAR`/`PHYStatus`)
  - IETF RFC 826 (ARP), RFC 791 (IPv4), RFC 792 (ICMP), RFC 768 (UDP), RFC 2131 (DHCP), IEEE 802.3 (`0x88B5` local experimental EtherType)
  - Intel High Definition Audio Specification Rev 1.0a (`GCTL.CRST`, `STATESTS`, CORB/RIRB rings, verb/widget graph discovery, Pin Configuration Default, EAPD, Output Stream `SD0` BDL + IOC)
- **New SpiralOS modules:**
  - `os/textview.sp`: Shared 1,000-line scrolling TextView GUI component (ABI slots `79..89`, used by Shell in `os/apps1.sp` and Zork in `os/apps/app_zork.sp`)
  - `os/apps/app_eth.sp` (SAPP v2 `/apps/eth.spir`, proxied by `os/eth.sp`): Unified Ethernet layer (RTL8139 + RTL8169/8101E/8168) + ARP/IPv4/ICMP/UDP/DHCP + `/etc/net.conf` static fallback + StudioNet-over-Ethernet (`0x88B5`)
  - `os/apps/app_hda.sp` (SAPP v2 `/apps/hda.spir`, proxied by `os/audio.sp`): Intel HDA 1.0a controller & generic codec graph-walk driver (SB16 probed first, then HDA)
- **Host page changes (`tools/patch_18_hosts.py`):**
  - `hummingbird.html`: Added `ClipboardDevice` (`0x02B0..0x02B4`), upgraded `PCIBus` with PCI-to-PCI bridge (`00:03.0` -> Bus 1), Intel HDA (`00:04.0`), bridged NIC (`01:00.0`), and generic BAR sizing; added `RTL8139Device`, `RTL8169Device`, `VirtualEthLAN`, independent `VirtualLanRouter` (Jaccard vs `os/apps/app_eth.sp`: `0.023`), `IntelHDADevice` + documented 4-widget codec + Web Audio output, and toolbar controls (`#sel-nic-mode`, `#sel-audio-mode`, `#btn-clip-sync`).
  - `tabcomp.html`: Added `ClipboardDevice` via TC-32 syscall `42` (`hostClipboard`, `getHostClipboard`/`setHostClipboard`, RAM-bounded to guest-passed pointer).
  - `triton/spiralos-triton.html`: Added `ClipboardDevice` via Ports `33..35` (`clipAddr`/`clipLen`/`clipCmd`, `getHostClipboard`/`setHostClipboard`).
- **Frozen files untouched:** `tests/harness.js` and all existing test files are unchanged.

---

## 5. SpiralOS 1.9 "Home" Provenance, Vanta Lifts & Host Changes

### 5.1 Lifts from ConsciousNode's Vanta (`vanta/index.html`, commit `6273ffd`, MIT)
All lifts are labeled inline in `os/apps/app_browser.sp` AND preserved verbatim in the on-disk `/src/app_browser.sp` copy inside `spiralos.img`:
- `os/apps/app_browser.sp` (`is_void_tag`, `is_p_close_tag`): lifted from `vanta/index.html:639-670` (`VOID_ELEMENTS`, `P_CLOSING_BLOCKS`).
- `os/apps/app_browser.sp` (`decode_entities`): lifted from `vanta/index.html:801-822` (`decodeCharacterReferences`, documented subset: `&amp;`, `&lt;`, `&gt;`, `&quot;`, `&apos;`, `&nbsp;`, decimal & hex numeric references).
- `os/apps/app_browser.sp` (`parse_html_doc`): lifted from `vanta/index.html:872-2840` (`HTMLTokenizer` & `HTMLTreeBuilder`: implied `html/head/body`, auto-closing `p` at `vanta/index.html:1966`, auto-closing `li`, comments, doctype, `<style>` rawtext).
- `os/apps/app_browser.sp` (`parse_color`, `apply_decl`, `match_compound`, `calc_spec`, `match_selector`, `parse_css_sheet`, `compute_all_styles`): lifted from `vanta/index.html:717-799`, `3613-5045`, and `UA_STYLESHEET` at `vanta/index.html:4350-4384`.

### 5.2 Clean-Room Implementations from Public Specifications
- **BMP Decoder (`os/apps/app_desk.sp`):** Microsoft published `BITMAPFILEHEADER` / `BITMAPINFOHEADER` docs (uncompressed `BI_RGB` 1/4/8/24 bpp, top-down & bottom-up).
- **HDA 1.0a Driver & `hdadump` (`os/apps/app_hda.sp`):** Intel High Definition Audio Specification Rev 1.0a (STATESTS enumeration, AFG/widgets, short/long connection lists with ranges, BFS path discovery, EAPD `0x70C`, jack-sense `0xF09`).
- **TCP/DNS/HTTP (`os/apps/app_eth.sp`):** RFC 9293 (TCP), RFC 6298 (RTO/backoff), RFC 1035 (DNS), RFC 9110 & RFC 9112 (HTTP/1.1).
- **Independent Oracles & Mechanical Independence (7-gram token-shape Jaccard, `< 0.15` required, renamed copy `= 1.000`):**
  - `tests/bmp-oracle.js` vs `os/apps/app_desk.sp`: `0.115`
  - `tests/hda-oracle.js` vs `os/apps/app_hda.sp`: `0.053`
  - `tests/vanta-layout-ref.js` vs `os/apps/app_browser.sp`: `0.117`

### 5.3 Host Page Changes (`hummingbird.html` only)
- Added `#sel-hda-codec` (`default`/`laptop`) and `#btn-hp-jack` (`HP: Out`/`HP: In`) toolbar controls.
- Extended `IntelHDADevice` with `"laptop"` codec model (VID `0x10EC0269`, widgets `2..9`, long-form range connection list on selector `6`, EAPD on speaker pin `7`, presence detect on HP pin `8`), `setHeadphonePlugged()`, `loadCodecGraph()`, and `verbLog`.
- Extended `VirtualLanRouter` with DHCP Option 6 (DNS `10.0.2.1`), independent RFC 1035 DNS server (documented `.local` zone), independent RFC 9293 TCP stack + RFC 9110/9112 HTTP/1.1 server (ports 80/9000/9001), and seeded `setImpairment()` + `tick()`.
- **Frozen files untouched:** `tests/harness.js` and every existing test file are unmodified.
