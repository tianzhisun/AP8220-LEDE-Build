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
git apply "$here/ecm.patch"
install -Dm755 "$here/defaults" files/etc/uci-defaults/zzzz-ap8220-nss
sh -n "$ecm/files/qca-nss-ecm.init"
sh -n files/etc/uci-defaults/zzzz-ap8220-nss
