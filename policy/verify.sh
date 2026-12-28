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

  # 1b. OpenClash metacubexd UI must be absent from rootfs.
  if grep -Eq '^squashfs-root/usr/share/openclash/ui/metacubexd(/|$)' "$TMP/rootfs.files"; then
    echo "ERROR: Forbidden OpenClash metacubexd UI found in rootfs" >&2
    exit 1
  fi

  # 2. Extract APK, uci-defaults, crontabs, rpcd luci, OpenClash dashboard & firewall4 files.
  EXTRACT_PATHS=(
    etc/apk
    usr/bin/apk
    etc/sysctl.d/99-ap8220-tuning.conf
    etc/uci-defaults/99-ap8220-apk-feeds
    etc/uci-defaults/99-ap8220-coremark-cleanup
    etc/uci-defaults/99-ap8220-system-tuning
    usr/share/rpcd/ucode/luci
    usr/share/openclash/ui/zashboard/index.html
    etc/config/openclash
    etc/init.d/openclash
    etc/config/rpcd
    usr/share/openclash/yml_change.sh
    etc/config/firewall
    etc/init.d/firewall
    usr/share/ucode/fw4.uc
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
  if [ -e "$CHECK_DIR/usr/share/openclash/ui/metacubexd" ]; then
    echo "ERROR: Forbidden OpenClash metacubexd UI found in rootfs" >&2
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

# 4. Verify sysctl tuning and keep-config migration uci-defaults scripts.
test -f etc/sysctl.d/99-ap8220-tuning.conf
cmp "$HERE/99-ap8220-tuning.conf" etc/sysctl.d/99-ap8220-tuning.conf

for script in 99-ap8220-apk-feeds 99-ap8220-coremark-cleanup 99-ap8220-system-tuning; do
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

# 7. Verify OpenClash bundles zashboard only and defaults to zashboard.
test -s usr/share/openclash/ui/zashboard/index.html
test ! -e usr/share/openclash/ui/metacubexd
grep -Eq "option[[:space:]]+default_dashboard[[:space:]]+'zashboard'" etc/config/openclash
if grep -Eq "option[[:space:]]+default_dashboard[[:space:]]+'metacubexd'" etc/config/openclash; then
  echo "ERROR: OpenClash default config still points to metacubexd" >&2
  exit 1
fi
sh -n usr/share/openclash/yml_change.sh
grep -Fq 'default_dashboard=$(uci_get_config "default_dashboard" || echo "zashboard")' usr/share/openclash/yml_change.sh
if grep -Fq 'default_dashboard=$(uci_get_config "default_dashboard" || echo "metacubexd")' usr/share/openclash/yml_change.sh; then
  echo "ERROR: OpenClash yml_change.sh fallback still points to metacubexd" >&2
  exit 1
fi
sh -n etc/init.d/openclash
python3 - <<'PY'
from pathlib import Path

text = Path("etc/init.d/openclash").read_text()
reply_marker = "nft 'add rule inet fw4 openclash_mangle_v6 ct direction reply counter return'"
tproxy_marker = 'OpenClash Local V6 Tproxy'
white_marker = "ip6 saddr != @lan_ac_white_ipv6s counter return"
i_reply = text.find(reply_marker)
i_tproxy = text.find(tproxy_marker)
i_white = text.find(white_marker, i_reply if i_reply >= 0 else 0)
if i_reply < 0 or i_tproxy < 0 or i_white < 0 or not (i_reply < i_tproxy < i_white):
    raise SystemExit(
        f"ERROR: OpenClash local IPv6 TPROXY loopback rule missing or misordered "
        f"(reply={i_reply}, tproxy={i_tproxy}, white={i_white})"
    )
PY

# 8. Verify firewall4 defaults tcpcca to bbr across config, init script, and fw4 schema.
grep -Eq '^[[:space:]]*option[[:space:]]+tcpcca[[:space:]]+bbr[[:space:]]*$' etc/config/firewall
if grep -Eq '^[[:space:]]*option[[:space:]]+tcpcca[[:space:]]+cubic[[:space:]]*$' etc/config/firewall; then
  echo "ERROR: etc/config/firewall still defaults tcpcca to cubic" >&2
  exit 1
fi
sh -n etc/init.d/firewall
grep -Fq 'config_get tcpcca "$1" tcpcca bbr' etc/init.d/firewall
grep -Fq 'tcpcca: [ "string", "bbr" ]' usr/share/ucode/fw4.uc

if ! awk '$1 == "option" && $2 == "timeout" { n++; ok = ($3 == "120" && NF == 3) } END { exit !(n == 1 && ok) }' etc/config/rpcd; then
  echo "ERROR: expected a single rpcd timeout of 120 seconds" >&2
  exit 1
fi

echo "Verified APK policy (${#KEYS[@]} keys, 0 active feeds), CoreMark removal, sysctl & log_size tuning, OpenClash Zashboard + local IPv6 TPROXY fix, rpcd 120s, firewall4 BBR default."
