# 2026-12-05 — an RWKV-7 model chatting with SpiralOS on real hardware
Kham, Toshiba, SpiralOS browser (Vanta Lite) at `http://192.168.137.1:8000`, served by a test fixture on the potato
(`spiral_chat.js`: Node, the studio's unmodified HTMLNLM `rwkv7-engine.js`, model rwkv7-0.1B-g1.Q8_0.gguf).
Photos 01–11: "You: describe pixie", and a long streamed reply (a fish from "Finding Nemo", of the "Toad" family...).
The 0.1B model confabulates freely; the point is the pipe: bare-metal OS, own NIC driver, own TCP/HTTP, own browser,
streaming page, own inference engine.

Measured: the streamed page loaded and the status line reads OK, so the fixture's once-a-second keepalive byte
kept SpiralOS's 5 s receive timeout from firing. Long replies render fine (curly apostrophes in "Pixie's" display;
only typing an apostrophe is broken, see 2026-12-05_toshiba-httpd/NOTES.md).
