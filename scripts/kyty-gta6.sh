#!/usr/bin/env bash
# Pre-launch RAM cleanup + GTA VI (PS5, PPSA38500) via KytyPS5-Native (MastaG).
set -u
GAME="${GAME:-$HOME/Games/PS5/GTAVI}"
KYTY_APPIMAGE="${KYTY_APPIMAGE:-$HOME/Applications/KytyPS5-Native-MastaG-x86_64.AppImage}"

# 1. Free RAM (closes Chrome/Firefox/qBittorrent/launcher + drops caches)
if [ -x "$(dirname "$0")/bc250-free-ram" ]; then
  KEEP_LAUNCHER=0 bash "$(dirname "$0")/bc250-free-ram"
elif [ -x "$HOME/.local/bin/bc250-free-ram" ]; then
  bash "$HOME/.local/bin/bc250-free-ram"
fi

# 2. Checks
[ -x "$KYTY_APPIMAGE" ] || { echo "Kyty AppImage not found or not executable: $KYTY_APPIMAGE" >&2; exit 1; }
[ -f "$GAME/eboot.bin" ] || { echo "Game folder missing eboot.bin: $GAME" >&2; exit 1; }
[ -f "$GAME/sce_sys/param.json" ] || { echo "Game folder missing sce_sys/param.json: $GAME" >&2; exit 1; }

# 3. Launch with the AMPR command-buffer overflow workaround
exec env KYTY_AMPR_CMDBUF_OVERFLOW=1 "$KYTY_APPIMAGE" "$GAME"
