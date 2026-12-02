# Real-hardware test 9: SpiralOS 1.8 (step 4) on Kham's Toshiba (2026-12-02)

Image: `delivery-1.8/spiralos-1.8-step4.img` (sha256 `4c822a3d…`), written to USB. Reported by Kham at 04:58 ET,
recorded by Kehai.

| Area | Result |
|---|---|
| `lspci` | **Works:** "brought up a list". The exact lines aren't recorded yet. |
| `ifconfig` | **Finds the Ethernet card** ("brought up the ethernet card"). Whether it showed link, speed and a DHCP address isn't recorded yet. |
| `ping 127.0.0.1` | 3 timeouts. **Not a valid test:** the 1.8 stack has no loopback interface, so 127.0.0.1 goes nowhere. A ping to the LAN gateway with a cable plugged in is the real test, and it's pending. |
| `audio` | `no audio`. Matches the QEMU `intel-hda` failure in `audit/kehai-1.8/AUDIT.md`: the HDA driver works only on Hummingbird's own model so far. |
