#!/usr/bin/env bash
# Check the actual sysupgrade image, not just the package staging directory.
set -euo pipefail
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
base=tailscale_${TS_VERSION}_arm64
archive=openwrt/dl/$base.tgz
echo "$TS_HASH  $archive" | sha256sum -c -
tar -xzf "$archive" -C "$tmp" "$base/tailscale" "$base/tailscaled"
tar -xOf "$1" sysupgrade-aliyun_ap8220/root > "$tmp/root.squashfs"
unsquashfs -no-progress -d "$tmp/root" "$tmp/root.squashfs" \
  usr/bin/tailscale usr/bin/tailscaled usr/sbin/tailscale usr/sbin/tailscaled \
  etc/init.d/tailscale etc/config/tailscale etc/rc.d/S80tailscale \
  usr/share/rpcd/ucode/tailscale.uc www/luci-static/resources/view/tailscale.js \
  usr/share/rpcd/acl.d/luci-app-tailscale-community.json \
  usr/share/luci/menu.d/luci-app-tailscale-community.json
cd "$tmp/root"
for bin in tailscale tailscaled; do
  test -x "usr/bin/$bin" && test ! -L "usr/bin/$bin" || exit 1
  # Derive the expected bytes from the verified archive, independently of staging.
  aarch64-linux-gnu-strip --strip-all -o "$tmp/$bin.stripped" "$tmp/$base/$bin"
  cmp "$tmp/$bin.stripped" "usr/bin/$bin"
  printf '%s bytes before and after stripping: ' "$bin"
  stat -c %s "$tmp/$base/$bin" "usr/bin/$bin" | paste -sd ' '
  test "$(readlink "usr/sbin/$bin")" = "../bin/$bin"
done
test -x etc/rc.d/S80tailscale
test ! -L etc/init.d/tailscale
grep -Fq 'procd_append_param env TS_ALLOW_ADMIN_CONSOLE_REMOTE_UPDATE=true' etc/init.d/tailscale
grep -Fq '/etc/tailscale/tailscaled.state' etc/init.d/tailscale
for f in etc/config/tailscale usr/share/rpcd/ucode/tailscale.uc \
         www/luci-static/resources/view/tailscale.js \
         usr/share/{rpcd/acl.d,luci/menu.d}/luci-app-tailscale-community.json; do
  test -s "$f"
done
qemu-aarch64 usr/bin/tailscale version --json > "$tmp/version"
jq -e --arg v "$TS_VERSION" '.short == $v' "$tmp/version"
qemu-aarch64 usr/bin/tailscaled --version > "$tmp/daemon"
test "$(head -1 "$tmp/daemon")" = "$TS_VERSION"
grep -Fq "long version: $(jq -er .long "$tmp/version")" "$tmp/daemon"
qemu-aarch64 usr/bin/tailscale update --help > "$tmp/help" 2>&1
grep -q -- '--yes' "$tmp/help"
