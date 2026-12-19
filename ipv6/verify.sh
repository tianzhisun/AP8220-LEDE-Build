#!/usr/bin/env bash
# Verify /lib/netifd/ppp6-up inside built sysupgrade rootfs (or --rootfs-dir)
# and run isolated behavioral smoke checks directly on the extracted script.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EXPECTED_PATCHED_SHA256="e58604102b5c2e1968d4c9a76c42a3c5e54c259d70c93ebd33150f5ec2727418"

ROOTFS_DIR=""
SYSUPGRADE=""
if [[ "${1:-}" == "--rootfs-dir" ]]; then
  ROOTFS_DIR="${2:?Usage: ipv6/verify.sh --rootfs-dir <dir>}"
else
  SYSUPGRADE="${1:?Usage: ipv6/verify.sh <sysupgrade.bin>}"
fi

TMP="$(mktemp -d)"
trap 'rm -rf -- "$TMP"' EXIT

if [[ -n "$SYSUPGRADE" ]]; then
  tar -xOf "$SYSUPGRADE" sysupgrade-aliyun_ap8220/root > "$TMP/root.squashfs"
  unsquashfs -lc "$TMP/root.squashfs" > "$TMP/rootfs.files"
  if grep -Fxq "squashfs-root/etc/qwrt-v6.off" "$TMP/rootfs.files"; then
    echo "ERROR: /etc/qwrt-v6.off must NOT be bundled into the firmware image" >&2
    exit 1
  fi
  unsquashfs -no-progress -d "$TMP/root" "$TMP/root.squashfs" lib/netifd/ppp6-up
  PPP6="$TMP/root/lib/netifd/ppp6-up"
else
  test -d "$ROOTFS_DIR" || { echo "ERROR: Rootfs dir not found: $ROOTFS_DIR" >&2; exit 1; }
  if [ -e "$ROOTFS_DIR/etc/qwrt-v6.off" ]; then
    echo "ERROR: /etc/qwrt-v6.off must NOT be bundled into the firmware image" >&2
    exit 1
  fi
  PPP6="$ROOTFS_DIR/lib/netifd/ppp6-up"
fi

test -f "$PPP6" || { echo "ERROR: /lib/netifd/ppp6-up missing from rootfs" >&2; exit 1; }
test -x "$PPP6" || { echo "ERROR: /lib/netifd/ppp6-up is not executable" >&2; exit 1; }
sh -n "$PPP6"

ACTUAL_SHA="$(sha256sum "$PPP6" | awk '{print $1}')"
if [[ "$ACTUAL_SHA" != "$EXPECTED_PATCHED_SHA256" ]]; then
  echo "ERROR: /lib/netifd/ppp6-up SHA-256 mismatch: got $ACTUAL_SHA, expected $EXPECTED_PATCHED_SHA256" >&2
  exit 1
fi

# Run the full B2 isolated behavioral matrix directly against the extracted script.
bash "$HERE/test.sh" --verify-script "$PPP6"
echo "Verified /lib/netifd/ppp6-up in firmware rootfs (sha256=$ACTUAL_SHA, flag absent, B2 matrix PASS)."
