#!/usr/bin/env bash
# Apply AP8220 default APK repository policy and CoreMark keep-config cleanup
# into package/base-files with strict anchor checks and idempotent re-runs.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OPENWRT_DIR="${1:-$PWD}"

MAKEFILE="$OPENWRT_DIR/package/base-files/Makefile"
test -f "$MAKEFILE" || { echo "ERROR: base-files Makefile not found: $MAKEFILE" >&2; exit 1; }

# 1. Patch package/base-files/Makefile to ship the managed comment-only distfeeds.list
#    instead of appending FeedSourcesAppendAPK / VERSION_SED_SCRIPT.
MAKEFILE="$MAKEFILE" python3 - <<'PY'
from pathlib import Path
import os

path = Path(os.environ["MAKEFILE"])
text = path.read_text()

old_block = (
    "\tmkdir -p $(1)/etc/apk/repositories.d\n"
    "\t$(call FeedSourcesAppendAPK,$(1)/etc/apk/repositories.d/distfeeds.list)\n"
    "\t$(VERSION_SED_SCRIPT) $(1)/etc/apk/repositories.d/distfeeds.list\n"
)
new_block = (
    "\tmkdir -p $(1)/etc/apk/repositories.d\n"
    "\t# AP8220-managed distfeeds.list\n"
    "\t$(INSTALL_DATA) ./files/etc/apk/repositories.d/distfeeds.list $(1)/etc/apk/repositories.d/distfeeds.list\n"
)

old_count = text.count(old_block)
new_count = text.count(new_block)
partial_marker = "# AP8220-managed distfeeds.list"

if old_count == 1 and new_count == 0 and partial_marker not in text:
    path.write_text(text.replace(old_block, new_block, 1))
    print(f"Patched {path} to install managed comment-only distfeeds.list.")
elif new_count == 1 and old_count == 0 and text.count(partial_marker) == 1:
    print(f"{path} already patched (idempotent).")
else:
    raise SystemExit(
        f"ERROR: Unexpected base-files Makefile APK distfeeds state in {path}: "
        f"old_count={old_count}, new_count={new_count}, marker_count={text.count(partial_marker)}"
    )
PY

# 2. Install managed comment-only distfeeds.list, sysctl tuning, and safe keep-config uci-defaults scripts.
install -d "$OPENWRT_DIR/package/base-files/files/etc/apk/repositories.d"
install -d "$OPENWRT_DIR/package/base-files/files/etc/sysctl.d"
install -d "$OPENWRT_DIR/package/base-files/files/etc/uci-defaults"

install -m 0644 "$HERE/distfeeds.list" \
  "$OPENWRT_DIR/package/base-files/files/etc/apk/repositories.d/distfeeds.list"
install -m 0644 "$HERE/99-ap8220-tuning.conf" \
  "$OPENWRT_DIR/package/base-files/files/etc/sysctl.d/99-ap8220-tuning.conf"
install -m 0755 "$HERE/99-ap8220-apk-feeds" \
  "$OPENWRT_DIR/package/base-files/files/etc/uci-defaults/99-ap8220-apk-feeds"
install -m 0755 "$HERE/99-ap8220-coremark-cleanup" \
  "$OPENWRT_DIR/package/base-files/files/etc/uci-defaults/99-ap8220-coremark-cleanup"
install -m 0755 "$HERE/99-ap8220-system-tuning" \
  "$OPENWRT_DIR/package/base-files/files/etc/uci-defaults/99-ap8220-system-tuning"

# 3. Syntax-check installed scripts and ensure zero active repo URLs in managed distfeeds.list.
sh -n "$OPENWRT_DIR/package/base-files/files/etc/uci-defaults/99-ap8220-apk-feeds"
sh -n "$OPENWRT_DIR/package/base-files/files/etc/uci-defaults/99-ap8220-coremark-cleanup"
sh -n "$OPENWRT_DIR/package/base-files/files/etc/uci-defaults/99-ap8220-system-tuning"
if grep -Eq '^[[:space:]]*[^#[:space:]]' "$OPENWRT_DIR/package/base-files/files/etc/apk/repositories.d/distfeeds.list"; then
  echo "ERROR: Managed distfeeds.list must not contain active repository lines" >&2
  exit 1
fi

# 4. OpenClash dashboard policy: drop bundled metacubexd UI and default to zashboard.
OC_DIR="$OPENWRT_DIR/package/custom/luci-app-openclash"
OC_UI_DIR="$OC_DIR/root/usr/share/openclash/ui"
OC_CFG="$OC_DIR/root/etc/config/openclash"
OC_YML_CHANGE="$OC_DIR/root/usr/share/openclash/yml_change.sh"
OC_INIT="$OC_DIR/root/etc/init.d/openclash"

test -s "$OC_UI_DIR/zashboard/index.html" || { echo "ERROR: OpenClash zashboard UI missing: $OC_UI_DIR/zashboard/index.html" >&2; exit 1; }
test -f "$OC_CFG" || { echo "ERROR: OpenClash default config missing: $OC_CFG" >&2; exit 1; }
test -f "$OC_YML_CHANGE" || { echo "ERROR: OpenClash yml_change.sh missing: $OC_YML_CHANGE" >&2; exit 1; }
test -f "$OC_INIT" || { echo "ERROR: OpenClash init script missing: $OC_INIT" >&2; exit 1; }

rm -rf "$OC_UI_DIR/metacubexd"
test ! -e "$OC_UI_DIR/metacubexd"

OC_CFG="$OC_CFG" OC_YML_CHANGE="$OC_YML_CHANGE" OC_INIT="$OC_INIT" python3 - <<'PY'
from pathlib import Path
import os

def replace_exact(path: Path, old: str, new: str, label: str) -> None:
    text = path.read_text()
    oc, nc = text.count(old), text.count(new)
    if oc == 1 and nc == 0:
        path.write_text(text.replace(old, new, 1))
        print(f"Patched {label} in {path}.")
    elif oc == 0 and nc == 1:
        print(f"{label} already patched in {path} (idempotent).")
    else:
        raise SystemExit(f"ERROR: Unexpected {label} state in {path}: old={oc}, new={nc}")

replace_exact(
    Path(os.environ["OC_CFG"]),
    "\toption default_dashboard 'metacubexd'\n",
    "\toption default_dashboard 'zashboard'\n",
    "OpenClash default_dashboard UCI",
)
replace_exact(
    Path(os.environ["OC_YML_CHANGE"]),
    'default_dashboard=$(uci_get_config "default_dashboard" || echo "metacubexd")',
    'default_dashboard=$(uci_get_config "default_dashboard" || echo "zashboard")',
    "OpenClash yml_change.sh default_dashboard fallback",
)
replace_exact(
    Path(os.environ["OC_INIT"]),
    (
        "         nft 'add rule inet fw4 openclash_mangle_v6 ip6 daddr @localnetwork6 counter return'\n"
        "         nft 'add rule inet fw4 openclash_mangle_v6 ct direction reply counter return'\n"
        '         if [ "$lan_ac_mode" = "1" ] && [ -n "$(uci_get_config "lan_ac_white_ips")" ] && [ -n "$(uci_get_config "lan_ac_white_macs")" ]; then\n'
    ),
    (
        "         nft 'add rule inet fw4 openclash_mangle_v6 ip6 daddr @localnetwork6 counter return'\n"
        "         nft 'add rule inet fw4 openclash_mangle_v6 ct direction reply counter return'\n"
        '         if [ "$router_self_proxy" = "1" ] && [ "$ipv6_mode" -eq 0 ]; then\n'
        '            nft add rule inet fw4 openclash_mangle_v6 iifname \'"lo"\' meta mark "$PROXY_FWMARK" ip6 nexthdr tcp tproxy ip6 to :"$tproxy_port" counter accept comment \'"OpenClash Local V6 Tproxy"\'\n'
        '         fi\n'
        '         if [ "$lan_ac_mode" = "1" ] && [ -n "$(uci_get_config "lan_ac_white_ips")" ] && [ -n "$(uci_get_config "lan_ac_white_macs")" ]; then\n'
    ),
    "OpenClash init.d local IPv6 TPROXY loopback rule",
)
PY
sh -n "$OC_YML_CHANGE"
sh -n "$OC_INIT"

# 5. Firewall4 TCP congestion control policy: default tcpcca to bbr (matching kmod-tcp-bbr).
FW4_TCPCCA_PATCH="$OPENWRT_DIR/package/network/config/firewall4/patches/003-add-tcpcca-default-and-apply.patch"
test -f "$FW4_TCPCCA_PATCH" || { echo "ERROR: firewall4 tcpcca patch missing: $FW4_TCPCCA_PATCH" >&2; exit 1; }

FW4_TCPCCA_PATCH="$FW4_TCPCCA_PATCH" python3 - <<'PY'
from pathlib import Path
import os

path = Path(os.environ["FW4_TCPCCA_PATCH"])
text = path.read_text()

pairs = [
    ("+\toption tcpcca\t\tcubic\n", "+\toption tcpcca\t\tbbr\n"),
    ('+\tconfig_get tcpcca "$1" tcpcca cubic\n', '+\tconfig_get tcpcca "$1" tcpcca bbr\n'),
    ('+\t\t\ttcpcca: [ "string", "cubic" ],\n', '+\t\t\ttcpcca: [ "string", "bbr" ],\n'),
]

counts = [(text.count(old), text.count(new)) for old, new in pairs]
if all(oc == 1 and nc == 0 for oc, nc in counts):
    for old, new in pairs:
        text = text.replace(old, new, 1)
    path.write_text(text)
    print(f"Patched {path} to default firewall4 tcpcca to bbr.")
elif all(oc == 0 and nc == 1 for oc, nc in counts):
    print(f"{path} already defaults firewall4 tcpcca to bbr (idempotent).")
else:
    raise SystemExit(f"ERROR: Unexpected firewall4 tcpcca patch state in {path}: {counts}")
PY

# Allow time for sysupgrade to compress OpenClash before handing off to procd.
rpcd_config="$OPENWRT_DIR/package/system/rpcd/files/rpcd.config"
if ! awk '$1 == "option" && $2 == "timeout" { n++; ok = ($3 == "30" || $3 == "120") && NF == 3 } END { exit !(n == 1 && ok) }' "$rpcd_config"; then
  echo "ERROR: unexpected rpcd timeout default" >&2
  exit 1
fi
sed -i -E 's/^([[:space:]]*option[[:space:]]+timeout[[:space:]]+)30[[:space:]]*$/\1120/' "$rpcd_config"

echo "Prepared AP8220 policy (APK feeds, CoreMark cleanup, sysctl & log_size tuning, OpenClash Zashboard + local IPv6 TPROXY fix, rpcd 120s, firewall4 BBR default)."
