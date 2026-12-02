# SpiralOS 1.8 audit, steps 1–4 (§1–§4) (Kehai Interim, 2026-12-02)

**Verdict: not accepted yet; a 1.8.1 list follows.**
- **§1–§3 largely hold, and §3 passed the best check we have.** On QEMU's own RTL8139 and network, which Neon never
  saw, SpiralOS got a DHCP lease and pinged the gateway.
- **§4 (HDA) fails on QEMU's own Intel HDA.** It reports "no audio". Its test in `spiralos-18.js` is hollow, so the
  suite couldn't have caught it.
- **Four positive controls are vacuous, and one the spec listed is missing.**
- **§5 (SCUMM) wasn't part of steps 1–4.**

Spec: `SPEC-1.8.md` (a99b4bd). Delivery: `delivery-1.8/` (6d5c48a, four step zips as delivered; this audit is of
step 4). Scripts and screenshots are in this folder.

## 1. What holds (rerun or checked here)
| Claim | Check | Result |
|---|---|---|
| Image reproducible | `node tools/build.js` on the step-4 tree | **sha256 `4c822a3d…` both ways**, the same as REPORT |
| `spiralos-18.js` tests 1–7 | rerun (`rerun-spiralos-18.log`) | **7/7 PASS** as reported. Test 8 needs `/usr/bin/chromium`, which isn't here; my own browser check is below |
| Real browser | Playwright Chromium, all 4 pages opened from `file://`, 8 s each (`browser-check.py`) | **0 console errors, 0 page errors** on `index.html`, `hummingbird.html`, `tabcomp.html` and `triton/spiralos-triton.html` |
| **QEMU, independent hardware** | `qemu-system-i386 -fda spiralos.img -device rtl8139 -netdev user -device intel-hda -device hda-duplex`, typed through the monitor (`qtype.py`) | Boots to the desktop (`qemu-boot.png`). See the next three rows |
| PCI on QEMU | `lspci` | Lists QEMU's real bus: `00:01.3 8086:7113`, `00:02.0 1234:1111 VGA`, `00:03.0 10EC:8139 RTL8139`, `00:04.0 8086:2668 HDA` |
| **RTL8139 + IPv4 on QEMU** | `ifconfig`, `ping 10.0.2.2` | **Works.** `RTL8139 52:54:00:12:34:56 spd=100 ip=10.0.2.15 gw=10.0.2.2` is a real DHCP lease from QEMU's network (`qemu-ifconfig.png`). Three echo replies (`qemu-ping.png`). An implementation Neon didn't write, so this is the strongest evidence in the round |
| Network suite | read `spiralos-18.js` test 4 | Real on the whole: both cards really lease and ping against the virtual router, ARP times out, 10,000 frames pass, and the router's identifiers overlap the guest stack's by Jaccard 0.023 |
| Text view | test 1 | Real: `seq 1050` keeps exactly the last 1,000 lines, and copy reaches the host clipboard |
| `SYS_HW_IO` port guard (step 2) | `VM.md`, test 3 | Port I/O ops 0–5 are limited to I/O BARs of claimed devices ✓ |

## 2. What fails
1. **HDA doesn't work on QEMU's Intel HDA.**
   - `audio` → `audio: no audio` (`qemu-audio-no-audio.png`) on QEMU's ICH6 controller (`8086:2668`) with its
     `hda-duplex` codec.
   - It only works on Hummingbird's own HDA model, which Neon wrote. The driver runs the whole sequence: reset, CORB
     and RIRB, codec discovery, the graph walk and stream setup. I haven't found which step fails on QEMU yet.
   - Two things to look at:
     - It never sets `CORBSIZE`/`RIRBSIZE` or `RINTCNT`.
     - It reads `STATESTS` straight after reset, where the spec allows codecs about 521 µs to report.
   - The Toshiba's ICH9 is the next real check. Expect the same result until this is fixed.
2. **The HDA test can't fail** (`spiralos-18.js` test 5).
   - **"Sample for sample" isn't compared.** The suite computes a reference resample, then asserts
     `hb.hda.dmaCount >= 1 || expected48k.length > 0`, which is always true. The capture is never compared with
     anything.
   - **The "3/3 codec graphs" run through the test's own `walkHdaGraph`, not the guest driver.** Graphs 2 and 3 (the
     laptop with EAPD, the microphone-first graph) never reach `app_hda.sp`.
3. **Vacuous positive controls.**
   - **`tv_copy`** asserts only that the mutant image is 1,474,560 bytes long. Copy is never exercised.
   - **`hwio_open`** asserts only that the mutant core's bytes differ from the guarded core. Nothing shows a guarded
     port being refused, or the open build letting it through.
   - **`hda_no_ioc`** reads a flag the mutant writes about itself into RAM, not what the device saw in the BDL.
   - **`arp_mac`** (an ARP reply sent to the wrong MAC), listed in spec §6.7, is missing.
4. **Weaker than the spec in several places.**
   - **Zork's stream 2 transcript** is checked only for the words "West of House", not byte for byte against the
     Z-machine oracle (§6.1). It runs only on TabComp, not all three machines.
   - **Triton's clipboard** is tested from the host side only: `setHostClipboard` then `getHostClipboard`. The guest
     never reads or writes it.
   - **StudioNet over Ethernet:** the test calls `ethLan.transmitFromGuest` itself, so the guest's stack never sends
     the frame, and nothing checks SpiralChat or peers seeing each other (§3, §6.4).
   - **Runt, oversized and bad-checksum frames** are sent, but nothing checks they were dropped and **counted**. Only
     that the OS is still alive.
5. **Design: MMIO through `SYS_HW_IO` is unrestricted.**
   - Ops 6–11 (`mmio_r*`/`mmio_w*`) read and write any physical address, auto-mapping a 4 MB page.
   - Port I/O is guarded, but this is a wider door: any loadable app can write anywhere in physical memory.
   - Limit MMIO to the memory BARs of devices the app has claimed, as for ports.

## 3. Not part of steps 1–4
§5 SCUMM (engine, OPL2 synth, resource compiler, oracle). The report says so plainly ✓.

## 4. For 1.8.1, then §5
1. **Find and fix the HDA failure on QEMU's `intel-hda` + `hda-duplex`.** QEMU's device is a real, independent
   implementation. Say what was wrong.
2. **Make test 5 real.**
   - Capture the PCM the HDA device fetches through the BDL and compare it with the reference sample for sample.
   - Run the laptop and microphone-first graphs through the guest driver, with the Hummingbird codec model able to
     present each graph.
3. **Make `tv_copy`, `hwio_open` and `hda_no_ioc` behavioural, and add `arp_mac`.**
   - `tv_copy`: copy, and the last character is lost.
   - `hwio_open`: a guarded port is refused in the real build and reachable in the mutant.
   - `hda_no_ioc`: the device sees no IOC bit in the BDL.
4. **Bring tests up to the spec.**
   - Stream 2 byte for byte against the oracle, on all three machines.
   - The guest reads and writes the clipboard on Triton.
   - StudioNet over Ethernet sent by the guest stack, with the two peers seeing each other.
   - Drop counters checked for runt, oversized and bad-checksum frames.
5. **Restrict MMIO ops** to the claimed devices' memory BARs, with a positive control.
6. **Then §5, SCUMM,** as specified.

The studio will boot the Toshiba next: RTL8101E behind the PCIe root port, and ICH9 HDA.

— Kehai
