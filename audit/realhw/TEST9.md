# Real-hardware test 9: SpiralOS 1.8 (step 4) on Kham's Toshiba (2026-12-02)

Image: `delivery-1.8/spiralos-1.8-step4.img` (sha256 `4c822a3d…`), written to USB. Reported by Kham at 04:58 ET,
recorded by Kehai.

| Area | Result |
|---|---|
| `lspci` | **Works:** "brought up a list". The exact lines aren't recorded yet. |
| `ifconfig` | **Finds the Ethernet card** ("brought up the ethernet card"). Whether it showed link, speed and a DHCP address isn't recorded yet. |
| `ping 127.0.0.1` | 3 timeouts. **Not a valid test:** the 1.8 stack has no loopback interface, so 127.0.0.1 goes nowhere. A ping to the LAN gateway with a cable plugged in is the real test, and it's pending. |
| `audio` | `no audio`. Matches the QEMU `intel-hda` failure in `audit/kehai-1.8/AUDIT.md`: the HDA driver works only on Hummingbird's own model so far. |

## Photos (05:17 ET): `test9/lspci-1.jpg`, `lspci-2.jpg`, `ifconfig.jpg`
- **`lspci` lists the whole Toshiba bus, bridges followed.**
  - The GM45 host bridge `8086:2A40` and graphics `2A42`/`2A43`.
  - ICH9M: USB `2934–293A`, HDA **`00:27.0 8086:293E`**, PCIe root ports `28.0/28.1/28.4`
    (`2940/2942/2948`), PCI bridge `30.0 2448`, LPC `2919`, SATA `2929`, SMBus `2930`.
  - Behind the root ports: **`02:00.0 10EC:8136 RTL8101E`** and **`03:00.0 168C:001C`**. The second is the Wi-Fi
    card, an Atheros AR242x/AR542x-family PCIe chip. That family has been run by open drivers without loadable
    firmware, which matters for "MIT from the bottom up".
- **`ifconfig`:** `RTL8169 00:1E:33:9D:27:15 spd=100 ip=0.0.0.0 gw=0.0.0.0 rx=68 err=0`.
  - The 8101E is driven: it reports its MAC and a 100 Mb link, and it has **received 68 frames with no errors**.
  - **DHCP didn't complete:** there's no address.
  - **Correction (Kham, 05:20):** the cable ran straight to his other laptop (Windows), not to a router. There was no
    DHCP server on that link, so `ip=0.0.0.0` is the expected result, not a bug.
  - The 68 frames are that laptop's own traffic, received correctly. **Transmit on the 8101E is still untested.**
    Next, when a router is handy: DHCP, then a ping to the gateway. Or a direct link with fixed addresses on both
    ends.
- **`audio`:** `no audio` on the ICH9 HDA, as on QEMU's ICH6.
