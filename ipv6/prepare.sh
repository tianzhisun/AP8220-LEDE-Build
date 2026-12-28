#!/usr/bin/env bash
# Patch package/network/services/ppp/files/lib/netifd/ppp6-up to support the
# /etc/qwrt-v6.off flag for suppressing automatic wan_6 derivation.
# Enforces exact upstream/patched hashes, unique anchor, ordering, mode 0755, and sh -n.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OPENWRT_DIR="${1:-$PWD}"

TARGET="$OPENWRT_DIR/package/network/services/ppp/files/lib/netifd/ppp6-up"
PATCH_FILE="$HERE/ppp6-up-wan-switch.patch"

EXPECTED_ORIG_SHA256="6b09ba62b15a59bd27cc021bcdd229459f78440fd59a5ff82c5ef71e98fd9a19"
EXPECTED_PATCHED_SHA256="91e8ff4caa909b96a45d867b61a590de9604db6cfbe45d107f27963f347aee49"

test -f "$TARGET" || { echo "ERROR: ppp6-up source not found: $TARGET" >&2; exit 1; }
test -f "$PATCH_FILE" || { echo "ERROR: patch file not found: $PATCH_FILE" >&2; exit 1; }

validate_structure() {
  TARGET="$1" python3 - <<'PY'
from pathlib import Path
import os

path = Path(os.environ["TARGET"])
lines = path.read_text().splitlines()

switch_line = 'if [ "$PPP_IPPARAM" = wan ] && [ -f /etc/qwrt-v6.off ]; then exit 0; fi'
anchor_line = 'if [ -n "$AUTOIPV6" ]; then'
peerdns_line = '\t\tjson_add_boolean peerdns 0'
proto_line = 'proto_send_update "$PPP_IPPARAM"'
ubus_line = '\tubus call network add_dynamic "$(json_dump)"'

anchor_idxs = [i for i, l in enumerate(lines) if l == anchor_line]
switch_idxs = [i for i, l in enumerate(lines) if l == switch_line]
peerdns_idxs = [i for i, l in enumerate(lines) if l == peerdns_line]
proto_idxs = [i for i, l in enumerate(lines) if l == proto_line]
ubus_idxs = [i for i, l in enumerate(lines) if l == ubus_line]

if len(anchor_idxs) != 1:
    raise SystemExit(f"ERROR: Expected 1 AUTOIPV6 anchor in {path}, found {len(anchor_idxs)}")
if len(switch_idxs) != 1:
    raise SystemExit(f"ERROR: Expected 1 switch guard in {path}, found {len(switch_idxs)}")
if len(peerdns_idxs) != 1:
    raise SystemExit(f"ERROR: Expected 1 wan peerdns=0 guard in {path}, found {len(peerdns_idxs)}")
if len(proto_idxs) != 1 or len(ubus_idxs) != 1:
    raise SystemExit(f"ERROR: Missing expected proto_send_update or ubus add_dynamic line in {path}")
if not (proto_idxs[0] < switch_idxs[0] == anchor_idxs[0] - 1 < peerdns_idxs[0] < ubus_idxs[0]):
    raise SystemExit(
        f"ERROR: Incorrect line ordering in {path}: "
        f"proto={proto_idxs[0]} switch={switch_idxs[0]} anchor={anchor_idxs[0]} peerdns={peerdns_idxs[0]} ubus={ubus_idxs[0]}"
    )
PY
}

ACTUAL_SHA="$(sha256sum "$TARGET" | awk '{print $1}')"

if [[ "$ACTUAL_SHA" == "$EXPECTED_ORIG_SHA256" ]]; then
  # Verify unique anchor before applying minimal unified diff.
  ANCHOR_COUNT="$(grep -Fxc 'if [ -n "$AUTOIPV6" ]; then' "$TARGET" || true)"
  SWITCH_COUNT="$(grep -Fc 'qwrt-v6.off' "$TARGET" || true)"
  if [[ "$ANCHOR_COUNT" != "1" || "$SWITCH_COUNT" != "0" ]]; then
    echo "ERROR: Unexpected anchor/switch count in $TARGET (anchor=$ANCHOR_COUNT switch=$SWITCH_COUNT)" >&2
    exit 1
  fi
  patch --batch --forward --no-backup-if-mismatch -p1 -d "$OPENWRT_DIR" < "$PATCH_FILE"
  chmod 0755 "$TARGET"
  echo "Patched $TARGET with WAN IPv6 auto-derive switch."
elif [[ "$ACTUAL_SHA" == "$EXPECTED_PATCHED_SHA256" ]]; then
  chmod 0755 "$TARGET"
  echo "$TARGET already patched cleanly (idempotent)."
else
  echo "ERROR: Unexpected ppp6-up SHA-256 ($ACTUAL_SHA) in $TARGET; expected upstream $EXPECTED_ORIG_SHA256 or patched $EXPECTED_PATCHED_SHA256" >&2
  exit 1
fi

FINAL_SHA="$(sha256sum "$TARGET" | awk '{print $1}')"
if [[ "$FINAL_SHA" != "$EXPECTED_PATCHED_SHA256" ]]; then
  echo "ERROR: Patched ppp6-up SHA-256 mismatch: got $FINAL_SHA, expected $EXPECTED_PATCHED_SHA256" >&2
  exit 1
fi

test -x "$TARGET" || { echo "ERROR: $TARGET is not executable" >&2; exit 1; }
validate_structure "$TARGET"
sh -n "$TARGET"
echo "Verified patched ppp6-up (sha256=$FINAL_SHA, mode=0755, sh -n OK)."
