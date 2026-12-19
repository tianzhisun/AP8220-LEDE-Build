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
install -Dm755 "$here/defaults" files/etc/uci-defaults/zzzz-ap8220-nss
sh -n "$init"
sh -n files/etc/uci-defaults/zzzz-ap8220-nss

# Verify RAM97 and upstream AP8220 fixes when building the No-WiFi device tree.
if grep -Fq '/delete-node/ &q6_region;' target/linux/qualcommax/dts/ipq8071-ap8220.dts; then
    bash "$here/../ram97/prepare.sh"
elif [[ ${VARIANT:-} == 'nowifi' ]]; then
    echo 'RAM97 device tree change missing for nowifi variant' >&2
    exit 1
fi
