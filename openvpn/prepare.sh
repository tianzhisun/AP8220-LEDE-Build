#!/bin/bash
# Called in the LEDE root, before indexing the feeds.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
repo=$1
sha=$2
[[ $sha =~ ^[0-9a-f]{40}$ ]]
path=protocols/luci-proto-openvpn
test -f feeds/luci/luci.mk
git -C "$repo" cat-file -e "$sha:$path/Makefile"
mkdir -p feeds/luci/protocols
if [[ -e feeds/luci/$path ]]; then
    mv "feeds/luci/$path" "$(mktemp -d)/previous"
fi
git -C "$repo" archive "$sha" "$path" | tar -xf - -C feeds/luci
js=feeds/luci/$path/htdocs/luci-static/resources/protocol/openvpn.js
grep -Fq "registerProtocol('openvpn'" "$js"
grep -Fq 'ovpnproto' "$js"
grep -Fq 'client_config_dir' "$js"
test -s feeds/luci/$path/root/usr/share/rpcd/ucode/luci.openvpn.uc
cp -R "$here/clients/." "feeds/luci/$path/"
python3 "$here/integrate.py" "$js"

# The upstream shell handler treats CCD as a file, silently dropping directories.
# Only patch the tested version. If upstream moves CCD to string options, leave it alone.
cd feeds/packages/net/openvpn/files
handler=lib/netifd/proto/openvpn.sh
source usr/share/openvpn/openvpn.options
if grep -qx client_config_dir <<< "$OPENVPN_PARAMS_FILE"; then
    if ! grep -Fq 'if [ "$f" = client_config_dir ]; then' "$handler"; then
        echo "4a2c91609df425a94cfa5de16498cdb4e596715e79cfce1a65eeec1bd426a7c0  $handler" | sha256sum -c -
        patch --batch --forward --fuzz=0 -p1 < "$here/ccd.patch"
    fi
    grep -Fq 'if [ "$f" = client_config_dir ]; then' "$handler"
    grep -Fq '[ -d "$v" ] || continue' "$handler"
else
    grep -qx client_config_dir <<< "$OPENVPN_PARAMS_STRING"
fi
bash -n "$handler"
