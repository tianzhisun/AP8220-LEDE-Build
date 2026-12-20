#!/bin/bash
# Inspect the actual AP8220 sysupgrade rootfs before either variant can publish.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
tar -xOf "$1" sysupgrade-aliyun_ap8220/root > "$tmp/root.squashfs"
unsquashfs -no-progress -d "$tmp/root" "$tmp/root.squashfs" \
  etc/init.d/qca-nss-ecm etc/init.d/ucitrack etc/config/ecm \
  etc/rc.d/S19qca-nss-ecm etc/rc.d/S80ucitrack \
  etc/uci-defaults/zzzz-ap8220-nss etc/uci-defaults/99-qca-nss-ecm \
  etc/sysctl.d/qca-nss-drv.conf usr/share/ucitrack/qca-nss-ecm.json \
  usr/libexec/luci-firewall-status usr/share/rpcd/acl.d/luci-app-firewall.json \
  www/luci-static/resources/openvpnclients.js www/luci-static/resources/view/vpn/openvpn.js \
  usr/share/rpcd/ucode/luci.openvpn.clients.uc usr/share/rpcd/acl.d/luci-openvpn-clients.json \
  usr/share/luci/menu.d/luci-openvpn-clients.json \
  www/luci-static/resources/protocol/openvpn.js usr/share/rpcd/ucode/luci.openvpn.uc \
  usr/share/rpcd/acl.d/luci-proto-openvpn.json lib/netifd/proto/openvpn.sh \
  www/luci-static/resources/view/firewall/zones.js
cd "$tmp/root"
cmp "$here/defaults" etc/uci-defaults/zzzz-ap8220-nss
test -f etc/uci-defaults/99-qca-nss-ecm
sh -n etc/uci-defaults/99-qca-nss-ecm
grep -Fq '# AP8220 fw4 guard:' etc/uci-defaults/99-qca-nss-ecm
grep -Fq 'if [ -r /sbin/fw4 ]; then' etc/uci-defaults/99-qca-nss-ecm
grep -Fq 'delete firewall.qcanssecm' etc/uci-defaults/99-qca-nss-ecm
test -f etc/sysctl.d/qca-nss-drv.conf
if grep -Eq '^[[:space:]]*[^#[:space:]]' etc/sysctl.d/qca-nss-drv.conf; then
  echo 'ERROR: etc/sysctl.d/qca-nss-drv.conf still contains active obsolete sysctl keys' >&2
  exit 1
fi
test -x etc/rc.d/S19qca-nss-ecm
test -x etc/rc.d/S80ucitrack
test -x usr/libexec/luci-firewall-status
grep -Fq 'Firewall flow offloading active, skipping ECM' etc/init.d/qca-nss-ecm
grep -Fq 'load_ecm "$mode"' etc/init.d/qca-nss-ecm
grep -Eq "option[[:space:]]+acceleration_engine[[:space:]]+'auto'" etc/config/ecm
grep -Fq 'set_accel_delay' etc/init.d/qca-nss-ecm
grep -Fq "option accel_delay_pkts '24'" etc/config/ecm
grep -Fq 'ecm_delay' usr/libexec/luci-firewall-status
grep -Fq 'accel_delay_pkts' www/luci-static/resources/view/firewall/zones.js
grep -Fq 'ecm_available=true' usr/libexec/luci-firewall-status
grep -Fq '/usr/share/ucitrack/qca-nss-ecm.json' usr/libexec/luci-firewall-status
for token in 'Qualcomm NSS ECM acceleration' ecm_available acceleration_engine disabled flow_offloading_hw; do
  grep -Fq "$token" www/luci-static/resources/view/firewall/zones.js
done
python3 - <<'PY'
import json
from pathlib import Path
track = json.loads(Path('usr/share/ucitrack/qca-nss-ecm.json').read_text())
if track != {'config': 'ecm', 'init': 'qca-nss-ecm'}:
    raise SystemExit('Incorrect ECM reload mapping')
acl = json.loads(Path('usr/share/rpcd/acl.d/luci-app-firewall.json').read_text())['luci-app-firewall']
for action in ('read', 'write'):
    if 'ecm' not in acl[action]['uci']:
        raise SystemExit(f'Missing LuCI ECM {action} access')
PY
echo 'Verified AP8220 NSS management in sysupgrade rootfs'
test -s www/luci-static/resources/protocol/openvpn.js
test -s usr/share/rpcd/ucode/luci.openvpn.uc
test -x lib/netifd/proto/openvpn.sh
grep -q ovpnproto lib/netifd/proto/openvpn.sh
python3 - <<'PY'
import json
from pathlib import Path
acl = json.loads(Path('usr/share/rpcd/acl.d/luci-proto-openvpn.json').read_text())['luci-proto-openvpn']
for access in ('read', 'write'):
    if 'network' not in acl[access]['uci'] or 'luci.openvpn' not in acl[access]['ubus']:
        raise SystemExit('OpenVPN network or RPC permission missing')
PY
echo 'Verified netifd OpenVPN protocol and LuCI files'
grep -q openvpnclients www/luci-static/resources/protocol/openvpn.js
grep -q openvpnclients www/luci-static/resources/view/vpn/openvpn.js
grep -q luci.openvpn.clients www/luci-static/resources/openvpnclients.js
grep -q CLIENT_LIST usr/share/rpcd/ucode/luci.openvpn.clients.uc
python3 - <<'PY'
import json
from pathlib import Path
key = 'luci-openvpn-clients'
acl = json.loads(Path('usr/share/rpcd/acl.d/luci-openvpn-clients.json').read_text())[key]
assert acl['read'] == {'ubus': {'luci.openvpn.clients': ['list']}} and 'write' not in acl
menu = json.loads(Path('usr/share/luci/menu.d/luci-openvpn-clients.json').read_text())
assert "admin/network/openvpn-clients" not in menu
assert menu["admin/vpn"]["action"]["type"] == "firstchild"
assert menu["admin/vpn/openvpn"]["action"]["path"] == "vpn/openvpn"
assert key in menu["admin/vpn/openvpn"]["depends"]["acl"]
PY
echo 'Verified VPN menu, integrated OpenVPN management and read-only client ACL'
