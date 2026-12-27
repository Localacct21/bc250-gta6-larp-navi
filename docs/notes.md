# Notes: what was tuned and why

## Host

- AMD BC-250 (Cyan Skillfish, RDNA 1, RADV `GFX1013`, `1002:13fe`)
- Bazzite 44, kernel `7.2.9-ogc3.1.fc44.x86_64`
- 8 cores / 16 threads, ~14 GiB usable RAM, GPU budget reported as 10,469 MB
- Mesa/RADV, vkd3d-proton from GE-Proton11-19, umu-launcher 1.4.4
- Game build: Xbox Series (title data path `~/.local/share/larp/data/7952987A`)

## Baseline diagnosis

The untuned world run was CPU-side bound, not GPU-bound:

- ~17.5–19 fps real
- 3,000–5,500 draws/frame
- GPU only ~33–61% busy
- 0.0 ms/frame waiting for the GPU
- process RSS ~7 GB once settled
- initial world load briefly used all ~14 GiB RAM and several GiB swap

So the main opportunities were lowering CPU-side simulation/render work, cutting draw/mesh overhead, and using the idle GPU for frame generation.

## Final configuration pieces

### 1. RDNA 1 8 GB profile (`config/linux.env`)

From the Larp-Navi README 8 GB RDNA 1 template, plus the tuning lines:

- FastMesh / mesh emulation: `LARP_MESH_FAST=1`, `LARP_MESH_FAST_AMD=1`, `LARP_MESH_EMU_SYNC=precise`, `LARP_MESH_EMU_MB=4`, `LARP_MESH_COMPACT_MB=4`, `LARP_MESH_EMU_RING=40`, `LARP_MESH_ROOT_DELTA=1`
- Lighting: `LARP_EMPTY_WALKS=1`, `LARP_AMBIENT_HYBRID=0`, `LARP_AMBIENT_SHADE=0`, `LARP_AMBIENT_CHROMA_SCRUB=1`
- Async / barriers: `LARP_ASYNC_COMPUTE=1`, `LARP_SUBRENDER_WORKERS=5`, `LARP_BARRIER_MERGE=1`, `LARP_PAGER_BACKOFF=1`
- VRAM: `LARP_SHADOW_SLABS=1`, `LARP_COMPACT_TEXTURES=1`, `LARP_SHED_DXIL=1`, `LARP_STREAM_NATIVE_POOL=1`
- RDNA 1 shader paths: `LARP_RDNA_FLOAT=1`, `LARP_F16_HW_CVT=1`, `LARP_COHERENT_VIEWS=smart`
- Anti-stutter compiler behavior: `LARP_PIPELINE_NO_HOLD=1`, `LARP_PIPELINE_WAIT_MS=4`, `LARP_PRELOAD_THREADS=6`, `LARP_LASTING_LIVE_WAIT_MS=16`, `LARP_CULL_FIRST=1`

Extra lines in my final env:

- `LARP_FSR_FG_VERSION=3.1` — selects FSR FG 3.1.6. The 4.0.1 provider (FidelityFX 6) failed on RADV here. The log showed both 4.0.1 and 3.1.6 offered; pinning 3.1 makes FSR FG reliable.
- `LARP_SKIP_SHADOW_MESH=keep=3`
- `LARP_SKIP_SHADOW_VS=keep=3`
- `LARP_DYN_LOD=22,28,0.50,0.75`
- `LARP_MIP_BIAS=auto-soft`

`LARP_XESS_SANITIZE=1` is harmless here even with FSR output; it only applies if XeSS is used.

### 2. Upscaler and frame generation

- `LARP_UPSCALER=fsr`
- `LARP_UPSCALER_SCALE=performance`
- `LARP_FRAME_GENERATION=2x`
- `LARP_FRAME_GENERATOR=fsr`

Log confirmation:

```text
FSR: the title's upscaler context made ... max_render=960x544 max_upscale=1920x1080
frame generation by FSR at the start, 1 generated to each frame (2x)
```

The performance scale with 1080p output renders internally at 960x544. Frame generation then interpolates one generated picture between the title's real frames. During the measured world run this produced ~26–28 real fps and ~50–57 shown pictures/s with zero late frames.

### 3. Title settings (`config/settings.ini`)

The console build has no graphics options menu; the layer exposes the title's own settings through `settings.ini` or its F10 overlay. My copy sets 61 of 118 options. Key changes from the title's defaults:

- 1920x1080, FSR performance, FSR 2x FG
- motion blur off, lens flares off
- crowd density 15%, traffic density 20%
- grass LOD 0.25, small cull threshold 4
- most quality options to `low`: GI, lighting, shadows, reflections, water, volumetrics, tessellation, particles, decals, textures limits
- RT directional/local shadows `low`, RT dynamic/long/particle shadows off
- water SSR off, SSR sample count 1, map MSAA off, timecycle quality low
- shadow soft shadows low, SSRO sample count 1, grass shadows low

These settings make a large difference in the CPU-bound world; keep `settings.ini` in sync with `linux.env` or set them through F10.

### 4. Patched `larp.exe` (hot-path env lookups)

Two environment lookups on hot paths were replaced with constant returns in the v17.3 RDNA1 binary:

| File offset | RVA | Function | Patched behavior |
|---|---|---|---|
| `0xa5ab60` | `0xa5b760` | `bvh_fences_enabled` | return `true` (`b8 01 00 00 00 c3`) |
| `0xab8a70` | `0xab9670` | `ps_keep_waterfall_enabled` | return `false` (`31 c0 c3`) |

The values match the normal observed defaults (`bvh_fences=true`, `ps_keep_waterfall=false`), but reading env vars on the draw/pipeline path was slow enough to throttle pipeline creation to ~1–2/min in the unpatched run. With the patch the cache compiled normally and there is no need to attach gdb at runtime.

SHA-256 after this step: `1c5268a43c83adc2cf8a99c29515faa2c4f619990b7c55349970c6c883965e6e`

Keep `larp.exe.v17.3.orig` for verification/rollback. Restoring it means re-patching plus a cache rebuild.

### 5. Title job pool patch + larp build-hash update

After ~14 minutes in the world, the game crashed with `0x80000003` at `title+0x8f67e7`. This is a known title-side bug on 8 GB cards under Proton: the frame-batch context pool (3 contexts) runs out (upstream Larp issue #2989). Newer Larp forks fix it with `LARP_JOBPOOL_SCALE=4` (3 → 12 contexts), which is not present in the v17.3 binary.

I patched the title's pool-size call:

- 13-byte stub at file offset `0x55fe690` / RVA `0x55ff290` (inside `CC` padding):
  `call lookup; imul eax, eax, 4; jmp back`
- 5-byte jump at file offset `0x5ad9560` / RVA `0x5ada160` to the stub
- original title SHA-256: `e95020b2fa4a721db3df59fdecf75621730ac559d8835252f6c3b658d5a08993`
- patched title SHA-256: `5ca23b034c0ea63ecff07d969ef1409897533c9f6d8f214860fcee4e5912df4d`

Because the title binary changed, its BLAKE3 build hash changed; Larp-Navi's embedded expected-build strings in `larp.exe` were updated in three places (full 64-char hash, first 16-char prefix, and rotated 64-char copy) so hooks still recognize the game:

- old prefix/hash: `b99f876b74d4a77f03af5f878223b27bd647b5c35a79d5decd9f716504239e93`
- new prefix/hash: `e5540ef2f29111d93a33edbdae9eac143cd424b26e0eb25747b24433d2661063`

Final `larp.exe` SHA-256 (hot patch + jobpool hash update): `eef503a2d148d830eb8d728f11085c00be556db24f2e3b1ca55aa5e6f610bdb8`

Verified at runtime: the pool object reported `element_size 0x9660, count 12, in_use 0` (was 3), the log reported build `e5540ef2…`, and all Larp hooks installed normally.

`patch-larp.sh` and `patch-title-jobpool.sh` automate both steps with hash/offset checks and automatic backups (`larp.exe.v17.3.orig`, `larp.exe.pre_jobpool`, `game_scarlett_master.exe.v17.3.orig`). Do not redistribute patched game executables; only the scripts are in this repo.

### 5b. Wine version tweak (optional)

The prefix has `HKCU\Software\Wine\AppDefaults\larp.exe` → `Version=win11`, so the log shows Windows 10.0 build 22000. I set this while troubleshooting FSR FG; it is not required for the performance setup.

### 6. Things intentionally not enabled

- `LARP_VIEW_HEAP=uncapped` — **do not use** on this setup. The fork's source notes replacement shaders hard-code 1,000,000 view slots; uncapped shifts slots and makes lighting/RT shadows render black.
- XeSS upscaling — FSR performance was chosen because it is lighter on RDNA 1 (DP4a XeSS costs more GPU time) and still supports FSR frame generation. XeSS is an alternative if you prefer its image quality and have GPU headroom.
- Lowering `--stream-budget` below 2500 — keep 2500 as tested.

## Cache behavior and cold start

The runner caches compiled pipelines in `~/.cache/larp/pipelines/`.

- The warm manifest's identity includes the `larp.exe` hash, translation-affecting `LARP_*` switches, and the settings that change translated shaders.
- Any change to those invalidates the manifest. Old blobs remain on disk but are not reused by the new identity; the layer writes a new manifest after rebuilding.
- Measured cold-build timings (v17.3, local UTC-5):
  - Final cache: 65,247 blobs (~2.07 GB) in `blobs-485cd3188941c1c8/`; `warm-manifest-v1.bin` ~2.8 MB.
  - Blob mtimes show active writes on only 64 distinct minutes across Dec 24–26, 2026:
    - Dec 24 20:34–20:50: ~2,859 blobs (~16 min)
    - Dec 24 20:57–21:24: ~55,036 blobs (~27 min), including the main burst after the hot-path patch; the whole Dec 24 session spans ~50 minutes.
    - Dec 25 09:40–09:50: ~6,820 blobs (~11 min)
    - Dec 25 10:21–13:19 and Dec 26 11:21–11:23: a few hundred sparse top-ups.
  - So the actual cold build cost **~1–1.75 hours of active compilation** (about 62 minutes of active windows with gaps ≤5 min; ~105 minutes if counting all session spans including idle gaps). This is the number to plan around, not 21 hours.
  - The 21.32-hour `play.log` from the final Dec 25 19:04 UTC → Dec 26 16:23 UTC run was **not** compilation. At 19:04:41 it listed 88,528 pipelines, drained 76,798 → `0 being made` by 19:05:12 (~31 seconds) using blobs already on disk, then sat at the account picker at 60 fps until the ~3-minute world test at the end. Most of that log span was idle menu time.
  - World-load pipelines finished a few minutes after entering the world (the previous baseline run's world queue was ~22.7k and took ~8 minutes).
- Isolated v17.4 cold-cache test (Dec 27 23:27 UTC, patched `larp.exe`, same 6 preload workers): in the first ~6 minutes ~2,800 pipeline blobs were written and the menu queue fell 59,183 → 57,751 (~250 pipelines/min, ~500 blobs/min). At those early rates the ~59k menu queue projects to roughly **2–4 hours** of active compilation, still far below the old 21-hour misreading; the test is ongoing. v17.4 remains under evaluation; v17.3 stays the known-good rollback.

Once warm, launch with the exact same `linux.env`, patched exe, and `settings.ini`; don't touch env vars unless you're ready to wait through another rebuild.

If you want to test a runtime-only change (e.g. upscaler scale or frame generation multiplier), prefer the layer's F10 overlay. Settings that affect translated shaders still change cache identity; title settings not affecting shader translation are cheaper to change.

## Known benign startup messages

These appeared on working runs and did not stop rendering:

```text
host view heap: hold 1000000 views
host view heap: title slots past 606782 read a null slot count=1245184 end=606782
descriptor capacity is insufficient ... missing=638402 host_slots=1000000
dispatch: dropped, no host pipeline pipeline=0x...
```

The dispatch drops are expected while pipelines are still compiling; check `being made` reaching 0 in-world. Other startup noise: missing `SDL3.dll` (controller fallback), missing `_nvngx.dll` (DLSS not present; FSR is used), missing `dittosr` runtime. They do not affect this FSR-based config.

## Shutdown

Close the game window normally. A clean exit logs:

```text
title: constraining then suspending (window closed)
title: ending (suspended)
[larp exited with code 0]
```

For scripts, send `SIGTERM` to the `larp.exe` process. Avoid `xdotool` key injection on KDE Wayland; it triggers Remote Control permission prompts.
