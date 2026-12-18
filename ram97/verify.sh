#!/bin/bash
# Check the actual default FIT device tree inside the sysupgrade image.
set -euo pipefail
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
tar -xOf "$1" sysupgrade-aliyun_ap8220/kernel > "$tmp/fit"
config=$(fdtget "$tmp/fit" /configurations default)
node=$(fdtget "$tmp/fit" "/configurations/$config" fdt)
dtb=$2
fdtget -t bx "$tmp/fit" "/images/$node" data | python3 -c 'import sys; sys.stdout.buffer.write(bytes(int(x,16) for x in sys.stdin.read().split()))' > "$dtb"
test "$(fdtget "$dtb" / model)" = 'Aliyun AP8220'
for dev in /soc@0/wifi@c0000000 /soc@0/q6v5_wcss@cd00000; do
  test "$(fdtget "$dtb" "$dev" status)" = disabled
  props=$(fdtget -p "$dtb" "$dev")
  if grep -Eq '^(qcom,rproc|memory-region)$' <<< "$props"; then exit 1; fi
done
# Exact IPQ8074 allowlist. Catch relocated or renamed reservations too.
for child in $(fdtget -l "$dtb" /reserved-memory); do
  echo "$child $(fdtget -t x "$dtb" "/reserved-memory/$child" reg)"
done | LC_ALL=C sort > "$tmp/actual"
diff -u - "$tmp/actual" <<'REGIONS'
bootloader@4a600000 0 4a600000 0 400000
memory@4ac00000 0 4ac00000 0 400000
nss@40000000 0 40000000 0 1000000
sbl@4aa00000 0 4aa00000 0 100000
smem@4ab00000 0 4ab00000 0 100000
tzapp@4a400000 0 4a400000 0 200000
REGIONS
test "$(fdtget -t x "$dtb" /soc@0/nss-common memory-region)" = "$(fdtget -t x "$dtb" /reserved-memory/nss@40000000 phandle)"
cat "$tmp/actual"
echo "FIT $config/$node: WCSS disabled, 97 MiB removed from DT reservations. Hardware validation pending."

# Verify both MAC consumers in the built FIT, including their increment.
partition=/soc@0/spi@78b5000/flash@0/partitions/partition@3c0000
layout=$partition/nvmem-layout
test "$(fdtget "$dtb" "$partition" label)" = product_info
fdtget -p "$dtb" "$partition" | grep -Fxq read-only
test "$(fdtget "$dtb" "$layout" compatible)" = aliyun,ap8220-product-info
test "$(fdtget "$dtb" "$layout/product.mac" compatible)" = mac-base
mac=$(fdtget -t u "$dtb" "$layout/product.mac" phandle)
for port in 5 6; do
    dp=/soc@0/dp$port
    test "$(fdtget "$dtb" "$dp" nvmem-cell-names)" = mac-address
    test "$(fdtget -t u "$dtb" "$dp" nvmem-cells)" = "$mac $((port - 5))"
done
echo 'Verified read-only product_info and WAN/LAN factory MAC references'
