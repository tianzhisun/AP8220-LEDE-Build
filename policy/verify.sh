#!/usr/bin/env bash
# Verify APK repository policy and complete CoreMark removal in built sysupgrade rootfs.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOTFS_DIR=""
SYSUPGRADE=""

if [[ "${1:-}" == "--rootfs-dir" ]]; then
  ROOTFS_DIR="${2:?Usage: policy/verify.sh --rootfs-dir <dir>}"
else
  SYSUPGRADE="${1:?Usage: policy/verify.sh <sysupgrade.bin>}"
fi

TMP="$(mktemp -d)"
trap 'rm -rf -- "$TMP"' EXIT

if [[ -n "$SYSUPGRADE" ]]; then
  tar -xOf "$SYSUPGRADE" sysupgrade-aliyun_ap8220/root > "$TMP/root.squashfs"

  # List entire rootfs paths to enforce strict absence checks.
  unsquashfs -lc "$TMP/root.squashfs" > "$TMP/rootfs.files"

  # 1. CoreMark must be completely absent from rootfs.
  for forbidden in \
    "squashfs-root/bin/coremark" \
    "squashfs-root/usr/bin/coremark" \
    "squashfs-root/etc/coremark.sh" \
    "squashfs-root/etc/uci-defaults/xxx-coremark" \
    "squashfs-root/etc/bench.log"; do
    if grep -Fxq "$forbidden" "$TMP/rootfs.files"; then
      echo "ERROR: Forbidden CoreMark artifact found in rootfs: $forbidden" >&2
      exit 1
    fi
  done

  if grep -E '^squashfs-root/.*coremark' "$TMP/rootfs.files" | grep -Fv 'squashfs-root/etc/uci-defaults/99-ap8220-coremark-cleanup'; then
    echo "ERROR: Unexpected CoreMark file found in rootfs" >&2
    exit 1
  fi

  # 2. Extract APK, uci-defaults, crontabs, and rpcd luci files for content checks.
  EXTRACT_PATHS=(
    etc/apk
    usr/bin/apk
    etc/uci-defaults/99-ap8220-apk-feeds
    etc/uci-defaults/99-ap8220-coremark-cleanup
    usr/share/rpcd/ucode/luci
  )
  if grep -Eq '^squashfs-root/etc/crontabs(/|$)' "$TMP/rootfs.files"; then
    EXTRACT_PATHS+=(etc/crontabs)
  fi
  unsquashfs -no-progress -d "$TMP/root" "$TMP/root.squashfs" "${EXTRACT_PATHS[@]}"
  CHECK_DIR="$TMP/root"
else
  test -d "$ROOTFS_DIR" || { echo "ERROR: Rootfs dir not found: $ROOTFS_DIR" >&2; exit 1; }
  CHECK_DIR="$ROOTFS_DIR"
  for forbidden in \
    "bin/coremark" \
    "usr/bin/coremark" \
    "etc/coremark.sh" \
    "etc/uci-defaults/xxx-coremark" \
    "etc/bench.log"; do
    if [ -e "$CHECK_DIR/$forbidden" ]; then
      echo "ERROR: Forbidden CoreMark artifact found in rootfs: $forbidden" >&2
      exit 1
    fi
  done
  if find "$CHECK_DIR" -iname '*coremark*' ! -path "$CHECK_DIR/etc/uci-defaults/99-ap8220-coremark-cleanup" | grep -q .; then
    echo "ERROR: Unexpected CoreMark file found in rootfs" >&2
    exit 1
  fi
fi

cd "$CHECK_DIR"

# 3. Verify APK binary, keys, signature verification intact, and zero active public repos.
test -x usr/bin/apk
shopt -s nullglob
KEYS=(etc/apk/keys/*.pem)
if (( ${#KEYS[@]} == 0 )); then
  echo "ERROR: Missing APK verification keys under /etc/apk/keys/" >&2
  exit 1
fi

test -f etc/apk/repositories.d/distfeeds.list
cmp "$HERE/distfeeds.list" etc/apk/repositories.d/distfeeds.list
test -f etc/apk/repositories.d/customfeeds.list

for repo_file in etc/apk/repositories etc/apk/repositories.d/*; do
  [ -f "$repo_file" ] || continue
  if grep -Eq '^[[:space:]]*[^#[:space:]]' "$repo_file"; then
    echo "ERROR: Active APK repository line found in default image file: $repo_file" >&2
    exit 1
  fi
done

# 4. Verify keep-config migration uci-defaults scripts.
for script in 99-ap8220-apk-feeds 99-ap8220-coremark-cleanup; do
  test -x "etc/uci-defaults/$script"
  cmp "$HERE/$script" "etc/uci-defaults/$script"
  sh -n "etc/uci-defaults/$script"
done

# 5. Ensure no crontab inside image references coremark.
if [ -d etc/crontabs ] && grep -rn "coremark" etc/crontabs/ 2>/dev/null; then
  echo "ERROR: CoreMark entry found in image /etc/crontabs/" >&2
  exit 1
fi

# 6. Verify LuCI status RPC handles missing /etc/bench.log safely.
grep -Fq "readfile('/etc/bench.log') || ''" usr/share/rpcd/ucode/luci

echo "Verified APK repository policy (${#KEYS[@]} keys kept, 0 active public feeds) and complete CoreMark removal."
