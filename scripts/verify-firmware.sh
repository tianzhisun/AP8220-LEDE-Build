#!/usr/bin/env bash
# Verify built AP8220 images, manifest, NSS/OpenVPN/Tailscale integrations, and RAM97 DTB.
set -euxo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OPENWRT_DIR="${1:-$REPO_ROOT/openwrt}"
DTB_OUT="${2:-$REPO_ROOT/ram97.dtb}"

: "${VARIANT:?VARIANT must be set (wifi or nowifi)}"
: "${TS_VERSION:?TS_VERSION must be set}"
: "${OVPN_VERSION:?OVPN_VERSION must be set}"
: "${OC_VERSION:?OC_VERSION must be set}"
: "${TS_HASH:?TS_HASH must be set}"

TARGET_DIR="$OPENWRT_DIR/bin/targets/qualcommax/ipq807x"
FACTORY="$TARGET_DIR/openwrt-qualcommax-ipq807x-aliyun_ap8220-squashfs-factory.ubi"
SYSUPGRADE="$TARGET_DIR/openwrt-qualcommax-ipq807x-aliyun_ap8220-squashfs-sysupgrade.bin"
INITRAMFS="$TARGET_DIR/openwrt-qualcommax-ipq807x-aliyun_ap8220-initramfs-uImage.itb"

for img in "$FACTORY" "$SYSUPGRADE" "$INITRAMFS"; do
  test -s "$img" || { echo "ERROR: Expected firmware image missing or empty: $img" >&2; exit 1; }
done

# 1. Verify actual firmware manifest.
TARGET_DIR="$TARGET_DIR" VARIANT="$VARIANT" python3 <<'PY'
from pathlib import Path
import os, re

target = Path(os.environ['TARGET_DIR'])
manifests = [p for p in target.glob('*.manifest') if 'aliyun_ap8220' in p.name]
if not manifests:
    raise SystemExit('AP8220 firmware manifest missing')

required = {
    'luci-app-openclash': os.environ['OC_VERSION'],
    'tailscale-official': os.environ['TS_VERSION'],
    'luci-app-tailscale-community': None,
    'rpcd-mod-ucode': None,
    'openvpn-openssl': os.environ['OVPN_VERSION'],
    'luci-proto-openvpn': None,
    'kmod-tun': None,
    'firewall4': None,
    'dnsmasq-full': None,
    'kmod-nft-tproxy': None,
}
required.update(dict.fromkeys((
    'luci-app-firewall', 'luci-base', 'kmod-qca-nss-ecm', 'kmod-qca-nss-drv',
    'kmod-qca-nss-dp', 'kmod-qca-ssdk', 'nss-firmware-ipq8074',
    'kmod-qca-nss-drv-bridge-mgr', 'kmod-qca-nss-drv-vlan-mgr', 'kmod-qca-nss-drv-pppoe',
    'mtr-json', 'bind-dig', 'tcpdump-mini', 'iperf3', 'fping',
)))

excluded = {
    'coremark',
    'tailscale', 'luci-app-openvpn', 'luci-app-ddns', 'ddns-scripts',
    'luci-app-nlbwmon', 'nlbwmon', 'luci-app-wol', 'etherwake', 'wol',
    'luci-app-upnp', 'luci-i18n-upnp-zh-cn', 'miniupnpd-nftables', 'miniupnpd-iptables',
    'luci-app-arpbind', 'luci-i18n-arpbind-zh-cn',
    'openvpn-mbedtls', 'openvpn-wolfssl',
    'luci-app-vsftpd', 'vsftpd', 'luci-app-autoreboot',
    'luci-app-ssr-plus', 'xray-core', 'nping', 'libstdcpp6',
    '3proxy', 'microsocks', 'dns2tcp', 'ipt2socks',
    'automount', 'block-mount', 'e2fsprogs', 'f2fsck', 'mkf2fs', 'losetup',
    'kmod-loop', 'kmod-scsi-core',
    'kmod-usb-storage', 'kmod-usb-storage-extras', 'kmod-usb-storage-uas',
    'kmod-fs-exfat', 'kmod-fs-ext4', 'kmod-fs-ntfs3', 'kmod-fs-vfat',
}

if os.environ['VARIANT'] == 'wifi':
    required['ipq-wifi-aliyun_ap8220'] = None
    wifi_prefixes = ()
else:
    required.update(dict.fromkeys(("kmod-ovpn", "kmod-wireguard", "wireguard-tools", "luci-proto-wireguard", "vnstat2", "vnstati2", "luci-app-vnstat2")))
    storage = {"block-mount", "kmod-scsi-core", "kmod-usb-storage", "kmod-usb-storage-uas", "kmod-fs-ext4"}
    excluded.difference_update(storage)
    required.update(dict.fromkeys(storage | {"luci-app-apinger", "apinger", "apinger-rrd"}))
    excluded.update({
        'ipq-wifi-aliyun_ap8220', 'wireless-regdb', 'iw', 'iw-full', 'iwinfo',
        'hostapd-common', 'kmod-cfg80211', 'kmod-mac80211', 'kmod-ath',
    })
    wifi_prefixes = ('kmod-ath11k', 'ath11k-firmware', 'wpad', 'hostapd', 'wpa-supplicant', 'wpa-cli')

for manifest in manifests:
    packages = {}
    for line in manifest.read_text().splitlines():
        name, sep, version = line.partition(' - ')
        if sep:
            packages[name.strip()] = version.strip()
    for name, version in required.items():
        actual = packages.get(name)
        if actual is None or (version and not re.fullmatch(re.escape(version) + r'(?:[-+].*)?', actual)):
            raise SystemExit(f'{manifest}: {name} expected {version}, got {actual}')
        print(f'{name}: {actual}')
    bad = sorted(n for n in packages if n in excluded or n.startswith(wifi_prefixes))
    if bad:
        raise SystemExit(f'{manifest}: unexpected packages: {bad}')
print('Manifest verification passed.')
PY

# 2. Verify NSS, OpenVPN, Tailscale, and (for nowifi) RAM97 DTB inside sysupgrade image.
cd "$REPO_ROOT"
bash ipv6/verify.sh "$SYSUPGRADE"
bash nss/verify.sh "$SYSUPGRADE"
bash tailscale/verify.sh "$SYSUPGRADE"
bash policy/verify.sh "$SYSUPGRADE"
if [[ "$VARIANT" == "nowifi" ]]; then
  rootfs="$(mktemp)"
  trap 'rm -f "$rootfs"' EXIT
  tar -xOf "$SYSUPGRADE" sysupgrade-aliyun_ap8220/root > "$rootfs"
  unsquashfs -cat "$rootfs" usr/share/luci/menu.d/luci-proto-wireguard.json |
    cmp - wireguard/luci-proto-wireguard.json
  unsquashfs -cat "$rootfs" usr/sbin/openvpn | LC_ALL=C grep -aF "DCO: existing interface" >/dev/null
  unsquashfs -cat "$rootfs" etc/vnstat.conf | cmp - vnstat/vnstat.conf
  unsquashfs -cat "$rootfs" etc/uci-defaults/95-ap8220-vnstat | cmp - vnstat/95-ap8220-vnstat
  unsquashfs -cat "$rootfs" etc/uci-defaults/96-ap8220-apinger | cmp - vnstat/96-ap8220-apinger
  unsquashfs -cat "$rootfs" etc/hotplug.d/iface/95-vnstat-wan | cmp - vnstat/95-vnstat-wan
  unsquashfs -cat "$rootfs" lib/upgrade/keep.d/ap8220-vnstat | cmp - vnstat/ap8220-vnstat
  bash ram97/verify.sh "$SYSUPGRADE" "$DTB_OUT"
fi
