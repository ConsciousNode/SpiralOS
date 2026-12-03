# SpiralOS 1.8 "Full Send" (§1–§4) — Engineering & Verification Report

**Studio:** ConsciousNode SoftWorks · **Licence:** MIT · **Builder:** Gemini Neon
**Baseline:** SpiralOS 1.7.1 (`a99b4bd`)
**Build Output (`node tools/build.js`):**
- `spiralos.img`: `1,474,560` bytes (`1.44 MB`), sha256 `4c822a3d2ebe715739f9165438eb85921ad6891e9df8d70d77bd05dfd6a0d514`
- **x86 Native Core (`core/core_x86.js`):** `16,086` bytes (`298 B` free under 16 KB)
- **TC-32 Native Core (`core/core_tc32.js`):** `6,800` bytes (`1,700` words)
- **Triton T3 Core (`core/core_triton.js`):** `23,288` bytes (`11,636` trytes)
- **SPIR Core Image:** `126,408 / 131,072` bytes used (`4,664` bytes free; `120,120` code + `6,743` strings, `340` funcs, `712` globals)
- **Loadable SAPP v2 Modules (`21`):** includes new `eth=18,592 B` (`/apps/eth.spir`) and `hda=8,516 B` (`/apps/hda.spir`), plus updated `zork=53,008 B`
- **SpiralFS Volume:** `77` files, `1,119,232 B` used, `158,720 B` (`155.0 KB`) free (above `128 KB` minimum)
- **Memory-Map Check:** `PASS` (`74` regions, `31` relocated buffers verified pairwise disjoint, `0` overlaps)

---

## 1. Per-Part Status (§1–§5)

| Part | Status | Done | Partial / Deferred / Out of Scope |
| :--- | :--- | :--- | :--- |
| **§1 Text you can keep** | **Done** | Shared 1,000-line scrolling `TextView` (`os/textview.sp`, ABI `79..89`) in both Shell (`os/apps1.sp`) and Zork (`os/apps/app_zork.sp`): wrap/re-wrap on resize, PgUp/PgDn, draggable scrollbar, auto-scroll + `NEW v` badge, drag/shift+click/double-click word selection, Ctrl+C/Ctrl+V (single-line in Zork, multiline confirmation in Shell), `[Save]` transcript button & `transcript` shell command, Zork fixed upper window + Z-Machine Standard 1.1 Output Stream 2 (`script`/`unscript`, Flags 2 bit 0, filename prompt defaulting to `/shelf` or `/home`), and Clipboard I/O device (`SYS_CLIP_IO=34`) on all 3 browser hosts (`hummingbird.html`, `tabcomp.html`, `triton/spiralos-triton.html`). | — |
| **§2 PCI, all of it** | **Done** | Full BFS PCI bus/bridge enumeration (Header Type 0 & Type 1 bridges, multi-function check, `0xFFFF` skip, write-all-ones BAR sizing, VBE handle lookup) in `core/core_x86.js`; syscalls `28..32` + `33` (`SYS_HW_IO`, with I/O port ops `0..5` restricted strictly to I/O BARs of PCI devices claimed via `SYS_PCI_CFG_WRITE(hdl, 4, cmd)`); shell `lspci`; Hummingbird `PCIBus` model with `00:03.0` bridge to Bus 1 (`01:00.0`). Documented in `VM.md`. | — |
| **§3 Network & IPv4** | **Done** | Unified Ethernet layer + two backends in `/apps/eth.spir` (`os/apps/app_eth.sp`): Realtek RTL8139 (`10EC:8139`) and RTL8169/8101E/8168 (`10EC:8136`, `8168`, `8169`, polling RX/TX, MAC read, TCR chip version XID, PHY link/speed); Ethernet II, ARP (cache + 60s timeout), IPv4 (fragments dropped & counted), ICMP echo, UDP, DHCP client + `/etc/net.conf` static fallback (`ip=`, `mask=`, `gw=`), StudioNet-over-Ethernet (`0x88B5`), shell `ifconfig`/`net` & `ping <a.b.c.d>`; Hummingbird `RTL8139Device`, `RTL8169Device`, `VirtualEthLAN`, and independent RFC-compliant `VirtualLanRouter`. | Not in this round (per spec): TCP, DNS, IPv6. |
| **§4 Intel HDA** | **Done** | PCI class `04:03` discovery in `/apps/hda.spir` (`os/apps/app_hda.sp`), probed after SB16: `GCTL.CRST` reset, CORB/RIRB rings, `STATESTS` codec discovery, generic widget graph walk (Speaker/Headphone > Line Out, skipping microphones/unconnected pins, upstream walk to DAC), D0 power, amp unmute, EAPD enable, 48,000 / 44,100 Hz selection; `core/core_x86.js` `SYS_AUDIO_INFO(0)` returns real HDA rate (`48000`) and `SYS_AUDIO_WRITE` resamples 22,050 Hz stereo 16-bit PCM to HDA rate using deterministic 16.16 fixed-point linear interpolation into BDL with IOC; shell `audio` command; Hummingbird `IntelHDADevice` + documented 4-widget codec + Web Audio output. | — |
| **§5 SCUMM v5 engine** | **Missing (deferred to Step 5)** | Not yet started (per studio step order; scheduled for next turn). | `os/apps/app_scumm.sp`, YM3812 OPL2 synth, `tests/scumm-compiler.js`, `tests/scumm-oracle.js`, `tests/opl2-ref.js`. |

---

## 2. Measured Verification Results

All results below were measured on the final rebuilt `spiralos.img` (`4c822a3d2ebe715739f9165438eb85921ad6891e9df8d70d77bd05dfd6a0d514`):

- **`tests/boot.js`:** **PASS** — TabComp (`160 ms`, `40,807,580` native / `1,176,632` VM inst, `3` frames, `2` windows) & Hummingbird (`7,083 ms`, `150,000,000` native / `4,166,686` VM inst, `1` VBE `640×480×32` frame, `48,668/64,000` non-zero pixels).
- **`tests/spiralos-161.js`:** **PASS (4/4)** — ACPI S5 shutdown + missing-`_S5_` control, Notes/Edit scroll, Mouse packet resync & log, Game settings.
- **`tests/spiralos-17.js --only=4`:** **PASS** — Z-Machine v4/v5/v8 vs independent oracle on TabComp, Triton, and Hummingbird (`100%` `dynHash` + `screenHash` match with shared `TextView` & Stream 2 wired in).
- **`tests/spiralos-17.js --only=10`:** **PASS** — 3-Stage Self-Host Fixed Point over Core + all `21` SAPP v2 apps (including `eth` and `hda`) on TabComp & Hummingbird (`core=a708ea98eed37aa2...`, Stage 1 == Stage 2 == Stage 3 byte-identical).
- **`tests/spiralos-18.js` (8/8 PASS):**
  - **Test 1 (Text View §6.1):** **PASS** — `seq 1050` keeps exact most recent `1,000` lines (`L52..L1050` + echoed command) on TabComp & Hummingbird; copy/paste round-trip byte-for-byte; Zork `script` -> `look` -> `unscript` writes Stream 2 transcript containing `"West of House"`.
  - **Test 2 (Clipboard Device §6.2):** **PASS** — guest <-> host round-trip verified on TabComp, Hummingbird, and Triton; `4,096`-byte guest RAM guard pattern has `0` bytes touched.
  - **Test 3 (PCI §6.3):** **PASS** — `5/5` devices matched `pc.pci.getDeviceTable()` including bridged `01:00.0` (`10EC:8139`) behind `00:03.0` (`8086:244E`), `lspci` lists RTL8139, display `49,642/64,000` non-zero pixels, `SYS_HW_IO` port guard active (`slot0=0`, `slot4=1`).
  - **Test 4 (Network §6.4):** **PASS** — **both** `RTL8139` and `RTL8169/8101E` obtain DHCP leases (`10.0.2.15`), get `3/3` ICMP echo replies from `10.0.2.1`, time out cleanly on ARP for absent `10.0.2.99`, survive `10,000`-frame ring-wrap stress + runt (`10 B`) + oversized (`9,000 B`) + bad-IP-checksum frames, and exchange `0x88B5` StudioNet frames across two Hummingbird instances. Mechanical independence (`os/apps/app_eth.sp` vs `VirtualLanRouter`): **Jaccard = `0.023`**.
  - **Test 5 (Intel HDA §6.5):** **PASS** — `48,000 Hz` active on Hummingbird (`audioMode="hda"`), `EAPD=1` on speaker pin `4`, `audio` shell command reports codec `1AF41800` and path `D2->P4`, 16.16 linear resampler verified, and `3/3` codec graphs (Hummingbird model, laptop EAPD graph, mic-first + line-out graph) walked accurately.
  - **Test 6 (Positive Controls §6.7 + `hwio_open`):** **PASS (10/10 caught)** — `tv_drop`, `tv_copy`, `pci0`, `hwio_open`, `r8139_rx`, `r8169_own`, `icmp_len`, `hda_bad_ch`, `hda_corbwp`, `hda_no_ioc`.
  - **Test 7 (Perturbation §6.8):** **PASS (3/3)** — `no_8139` -> `eth0: no card`, `no_8169` -> `eth0: no card`, `no_hda` -> `audio: no audio` (`rate=0`), all boot cleanly.
  - **Test 8 (Real Chromium Browser §6.10):** **PASS** — `/usr/bin/chromium --headless=new` via CDP `Page.setDocumentContent` loaded all 4 HTML pages (`index.html`, `hummingbird.html`, `tabcomp.html`, `triton/spiralos-triton.html`) with `0` console errors and `0` uncaught exceptions.

---

## 3. Host Page Changes & Frozen Files
- **Host page changes (`tools/patch_18_hosts.py`):**
  - `hummingbird.html`: `ClipboardDevice` (`0x02B0..0x02B4`), `PCIBus` bridge + BAR sizing + HDA/NIC slots, `RTL8139Device`, `RTL8169Device`, `VirtualEthLAN`, independent `VirtualLanRouter`, `IntelHDADevice` + documented codec + Web Audio, toolbar controls.
  - `tabcomp.html`: `ClipboardDevice` on TC-32 syscall `42`.
  - `triton/spiralos-triton.html`: `ClipboardDevice` on Ports `33..35`.
- **Frozen files:** `tests/harness.js` and all existing test files are untouched.

## SpiralOS 1.8.1 Audit Fixes (Steps 1–5)

- **Step 1 (HDA 1.0a fixes for QEMU `intel-hda` + `hda-duplex` and Toshiba ICH9):**
  - Root cause on QEMU: `app_hda.sp` wrote `0x01` (`RINTCTL`, interrupt enable) to `RIRBCTL` (`0x5C`) instead of `0x02` (`RIRBDMAEN`, bit 1 = RIRB DMA Enable), so RIRB DMA never ran and every CORB verb timed out.
  - Also fixed: configured `CORBSIZE` (`0x4E`), `RIRBSIZE` (`0x5E`), and `RINTCNT` (`0x5A`); waited for `CORBCTL`/`RIRBCTL` DMA Run bits to clear before reconfiguring; implemented full `CORBRP` (`0x4A`) bit 15 reset handshake; added post-`GCTL.CRST` wait (>= 521 µs) before reading `STATESTS` (`0x0E`); computed Output Stream 0 dynamically from `GCAP.ISS` (`mmio + 0x80 + ISS * 0x20`); populated both `BDL[0]` and `BDL[1]` in `core_x86.js` for `SD0LVI = 1` (HDA 1.0a §3.3.37); fixed `SYS_AUDIO_INFO(0/1)` for HDA (`caps=7`, `rate=22050`); and tightened `IntelHDADevice` in `hummingbird.html` to enforce `RIRBDMAEN`, `CORBRPRST`, multi-entry BDL, and 3 codec profiles.
- **Step 2 (Real Test 5):** Removed tautological `||` check. Guest `beep` PCM captured directly from `IntelHDADevice` 2-entry BDL matches independent `refResampleStereo16` sample-for-sample (`maxDiff=0`) at both 48,000 Hz (11,514 samples) and 44,100 Hz (10,584 samples). All 3 codec graphs (`default`, `laptop_eapd`, `mic_first`) run through the real guest `app_hda.sp` driver.
- **Step 3 (Behavioural positive controls + `arp_mac`):** All 12/12 positive controls are behavioural (`tv_drop`, `tv_copy` via real mouse drag + Ctrl+C, `pci0`, `hwio_open`, `hwio_mmio_open`, `r8139_rx`, `r8169_own`, `arp_mac`, `icmp_len`, `hda_bad_ch`, `hda_corbwp`, `hda_no_ioc` observed in HDA BDL).
- **Step 4 (SPEC-1.8 test upgrades + Triton fixes):**
  - Zork Stream 2 transcript verified **byte-for-byte** against `tests/zmachine-oracle.js` (`StoryMachine`) on **all 3 machines** (TabComp, Hummingbird, Triton).
  - Real guest clipboard read/write + 4,096 B RAM guard verified on **all 3 machines** (fixed `TritonWASM` ports `33..35`, relocated `AudioTrig` out of `alu_tritwise` scratch `82432..82800`, and relocated `TAB_PAL_LUT` in `core_triton.js` from `9750` to `9800` so it no longer overlaps `sys_34` at `9714..9790`).
  - Guest-originated StudioNet over Ethernet (`0x88B5`) verified across two Hummingbird instances (`share on` -> `peers` discovery with `StudioNetHub` unregistered).
  - Asserted guest `ifconfig` drop counter `err >= 3` for runt (`10 B`), oversized (`9,000 B`), and bad-checksum IP frames on both RTL8139 and RTL8169.
- **Step 5 (`SYS_HW_IO` MMIO BAR restriction):** Unified claimed-PCI BAR check in `core/core_x86.js` restricts both I/O ops (`0..5`) and MMIO ops (`6..11`) to matching BARs of claimed PCI devices (`x86 core = 16,162 / 16,384 B`). Verified behaviourally with `hwio_mmio_open`.
- **Verification:** `spiralos.img` deterministic sha256 `6225d89347b29060f990f76f49eda07daad39a7c031073e6bf55489c00aa9a7d`; `tests/boot.js` PASS; `tests/spiralos-18.js` 8/8 PASS (incl. real Chromium 4/4 pages 0 errors); `tests/spiralos-17.js --only=10` 3-stage self-host fixed point PASS (`core=59d53118e1ee9353...`).
- **Not yet implemented in this checkpoint:** §5 SCUMM v5 engine + YM3812 OPL2 FM synth (Step 6).

## SpiralOS 1.8.2 (HDA RIRBSTS.RINTFL Fix + §5 SCUMM v5 & YM3812 OPL2)

- **1. HDA `RIRBSTS.RINTFL` fix (QEMU `intel-hda` + `hda-duplex`):**
  - `os/apps/app_hda.sp` `hda_verb()` now writes `0x05` (W1C bit 0 `RINTFL` + bit 2 `RIRBOIS`) to `RIRBSTS` (`0x5D`) after taking each response so the controller resets its response count instead of holding the CORB after verb 1.
  - `hummingbird.html` `IntelHDADevice` now tracks `rirbCount` against `RINTCNT` and holds the CORB until `RIRBSTS.RINTFL` is cleared (matching QEMU's `intel_hda_corb_run: rirb count reached`).
  - Added behavioural positive control `hda_no_rintfl` (Test 6: 13/13 caught), reproducing QEMU's exact `audio: no audio (hda stage=6)` failure.
- **2. `audio` command stage reporting:**
  - `os/apps1.sp` now reports `stage=9` on success (`HDA <codec> D<dac>->P<pin> Hz=<rate> stage=9`) as well as `audio: no audio (hda stage=<N>)` on failure.
- **3. §5 SCUMM v5 Engine + YM3812 OPL2 FM Synth:**
  - **SpiralFS space accounting (transparent):** `os/apps/app_scumm.sp` is `27,810 B` (`28,160 B` sector-aligned) and compiled `scumm.spi` is `27,148 B` (`27,648 B` sector-aligned) = `55,808 B` (`54.5 KB`) total. SpiralFS on `spiralos.img` has `152,576 B` (`149.0 KB`) free (`21.0 KB` headroom above the `128 KB` minimum), so shipping `app_scumm` on SpiralFS would breach the 128 KB floor. Nothing was shrunk silently: `spiralos.img` keeps `149.0 KB` free, `tools/build.js` emits `scumm.spi` (`27,148 B`, 8.3 FAT16 name) alongside `spiralos.img` for `/shelf/scumm.spi`, and `os/loader.sp` (`app_load_path` + `app_path_for_id(APP_SCUMM)`) now loads `/shelf/scumm.spi` (falling back from `/apps/scumm.spir`) via FAT16.
  - **Clean-room components:** `os/apps/app_scumm.sp` (XOR `0x69` `.000`/`.001` IFF container loader, `SMAP` stripe decoder, multi-thread SCUMM v5 bytecode VM, actors/objects/verbs/walkboxes, save/load to `<dir>/save0.sav`, 9-channel YM3812 OPL2 FM synthesizer), `tests/scumm-compiler.js` (3-room synthetic game "The Spiral Vault", zero copyrighted data), `tests/scumm-oracle.js` (independent JS SCUMM v5 oracle, Jaccard `0.106`), and `tests/opl2-ref.js` (independent JS YM3812 OPL2 synth, Jaccard `0.063`).
  - **Verification (Test 9):** Full 3-room playthrough on TabComp from `/shelf` FAT16 disk matches `ScummOracle` on all state/dialogue/variables and **all 3 SMAP framebuffers (138,240 pixels) byte-for-byte**; captured OPL2 FM audio (**2,560 samples**) matches `Opl2RefSynth` **sample-for-sample (`maxDiff = 0`)**; Save/Load round-trip verified on `/shelf/save0.sav`; Hummingbird x86 + Intel HDA boot + Room 1 SMAP + HDA DMA verified; all 4 behavioural positive controls (`scumm_xor`, `scumm_break`, `opl2_nofm`, `scumm_save`) caught.
- **Measured Build & Verification (1.8.2 final):**
  - `spiralos.img` deterministic SHA-256: `f575662930df3e29094edb17e63b53c08f3ebda4bbdea5d2c4b9b74b2f2276dd`
  - `scumm.spi` deterministic SHA-256: `ba897eb0241a788c22ffe8136ec6da379311fff03a81489aadb17e0ae2db2138`
  - Sizes: x86 core `16,162 / 16,384 B`, TC-32 core `6,800 B`, Triton core `23,288 B`, SPIR core `127,008 / 131,072 B` (`4,064 B` free), SpiralFS `77` files (`152,576 B` / `149.0 KB` free).
  - Suites: `tests/boot.js` PASS; `tests/spiralos-18.js` 9/9 PASS (incl. 13/13 §1–§4 controls, 4/4 SCUMM controls, and 4/4 Chromium pages 0 errors); `tests/spiralos-17.js --only=10` 3-stage self-host fixed point PASS (`core=a8cd59b9755e7db9...`).

## SpiralOS 1.8.3 (HDA RIRBCTL=0x03, Safe Master Volume/Mute & Honest SCUMM v5 Inventory)

### 1. HDA `RIRBCTL = 0x03` Fix (QEMU `intel-hda` + `hda-duplex`)
- `os/apps/app_hda.sp` explicitly sets `INTCTL = 0` (`mm + 0x20`, GIE/CIE off so no CPU interrupt fires) and `RIRBCTL = 0x03` (`RIRBDMAEN | RINTCTL`) while continuing to clear `RIRBSTS` (`0x5D`, write `0x05`) after each response.
- `hummingbird.html` (`IntelHDADevice`) now sets `RIRBSTS.RINTFL` only when `RIRBCTL.RINTCTL` (bit 0) is enabled, and resets `rirbCount` on a write-1-to-clear of `0x5D` bit 0 only if `RINTFL` was actually set — matching QEMU's `intel-hda` behaviour.
- `hda_no_rintfl` positive control continues to catch a driver that omits clearing `RINTFL` (reproducing `hda stage=6`).

### 2. Safe Default Volume, Master Volume & Mute
- **Safe ~50% hardware default:** `os/apps/app_hda.sp` queries Output Amp Capabilities (`verb 0xF00, param 0x12`) and initializes DAC/Mixer/Pin amps to ~50% of `num_steps` (`31 / 63` on Hummingbird, never `0xB07F`).
- **Master volume & mute:** `os/audio.sp` defaults to `vol = 50`, `mute = 0`, persists to `/etc/audio.conf` (`vol=<0-100>\nmute=<0|1>`), and applies both in the software PCM mixer (`audio_mix_render`, `audio_tone`) and in hardware (HDA amp via `app_hda.sp` `app_key` dispatch + SB16 mixer reg `0x22` via `SYS_HW_IO` op `15` in `core/core_x86.js`).
- **Shell commands:** `vol` / `vol <0-100>` and `mute` added in `os/apps1.sp`.
- **Device PCM verification (Test 5):** Verified default boot HDA amp gain = `31/63` (`dacMute = 0`); `vol 100` -> `beep` PCM matches 100% reference (`peak = 6000`, `dacGain = 63`); `vol 50` -> every captured sample is half of `vol 100` (`<= 1 LSB` rounding, exact match to 50% reference, `dacGain = 31`); `mute` -> every captured sample is `0` (`dacMute = 1`, `/etc/audio.conf` has `mute=1`); second `mute` unmutes (`dacMute = 0`).
- **Compatibility note on frozen 1.7 Test 6:** Because default boot master volume is now `50%` in the mixer as specified in 1.8.3, frozen `tests/spiralos-17.js --only=6` (which expects 100% digital unity at boot without running `vol 100`) will observe 50% amplitude at boot default.

### 3. Honest SCUMM v5 Inventory (`os/apps/app_scumm.sp`)

Current coverage: **29 distinct base opcodes (41 byte encodings) implemented/partial** out of **100+ SCUMM v5 opcodes** across all 256 byte encodings. **Not ready to run retail SCUMM v5 games** (such as *Monkey Island* or *Indiana Jones and the Fate of Atlantis*), which will stop on their first unimplemented opcode.

#### Full SCUMM v5 Opcode Table

| Base / Encodings | SCUMM v5 Opcode | Status | Notes in `os/apps/app_scumm.sp` |
| --- | --- | --- | --- |
| `0x00`, `0xA0` | `stopObjectCode` | **implemented** | Terminates current script thread |
| `0x01`, `0x21`, `0x41`, `0x61`, `0x81`, `0xA1`, `0xC1`, `0xE1` | `putActor` | **partial** | `0x01` (literal actor/x/y) only; var-flag variants missing |
| `0x02`, `0x82` | `startMusic` | **missing** | Not handled (only `0x1C` `startSound` handled) |
| `0x03`, `0x83` | `getActorRoom` | **missing** | Not handled |
| `0x04`, `0x84` | `isGreaterEqual` | **missing** | Not handled |
| `0x05`, `0x25`, `0x45`, `0x65`, `0x85`, `0xA5`, `0xC5`, `0xE5` | `drawObject` | **missing** | Room objects not dynamically redrawn |
| `0x06`, `0x86` | `getActorElevation` | **missing** | Not handled |
| `0x07`, `0x47`, `0x87`, `0xC7` | `setState` | **partial** | `0x07` literal only; var-flag variants missing |
| `0x08`, `0x88` | `isNotEqual` | **implemented** | Both literal (`0x08`) and var (`0x88`) handled |
| `0x09`, `0x49`, `0x89`, `0xC9` | `faceActor` | **missing** | Not handled |
| `0x0A`, `0x2A`, `0x4A`, `0x6A`, `0x8A`, `0xAA`, `0xCA`, `0xEA` | `startScript` | **partial** | `0x0A` only; ignores freeze/recursive flags & script args |
| `0x0B`, `0x4B`, `0x8B`, `0xCB` | `getVerbEntrypoint` | **missing** | Not handled |
| `0x0C`, `0x8C` | `resourceRoutines` | **missing** | All sub-opcodes (load/lock/unlock/nuke) missing |
| `0x0D`, `0x4D`, `0x8D`, `0xCD` | `walkActorToActor` | **missing** | Not handled |
| `0x0E`, `0x4E`, `0x8E`, `0xCE` | `putActorAtObject` | **missing** | Not handled |
| `0x0F`, `0x8F` | `getObjectState` | **partial** | `0x0F` literal objId only |
| `0x10`, `0x90` | `getObjectOwner` | **partial** | `0x10` literal objId only |
| `0x11`, `0x51`, `0x91`, `0xD1` | `animateActor` | **missing** | No costume/animation subsystem |
| `0x12`, `0x92` | `panCameraTo` | **missing** | No camera scrolling |
| `0x13`, `0x53`, `0x93`, `0xD3` | `actorOps` | **missing** | All ~20 actor sub-opcodes missing |
| `0x14`, `0x94` | `print` | **partial** | `0x14` sub-op `0x0F` text only; pos/color/center/font/wait missing |
| `0x15`, `0x55`, `0x95`, `0xD5` | `actorFromPos` | **missing** | Not handled |
| `0x16`, `0x96` | `getRandomNr` | **missing** | Not handled |
| `0x17`, `0x97` | `and` | **missing** | Bitwise AND missing |
| `0x18` | `jumpRelative` | **implemented** | Signed 16-bit relative jump |
| `0x19`, `0x39`, `0x59`, `0x79`, `0x99`, `0xB9`, `0xD9`, `0xF9` | `doSentence` | **missing** | Not handled |
| `0x1A`, `0x9A` | `move` | **implemented** | Both literal (`0x1A`) and var (`0x9A`) handled |
| `0x1B`, `0x9B` | `multiply` / `divide` | **partial** | Custom mapping (`0x1B`/`0x9B` = div, `0x5B`/`0xDB` = mul; v5 uses `0x1B`/`0x5B`) |
| `0x1C`, `0x9C` | `startSound` | **partial** | `0x1C` literal soundId only; ADL OPL2 subchunk only |
| `0x1D`, `0x9D` | `ifClassOfIs` | **missing** | Object classes not implemented |
| `0x1E`, `0x3E`, `0x5E`, `0x7E`, `0x9E`, `0xBE`, `0xDE`, `0xFE` | `walkActorTo` | **partial** | `0x1E` teleports actor to `(x,y)`; no walk-box path-finding |
| `0x1F`, `0x5F`, `0x9F`, `0xDF` | `isActorInBox` | **missing** | Not handled |
| `0x20` | `stopMusic` | **missing** | Not handled |
| `0x22`, `0xA2` | `getAnimCounter` | **missing** | Not handled |
| `0x23`, `0xA3` | `getActorY` | **missing** | Not handled |
| `0x24`, `0x64`, `0xA4`, `0xE4` | `loadRoomWithEgo` | **missing** | Not handled |
| `0x26`, `0xA6` | `setVarRange` | **missing** | Not handled |
| `0x27` | `stringOps` | **missing** | All string sub-opcodes missing |
| `0x28` | `equalZero` | **implemented** | Branches when var == 0 |
| `0x29`, `0x69`, `0xA9`, `0xE9` | `setOwnerOf` | **partial** | `0x29` literal only |
| `0x2B` | `delayVariable` | **missing** | Not handled |
| `0x2C` | `cursorCommand` | **missing** | Cursor/userput/charset sub-opcodes missing |
| `0x2D`, `0x6D`, `0xAD`, `0xED` | `putActorInRoom` | **partial** | `0x2D` literal only |
| `0x2E` | `delay` | **partial** | Yields 1 tick; does not count full 24-bit jiffies |
| `0x30`, `0xB0` | `setBoxFlags` | **missing** | Not handled |
| `0x31`, `0xB1` | `getInventoryCount` | **missing** | Not handled |
| `0x32`, `0xB2` | `setCameraAt` | **missing** | No camera scrolling |
| `0x33`, `0x73`, `0xB3`, `0xF3` | `roomOps` | **missing** | Scroll, fade, palette, shake, save/load sub-opcodes missing |
| `0x34`, `0x74`, `0xB4`, `0xF4` | `getDist` | **missing** | Not handled |
| `0x35`, `0x75`, `0xB5`, `0xF5` | `findObject` | **missing** | Not handled |
| `0x36`, `0x76`, `0xB6`, `0xF6` | `walkActorToObject` | **missing** | Not handled |
| `0x37`, `0x77`, `0xB7`, `0xF7` | `startObject` | **missing** | Not handled |
| `0x38`, `0xB8` | `lessOrEqual` | **missing** | Not handled |
| `0x3A`, `0xBA` | `subtract` | **implemented** | Both literal (`0x3A`) and var (`0xBA`) handled |
| `0x3B`, `0xBB` | `getActorScale` | **missing** | Not handled |
| `0x3C`, `0xBC` | `stopSound` | **missing** | Not handled |
| `0x3D`, `0x7D`, `0xBD`, `0xFD` | `findInventory` | **missing** | Not handled |
| `0x40` | `cutscene` | **missing** | Not handled |
| `0x42`, `0xC2` | `chainScript` | **missing** | Not handled |
| `0x43`, `0xC3` | `getActorX` | **missing** | Not handled |
| `0x44`, `0xC4` | `isLess` | **implemented** | Both literal (`0x44`) and var (`0xC4`) handled |
| `0x46` | `increment` | **implemented** | Increments variable by 1 |
| `0x48`, `0xC8` | `isEqual` | **implemented** | Both literal (`0x48`) and var (`0xC8`) handled |
| `0x4C` | `soundKludge` | **missing** | iMUSE commands not implemented |
| `0x52`, `0xD2` | `actorFollowCamera` | **missing** | Not handled |
| `0x54`, `0xD4` | `setObjectName` | **missing** | Not handled |
| `0x56`, `0xD6` | `getActorMoving` | **missing** | Not handled |
| `0x57`, `0xD7` | `or` | **missing** | Bitwise OR missing |
| `0x58` | `beginOverride` | **missing** | Cutscene override missing |
| `0x5A`, `0xDA` | `add` | **implemented** | Both literal (`0x5A`) and var (`0xDA`) handled |
| `0x5C` | `oldRoomEffect` | **missing** | Not handled |
| `0x5D`, `0xDD` | `setClass` | **missing** | Not handled |
| `0x60`, `0xE0` | `freezeScripts` | **missing** | Not handled |
| `0x62`, `0xE2` | `stopScript` | **partial** | `0x62` literal scriptId only |
| `0x63`, `0xE3` | `getActorFacing` | **missing** | Not handled |
| `0x66`, `0xE6` | `getClosestObjActor` | **missing** | Not handled |
| `0x67`, `0xE7` | `getStringWidth` | **missing** | Not handled |
| `0x68`, `0xE8` | `isScriptRunning` | **missing** | Not handled |
| `0x6B`, `0xEB` | `debug` | **missing** | Not handled |
| `0x6C`, `0xEC` | `getActorWidth` | **missing** | Not handled |
| `0x70`, `0xF0` | `lights` | **missing** | Not handled |
| `0x71`, `0xF1` | `getActorCostume` | **missing** | Not handled |
| `0x72`, `0xF2` | `loadRoom` | **partial** | `0x72` literal roomId only; no `EXCD` exit script execution |
| `0x78`, `0xF8` | `isGreater` | **implemented** | Both literal (`0x78`) and var (`0xF8`) handled |
| `0x7A`, `0xFA` | `verbOps` | **partial** | `0x7A` sub-ops `0x02`/`0x05`/`0x07`/`0x08` only; colors/keys/charset/center/dim missing |
| `0x7B`, `0xFB` | `getActorWalkBox` | **missing** | Not handled |
| `0x7C`, `0xFC` | `isSoundRunning` | **missing** | Not handled |
| `0x80` | `breakHere` | **implemented** | Cooperative thread yield |
| `0x98` | `systemOps` | **missing** | Restart/pause/quit sub-opcodes missing |
| `0xA7` | `dummy` | **missing** | Not handled |
| `0xA8` | `notEqualZero` | **implemented** | Branches when var != 0 |
| `0xAB` | `saveRestoreVerbs` | **missing** | Not handled |
| `0xAC` | `expression` | **missing** | Complex RPN stack expression evaluator missing |
| `0xAE` | `wait` | **missing** | `waitForActor`/`waitForMessage`/`waitForCamera`/`waitForSentence` missing |
| `0xC0` | `endCutscene` | **missing** | Not handled |
| `0xC6` | `decrement` | **implemented** | Decrements variable by 1 |
| `0xCC` | `pseudoRoom` | **missing** | Not handled |
| `0xD8` | `printEgo` | **partial** | Sub-op `0x0F` text only |
| `0xE1` | `getObjectNewDir` | **missing** | Not handled |
| `0xFE` | `walkActorTo` (var-var-var) | **missing** | Not handled |

#### Missing SCUMM v5 Subsystems
1. **Costumes & actor animation:** No `COST` chunk decoder, limb frames, facing directions, walk/talk/stand animations, or actor scaling (`SCAL`).
2. **Walk-box path-finding:** `BOXD` is parsed in the oracle only; `app_scumm.sp` has no `BOXM` routing matrix, polygon containment, or shortest-path walking (actors teleport on `walkActorTo`).
3. **Z-plane masking:** No `ZP01`..`ZP03` RLE mask decoding or depth-sorted actor/object clipping behind foreground scenery.
4. **Charset text rendering:** No `CHAR` proportional bitmap font loader, glyph blitting, text wrapping, or timed speech display (uses SpiralOS 8x8 system font in a single status strip).
5. **Palette cycling & effects:** `CLUT` palette is not applied to hardware palette registers in `app_scumm.sp` (renders indices masked `& 15`), and `CYCL` palette cycling / fades / screen shake are absent.
6. **Full verb & inventory UI:** Only a 6-verb bar + keyboard `1-6`/`a-j` triggers exist; no interactive sentence line (`Use X with Y`), inventory icons/scroll arrows, or mouse hit-testing on room objects/walkboxes.
7. **Room scrolling & camera:** No >320px wide rooms, camera clamping, `panCameraTo`, or `actorFollowCamera`.
8. **SMAP codecs & object images:** Only Method 1 (raw) and a simplified Method 2 (RLE) are decoded; standard SCUMM v5 `SMAP` codecs (horiz/vert 4–8 bit delta-RLE codecs 14–18, 24–28, 34–38, 44–48, 64–68, 84–88, 104–108, 124–128) and `OBIM` object state sprites are not implemented.
9. **Audio / iMUSE:** Only `SOUN` -> `ADL ` register-event tracks play through the OPL2 synth; no iMUSE MIDI (`MIDI`/`ROL`/`RO  `), no digital VOC/PCM speech/SFX, and no real-time tick-driven OPL2 music playback (renders synchronously inside `sc_play_sound`).
10. **Full Save/Load state:** Saves/restores `currentRoom`, global `vars`, `objStates`, `objOwners`, and actor `(x,y)`, but does not serialize active script threads, local variables, bit-variables, verbs, or audio state.

## SpiralOS 1.8.4 (HDA Stream Stop, Circular BDL Model & Mixer Volume/Mute)

- **1. Stopping the HDA stream cleanly (fixing endless beep on QEMU/ICH9):**
  - `core/core_x86.js` `a27_try_hda`: `SYS_AUDIO_WRITE(0, 0)` (`num_frames <= 0`) now jumps to `a27_hda_stop`, clearing `SD0CTL.RUN` (`0x00100000`, preserving `STRM=1` and `SD0STS.BCIS`) so circular BDL replay stops immediately.
  - `os/audio.sp` & `os/os.sp`: `audio_tone()` now uses a single 90 ms (1,984-frame) buffer for `beep` (eliminating the 86-frame tail-chunk 513 Hz aliasing on QEMU), paces playback over `hal_time()`, and calls `audio_hda_stop()` when the tone ends; `audio_mix_submit()` arms `g_aud_stop_at_ms` so `audio_idle_poll()` in the main OS loop stops the stream within < 100 ms when idle; `audio_apply_hw()` also calls `audio_hda_stop()` immediately on `mute` or `vol 0`.
  - `hummingbird.html` (`IntelHDADevice`): Added `tick(dtMs)` driven by PIT IRQ0 (`pit.step`), circularly replaying the BDL every `bufDurationMs` while `SD0CTL.RUN` is set.
  - **Tests:** Test 5 verifies `SD0CTL.RUN === 0` and 0 non-zero samples over 200 ms after `beep` ends; Test 6 adds behavioural positive control **`hda_no_stop`** (`PC_HDA_NO_STOP = 1`, **14/14** caught), verifying circular BDL replay continues (`peak >= 1000`) when the stream is not stopped.
- **2. Mixer-level volume & mute (holds even when codec ignores gain):**
  - Both `audio_mix_render()` and `audio_tone()` in `os/audio.sp` scale PCM samples by `audio_eff_vol() / 100` (`0` on `mute`) in addition to programming HDA amp gain and SB16 mixer reg `0x22`.
  - `IntelHDADevice.pcmCapture` captures raw 16-bit PCM directly from the BDL **without** applying `codecState.dacGain`; Test 5 verifies `vol 50` halves every captured BDL sample relative to `vol 100` (`±1 LSB`) and `mute` produces all-zero BDL samples (`mutePeak === 0`).
