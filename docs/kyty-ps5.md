# GTA VI (PS5) via KytyPS5-Native on BC-250 (Bazzite)

Second, separate way to run GTA VI on the same board: the **PS5 version** (`PPSA38500`, `01.003.001`) through **KytyPS5-Native**, instead of the Xbox Series build through Larp-Navi + Wine/Proton.

Status: boots into the game (intro / first-run setup reached) on Bazzite, with the AMPR command-buffer fix below. Still experimental and not long-term stability tested.

## Tested host

- AMD BC-250, 16 threads, ~14 GiB usable RAM, 24 active CUs (stock, not unlocked)
- Bazzite 44, kernel `7.2.9-ogc3.1.fc44.x86_64`, glibc 2.43, SELinux enforcing
- Stock AMDGPU/KFD module (no CachyOS kernel or replacement module), Mesa RADV
- 512 MiB UMA/VRAM, 16 GiB GTT (`ttm.pages_limit=4194304`), 16 GiB disk swap + zram
- Game: `PPSA38500`, version `01.003.001`, **extracted folder** on NVMe (not `.zar`/`.pkg`)
- Emulator: [MastaG/KytyPS5-Native](https://github.com/MastaG/KytyPS5-Native) nightly `bc250-nightly-20261230-1337-adb36bb` (AppImage, SHA-256 `6a02ad149e52ae2d9fc8ab1482cae81c4be60c19d79b2a480efadb31d812b474`)

## Why this route

- The PS5 build's GPU command buffers run natively on the BC-250's PS5-derived GPU (`gfx1013`); no D3D12→Vulkan/Wine translation layer.
- MastaG's current nightlies have a tested profile for **PPSA38500 01.003.001** (`upscaler-profiles/tested/PPSA38500-01.003.001-a8a89fac5b24.json`, `usable: 1`) and include the AMPR overflow workaround.
- Still experimental: Bazzite's stock kernel lacks Valve explicit sync and the BC-250 page-table patches, so streaming stutters are expected; GPU resets can hang the board (keep a second boot entry).

## What was needed

### 1. Extracted game folder

Kyty reads a dump folder with `eboot.bin` + `sce_sys/param.json` (or a plaintext debug package). A retail/encrypted FPKG must be unpacked first; this release's outer PFS was encrypted, so the `.pkg` could not be read directly.

Used [Alembic](https://github.com/fthdgn-gh/Alembic) `v0.8.6` to stream the package into a folder:

```bash
alembic convert /path/to/game.pkg ~/Games/PS5/GTAVI --to folder
```

- Logical output: ~580 GB across 236 files (the FPKG itself was ~212 GB compressed).
- Needs ~580 GB free on NVMe; the extracted folder is what Kyty streams from.
- Verify the resulting folder has `eboot.bin` and `sce_sys/param.json`.

### 2. Kernel arguments and sysctl

Staged with `rpm-ostree` and activated by reboot:

```bash
sudo rpm-ostree kargs \
  --append-if-missing=amdgpu.sched_policy=2 \
  --append-if-missing=amdgpu.vm_update_mode=0 \
  --append-if-missing=amdgpu.cwsr_enable=0
```

- `ttm.pages_limit=4194304` (16 GiB) was already set; Kyty asks for at least `3670016` (14 GiB).
- `/etc/sysctl.d/99-bc250-kyty.conf`: `vm.compact_unevictable_allowed=0` (doctor warning).
- Verify after reboot: `/sys/module/amdgpu/parameters/{sched_policy,vm_update_mode,cwsr_enable}` = `2,0,0`.

### 3. GPU helper under SELinux (Bazzite fix)

The bundled `kyty-lodhw` installed to `/var/lib/kyty-beta-system/kyty-lodhw` fails on Bazzite with `status=203/EXEC` because the file stays `var_lib_t` and cannot be executed. Working fix, used by the Reddit Bazzite report:

```bash
sudo install -m 0755 -o root -g root /path/to/kyty-lodhw /usr/local/bin/kyty-lodhw
sudo restorecon -v /usr/local/bin/kyty-lodhw   # bin_t
```

Systemd drop-in `/etc/systemd/system/kyty-lodhw.service.d/override.conf`:

```ini
[Service]
ExecStart=
ExecStart=/usr/local/bin/kyty-lodhw /run/kyty-lodhw.sock 1000
```

Then `sudo systemctl daemon-reload && sudo systemctl restart kyty-lodhw.service`. It must listen on `/run/kyty-lodhw.sock`; logs then show KFD queues and PS5 register setup instead of the fallback. SELinux stays enforcing.

### 4. Use the MastaG nightly, not the dmoraza Beta, for this game version

Tried `dmoraza` v0.2.1 first: it selected its old TAA core for PPSA38500, and crashed after a few minutes of play with:

```text
ampr: append of 16 bytes to command buffer ... refused (full): ...
Unhandled host exception: type=1 code=11 ... address=0x0 in src/loader/runtimeLinker.cpp:832
```

The launcher labels this "AMDGPU / KFD mapping or queue error", but there are no kernel GPU faults. It matches [MastaG/KytyPS5-Native#70](https://github.com/MastaG/KytyPS5-Native/issues/70): the title's AMPR/AMM command buffer fills (65792 bytes) and the title asserts. Upstream added an opt-in switch in the `bc250` branch:

```bash
export KYTY_AMPR_CMDBUF_OVERFLOW=1
```

That switch is present in `kyty_emulator_gta_vi` / `kyty_emulator_native` but not in the old TAA core. The MastaG nightly is newer than the Beta, has the switch, and has a tested profile for `01.003.001`.

### 5. Add the game folder and launch

Either add `~/Games/PS5` through the launcher's Global settings → game folders, or set it in `~/.config/Kyty/Kyty.ini`:

```ini
[Launcher]
game_dirs=/home/YOUR_USER/Games/PS5
```

Launch the game directly with the fix enabled (also what the desktop shortcut runs):

```bash
KYTY_AMPR_CMDBUF_OVERFLOW=1 \
  ~/Applications/KytyPS5-Native-MastaG-x86_64.AppImage \
  ~/Games/PS5/GTAVI
```

`scripts/kyty-gta6.sh` wraps this with `GAME` / `KYTY_APPIMAGE` overrides.

To make the launcher's own Play button use the fix too, put it in the per-title env file (`kytyps5-run.sh` reads it on every launch):

```bash
mkdir -p ~/.config/KytyPS5-Native/env
echo 'KYTY_AMPR_CMDBUF_OVERFLOW=1' > ~/.config/KytyPS5-Native/env/PPSA38500
```

Without that file, launching from the launcher misses the variable and hits the same AMPR overflow crash again after ~3 minutes.

## Pre-launch RAM cleanup

GTA VI pushes the 16 GB shared pool hard, so the launcher script frees memory first (`scripts/bc250-free-ram`):

1. Closes heavy user apps that are not needed while playing: Chrome, Firefox, qBittorrent, Discord, Spotify, and the MastaG launcher window.
2. Runs a tiny root helper to `sync`, write `3` to `/proc/sys/vm/drop_caches`, and compact memory.
3. Then starts Kyty with `KYTY_AMPR_CMDBUF_OVERFLOW=1`.

Install the root helper once (so launches need no password prompt):

```bash
sudo install -m 0755 -o root -g root scripts/bc250-drop-caches.root /usr/local/sbin/bc250-drop-caches
sudo install -m 0440 config/bc250-drop-caches.sudoers /etc/sudoers.d/bc250-drop-caches  # edit USER first
```

Then install the user scripts and desktop shortcut:

```bash
install -m 0755 scripts/bc250-free-ram scripts/kyty-gta6.sh ~/.local/bin/
# edit config/kyty-gta6.desktop for your user and copy it to ~/Desktop
```

Measured on this box: 4.6 GiB used / 8.9 GiB free / 2.2 GiB cache → 3.9 GiB used / 11 GiB free / 579 MiB cache after the cleanup. Use `bash ~/.local/bin/bc250-free-ram` any time to run just the cleanup; the log is `/tmp/kyty-free-ram.log`.

Note: `bc250-drop-caches` only runs those three sysctls as root, and the sudoers rule allows exactly that command without a password.

## What was observed

- MastaG nightly matched the `PPSA38500 01.003.001` profile and ran for 6+ minutes including the intro/prison scene without the AMPR command-buffer crash.
- Log shows the expected stock-kernel limits:
  - `this kernel takes no AMDGPU_VM_EXPLICIT_SYNC` → page-table updates wait for GPU work; streaming stutters.
  - `[amm-winmap] off ... kernel without DRM_IOCTL_AMDGPU_BC250_WINMAP`.
  - 24 active CUs on the stock driver.
- Hiccups during play are partly first-run shader/asset streaming and partly RAM pressure (~14 GiB used on 16 GiB shared with GPU). Closing browsers, lowering output to 1920×1080, and using a lighter upscale preset helps.
- Saves/settings for this route are under `~/.local/share/KytyPS5-Native/` and `~/.config/KytyPS5-Native/`; they are separate from the dmoraza Beta install.
- The 200 GB `.7z` / FPKG source can be deleted from NVMe after extraction; the extracted folder is what runs. `~/Games/PS5/GTAVI` alone is ~541 GiB on disk.

## Credits / references

- [MastaG/KytyPS5-Native](https://github.com/MastaG/KytyPS5-Native) (nightlies) and [MastaG issue #70](https://github.com/MastaG/KytyPS5-Native/issues/70)
- [dmorazasanchez BC-250 HelixSR fork](https://github.com/dmorazasanchez/KytyPS5-Native---BC-250-HelixSR-) (first install, HelixSR, profile matching)
- [fthdgn-gh/Alembic](https://github.com/fthdgn-gh/Alembic) (FPKG → folder conversion)
- r/BC250Gaming Bazzite report: "GTA VI on AMD BC-250 with Bazzite — KytyPS5 Beta 11 + Decky LSFG"
- Legal: use only game files you obtained legally; no game files, keys, or saves are in this repo.
