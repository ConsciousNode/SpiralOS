Built and Verified in This Checkpoint
Image & Core Metrics (spiralos.img): 1,474,560 bytes (1.44 MB), SHA-256 b26a5f1109a6bd55dac7fdd1a556a9fbdc6d695df4e87e5d54744e68da47326e.

x86 Native Core: 16,274 / 16,384 B (110 B free).

SPIR Core Image: 129,140 / 131,072 B (1,932 B free; 122,852 code + 7,008 str).

SpiralFS Volume: 65 files, 1,001,472 B used, 276,480 B (270.0 KB) free (up from 48.0 KB in 1.9.2; MIN_REQUIRED_FREE_BYTES restored to 128 KB).

§1. Build on Demand (compiler/spiralc.js, tools/build.js, os/loader.sp, os/cc.sp, os/fs.sp, os/apps/app_build.sp, os/apps/app_abi.sp):

Prebuilt bootstrap set reduced to 6 SAPP v2 modules (desk, files, build, sysmon, hda, eth); the other 18 apps ship as /src/app_*.sp source only and compile on first launch via /apps/build.spir with a progress bar and Esc cancel.

16-byte CACK cache key trailer (srcHash, ccHash, abiVer = 110) plus 1.6 FNV-1a checksum on every load, tiered cache (/store/cache -> SpiralFS /apps with LRU eviction and deleted-sector reuse -> session RAM), and build all / build clean shell commands.

Positive control cache_no_cc_hash wired in tools/build.js and os/apps/app_build.sp.

Live verification: tests/boot.js PASS (both TabComp and Hummingbird); tests/apps.js PASS 10/10 (7 source-only apps compiled on demand on first launch). On TabComp, calc built on first launch in 242 ms, relaunched from cache in 34 ms, and the 6,740-byte module is byte-identical to compiler/spiralc.js.

§2. MBR & Dual-Unit /store Foundation (core/core_x86.js, os/fat.sp, os/apps1.sp, os/apps/app_build.sp):

Classic MBR Partition 1 entry added at 0x1BE..0x1CD (0x80 active, type 0x01, LBA 0, count 2880, sig 0xAA55).

Bit-30 (0x40000000) boot-drive 0x80 routing added in core/core_x86.js, dual-unit /shelf (0x81) + /store (0x80 Partition 2) mount in os/fat.sp, and setupstore MBR Partition 2 + FAT32 formatter (with confirmation and store_past_end positive control) in os/apps/app_build.sp.

§4. Partial Carryovers:

/shelf strict non-FAT rejection (No disk in /shelf (drive 0x81: not FAT), never writes unless shelf_write_nonfat positive control is enabled) implemented in os/fat.sp and os/apps1.sp.

Vanta Lite unitless line-height multiplication implemented in os/apps/app_browser.sp.

Root cause of the real-hardware hdadump write err on Kham's Toshiba confirmed: os/apps/app_hda.sp line 619 checked hal_disk2_info(0) > 0 without verifying FAT, so BIOS drive 0x81 (internal non-FAT SATA disk) caused hdadump to attempt writing /shelf/hda.txt.

Remaining Work (Not Yet Finished or Tested)
Virtual persistent storage disk (storeDisk) in browser pages: Add bit-30 / drive 0x80 extended-sector support (LBA >= 2880) to hummingbird.html, tabcomp.html, and triton/spiralos-triton.html, plus HDA live readback verbs and a refusedVerbs hook in hummingbird.html.

§4 HDA updates in os/apps/app_hda.sp: Implement hdainfo live codec readback (with hdainfo_fake positive control), hdadump - paged screen output and /store -> valid FAT /shelf -> /home target priority, and generic multi-pin output routing (drive all connected output pins with EAPD; mute speaker only when jack sense reports headphones plugged in).

tests/spiralos-161.js Part 2 (Notes must be focused): Part 1 (ACPI S5) passed; Part 2 failed because opening source-only notes on Hummingbird exceeded that frozen test's frame/step budget while compiling app_notes.sp on demand (investigate whether notes build time can be reduced or why focused stayed 3).

Full regression & 1.10 verification suites: Write tests/fat32-mbr-oracle.js (independent JS MBR/FAT32 reader) and tests/spiralos-110.js covering Tests 1–11 (including all 4 positive controls, 1-byte source edit rebuild, full store / power-loss / corrupt cache recovery, and first-launch timing table for all 18 apps including Zork), and run tests/selfhost.js, tests/spiralos-18.js, and tests/spiralos-19.js.

Docs & Environment Note: Update APPS.md, VM.md, HARDWARE-CHECKLIST.md, and REPORT.md. Note that qemu-system-i386 / qemu-system-x86_64 are not installed in this container, so QEMU floppy/hard-disk boot checks cannot be run here.

When you're ready to continue, reply with this checkpoint and I'll finish the browser storeDisk wiring, app_hda.sp (§4), the 161 investigation, Tests 1–11, and the final docs.