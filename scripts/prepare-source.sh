#!/usr/bin/env bash
# Prepare the checked-out LEDE tree: verify PHY delays, apply RAM97/No-WiFi patches,
# overlay pinned feeds/packages, and integrate NSS/OpenVPN/Tailscale management.
set -euxo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OPENWRT_DIR="${1:-$REPO_ROOT/openwrt}"

: "${VARIANT:?VARIANT must be set (wifi or nowifi)}"
: "${SOURCE_SHA:?SOURCE_SHA must be set}"
: "${OPENCLASH_SHA:?OPENCLASH_SHA must be set}"
: "${TS_STABLE:?TS_STABLE must be set}"
: "${TS_HASH:?TS_HASH must be set}"
: "${TAILSCALE_SHA:?TAILSCALE_SHA must be set}"
: "${TAILSCALE_LUCI_SHA:?TAILSCALE_LUCI_SHA must be set}"
: "${OPENVPN_SHA:?OPENVPN_SHA must be set}"
: "${OPENVPN_LUCI_SHA:?OPENVPN_LUCI_SHA must be set}"
: "${INPUTS_SHA:?INPUTS_SHA must be set}"

case "$VARIANT" in
  wifi|nowifi) ;;
  *) echo "ERROR: Invalid VARIANT=$VARIANT" >&2; exit 1 ;;
esac

cd "$OPENWRT_DIR"

# 1. Verify AP8220 support and upstream QCA8081 10 ms PHY reset delays.
grep -R "define Device/aliyun_ap8220" target/linux/qualcommax/image -n
grep -R "aliyun,ap8220" target/linux/qualcommax -n
dts=target/linux/qualcommax/dts/ipq8071-ap8220.dts
for phy in 24 28; do
  if ! sed -n "/ethernet-phy@$phy[[:space:]]*{/,/^[[:space:]]*};/p" "$dts" |
      grep -Eq '^[[:space:]]*reset-deassert-us[[:space:]]*=[[:space:]]*<10000>[[:space:]]*;'; then
    echo "::error::AP8220 QCA8081 PHY $phy is missing its upstream 10 ms reset delay"
    exit 1
  fi
done

# 2. No-WiFi variant: apply RAM97 WCSS memory reclaim and remove WiFi default packages.
if [[ "$VARIANT" == "nowifi" ]]; then
  if ! grep -Fq '/delete-node/ &q6_region;' "$dts"; then
    printf '\n' >> "$dts"
    cat "$REPO_ROOT/ram97/nowifi.dtsi" >> "$dts"
  fi

  python3 <<'PY'
from pathlib import Path
import re, sys

target = None
for p in Path("target/linux/qualcommax/image").glob("*.mk"):
    if "define Device/aliyun_ap8220" in p.read_text(errors="ignore"):
        target = p
        break
if target is None:
    sys.exit("ERROR: Cannot find AP8220 image recipe.")

text = target.read_text()
block_re = re.compile(r'(define Device/aliyun_ap8220\n)(.*?)(\nendef)', re.S)
m = block_re.search(text)
if not m:
    sys.exit("ERROR: Cannot parse AP8220 image recipe block.")

head, body, tail = m.groups()
if "-ipq-wifi-aliyun_ap8220" not in body:
    remove_wifi = (
        "DEVICE_PACKAGES += "
        "-ipq-wifi-aliyun_ap8220 -ath11k-firmware-ipq8074 "
        "-kmod-ath -kmod-ath11k -kmod-ath11k-ahb -kmod-ath11k-pci "
        "-kmod-cfg80211 -kmod-mac80211 "
        "-wpad -wpad-basic -wpad-basic-mbedtls -wpad-mini -wpad-openssl -wpad-mbedtls "
        "-hostapd -hostapd-common -iw -iw-full -iwinfo -wireless-regdb"
    )
    body2 = body.rstrip() + '\n\t' + remove_wifi
    new_text = text[:m.start()] + head + body2 + tail + text[m.end():]
    target.write_text(new_text)
    print(f"Patched AP8220 image recipe: {target}")
else:
    print(f"AP8220 image recipe already patched: {target}")
PY
fi

# 3. Add pinned OpenClash package.
rm -rf /tmp/OpenClash package/custom/luci-app-openclash
mkdir -p package/custom
git init /tmp/OpenClash
git -C /tmp/OpenClash fetch --depth=1 https://github.com/vernesong/OpenClash.git "$OPENCLASH_SHA"
git -C /tmp/OpenClash checkout --detach FETCH_HEAD
test "$(git -C /tmp/OpenClash rev-parse HEAD)" = "$OPENCLASH_SHA"
cp -r /tmp/OpenClash/luci-app-openclash package/custom/luci-app-openclash
test -f package/custom/luci-app-openclash/Makefile

# 4. Reset feed worktrees cleanly (required for persistent incremental trees), then update feeds.
for feed in feeds/*; do
  if [[ -d "$feed/.git" ]]; then
    git -C "$feed" reset --hard HEAD
    git -C "$feed" clean -fdx
  fi
done
./scripts/feeds update -a

# 5. Overlay pinned OpenVPN, Tailscale service files, and official LuCI apps.
rm -rf /tmp/openwrt-vpn-packages /tmp/openwrt-tailscale-luci feeds/packages/net/tailscale-official
git init /tmp/openwrt-vpn-packages
for spec in "tailscale:$TAILSCALE_SHA" "openvpn:$OPENVPN_SHA"; do
  pkg="${spec%%:*}"
  sha="${spec#*:}"
  git -C /tmp/openwrt-vpn-packages fetch --depth=1 https://github.com/openwrt/packages.git "$sha"
  test "$(git -C /tmp/openwrt-vpn-packages rev-parse FETCH_HEAD)" = "$sha"
  test -f "feeds/packages/net/$pkg/Makefile"
  rm -rf "feeds/packages/net/$pkg"
  git -C /tmp/openwrt-vpn-packages archive "$sha" "net/$pkg" | tar -xf - -C feeds/packages
  test -f "feeds/packages/net/$pkg/Makefile"
done

TS_LUCI_PATH=applications/luci-app-tailscale-community
git init /tmp/openwrt-tailscale-luci
git -C /tmp/openwrt-tailscale-luci fetch --depth=1 https://github.com/openwrt/luci.git "$TAILSCALE_LUCI_SHA"
test "$(git -C /tmp/openwrt-tailscale-luci rev-parse FETCH_HEAD)" = "$TAILSCALE_LUCI_SHA"
test -f feeds/luci/luci.mk
rm -rf "feeds/luci/$TS_LUCI_PATH"
git -C /tmp/openwrt-tailscale-luci archive "$TAILSCALE_LUCI_SHA" "$TS_LUCI_PATH" | tar -xf - -C feeds/luci
test -f "feeds/luci/$TS_LUCI_PATH/Makefile"

git -C /tmp/openwrt-tailscale-luci fetch --depth=1 https://github.com/openwrt/luci.git "$OPENVPN_LUCI_SHA"
test "$(git -C /tmp/openwrt-tailscale-luci rev-parse FETCH_HEAD)" = "$OPENVPN_LUCI_SHA"
bash "$REPO_ROOT/openvpn/prepare.sh" /tmp/openwrt-tailscale-luci "$OPENVPN_LUCI_SHA"
bash "$REPO_ROOT/tailscale/prepare.sh"

./scripts/feeds update -i packages luci
if [[ "$VARIANT" == "nowifi" ]]; then
  # Use the native driver and retain the interface reuse fix until upstream ships it.
  install -Dm644 "$REPO_ROOT/openvpn/990-dco-reuse.patch" feeds/packages/net/openvpn/patches/990-dco-reuse.patch
  sed -i "s/kmod-ovpn-backports/kmod-ovpn/g" feeds/packages/net/openvpn/Makefile
fi
./scripts/feeds install -a

# Put WireGuard status after OpenVPN in the NoWiFi VPN menu.
if [[ "$VARIANT" == "nowifi" ]]; then
  install -Dm600 "$REPO_ROOT/vnstat/vnstat.conf" files/etc/vnstat.conf
  install -Dm755 "$REPO_ROOT/vnstat/95-ap8220-vnstat" files/etc/uci-defaults/95-ap8220-vnstat
  install -Dm755 "$REPO_ROOT/vnstat/96-ap8220-apinger" files/etc/uci-defaults/96-ap8220-apinger
  install -Dm644 "$REPO_ROOT/vnstat/95-vnstat-wan" files/etc/hotplug.d/iface/95-vnstat-wan
  install -Dm644 "$REPO_ROOT/vnstat/ap8220-vnstat" files/lib/upgrade/keep.d/ap8220-vnstat
  menu=package/feeds/luci/luci-proto-wireguard/root/usr/share/luci/menu.d/luci-proto-wireguard.json
  test -f "$menu"
  install -m 0644 "$REPO_ROOT/wireguard/luci-proto-wireguard.json" "$menu"
fi

# 6. Verify versions and feed symlinks, then write package-sources.txt.
version() { sed -nE 's/^PKG_VERSION[[:space:]]*:?=[[:space:]]*([^[:space:]]+).*/\1/p' "$1"; }
TS_VERSION="$(version feeds/packages/net/tailscale-official/Makefile)"
OVPN_VERSION="$(version feeds/packages/net/openvpn/Makefile)"
OC_VERSION="$(version package/custom/luci-app-openclash/Makefile)"
for v in "$TS_VERSION" "$OVPN_VERSION" "$OC_VERSION"; do
  [[ "$v" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Unexpected version: $v" >&2; exit 1; }
done
# Tailscale's even minor versions are stable releases; reject regressions.
ts_minor="$(cut -d. -f2 <<< "$TS_VERSION")"
(( 10#$ts_minor % 2 == 0 ))
test "$(printf '%s\n' 1.106.6 "$TS_VERSION" | sort -V | head -1)" = 1.106.6
test "$(printf '%s\n' 2.7.10 "$OVPN_VERSION" | sort -V | head -1)" = 2.7.10

test "$(readlink -f package/feeds/packages/tailscale-official/Makefile)" = "$(realpath feeds/packages/net/tailscale-official/Makefile)"
test "$(readlink -f package/feeds/packages/openvpn/Makefile)" = "$(realpath feeds/packages/net/openvpn/Makefile)"
test "$(readlink -f package/feeds/luci/luci-app-tailscale-community/Makefile)" = "$(realpath feeds/luci/$TS_LUCI_PATH/Makefile)"
test "$(readlink -f package/feeds/luci/luci-proto-openvpn/Makefile)" = "$(realpath feeds/luci/protocols/luci-proto-openvpn/Makefile)"

{
  echo "variant=$VARIANT"
  echo "openvpn-luci=$OPENVPN_LUCI_SHA repo=openwrt/luci branch=master package=luci-proto-openvpn"
  echo "lede=$SOURCE_SHA"
  echo "openclash=$OPENCLASH_SHA version=$OC_VERSION"
  echo "tailscale=official-arm64 version=$TS_VERSION sha256=$TS_HASH init-feed=$TAILSCALE_SHA"
  echo "tailscale-luci=$TAILSCALE_LUCI_SHA repo=openwrt/luci branch=openwrt-25.12 package=luci-app-tailscale-community"
  echo "openvpn=$OPENVPN_SHA version=$OVPN_VERSION"
  echo "inputs=$INPUTS_SHA"
  for feed in feeds/*; do
    [[ -d "$feed/.git" ]] || continue
    echo "feed/$(basename "$feed")=$(git -C "$feed" rev-parse HEAD)"
  done
} > "$REPO_ROOT/package-sources.txt"
cat "$REPO_ROOT/package-sources.txt"

if [[ -n "${GITHUB_ENV:-}" ]]; then
  printf 'TS_VERSION=%s\nOVPN_VERSION=%s\nOC_VERSION=%s\n' "$TS_VERSION" "$OVPN_VERSION" "$OC_VERSION" >> "$GITHUB_ENV"
fi

# 6b. Patch /lib/netifd/ppp6-up for optional /etc/qwrt-v6.off WAN auto-derive switch.
bash "$REPO_ROOT/ipv6/prepare.sh" "$PWD"
bash "$REPO_ROOT/ipv6/test.sh" "$PWD"

# 7. Integrate and unit-test AP8220 NSS ECM (and RAM97 checks for nowifi).
# Prefer the Actions runner's bundled Node (system Ubuntu 22.04 node v12 lacks node:fs).
for node_bin in /opt/actions-runner/externals/node24/bin /opt/actions-runner/externals/node20/bin; do
  if [[ -x "$node_bin/node" ]]; then
    export PATH="$node_bin:$PATH"
    break
  fi
done
node --version
bash "$REPO_ROOT/nss/prepare.sh"
bash "$REPO_ROOT/nss/test.sh"
node "$REPO_ROOT/nss/test-selector.js"

# 8. Apply AP8220 default APK repository policy and CoreMark cleanup scripts.
bash "$REPO_ROOT/policy/prepare.sh" "$PWD"
bash "$REPO_ROOT/policy/test.sh"
