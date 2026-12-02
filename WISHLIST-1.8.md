# SpiralOS 1.8 wishlist

Started 2026-12-01 by Kham and Ed, from the 1.7.1 baseline.

**Baseline:** SpiralOS 1.7.1 (commit f104e0f). What 1.7.1 ships: loadable SAPP apps, /shelf second disk (FAT12/16/32 + LFN), full Z-machine (v3/v4/v5/v7/v8), ProTracker MOD player, real SB16 audio on Hummingbird, real USB boot on the Toshiba. What it doesn't: real NIC driver, real HDA audio on x86 hardware, SCUMM engine.

---

## 1. PCI enumeration (prerequisite)

**Problem.** The x86 core uses PCI config mechanism #1 today, but only for the VBE framebuffer (one known device, hardcoded). There's no general bus walk.

**Want.**
- Walk Bus 0 at boot: for each function, read vendor/device ID via config mechanism #1 (`0xCF8/0xCFC`). Unknown IDs are silently skipped; no hang, no crash.
- Expose the scan results to the SPIR layer via `SYS_PCI_FIND(vendor, device)` → BAR0 address or -1.
- Rewrite the existing VBE probe to use this path.

**Controls.**
- An unknown (all-0xFF) slot returns -1 from `SYS_PCI_FIND`. The machine still boots.
- Known device (VBE framebuffer: `1234:1111`) is found correctly.

---

## 2. Real NIC driver: Realtek RTL8139

Surfaced 2026-12-01 from the Toshiba `lspci` session. The Toshiba has a `RTL810xE` (PCI-Express Fast Ethernet); the Hummingbird emulator exposes StudioNet at `0x2A0`.

**Problem.** `hal_net_*` on real x86 hardware currently goes nowhere — StudioNet is a browser `BroadcastChannel` trick, invisible to real hardware. The Toshiba's NIC sits unused.

**Want.**
- Target the **Realtek RTL8139** family (8139C/D register set). It's the most documented NIC on earth, what QEMU emulates by default, and what the RTL810xE is a PCI-E descendant of; a large fraction of real hardware from ~1999–2010 responds to this driver.
- At boot (after PCI enumeration, §1): probe for `10EC:8139` on the PCI bus. On match, `hal_net_send/recv/info` uses the RTL8139 backend. On no match and no StudioNet, `hal_net_info` returns "no NIC" and the net stack stays silent. StudioNet path is unchanged for Hummingbird and TabComp.
- Minimal path: TX (write to send buffer, trigger send), RX (poll receive ring, copy frame, advance pointer). IRQ-driven receive is optional for the initial pass.

**Controls.**
- SpiralChat and all StudioNet services still work in Hummingbird (StudioNet path unchanged).
- On the Toshiba: `ping` from the shell reaches a known LAN host.
- A malformed or oversized incoming frame does not hang or corrupt memory.

**Note.** RTL8139 covers a large fraction of hardware and every common emulator. The RTL810xE on the Toshiba is different silicon, but the experience of writing the 8139 driver transfers.

---

## 3. Real audio driver: Intel HDA

Surfaced 2026-12-01 from the Toshiba `lspci` session. The 1.7 delivery explicitly notes: *"On hardware without a Sound Blaster 16 (e.g., Intel HDA / AC'97 on the Toshiba), `SYS_AUDIO_INFO(0)` returns `0` and `SYS_AUDIO_WRITE` returns `-1` honestly."*

**Problem.** The Toshiba has an Intel 82801I HD Audio controller; SpiralOS can't use it. The MOD player, Zork bleeps, and any future game audio are silent on real x86 hardware.

**Want.**
- Target the **Intel HDA controller spec** (not a specific codec — HDA is a standard; one controller driver covers essentially every machine built after 2004, including the Toshiba's 82801I and the Hummingbird emulator if it gains HDA).
- At boot (after PCI enumeration, §1): probe for class `04:03` (HDA) on the PCI bus. On match, initialise the CORB/RIRB ring buffers, enumerate codecs, pick the first output DAC widget.
- Minimal output path: `hal_audio_write` streams PCM into DMA BDL (Buffer Descriptor List) entries at the same 22,050 Hz stereo 16-bit format the existing mixer already produces. No new API; the SPIR layer already calls `SYS_AUDIO_WRITE`.
- No audio input required for the initial pass.

**Controls.**
- SB16 path in Hummingbird is unchanged (SB16 probe runs first; HDA probe only if SB16 absent).
- On the Toshiba: a tone or short sample plays through the speaker without corrupting the framebuffer or hanging.
- `SYS_AUDIO_INFO(0)` returns a non-zero sample rate when HDA initialises successfully.

**Note.** HDA and RTL8139 both depend on §1 (PCI enumeration). They are otherwise independent.

---

## 4. SCUMM engine (carry-forward from 1.7 spec)

The 1.7 spec stated: *"A clean-room SCUMM engine comes in a later round."* The goal: SpiralOS can run classic LucasArts-style adventure games from files the user brings on `/shelf`. No copyrighted data shipped; people bring their own.

**Scope.** SCUMM versions 1–5 (Maniac Mansion through Day of the Tentacle). No SCUMM 6+ for the initial pass.

**Needs (to be specced properly when this round opens).**
- Script VM: opcodes, actor system, room loading, verb UI, inventory.
- Audio: iMUSE MIDI or ADL (OPL2/3) music via HDA (§3) and digital SFX via the existing mixer.
- Runs from `/shelf`; no install step.

**This entry is a placeholder.** Full spec comes from Kehai when the round opens.

---

## 5. Network setup that tells you what's going on (from Kham, 2026-12-02)

Surfaced on the Toshiba (real-hardware test 9). The cable went straight to another laptop with no DHCP server,
and all `ifconfig` could say was `ip=0.0.0.0`. Nothing said why, or what to do next.

**Want:**
- **A Network settings app (or a first-time wizard)**:
  - card, link and speed;
  - DHCP or a fixed address, chosen with buttons rather than by hand-writing `/etc/net.conf`;
  - a "test" button that pings the gateway and says in plain words what worked.
- **Plain-language status:** "Cable connected, but no DHCP server answered. Are you plugged into a router? Set an
  address by hand?" rather than a silent `0.0.0.0`. Do the same for no link, ARP timeout and so on.
- **A direct-link mode** for laptop-to-laptop cables: fixed addresses on both ends, with a hint on what to set on
  the other machine.
- Later: Wi-Fi in the same app. The Toshiba's card is an Atheros `168C:001C` (AR242x/AR542x family), a family that
  open drivers have run without loadable firmware.
