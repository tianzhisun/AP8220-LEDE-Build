#!/usr/bin/env bash
# Run from the Lean source root after both pinned feeds have been overlaid.
set -euo pipefail
here=$(dirname "$(realpath "$0")")
[[ $TS_STABLE =~ ^[0-9]+\.[0-9]*[02468]\.[0-9]+$ && $TS_HASH =~ ^[a-f0-9]{64}$ ]]
pkg=feeds/packages/net/tailscale-official
mkdir "$pkg"
cp -r feeds/packages/net/tailscale/files "$pkg/"
sed "s/@VERSION@/$TS_STABLE/;s/@HASH@/$TS_HASH/" "$here/Makefile" > "$pkg/Makefile"
init=$pkg/files/tailscale.init
grep -q 'procd_set_param env TS_DEBUG_FIREWALL_MODE=' "$init"
sed -i '/procd_set_param env TS_DEBUG_FIREWALL_MODE=/a\  procd_append_param env TS_ALLOW_ADMIN_CONSOLE_REMOTE_UPDATE=true' "$init"
# Keep the LuCI UCI namespace, ACL, RPC and service name unchanged.
luci=feeds/luci/applications/luci-app-tailscale-community/Makefile
sed -i '/^LUCI_DEPENDS:=/s/+tailscale\>/+tailscale-official/' "$luci"
grep -q '^LUCI_DEPENDS:=.*+tailscale-official\>' "$luci"
