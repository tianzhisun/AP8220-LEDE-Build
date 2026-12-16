#!/bin/bash
# Run from the checked-out LEDE tree after installing feeds.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
git apply --check "$here/ecm.patch"
git apply "$here/ecm.patch"
install -Dm644 "$here/qca-nss-ecm.json" files/usr/share/ucitrack/qca-nss-ecm.json
install -Dm755 "$here/defaults" files/etc/uci-defaults/zzzz-ap8220-nss
sh -n package/qca/qca-nss-ecm/files/qca-nss-ecm.init
sh -n files/etc/uci-defaults/zzzz-ap8220-nss
