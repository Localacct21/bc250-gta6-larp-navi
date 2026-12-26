#!/usr/bin/env bash
# Patch Larp-Navi v17.3 RDNA1 bin/larp.exe for BC-250 hot-path env lookups.
# Usage: ./patch-larp.sh [/path/to/bin/larp.exe]
set -euo pipefail

EXE="${1:-$HOME/Games/Larp-Navi-v17.3-RDNA1/bin/larp.exe}"

if [[ ! -f "$EXE" ]]; then
  echo "error: larp.exe not found: $EXE" >&2
  exit 1
fi

python3 - "$EXE" <<'PY'
import hashlib
import shutil
import sys
from pathlib import Path

exe = Path(sys.argv[1])
original_sha = "d07ec0b321d750ba4e79efb2176959c2e02ef25e7c9fe6b910bcdcad203de9e5"
patched_sha = "1c5268a43c83adc2cf8a99c29515faa2c4f619990b7c55349970c6c883965e6e"
final_sha = "eef503a2d148d830eb8d728f11085c00be556db24f2e3b1ca55aa5e6f610bdb8"

# file offset, expected original bytes, patched bytes, description
patches = [
    (
        0xA5AB60,
        bytes.fromhex("55415741565657534883ec68"),
        bytes.fromhex("b801000000c3"),
        "bvh_fences_enabled -> true",
    ),
    (
        0xAB8A70,
        bytes.fromhex("565755534883ec480fb62dfe2d980240"),
        bytes.fromhex("31c0c3"),
        "ps_keep_waterfall_enabled -> false",
    ),
]

data = bytearray(exe.read_bytes())
sha = hashlib.sha256(data).hexdigest()

if sha == final_sha:
    print(f"already patched (including title build hash update): {exe} ({sha})")
    raise SystemExit(0)

if sha == patched_sha:
    print(f"already hot-patched (run patch-title-jobpool.sh next): {exe} ({sha})")
    raise SystemExit(0)

if sha != original_sha:
    print("error: unsupported larp.exe build", file=sys.stderr)
    print(f"  file:     {sha}", file=sys.stderr)
    print(f"  expected: {original_sha}", file=sys.stderr)
    print("This patch only applies to Larp-Navi v17.3 RDNA1 bin/larp.exe.", file=sys.stderr)
    raise SystemExit(1)

for off, old, new, name in patches:
    cur = bytes(data[off:off + len(old)])
    if cur != old:
        raise SystemExit(
            f"error: unexpected bytes at {off:#x} for {name}: {cur.hex()} != {old.hex()}"
        )

backup = exe.with_name(exe.name + ".v17.3.orig")
if not backup.exists():
    shutil.copy2(exe, backup)
    print(f"backup: {backup}")
else:
    print(f"backup already exists: {backup}")

for off, old, new, name in patches:
    data[off:off + len(new)] = new
    print(f"patched {name} at {off:#x}")

exe.write_bytes(data)
new_sha = hashlib.sha256(data).hexdigest()
if new_sha != patched_sha:
    raise SystemExit(f"error: patched hash mismatch: {new_sha}")
print(f"ok: {exe}")
print(f"sha256: {new_sha}")
PY
