#!/bin/bash
# RAM97 only, run from LEDE after nss/prepare.sh.
# PRs #14352, #14353 and #14354 have been merged upstream in coolsnowwolf/lede.
# Verify those upstream fixes are present and apply only RAM97-specific diagnostics.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)

# Verify upstream PR #14352 (qca-nss-drv, qca-nss-clients, qca-nss-ecm)
for p in \
  package/qca/qca-nss-drv/patches/0030-sysctl.patch \
  package/qca/qca-nss-drv/patches/0031-vp-command.patch \
  package/qca/qca-nss-clients/patches/0034-vlan-bridge.patch; do
    test -s "$p" || { echo "Missing upstream NSS patch (LEDE #14352): $p" >&2; exit 1; }
done

# Verify upstream PR #14353 (fstools, automount)
test -s package/system/fstools/patches/0500-ubi-owner.patch || {
    echo "Missing upstream fstools UBI patch (LEDE #14353)" >&2
    exit 1
}
bash "$here/check.sh"

# Verify upstream PR #14354 (AP8220 factory MAC NVMEM layout & UBI mtdsplit)
grep -Fxq 'CONFIG_NVMEM_LAYOUT_ASCII_ENV=y' target/linux/qualcommax/config-6.18
test -s target/linux/qualcommax/patches-6.18/0991-product-info.patch || {
    echo "Missing upstream AP8220 product_info patch (LEDE #14354)" >&2
    exit 1
}
grep -Fq 'aliyun,ap8220-product-info' target/linux/qualcommax/dts/ipq8071-ap8220.dts
grep -Fq 'AP8220 rootfs is UBI' target/linux/generic/files/drivers/mtd/mtdsplit/mtdsplit.c

# Apply RAM97-only preinit monotonic timing markers (idempotent)
preinit=package/base-files/files/lib/preinit/80_mount_root
if ! grep -Fq 'ram97_mark()' "$preinit"; then
    git apply "$here/preinit-mark.patch"
fi
sh -n "$preinit"
