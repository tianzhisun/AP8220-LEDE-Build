#!/bin/bash
# Run from the checked-out LEDE tree after installing feeds.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
ecm=package/qca/qca-nss-ecm
if ! test -f "$ecm/files/qca-nss-ecm.json" ||
   ! grep -Fq '$(1)/usr/share/ucitrack/qca-nss-ecm.json' "$ecm/Makefile"; then
    echo "Missing upstream ECM ucitrack mapping (LEDE #14347)" >&2
    exit 1
fi
init="$ecm/files/qca-nss-ecm.init"
for token in 'rmmod ecm || return 1' 'reload()' 'Firewall flow offloading active, skipping ECM' 'check_bridge_policy'; do
    if ! grep -Fq "$token" "$init"; then
        echo "Missing upstream ECM fix (LEDE #14352): $token" >&2
        exit 1
    fi
done

# Verify upstream PR #14373 (Linux 6.18 tcp_no_window_check, NSS TCP conntrack
# fixup, fw4 defaults guard, and UCI accel_delay_pkts support).
if grep -Fq 'tcp_no_window_check = 0' "$ecm/patches/0024-nss-ecm-add-kernel-6.18-support.patch"; then
    echo "Upstream ECM 6.18 patch still hardcodes tcp_no_window_check=0 (LEDE #14373)" >&2
    exit 1
fi
p26="$ecm/patches/0026-nss-ecm-fixup-conntrack-tcp-on-nss-offload.patch"
if ! test -s "$p26" || ! grep -Fq 'ecm_nss_ported_ipv4_conntrack_tcp_fixup' "$p26"; then
    echo "Missing upstream ECM TCP conntrack fixup patch (LEDE #14373)" >&2
    exit 1
fi
if ! grep -Fq 'set_accel_delay' "$init" ||
   ! grep -Fq "option accel_delay_pkts '24'" "$ecm/files/qca-nss-ecm.uci"; then
    echo "Missing upstream ECM UCI accel_delay_pkts support (LEDE #14373)" >&2
    exit 1
fi
ECM_DEFAULTS="$ecm/files/qca-nss-ecm.defaults"
if ! test -f "$ECM_DEFAULTS" ||
   ! grep -Fq 'if [ -r /sbin/fw4 ]; then' "$ECM_DEFAULTS" ||
   ! grep -Fq 'delete firewall.qcanssecm' "$ECM_DEFAULTS"; then
    echo "Missing upstream ECM fw4 defaults guard (LEDE #14373)" >&2
    exit 1
fi
sh -n "$ECM_DEFAULTS"

# Patch LuCI firewall view/status for ECM accel_delay_pkts until coolsnowwolf/luci#439 merges.
patch_file="$here/ecm-delay.patch"
if patch --batch --forward --dry-run -F0 -p1 < "$patch_file" >/dev/null; then
    patch --batch --forward -F0 -p1 < "$patch_file"
elif ! patch --batch --reverse --dry-run -F0 -p1 < "$patch_file" >/dev/null; then
    echo 'Unexpected LuCI source, check ECM delay patch (coolsnowwolf/luci#439)' >&2
    exit 1
fi
sh -n feeds/luci/applications/luci-app-firewall/root/usr/libexec/luci-firewall-status
install -Dm755 "$here/defaults" files/etc/uci-defaults/zzzz-ap8220-nss
sh -n "$init"
sh -n files/etc/uci-defaults/zzzz-ap8220-nss

# Clear obsolete dev.nss.ipv4cfg/ipv6cfg.ipv*_conn entries that are unknown keys on Linux 6.18.
DRV_SYSCTL="package/qca/qca-nss-drv/files/qca-nss-drv.sysctl"
test -f "$DRV_SYSCTL"
DRV_SYSCTL="$DRV_SYSCTL" python3 - <<'PY'
from pathlib import Path
import os

path = Path(os.environ["DRV_SYSCTL"])
text = path.read_text()
managed = (
    "# Disabled by AP8220 build: dev.nss.ipv4cfg.ipv4_conn and dev.nss.ipv6cfg.ipv6_conn\n"
    "# are not registered by qca-nss-drv on Linux 6.18 and cause sysctl unknown-key errors.\n"
)

if text == managed:
    print(f"{path} already cleaned (idempotent).")
elif "dev.nss.ipv4cfg.ipv4_conn=4096" in text and "dev.nss.ipv6cfg.ipv6_conn=4096" in text:
    active = [
        line.strip() for line in text.splitlines()
        if line.strip() and not line.strip().startswith("#")
    ]
    if active != ["dev.nss.ipv4cfg.ipv4_conn=4096", "dev.nss.ipv6cfg.ipv6_conn=4096"]:
        raise SystemExit(f"ERROR: Unexpected active entries in {path}: {active}")
    path.write_text(managed)
    print(f"Cleaned obsolete Linux 6.18 sysctl keys in {path}.")
else:
    raise SystemExit(f"ERROR: Unexpected contents in {path}")
PY

# Verify RAM97 and upstream AP8220 fixes when building the No-WiFi device tree.
if grep -Fq '/delete-node/ &q6_region;' target/linux/qualcommax/dts/ipq8071-ap8220.dts; then
    bash "$here/../ram97/prepare.sh"
elif [[ ${VARIANT:-} == 'nowifi' ]]; then
    echo 'RAM97 device tree change missing for nowifi variant' >&2
    exit 1
fi
