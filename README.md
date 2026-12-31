# Larp-Navi (RDNA1) on AMD BC-250

My working Linux configuration for running **GTA VI (Xbox Series build)** on an **AMD BC-250** under **Bazzite**, using **Larp-Navi v17.3 RDNA1** + **GE-Proton11-19** + **umu-launcher** + **RADV**.

This repo is just configs, notes, and helper scripts. It contains **no game files, no saves, and no binaries**.

## Second route: PS5 version via KytyPS5-Native

There is now a second, separate setup for the **PS5 version** (`PPSA38500 01.003.001`) on the same BC-250, using **KytyPS5-Native (MastaG nightly)** natively instead of Larp-Navi/Wine:
[`docs/kyty-ps5.md`](docs/kyty-ps5.md). It uses the same boot arguments, a SELinux-safe `kyty-lodhw` helper install, an extracted game folder on NVMe, and `KYTY_AMPR_CMDBUF_OVERFLOW=1` to avoid the AMPR command-buffer crash. `scripts/kyty-gta6.sh` is the launcher wrapper.

## Screenshots

![GTA VI in-world on Larp-Navi v17.4 RDNA1: 22 fps, 45.5 ms/frame, 4,417 draws/frame](screenshots/v17.4-world.png)

*Isolated Larp-Navi v17.4 RDNA1 test on the BC-250: in-world with `0 being made`, ~22–24 fps real (~42–46 ms/frame) and FSR 2x frame generation active.*

## Results on my BC-250

Tested on Bazzite 44, kernel `7.2.9-ogc3.1.fc44.x86_64`, RADV `GFX1013`, 16 logical CPUs (8c/16t), ~14 GiB usable RAM.

| | Before tuning | After tuning |
|---|---|---|
| World real frame rate | ~17.5–19 fps | **~25–28 fps** (best minute 26.5) |
| Presented frame rate | ~18 fps | **~50–57 pictures/s** with FSR 2x frame generation |
| Generated frames late/dropped | n/a | **0** |
| In-world pipelines compiling | n/a | **0** |
| GPU wait per frame | 0.0 ms | 0.0 ms |

The untuned game was CPU-side bound on the BC-250 (GPU only ~33–61% busy, 0.0 ms/frame waiting for the GPU). After tuning, the GPU actually gets used — ~82–93% busy in the world, ~36% at the menu — and presented frame rate roughly doubles. The biggest wins are the RDNA1 FastMesh/async profile, lower title graphics settings, and 2x FSR frame generation.

> **Heads-up:** changing the patched `larp.exe` or any `LARP_*` setting cached in the pipeline manifest invalidates the warm shader/pipeline cache. My final v17.3 cache has 65,247 blobs (~2.1 GB) built across Dec 24–26, 2026. Measured from blob timestamps, actual active pipeline writing totaled only **~1–1.75 hours** (the main ~58k blobs were written in ~50 minutes on Dec 24; ~6.8k more in a ~11-minute session on Dec 25 plus small top-ups). A separate 21.3-hour `play.log` span was almost entirely the title idling at the account picker after the queue had already drained from warm blobs. Plan on roughly **1–2 hours of active compilation** for a v17.3 cold rebuild on this box, not 21 hours (an isolated v17.4 cold menu build took ~12 minutes); subsequent launches with the exact same config are fast. Do not change settings casually once you start the warm-up.

## Requirements

- AMD BC-250 (RDNA 1 / `GFX1013`) on Bazzite or another Linux distro with RADV + vkd3d-proton
- A legally owned copy of the game, at the path in `LARP_GAME_EXE` (`.../GTAVI/game/game_scarlett_master.exe`)
- [Larp-Navi v17.3 RDNA1 release](https://github.com/kazin1898/Larp-Navi/releases/tag/v17.3)
- `umu-launcher` 1.4.4+
- GE-Proton11-19 in `~/.local/share/Steam/compatibilitytools.d/GE-Proton11-19-x86_64`
- ~8 GB VRAM budget; 16 GB RAM recommended (swap/zram helps during first-time world load)

## Files

```
config/
  linux.env               -> copy to ~/.config/larp/linux.env, edit the two paths
  settings.ini            -> copy to ~/.local/share/larp/data/7952987A/settings.ini
  kyty-gta6.desktop       -> example desktop shortcut for the PS5/Kyty route
scripts/
  patch-larp.sh           -> verify + byte-patch bin/larp.exe for hot-path env lookups
  patch-title-jobpool.sh  -> enlarge the title's frame-batch job pool (3 -> 12) and update larp.exe's build hashes
  kyty-gta6.sh            -> launch the PS5 version with KytyPS5-Native (MastaG) + AMPR overflow fix
  bc250-free-ram          -> close heavy apps and drop caches before launch
  bc250-drop-caches.root  -> install as /usr/local/sbin/bc250-drop-caches (sync + drop_caches + compact_memory)
docs/
  notes.md                -> why each piece exists, cache behavior, caveats
  kyty-ps5.md             -> PS5 version via KytyPS5-Native: requirements, fixes, commands, caveats
```

`config/bc250-drop-caches.sudoers` is the matching NOPASSWD rule for that helper.

## Setup

### 1. Install the runner

Extract the Larp-Navi v17.3 RDNA1 release to, for example:

```bash
~/Games/Larp-Navi-v17.3-RDNA1
```

Confirm `linux/run.sh`, `bin/larp.exe`, and `bin/xess/` are present. Install GE-Proton11-19 and make sure `umu-run` works.

### 2. Configure paths

Copy `config/linux.env`:

```bash
mkdir -p ~/.config/larp
cp config/linux.env ~/.config/larp/linux.env
```

Edit these two lines for your machine:

```ini
LARP_GAME_EXE="/home/YOUR_USER/Games/GTAVI/game/game_scarlett_master.exe"
PROTONPATH="/home/YOUR_USER/.local/share/Steam/compatibilitytools.d/GE-Proton11-19-x86_64"
```

### 3. Patch `bin/larp.exe`

The shipped v17.3 binary looks up two shader-related environment switches on hot paths. Patching them to fixed returns avoids the slowdown/livelock seen while compiling the cache.

```bash
./scripts/patch-larp.sh ~/Games/Larp-Navi-v17.3-RDNA1/bin/larp.exe
```

The script:

- verifies the original SHA-256 `d07ec0b321d750ba4e79efb2176959c2e02ef25e7c9fe6b910bcdcad203de9e5`
- saves a backup as `larp.exe.v17.3.orig` next to the binary
- writes `b8 01 00 00 00 c3` at file offset `0xa5ab60` (`bvh_fences_enabled` -> true)
- writes `31 c0 c3` at file offset `0xab8a70` (`ps_keep_waterfall_enabled` -> false)
- is idempotent: it detects an already-patched binary

Patched SHA-256 after this step: `1c5268a43c83adc2cf8a99c29515faa2c4f619990b7c55349970c6c883965e6e`

**These offsets are only for the v17.3 RDNA1 `larp.exe` above.** If upstream ships a new build, don't blindly apply the offsets; check with the source or just test the runtime patch.

### 3b. Enlarge the title's job pool (crash fix)

On 8 GB cards the game can abort after ~10–15 minutes in the world with `0x80000003` at `game_scarlett_master.exe+0x8f67e7`. This is the known frame-batch context pool exhaustion (upstream Larp issue #2989). Newer Larp forks fix it with `LARP_JOBPOOL_SCALE=4` (3 → 12 contexts); v17.3 doesn't include that option, so I patched the title's pool-size call directly with a 13-byte stub in code-cave padding, and updated the embedded build-hash strings in `larp.exe` so the layer's hooks recognize the modified title.

```bash
./scripts/patch-title-jobpool.sh \
  ~/Games/GTAVI/game/game_scarlett_master.exe \
  ~/Games/Larp-Navi-v17.3-RDNA1/bin/larp.exe
```

What it does:

- verifies the original title exe SHA-256 `e95020b2fa4a721db3df59fdecf75621730ac559d8835252f6c3b658d5a08993`
- writes a 13-byte stub at file offset `0x55fe690` (RVA `0x55ff290`) that calls the original lookup, does `imul eax, eax, 4`, and jumps back
- replaces the 5-byte call at file offset `0x5ad9560` (RVA `0x5ada160`) with a jump to the stub
- verifies the patched title SHA-256 `5ca23b034c0ea63ecff07d969ef1409897533c9f6d8f214860fcee4e5912df4d`
- updates three build-hash string copies in `larp.exe` from `b99f876b…` to `e5540ef2…`
- verifies the final `larp.exe` SHA-256 `eef503a2d148d830eb8d728f11085c00be556db24f2e3b1ca55aa5e6f610bdb8`
- backs up the originals as `game_scarlett_master.exe.v17.3.orig` and `larp.exe.pre_jobpool`
- is idempotent when both are already patched

**Run this after `patch-larp.sh`**, on an unmodified game executable. With both patches applied, the log reports:

```text
build Xbox Series master (e5540ef2f29111d93a33edbdae9eac143cd424b26e0eb25747b24433d2661063)
```

### 3c. Optional: report Windows 11 to the layer

My final prefix has `HKCU\Software\Wine\AppDefaults\larp.exe` → `Version = win11`, so the log shows Windows 10.0 build 22000. This was set while troubleshooting FSR FG and is not required for the performance config; without it the layer reports build 19045.

### 4. Copy the title settings

After the first launch has created `~/.local/share/larp/data/7952987A/`, copy:

```bash
cp config/settings.ini ~/.local/share/larp/data/7952987A/settings.ini
```

Or set the same values in the layer's F10 menu. In short: 1920x1080, FSR performance, FSR frame generation 2x, motion blur off, lens flares off, most world/RT/texture quality options set to `low`, crowd density 15%, traffic density 20%, grass LOD 0.25, RT dynamic shadows off. Without these lower title settings, the frame rate is noticeably worse.

### 5. Launch

```bash
cd ~/Games/Larp-Navi-v17.3-RDNA1
./linux/run.sh --no-tail -- --console series-s --stream-budget 2500
```

What the pieces do:

- `--console series-s` - Xbox Series S mode, tested on this host; Series X may use more VRAM.
- `--stream-budget 2500` - keeps the title's streaming budget at the tested value; don't drop it lower.
- `--no-tail` - don't tail the log in the terminal (`~/.local/share/larp/play.log` is still written).

Wait for pipelines to finish compiling. Check progress with:

```bash
grep -E 'being made|0 being made' ~/.local/share/larp/play.log | tail
```

The cold-cache build is roughly 1–2 hours of active compilation at this worker count, not a day: on this box the 65k written blobs took ~50 minutes on Dec 24 and ~11 minutes on Dec 25. Once `0 being made` appears, load into the world. Note that an already-populated cache can drain the whole queue in seconds and then sit at the account picker for hours; don't mistake that idle menu time for compilation. World-load pipelines compile in a few minutes once the warm cache exists. Close the window normally when done; the log should end with `[larp exited with code 0]`.

## Why this configuration

- **RDNA1 8 GB profile (`linux.env`):** `LARP_MESH_FAST=1`, `LARP_MESH_FAST_AMD=1`, `LARP_MESH_EMU_SYNC=precise`, mesh pool 4/4/40, async compute, barrier merging, shadow slabs, texture compaction, DXIL shedding, RDNA float/F16 paths. This is the Larp-Navi RDNA1 template tuned for low VRAM.
- **Frame generation:** FSR performance renders at `960x544` and upscales to `1920x1080`; FSR 2x frame generation doubles presented pictures while real frames stay ~25–28. It works because the GPU still has headroom. Frame generation does **not** reduce input latency; it only smooths presentation.
- **FSR FG version pin:** `LARP_FSR_FG_VERSION=3.1` selects the 3.1.6 provider. The newer 4.0.1 provider failed on this RADV setup (FidelityFX 6 error, [larp issue #2653](https://github.com/larpcity/larp/issues/2653)); the 3.x provider works.
- **Title settings:** the layer's `settings.ini` exposes title graphics options the console build has no menu for. Most are lowered to `low`; the biggest CPU/GPU savers are RT/shadows/reflections/volumetrics/texture streaming and lowered crowd/traffic density.
- **Patched `larp.exe` + title job pool:** pins two hot environment lookups (`bvh_fences_enabled` on, `ps_keep_waterfall_enabled` off), avoiding repeated env reads on the draw/pipeline path; and scales the title's frame-batch job pool 4x (3 → 12 contexts) to stop the `+0x8f67e7` crash on longer sessions.

## Notes and gotchas

- **Don't set `LARP_VIEW_HEAP=uncapped`.** On this build it shifts hard-coded shader-replacement slots; lighting and RT shadows render black. The benign startup warning about `host view heap: title slots past 606782` / `descriptor capacity is insufficient` was present on working runs and did not block rendering.
- **Cache identity is strict.** The manifest hashes the exe hash plus the translation-affecting `LARP_*` switches. Editing `linux.env`, re-patching either `larp.exe` or the title, or changing settings that affect translated shaders makes the old cache unused and writes a new manifest after a full rebuild. Note that changing the title exe also changes its build hash (and therefore requires the hash-string update in `larp.exe`).
- **Menu compile vs world compile.** The initial 83k–88k pipeline queue is mostly menu/account-picker shaders; with `LARP_PRELOAD_THREADS=6` it compiles in the background thanks to `LARP_PIPELINE_NO_HOLD=1`. Measured cold-cache compile time on this box was ~1–1.75 hours of active blob writing (main ~50-minute build on Dec 24 plus a ~11-minute top-up on Dec 25). A 21.3-hour log span was idle account-picker time *after* the queue had already drained from cached blobs (88,528 listed → 0 being made in ~31 seconds). In an isolated v17.4 cold test on Dec 27, 2026 the ~59k menu queue finished in **~12 minutes** (57,900 blobs, ~1.7 GB) with the same 6 workers; the title then began its ~22.9k world-load queue. World load adds a queue that completes in a few minutes with a warm cache.
- **RAM/swap:** first world load touched ~14 GiB RAM and several GiB swap, with temporary multi-second stalls; it recovered and settled around 7 GB process RSS afterwards.
- **Close cleanly:** close the game window rather than killing processes. For unattended runs, `kill -TERM <larp.exe pid>` works, but don't use `xdotool` or forced input injection on Wayland.

See [docs/notes.md](docs/notes.md) for more detail.

## Credits

- [kazin1898/Larp-Navi](https://github.com/kazin1898/Larp-Navi) - compatibility layer and RDNA1 profile
- [elektricM/amd-bc250-docs](https://github.com/elektricM/amd-bc250-docs) - BC-250 hardware/driver reference
- [Localacct21/bc250-setup](https://github.com/Localacct21/bc250-setup) - my BC-250 Bazzite machine setup
- umu-launcher, GE-Proton, vkd3d-proton and RADV contributors

## Legal

This repository contains only my own configuration and notes. You must supply your own legally owned copy of the game; no game files, saves, or binaries are included or linked. Not affiliated with Rockstar Games, Take-Two, AMD, or the Larp-Navi authors.
