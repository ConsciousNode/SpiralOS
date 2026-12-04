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
