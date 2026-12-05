# 2026-12-05 ~02:55 — httpd on real hardware; hdadump retrieved
Kham, SpiralOS 1.10.3 on the Toshiba, wired to the potato. `hdadump /home/hda.txt`, `httpd on /home`. The Toshiba
was at 192.168.137.142 (static IP not reset; it worked anyway). The potato's browser (Claude desktop app's browser
pane) loaded `http://192.168.137.142/hda.txt`: **first real-hardware serve by SpiralOS httpd.** Text copied from
the page into `hda.txt` here.

## Reading (Kehai)
Measured (capability dump only, no live state):
- Codec 0 = Realtek ALC268 (10EC0268). Codec 1 = 11C11040, a modem function group (TYPE 102): ignore.
- DACs 0x02 and 0x03. Speaker pin 0x14 (DEF 99130110) ← mixer 0x0F ← {0x02, beep 0x1D}.
  Headphone pin 0x15 (DEF 0221101F) ← mixer 0x10 ← {0x03, 0x1D, 0x02}. Mono out 0x16 ← 0x0E ← 0x02.
- Pins 0x14 and 0x15 PCAP=1003C: bit 16 set, so both are EAPD-capable (external-amplifier enable).
- 0x1D DEF=4015812D: the Realtek customisation word (bit 30 set), PC beep enabled (bit 20).

Hypothesis (not measured): the internal speaker sits behind an external amp gated by EAPD on 0x14. EAPD resets to
off on an AFG reset (1.10.1 added a 0x7FF reset), and the 0x0F/0x10 mixer input amps start muted. Either would give a
silent speaker while the headphone path works.

## What the dump can't tell us yet
It reads capabilities, not state. Wanted next: per node, the current amp gain/mute (verb B), pin widget control
(F07), EAPD/BTL (F0C), power state (F05), connection select (F01), and converter stream/format (FA0/F06), dumped
before and after `audio selftest`. Queued for the next SpiralOS round.

## 04:28 — Hi_Kehai.txt, and the apostrophe bug
Kham wrote `/home/Hi_Kehai.txt` on the Toshiba and served it: "Hi Kehai! Youre the best! / Apostrophe doesnt work! /
But this text is coming to you, served directly from SpiralOS. / Hello World!"

Cause (read from source, not yet tested): the x86 core's keymap (`core/core_x86.js`, plainMap) sets a printable
key's key code to its ASCII value. The apostrophe is ASCII 39, and 39 is also the Right-arrow key code
(`plainMap[0x4D] = 39 << 8`). Apps test the key code before the character (e.g. `os/apps1.sp`: `if (vk == 39)` moves the
shell cursor right), so `'` acts as Right arrow and never types. Fix: give printable keys key codes outside the
navigation range, or test the character first; add a test that types every printable ASCII character, plain and
shifted, into the shell and Edit and checks it arrives.
