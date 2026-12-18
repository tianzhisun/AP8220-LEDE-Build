#!/bin/bash
# RAM97 only, run from LEDE after nss/prepare.sh.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
install_patch() {
    local package=$1 file=$2 revision=$3
    grep -Fxq "PKG_SOURCE_VERSION:=$revision" "$package/Makefile"
    test ! -e "$package/patches/$file"
    install -m644 "$here/$file" "$package/patches/$file"
}
for p in 0030-sysctl.patch 0031-vp-command.patch; do
    install_patch package/qca/qca-nss-drv "$p" d5ee67bd84d1ee7ed81eb6758e62a6db5a0cf4c7
done
install_patch package/qca/qca-nss-clients 0034-vlan-bridge.patch 51be82d43ef85079f78aa163d014223b05baa6a2
install_patch package/system/fstools 0500-ubi-owner.patch 2aa16407fdedb3f1e1b915879f4d6772c5fe896c
git apply "$here/automount.patch" "$here/bridge-policy.patch"
bash "$here/check.sh"

# Board changes are applied after the RAM97-only device tree selection.
grep -Fxq 'CONFIG_NVMEM_LAYOUT_ASCII_ENV=y' target/linux/qualcommax/config-6.18
kernel_patch=target/linux/qualcommax/patches-6.18/0991-product-info.patch
test ! -e "$kernel_patch"
install -m644 "$here/0991-product-info.patch" "$kernel_patch"
git apply "$here/ap8220-board.patch"
sh -n package/base-files/files/lib/preinit/80_mount_root
