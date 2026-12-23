#!/usr/bin/env bash
# Assemble release-assets/, preserve authentic config.buildinfo + full.config,
# archive initramfs-uImage.itb, compute & self-verify sha256sums and firmware.sha256.
set -euxo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OPENWRT_DIR="$REPO_ROOT/openwrt"
ASSETS_DIR="$REPO_ROOT/release-assets"
NOTES_FILE="$REPO_ROOT/release-notes.md"
DTB_SRC="$REPO_ROOT/ram97.dtb"
MODE="release"
BUILD_REF=""
CLEAN_MODE=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --mode) MODE="$2"; shift 2 ;;
    --ref) BUILD_REF="$2"; shift 2 ;;
    --clean-mode) CLEAN_MODE="$2"; shift 2 ;;
    --openwrt-dir) OPENWRT_DIR="$2"; shift 2 ;;
    --assets-dir) ASSETS_DIR="$2"; shift 2 ;;
    --notes-file) NOTES_FILE="$2"; shift 2 ;;
    --dtb-src) DTB_SRC="$2"; shift 2 ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
done

: "${VARIANT:?VARIANT must be set (wifi or nowifi)}"
: "${SOURCE_REPO:?SOURCE_REPO must be set}"
: "${SOURCE_SHA:?SOURCE_SHA must be set}"
: "${OC_VERSION:?OC_VERSION must be set}"
: "${OPENCLASH_SHA:?OPENCLASH_SHA must be set}"
: "${TS_VERSION:?TS_VERSION must be set}"
: "${TS_HASH:?TS_HASH must be set}"
: "${TAILSCALE_SHA:?TAILSCALE_SHA must be set}"
: "${TAILSCALE_LUCI_SHA:?TAILSCALE_LUCI_SHA must be set}"
: "${OVPN_VERSION:?OVPN_VERSION must be set}"
: "${OPENVPN_SHA:?OPENVPN_SHA must be set}"
: "${OPENVPN_LUCI_SHA:?OPENVPN_LUCI_SHA must be set}"
: "${INPUTS_SHA:?INPUTS_SHA must be set}"

TARGET_DIR="$OPENWRT_DIR/bin/targets/qualcommax/ipq807x"
FACTORY="$TARGET_DIR/openwrt-qualcommax-ipq807x-aliyun_ap8220-squashfs-factory.ubi"
SYSUPGRADE="$TARGET_DIR/openwrt-qualcommax-ipq807x-aliyun_ap8220-squashfs-sysupgrade.bin"
INITRAMFS="$TARGET_DIR/openwrt-qualcommax-ipq807x-aliyun_ap8220-initramfs-uImage.itb"

test -s "$FACTORY"
test -s "$SYSUPGRADE"
test -s "$INITRAMFS"

OPENWRT_VERSION="$(python3 -c 'import json, sys; print(json.load(sys.stdin)["version_number"])' < "$TARGET_DIR/profiles.json")"
KERNEL_VERSION="$(awk '$1 == "kernel" && $2 == "-" { split($3, version, /[~-]/); print version[1]; exit }' \
  "$TARGET_DIR/openwrt-qualcommax-ipq807x-aliyun_ap8220.manifest")"
: "${OPENWRT_VERSION:?OpenWrt version missing from profiles.json}"
: "${KERNEL_VERSION:?Kernel version missing from AP8220 manifest}"

rm -rf "$ASSETS_DIR"
mkdir -p "$ASSETS_DIR"

# Firmware images (factory UBI, sysupgrade, and initramfs TFTP/U-Boot RAM rescue image).
cp "$FACTORY" "$SYSUPGRADE" "$INITRAMFS" "$ASSETS_DIR/"

# Preserve LEDE's original config.buildinfo (diffconfig) and save full .config separately.
test -s "$TARGET_DIR/config.buildinfo"
cp "$TARGET_DIR/config.buildinfo" "$ASSETS_DIR/config.buildinfo"
cp "$OPENWRT_DIR/.config" "$ASSETS_DIR/full.config"

for info in feeds.buildinfo version.buildinfo profiles.json; do
  if [[ -f "$TARGET_DIR/$info" ]]; then
    cp "$TARGET_DIR/$info" "$ASSETS_DIR/"
  fi
done
cp "$TARGET_DIR"/*.manifest "$ASSETS_DIR/"

echo "$SOURCE_SHA" > "$ASSETS_DIR/lede-source-commit.txt"
cp "$REPO_ROOT/package-sources.txt" "$ASSETS_DIR/"

if [[ "$VARIANT" == "nowifi" ]]; then
  test -s "$DTB_SRC" || { echo "ERROR: Verified ram97.dtb missing at $DTB_SRC" >&2; exit 1; }
  cp "$DTB_SRC" "$ASSETS_DIR/ram97.dtb"
fi

# Generate deterministic checksum manifests from the exact archived files and self-verify.
(
  cd "$ASSETS_DIR"
  LC_ALL=C sha256sum \
    openwrt-qualcommax-ipq807x-aliyun_ap8220-squashfs-factory.ubi \
    openwrt-qualcommax-ipq807x-aliyun_ap8220-squashfs-sysupgrade.bin \
    openwrt-qualcommax-ipq807x-aliyun_ap8220-initramfs-uImage.itb > firmware.sha256

  find . -maxdepth 1 -type f ! -name 'sha256sums' ! -name 'firmware.sha256' -printf '%f\n' \
    | LC_ALL=C sort \
    | xargs sha256sum > sha256sums

  sha256sum -c firmware.sha256
  sha256sum -c sha256sums
)

# Generate release notes outside release-assets/ so downloadable assets stay clean.
if [[ "$VARIANT" == "nowifi" ]]; then
  TITLE_PREFIX="AP8220 Lean LEDE NoWiFi (RAM97)"
  EXTRA_NOTES="- RAM97: WCSS/Q6/dump reservations removed (+97 MiB RAM reclaimed); verified ram97.dtb included
- WiFi drivers / firmware / wpad / iw / wireless daemons excluded (libiwinfo & rpcd-mod-iwinfo kept for LuCI core)"
else
  TITLE_PREFIX="AP8220 Lean LEDE Lite (WiFi)"
  EXTRA_NOTES="- WiFi: ipq-wifi-aliyun_ap8220 enabled"
fi

MODE_LINE=""
if [[ "$MODE" == "gcp-debug" ]]; then
  MODE_LINE="Build mode: GCP Spot VM debug (ref=${BUILD_REF:-unknown}, clean=${CLEAN_MODE:-unknown})"
fi

cat > "$NOTES_FILE" <<EOF
$TITLE_PREFIX

- OpenWrt version: $OPENWRT_VERSION
- Linux kernel: $KERNEL_VERSION

Source repository: $SOURCE_REPO
Source commit: $SOURCE_SHA
OpenClash: $OC_VERSION ($OPENCLASH_SHA; bundled UI: Zashboard only, metacubexd removed)
Tailscale: $TS_VERSION (official ARM64, stripped, admin console updates enabled)
Tailscale archive SHA256: $TS_HASH (OpenWrt service files: $TAILSCALE_SHA)
Tailscale LuCI: luci-app-tailscale-community ($TAILSCALE_LUCI_SHA; openwrt/luci openwrt-25.12)
OpenVPN LuCI: luci-proto-openvpn ($OPENVPN_LUCI_SHA; openwrt/luci master), VPN > OpenVPN
OpenVPN: $OVPN_VERSION ($OPENVPN_SHA), OpenSSL, DCO disabled at build time, CCD directory patch applied
AP8220 QCA8081: 10 ms reset deassertion delay on both PHYs
Firewall4 TCP congestion control default: bbr (matches kmod-tcp-bbr)
WAN PPP IPv6 auto-derive switch: /lib/netifd/ppp6-up honors /etc/qwrt-v6.off (flag not bundled by default)
NSS ECM Auto is the default. Older Auto configurations migrate with fw4 flow offloading off; legacy fw3 ECM firewall include and obsolete Linux 6.18 qca-nss-drv sysctl keys are cleaned at build time.
Select Qualcomm NSS ECM acceleration in LuCI Firewall to enable it. None disables ECM.
Input fingerprint: $INPUTS_SHA
${MODE_LINE:+$MODE_LINE
}Build candidate; runtime validation required. Mihomo core is not bundled.
Workflow run: ${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY:-tianzhisun/AP8220-LEDE-Build}/actions/runs/${GITHUB_RUN_ID:-local}

Included firmware files:
- openwrt-qualcommax-ipq807x-aliyun_ap8220-squashfs-factory.ubi
- openwrt-qualcommax-ipq807x-aliyun_ap8220-squashfs-sysupgrade.bin
- openwrt-qualcommax-ipq807x-aliyun_ap8220-initramfs-uImage.itb (U-Boot RAM-boot rescue image)

Included metadata & verified checksums:
- config.buildinfo (LEDE diffconfig) & full.config (complete .config)
- feeds.buildinfo, version.buildinfo, profiles.json, *.manifest
- lede-source-commit.txt, package-sources.txt
- firmware.sha256 & sha256sums (verified against archived files)

Variant notes:
$EXTRA_NOTES

Included diagnostic & benchmark tools:
- mtr-json, bind-dig, tcpdump-mini, iperf3, fping

Default APK repository policy:
- Default mismatched public feeds disabled (/etc/apk/repositories.d/distfeeds.list is comment-only)
- APK signature verification, /etc/apk/keys/, local queries, and /etc/apk/repositories.d/customfeeds.list preserved

Explicitly excluded apps & stacks:
- CoreMark auto-benchmark / coremark / /etc/coremark.sh / xxx-coremark
- Dynamic DNS / luci-app-ddns
- Bandwidth monitor / luci-app-nlbwmon
- Wake on LAN / luci-app-wol
- FTP server / luci-app-vsftpd / vsftpd
- Scheduled reboot / luci-app-autoreboot
- UPnP / luci-app-upnp / miniupnpd-nftables
- ARP binding / luci-app-arpbind
- OpenClash bundled metacubexd UI (Zashboard kept as default)
- SSR-Plus / xray-core / nping / 3proxy / microsocks / dns2tcp / ipt2socks
- USB storage & external block filesystems (automount / block-mount / e2fsprogs / f2fs / usb-storage)
EOF

echo "=== Prepared release assets ==="
(cd "$ASSETS_DIR" && ls -lh)
