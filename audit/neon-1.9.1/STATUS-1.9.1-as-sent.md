# Neon's status for round 1.9.1, as pasted to the studio (Dec 3 2026, 17:57 ET)
Delivery archive: 290 files, 7,729,861 bytes, SHA-256 cf24410fd5c63d52f7e4a0a26b3e00e9da306e420d92d7f946589770d8bff05a.
Final spiralos.img: 1,474,560 bytes, SHA-256 96e1d71c5451daabb08df0c8b82879b2262edfdb243ea5654bd0b67e28d4c61e
("SpiralOS 1.9 "Home"" banner; 1,968 B free in SPIR core; 48.0 KB free in SpiralFS).
Claims: spiralos-18 7/7 (HDA sd0 fix + 1.8 summary line first; RTL8169 32 RX descs, -1 on bad frames, error counters;
first key + scrollback fixed by loading PCI-only drivers only when hal_info(0)==2). Test 8 in-guest Vanta Lite over 150
pages + 2,000 random + 200 deep + oversize; 4 browser bugs fixed; seeded 135/135 DOM/Styles/Layout; full 150:
DOM 149, Styles 143, Layout 149 (disagreements on Vanta reference pages outside §6). Test 4 laptop PCM 8,636/8,636
maxDiff=0. Test 10 router vs app_eth similarity 0.060, renamed copy 1.000. boot, apps 10/10, selfhost A–D,
161 4/4, 18 7/7, 19 10/10 pass. spiralos-17: 1,2,3,8,9 pass; 6,7 fail (1.8.3 50% boot volume); 4,5,10 timed out.
14/15/16 pre-existing.
