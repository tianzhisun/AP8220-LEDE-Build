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
# Patch both source trees before the feed application is compiled.
patch_file="$here/ecm-delay.patch"
if patch --batch --forward --dry-run -F0 -p1 < "$patch_file" >/dev/null; then
    patch --batch --forward -F0 -p1 < "$patch_file"
elif ! patch --batch --reverse --dry-run -F0 -p1 < "$patch_file" >/dev/null; then
    echo 'Unexpected ECM or LuCI source, check ECM delay patch' >&2
    exit 1
fi
sh -n feeds/luci/applications/luci-app-firewall/root/usr/libexec/luci-firewall-status
install -Dm755 "$here/defaults" files/etc/uci-defaults/zzzz-ap8220-nss
sh -n "$init"
sh -n files/etc/uci-defaults/zzzz-ap8220-nss

# Fix Linux 6.18 tcp_no_window_check lookup and fix up conntrack TCP flags on HPPE/NSS offload.
install -Dm644 "$here/0026-nss-ecm-fix-6.18-tcp-no-window-check.patch" \
    "$ecm/patches/0026-nss-ecm-fix-6.18-tcp-no-window-check.patch"
install -Dm644 "$here/0027-nss-ecm-fixup-conntrack-tcp-on-nss-offload.patch" \
    "$ecm/patches/0027-nss-ecm-fixup-conntrack-tcp-on-nss-offload.patch"

# Patch qca-nss-ecm.defaults so fw4 builds drop legacy fw3 family/reload options
# (qca-nss-ecm.firewall is a no-op under fw4) and clean up stale firewall.qcanssecm.
ECM_DEFAULTS="$ecm/files/qca-nss-ecm.defaults"
test -f "$ECM_DEFAULTS"
ECM_DEFAULTS="$ECM_DEFAULTS" python3 - <<'PY'
from pathlib import Path
import os

path = Path(os.environ["ECM_DEFAULTS"])
text = path.read_text()
marker = "# AP8220 fw4 guard:"
anchor = (
    "uci -q batch << EOF\n"
    "\tdelete firewall.qcanssecm\n"
    "\tset firewall.qcanssecm=include\n"
    "\tset firewall.qcanssecm.type=script\n"
    "\tset firewall.qcanssecm.path=/etc/firewall.d/qca-nss-ecm\n"
    "\tset firewall.qcanssecm.family=any\n"
    "\tset firewall.qcanssecm.reload=1\n"
    "\tcommit firewall\n"
    "EOF\n"
)
guard = (
    "# AP8220 fw4 guard: qca-nss-ecm.firewall is a no-op under fw4, and legacy fw3\n"
    "# family/reload options trigger fw4 check warnings; remove any stale include.\n"
    "if [ -r /sbin/fw4 ]; then\n"
    "\tuci -q batch << EOF\n"
    "\tdelete firewall.qcanssecm\n"
    "\tcommit firewall\n"
    "EOF\n"
    "\texit 0\n"
    "fi\n\n"
)

anchor_count = text.count(anchor)
guard_count = text.count(guard)
marker_count = text.count(marker)

if anchor_count == 1 and guard_count == 0 and marker_count == 0:
    path.write_text(text.replace(anchor, guard + anchor, 1))
    print(f"Patched {path} with AP8220 fw4 guard.")
elif anchor_count == 1 and guard_count == 1 and marker_count == 1:
    print(f"{path} already patched (idempotent).")
else:
    raise SystemExit(
        f"ERROR: Unexpected {path} state: anchor={anchor_count}, guard={guard_count}, marker={marker_count}"
    )
PY
sh -n "$ECM_DEFAULTS"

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
