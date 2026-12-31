#!/usr/bin/env bash
# Launch GTA VI (PS5, PPSA38500) on the BC-250 with KytyPS5-Native (MastaG nightly).
# Requires: extracted game folder (eboot.bin + sce_sys/param.json), kernel args set,
# and the kyty-lodhw helper running. KYTY_AMPR_CMDBUF_OVERFLOW=1 works around the
# AMPR command-buffer-full crash (MastaG/KytyPS5-Native#70).
set -euo pipefail

GAME="${GAME:-$HOME/Games/PS5/GTAVI}"
KYTY_APPIMAGE="${KYTY_APPIMAGE:-$HOME/Applications/KytyPS5-Native-MastaG-x86_64.AppImage}"

[ -x "$KYTY_APPIMAGE" ] || { echo "Kyty AppImage not found or not executable: $KYTY_APPIMAGE" >&2; exit 1; }
[ -f "$GAME/eboot.bin" ] || { echo "Game folder missing eboot.bin: $GAME" >&2; exit 1; }
[ -f "$GAME/sce_sys/param.json" ] || { echo "Game folder missing sce_sys/param.json: $GAME" >&2; exit 1; }

exec env KYTY_AMPR_CMDBUF_OVERFLOW=1 "$KYTY_APPIMAGE" "$GAME"
