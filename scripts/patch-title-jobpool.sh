#!/usr/bin/env bash
# Patch the game's frame-batch job pool (3 -> 12 contexts) and update Larp-Navi's
# embedded title build hashes so its hooks still recognize the patched title.
#
# Original title SHA-256: e95020b2fa4a721db3df59fdecf75621730ac559d8835252f6c3b658d5a08993
# Patched  title SHA-256: 5ca23b034c0ea63ecff07d969ef1409897533c9f6d8f214860fcee4e5912df4d
#
# Requires larp.exe to have been patched already by patch-larp.sh (SHA-256 1c5268...).
# Usage: ./patch-title-jobpool.sh [game_scarlett_master.exe] [larp.exe]
set -euo pipefail

TITLE="${1:-$HOME/Games/GTAVI/game/game_scarlett_master.exe}"
LARP="${2:-$HOME/Games/Larp-Navi-v17.3-RDNA1/bin/larp.exe}"

[[ -f "$TITLE" ]] || { echo "error: title exe not found: $TITLE" >&2; exit 1; }
[[ -f "$LARP" ]] || { echo "error: larp.exe not found: $LARP" >&2; exit 1; }

python3 - "$TITLE" "$LARP" <<'PY'
import hashlib
import shutil
import struct
import sys
from pathlib import Path

title = Path(sys.argv[1])
larp = Path(sys.argv[2])

title_orig_sha = "e95020b2fa4a721db3df59fdecf75621730ac559d8835252f6c3b658d5a08993"
title_patched_sha = "5ca23b034c0ea63ecff07d969ef1409897533c9f6d8f214860fcee4e5912df4d"
larp_prejobpool_sha = "1c5268a43c83adc2cf8a99c29515faa2c4f619990b7c55349970c6c883965e6e"
larp_final_sha = "eef503a2d148d830eb8d728f11085c00be556db24f2e3b1ca55aa5e6f610bdb8"

old_hash = b"b99f876b74d4a77f03af5f878223b27bd647b5c35a79d5decd9f716504239e93"
new_hash = b"e5540ef2f29111d93a33edbdae9eac143cd424b26e0eb25747b24433d2661063"

def sha(p):
    return hashlib.sha256(p.read_bytes()).hexdigest()

t_sha = sha(title)
l_sha = sha(larp)

if t_sha == title_patched_sha and l_sha == larp_final_sha:
    print(f"already patched: {title} and {larp}")
    raise SystemExit(0)

if t_sha != title_orig_sha:
    print("error: unsupported game executable", file=sys.stderr)
    print(f"  file:     {t_sha}", file=sys.stderr)
    print(f"  expected: {title_orig_sha}", file=sys.stderr)
    raise SystemExit(1)

if l_sha == larp_final_sha:
    print("error: title is unpatched but larp.exe already has the patched-title hashes.", file=sys.stderr)
    print("Restore larp.exe to the pre-jobpool build first (SHA-256 " + larp_prejobpool_sha + ").", file=sys.stderr)
    raise SystemExit(1)

if l_sha != larp_prejobpool_sha:
    print("error: larp.exe is not in the expected pre-jobpool state", file=sys.stderr)
    print(f"  file:     {l_sha}", file=sys.stderr)
    print(f"  expected: {larp_prejobpool_sha}", file=sys.stderr)
    print("Run ./patch-larp.sh first on an unmodified Larp-Navi v17.3 RDNA1 binary.", file=sys.stderr)
    raise SystemExit(1)

# Offsets are for the Xbox Series master build of game_scarlett_master.exe.
# .text: RVA 0x1000 -> file offset 0x400, so file_offset = rva - 0xc00.
def fo(rva):
    return rva - 0x1000 + 0x400

CAVE = 0x55FF290          # 0xCC padding turned into a 13-byte stub
LOOKUP = 0x50CEF40        # lookup function the original call site invokes
CALLSITE = 0x5ADA160      # call lookup; eax = pool count (3)
RET_TO = 0x5ADA165        # instruction after the call

data = bytearray(title.read_bytes())
assert data[fo(CAVE):fo(CAVE) + 16] == b"\xcc" * 16, "unexpected bytes in title code cave"
assert data[fo(CALLSITE):fo(CALLSITE) + 5] == bytes.fromhex("e8db4d5fff"), "unexpected title call site"

call_rel = LOOKUP - (CAVE + 5)
jmp_rel = RET_TO - (CAVE + 13)
jmp_site = CAVE - (CALLSITE + 5)

# call lookup; imul eax, eax, 4; jmp back
stub = b"\xe8" + struct.pack("<i", call_rel) + bytes.fromhex("6bc004") + b"\xe9" + struct.pack("<i", jmp_rel)
assert len(stub) == 13

data[fo(CAVE):fo(CAVE) + len(stub)] = stub
data[fo(CALLSITE):fo(CALLSITE) + 5] = b"\xe9" + struct.pack("<i", jmp_site)

tmp_title = title.with_name(title.name + ".jobpool.tmp")
tmp_title.write_bytes(data)
tmp_title.chmod(title.stat().st_mode)
new_t_sha = sha(tmp_title)
if new_t_sha != title_patched_sha:
    tmp_title.unlink(missing_ok=True)
    raise SystemExit(f"error: patched title hash mismatch: {new_t_sha}")

# Patch larp.exe's embedded copy of the title build hash so hooks recognize the patched build.
ldata = bytearray(larp.read_bytes())

def replace_at(off, old_b, new_b):
    cur = bytes(ldata[off:off + len(old_b)])
    if cur != old_b:
        raise SystemExit(f"error: unexpected larp.exe bytes at {off:#x}: {cur!r}")
    ldata[off:off + len(old_b)] = new_b

# Same lengths: 64-byte BLAKE3 hex strings, 16-byte prefix, and a rotated copy.
replace_at(17979560, old_hash, new_hash)
replace_at(13760352, old_hash[:16], new_hash[:16])
replace_at(13759968, old_hash[32:] + old_hash[:32], new_hash[32:] + new_hash[:32])

tmp_larp = larp.with_name(larp.name + ".jobpool.tmp")
tmp_larp.write_bytes(ldata)
tmp_larp.chmod(larp.stat().st_mode)
new_l_sha = sha(tmp_larp)
if new_l_sha != larp_final_sha:
    tmp_title.unlink(missing_ok=True)
    tmp_larp.unlink(missing_ok=True)
    raise SystemExit(f"error: patched larp.exe hash mismatch: {new_l_sha}")

# Backups next to the originals (never overwrite an existing backup).
t_backup = title.with_name(title.name + ".v17.3.orig")
l_backup = larp.with_name(larp.name + ".pre_jobpool")
if not t_backup.exists():
    shutil.copy2(title, t_backup)
    print(f"backup: {t_backup}")
if not l_backup.exists():
    shutil.copy2(larp, l_backup)
    print(f"backup: {l_backup}")

# Commit the title first, then larp.
tmp_title.replace(title)
tmp_larp.replace(larp)

print(f"patched title job pool: {title}")
print(f"  sha256: {title_patched_sha}")
print(f"patched title hashes in: {larp}")
print(f"  sha256: {larp_final_sha}")
PY
