#!/usr/bin/env bash
# Generate and validate openwrt/.config from configs/ fragments and disable lists.
set -euxo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OPENWRT_DIR="${1:-$REPO_ROOT/openwrt}"

: "${VARIANT:?VARIANT must be set (wifi or nowifi)}"
case "$VARIANT" in
  wifi|nowifi) ;;
  *) echo "ERROR: Invalid VARIANT=$VARIANT" >&2; exit 1 ;;
esac

cd "$OPENWRT_DIR"

cat "$REPO_ROOT/configs/base.config" "$REPO_ROOT/configs/${VARIANT}.config" > .config

# First expand package defaults and dependencies.
make defconfig

# Force-disable unwanted Lean default packages after initial defconfig expansion.
REPO_ROOT="$REPO_ROOT" VARIANT="$VARIANT" python3 <<'PY'
from pathlib import Path
import os, re

repo_root = Path(os.environ["REPO_ROOT"])
variant = os.environ["VARIANT"]
cfg = Path(".config")
text = cfg.read_text()

def load_list(path: Path) -> list[str]:
    items = []
    for raw in path.read_text().splitlines():
        line = raw.strip()
        if line and not line.startswith("#"):
            items.append(line)
    return items

disable = load_list(repo_root / "configs/disable-common.txt")
if variant == "nowifi":
    disable.extend(load_list(repo_root / "configs/disable-nowifi.txt"))
else:
    disable.extend(load_list(repo_root / "configs/disable-wifi.txt"))

for opt in disable:
    pattern = re.compile(rf'^(?:CONFIG_{re.escape(opt)}=[ym]|# CONFIG_{re.escape(opt)} is not set)\n?', re.M)
    replacement = f"# CONFIG_{opt} is not set\n"
    text = pattern.sub(replacement, text) if pattern.search(text) else text + replacement

# Deduplicate CONFIG_* lines keeping the last effective occurrence.
lines = text.splitlines()
last = {}
key_re = re.compile(r'^(?:# )?CONFIG_([^ =]+)(?:=| is not set)')
for i, line in enumerate(lines):
    m = key_re.match(line)
    if m:
        last[m.group(1)] = i

out = [line for i, line in enumerate(lines) if not (m := key_re.match(line)) or last[m.group(1)] == i]
cfg.write_text("\n".join(out) + "\n")
PY

make defconfig

# Preserve .config mtime if identical to previous build to maximize incremental hits.
if [[ -n "${PREV_CONFIG:-}" && -f "$PREV_CONFIG" ]] && cmp -s "$PREV_CONFIG" .config; then
  touch -r "$PREV_CONFIG" .config
  echo ".config unchanged; preserved timestamp for incremental build."
fi

# Validate final .config invariants.
grep -q '^CONFIG_TARGET_qualcommax_ipq807x_DEVICE_aliyun_ap8220=y$' .config
grep -q '^CONFIG_TARGET_ROOTFS_INITRAMFS=y$' .config
grep -q '^CONFIG_CCACHE=y$' .config
grep -q '^CONFIG_IMAGEOPT=y$' .config
grep -q '^CONFIG_VERSION_REPO=""$' .config

for pkg in \
  luci-app-openclash luci-app-vlmcsd luci-app-cpufreq \
  tailscale-official luci-app-tailscale-community rpcd-mod-ucode \
  openvpn-openssl luci-proto-openvpn kmod-tun \
  firewall4 dnsmasq-full dnsmasq_full_nftset kmod-nft-tproxy kmod-inet-diag luci-compat \
  mtr-json bind-dig tcpdump-mini iperf3 fping; do
  grep -q "^CONFIG_PACKAGE_${pkg}=y$" .config || { echo "ERROR: Missing required config: $pkg" >&2; exit 1; }
done

if [[ "$VARIANT" == "nowifi" ]]; then
  grep -Fxq CONFIG_OPENVPN_openssl_ENABLE_DCO=y .config
  grep -Fxq CONFIG_OVPN_IN_TREE=y .config
  grep -Fxq CONFIG_PACKAGE_kmod-ovpn=y .config
else
  grep -Fxq "# CONFIG_OPENVPN_openssl_ENABLE_DCO is not set" .config
fi
if grep -Eq '^CONFIG_PACKAGE_luci-app-openvpn=y|^CONFIG_PACKAGE_openvpn-(mbedtls|wolfssl)=y' .config; then
  echo "ERROR: Unexpected OpenVPN variant" >&2
  exit 1
fi

if [[ "$VARIANT" == "wifi" ]]; then
  grep -q '^CONFIG_PACKAGE_ipq-wifi-aliyun_ap8220=y$' .config
else
  for pkg in kmod-wireguard wireguard-tools luci-proto-wireguard vnstat2 vnstati2 luci-app-vnstat2; do
    grep -Fxq "CONFIG_PACKAGE_${pkg}=y" .config || { echo "Missing NoWiFi package: $pkg" >&2; exit 1; }
  done
  grep -q '^CONFIG_PACKAGE_libiwinfo=y$' .config
  grep -q '^CONFIG_PACKAGE_rpcd-mod-iwinfo=y$' .config
fi

# Ensure none of the force-disabled packages re-enabled themselves.
REPO_ROOT="$REPO_ROOT" VARIANT="$VARIANT" python3 <<'PY'
from pathlib import Path
import os

repo_root = Path(os.environ["REPO_ROOT"])
variant = os.environ["VARIANT"]
enabled = set()
for line in Path(".config").read_text().splitlines():
    if line.startswith("CONFIG_") and line.endswith("=y"):
        enabled.add(line[len("CONFIG_"):-len("=y")])

lists = [repo_root / "configs/disable-common.txt"]
if variant == "nowifi":
    lists.append(repo_root / "configs/disable-nowifi.txt")
else:
    lists.append(repo_root / "configs/disable-wifi.txt")

bad = []
for p in lists:
    for raw in p.read_text().splitlines():
        opt = raw.strip()
        if opt and not opt.startswith("#") and opt in enabled:
            bad.append(opt)

if bad:
    raise SystemExit(f"ERROR: Force-disabled options are still enabled: {sorted(set(bad))}")
print("Config verification passed.")
PY

if grep -q '^CONFIG_PACKAGE_libustream-mbedtls=y' .config && grep -q '^CONFIG_PACKAGE_libustream-openssl=y' .config; then
  echo "ERROR: libustream SSL backend conflict detected." >&2
  grep '^CONFIG_PACKAGE_libustream' .config
  exit 1
fi
