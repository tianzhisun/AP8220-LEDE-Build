#!/usr/bin/env bash
# Offline unit and fixture tests for AP8220 APK repository policy and CoreMark cleanup.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf -- "$TMP"' EXIT

# Syntax check all scripts first.
bash -n "$HERE/prepare.sh" "$HERE/verify.sh" "$HERE/test.sh"
sh -n "$HERE/99-ap8220-apk-feeds" "$HERE/99-ap8220-coremark-cleanup" "$HERE/99-ap8220-system-tuning"

# ---------------------------------------------------------------------------
# Part 1: policy/prepare.sh positive, idempotent, and negative anchor tests
# ---------------------------------------------------------------------------
make_mock_tree() {
  local tree="$1"
  mkdir -p "$tree/package/system/rpcd/files"
  echo "option timeout 30" > "$tree/package/system/rpcd/files/rpcd.config"
  mkdir -p \
    "$tree/package/base-files" \
    "$tree/package/custom/luci-app-openclash/root/usr/share/openclash/ui/zashboard" \
    "$tree/package/custom/luci-app-openclash/root/usr/share/openclash/ui/metacubexd" \
    "$tree/package/custom/luci-app-openclash/root/etc/config" \
    "$tree/package/custom/luci-app-openclash/root/etc/init.d" \
    "$tree/package/network/config/firewall4/patches"

  cat > "$tree/package/base-files/Makefile" <<'EOF'
ifneq ($(CONFIG_USE_APK),)
	mkdir -p $(1)/etc/apk/repositories.d
	$(call FeedSourcesAppendAPK,$(1)/etc/apk/repositories.d/distfeeds.list)
	$(VERSION_SED_SCRIPT) $(1)/etc/apk/repositories.d/distfeeds.list

	rm -f $(1)/etc/uci-defaults/13_fix-group-user
endif
EOF

  printf '<html>zashboard</html>\n' > "$tree/package/custom/luci-app-openclash/root/usr/share/openclash/ui/zashboard/index.html"
  printf '<html>metacubexd</html>\n' > "$tree/package/custom/luci-app-openclash/root/usr/share/openclash/ui/metacubexd/index.html"
  cat > "$tree/package/custom/luci-app-openclash/root/etc/config/openclash" <<'EOF'
config openclash 'config'
	option default_dashboard 'metacubexd'
EOF
  cat > "$tree/package/custom/luci-app-openclash/root/usr/share/openclash/yml_change.sh" <<'EOF'
#!/bin/sh
default_dashboard=$(uci_get_config "default_dashboard" || echo "metacubexd")
EOF
  cat > "$tree/package/custom/luci-app-openclash/root/etc/init.d/openclash" <<'EOF'
#!/bin/sh
openclash_v6_demo() {
         nft 'add chain inet fw4 openclash_mangle_v6'
         nft 'flush chain inet fw4 openclash_mangle_v6'
         nft 'add rule inet fw4 openclash_mangle_v6 ip6 daddr @localnetwork6 counter return'
         nft 'add rule inet fw4 openclash_mangle_v6 ct direction reply counter return'
         if [ "$lan_ac_mode" = "1" ] && [ -n "$(uci_get_config "lan_ac_white_ips")" ] && [ -n "$(uci_get_config "lan_ac_white_macs")" ]; then
            nft 'add rule inet fw4 openclash_mangle_v6 ether saddr != @lan_ac_white_macs ip6 saddr != @lan_ac_white_ipv6s counter return'
         else
            nft 'add rule inet fw4 openclash_mangle_v6 ether saddr != @lan_ac_white_macs counter return'
            nft 'add rule inet fw4 openclash_mangle_v6 ip6 saddr != @lan_ac_white_ipv6s counter return'
         fi
}
EOF

  cat > "$tree/package/network/config/firewall4/patches/003-add-tcpcca-default-and-apply.patch" <<'EOF'
--- a/root/etc/config/firewall
+++ b/root/etc/config/firewall
@@ -5,6 +5,7 @@
+	option tcpcca		cubic
--- a/root/etc/init.d/firewall
+++ b/root/etc/init.d/firewall
@@ -4,17 +4,34 @@
+	config_get tcpcca "$1" tcpcca cubic
--- a/root/usr/share/ucode/fw4.uc
+++ b/root/usr/share/ucode/fw4.uc
@@ -2038,6 +2038,7 @@
+			tcpcca: [ "string", "cubic" ],
EOF
}

MOCK_TREE="$TMP/openwrt-ok"
make_mock_tree "$MOCK_TREE"

bash "$HERE/prepare.sh" "$MOCK_TREE"
grep -Fq '# AP8220-managed distfeeds.list' "$MOCK_TREE/package/base-files/Makefile"
if grep -Fq 'FeedSourcesAppendAPK' "$MOCK_TREE/package/base-files/Makefile"; then
  echo "FAIL: FeedSourcesAppendAPK still present after prepare.sh" >&2
  exit 1
fi
cmp "$HERE/distfeeds.list" "$MOCK_TREE/package/base-files/files/etc/apk/repositories.d/distfeeds.list"
cmp "$HERE/99-ap8220-tuning.conf" "$MOCK_TREE/package/base-files/files/etc/sysctl.d/99-ap8220-tuning.conf"
test -x "$MOCK_TREE/package/base-files/files/etc/uci-defaults/99-ap8220-apk-feeds"
test -x "$MOCK_TREE/package/base-files/files/etc/uci-defaults/99-ap8220-coremark-cleanup"
test -x "$MOCK_TREE/package/base-files/files/etc/uci-defaults/99-ap8220-system-tuning"

# Verify OpenClash dashboard, local IPv6 TPROXY fix & firewall4 BBR changes.
test ! -e "$MOCK_TREE/package/custom/luci-app-openclash/root/usr/share/openclash/ui/metacubexd"
test -s "$MOCK_TREE/package/custom/luci-app-openclash/root/usr/share/openclash/ui/zashboard/index.html"
grep -Fq "option default_dashboard 'zashboard'" "$MOCK_TREE/package/custom/luci-app-openclash/root/etc/config/openclash"
grep -Fq 'echo "zashboard"' "$MOCK_TREE/package/custom/luci-app-openclash/root/usr/share/openclash/yml_change.sh"
grep -Fq 'OpenClash Local V6 Tproxy' "$MOCK_TREE/package/custom/luci-app-openclash/root/etc/init.d/openclash"
grep -Fq '+	option tcpcca		bbr' "$MOCK_TREE/package/network/config/firewall4/patches/003-add-tcpcca-default-and-apply.patch"
grep -Fq '+	config_get tcpcca "$1" tcpcca bbr' "$MOCK_TREE/package/network/config/firewall4/patches/003-add-tcpcca-default-and-apply.patch"
grep -Fq '+			tcpcca: [ "string", "bbr" ],' "$MOCK_TREE/package/network/config/firewall4/patches/003-add-tcpcca-default-and-apply.patch"

# Idempotency: second run must succeed and keep all patched files identical.
cp "$MOCK_TREE/package/base-files/Makefile" "$TMP/Makefile.after1"
cp "$MOCK_TREE/package/custom/luci-app-openclash/root/etc/config/openclash" "$TMP/oc.cfg.after1"
cp "$MOCK_TREE/package/custom/luci-app-openclash/root/usr/share/openclash/yml_change.sh" "$TMP/oc.yml.after1"
cp "$MOCK_TREE/package/custom/luci-app-openclash/root/etc/init.d/openclash" "$TMP/oc.init.after1"
cp "$MOCK_TREE/package/network/config/firewall4/patches/003-add-tcpcca-default-and-apply.patch" "$TMP/fw4.patch.after1"
bash "$HERE/prepare.sh" "$MOCK_TREE"
cmp "$TMP/Makefile.after1" "$MOCK_TREE/package/base-files/Makefile"
cmp "$TMP/oc.cfg.after1" "$MOCK_TREE/package/custom/luci-app-openclash/root/etc/config/openclash"
cmp "$TMP/oc.yml.after1" "$MOCK_TREE/package/custom/luci-app-openclash/root/usr/share/openclash/yml_change.sh"
cmp "$TMP/oc.init.after1" "$MOCK_TREE/package/custom/luci-app-openclash/root/etc/init.d/openclash"
cmp "$TMP/fw4.patch.after1" "$MOCK_TREE/package/network/config/firewall4/patches/003-add-tcpcca-default-and-apply.patch"

# Negative 1: missing base-files anchor must fail.
MOCK_MISSING="$TMP/openwrt-missing"
make_mock_tree "$MOCK_MISSING"
printf 'ifneq ($(CONFIG_USE_APK),)\n\techo changed\nendif\n' > "$MOCK_MISSING/package/base-files/Makefile"
if bash "$HERE/prepare.sh" "$MOCK_MISSING" >/dev/null 2>&1; then
  echo "FAIL: prepare.sh should fail on missing anchor" >&2
  exit 1
fi

# Negative 2: duplicate anchor must fail.
MOCK_DUP="$TMP/openwrt-dup"
make_mock_tree "$MOCK_DUP"
cat > "$MOCK_DUP/package/base-files/Makefile" <<'EOF'
	mkdir -p $(1)/etc/apk/repositories.d
	$(call FeedSourcesAppendAPK,$(1)/etc/apk/repositories.d/distfeeds.list)
	$(VERSION_SED_SCRIPT) $(1)/etc/apk/repositories.d/distfeeds.list
	mkdir -p $(1)/etc/apk/repositories.d
	$(call FeedSourcesAppendAPK,$(1)/etc/apk/repositories.d/distfeeds.list)
	$(VERSION_SED_SCRIPT) $(1)/etc/apk/repositories.d/distfeeds.list
EOF
if bash "$HERE/prepare.sh" "$MOCK_DUP" >/dev/null 2>&1; then
  echo "FAIL: prepare.sh should fail on duplicate anchor" >&2
  exit 1
fi

# Negative 3: partial base-files patch must fail.
MOCK_PARTIAL="$TMP/openwrt-partial"
make_mock_tree "$MOCK_PARTIAL"
printf '\t# AP8220-managed distfeeds.list\n\t$(call FeedSourcesAppendAPK,$(1)/etc/apk/repositories.d/distfeeds.list)\n' \
  > "$MOCK_PARTIAL/package/base-files/Makefile"
if bash "$HERE/prepare.sh" "$MOCK_PARTIAL" >/dev/null 2>&1; then
  echo "FAIL: prepare.sh should fail on partial patch" >&2
  exit 1
fi

# Negative 4: missing zashboard UI must fail (refuse to strip last dashboard).
MOCK_NO_ZB="$TMP/openwrt-no-zashboard"
make_mock_tree "$MOCK_NO_ZB"
rm -rf "$MOCK_NO_ZB/package/custom/luci-app-openclash/root/usr/share/openclash/ui/zashboard"
if bash "$HERE/prepare.sh" "$MOCK_NO_ZB" >/dev/null 2>&1; then
  echo "FAIL: prepare.sh should fail when zashboard UI is missing" >&2
  exit 1
fi

# Negative 5: drifted firewall4 tcpcca patch must fail.
MOCK_BAD_FW4="$TMP/openwrt-bad-fw4"
make_mock_tree "$MOCK_BAD_FW4"
printf 'drifted patch\n' > "$MOCK_BAD_FW4/package/network/config/firewall4/patches/003-add-tcpcca-default-and-apply.patch"
if bash "$HERE/prepare.sh" "$MOCK_BAD_FW4" >/dev/null 2>&1; then
  echo "FAIL: prepare.sh should fail on drifted firewall4 tcpcca patch" >&2
  exit 1
fi

# Negative 6: drifted OpenClash init script must fail.
MOCK_BAD_OC="$TMP/openwrt-bad-oc-init"
make_mock_tree "$MOCK_BAD_OC"
printf '#!/bin/sh\n# drifted\n' > "$MOCK_BAD_OC/package/custom/luci-app-openclash/root/etc/init.d/openclash"
if bash "$HERE/prepare.sh" "$MOCK_BAD_OC" >/dev/null 2>&1; then
  echo "FAIL: prepare.sh should fail on drifted OpenClash init script" >&2
  exit 1
fi

# ---------------------------------------------------------------------------
# Part 2: 99-ap8220-apk-feeds isolated fixture tests
# ---------------------------------------------------------------------------
make_apk_root() {
  local dir="$1"
  mkdir -p "$dir/etc/apk/repositories.d" "$dir/etc/apk/keys" "$dir/rom/etc/apk/repositories.d"
  cp "$HERE/distfeeds.list" "$dir/rom/etc/apk/repositories.d/distfeeds.list"
  printf 'dummy-key\n' > "$dir/etc/apk/keys/openwrt-25.12.pem"
  cat > "$dir/etc/apk/repositories.d/customfeeds.list" <<'EOF'
# add your custom package feeds here
#
# http://www.example.com/path/to/files/packages.adb
EOF
}

# Case 2a: Fresh install (comment-only distfeeds.list).
R_FRESH="$TMP/apk-fresh"
make_apk_root "$R_FRESH"
cp "$HERE/distfeeds.list" "$R_FRESH/etc/apk/repositories.d/distfeeds.list"
AP8220_ROOT="$R_FRESH" AP8220_LOG_FILE="$R_FRESH/log" sh "$HERE/99-ap8220-apk-feeds"
cmp "$HERE/distfeeds.list" "$R_FRESH/etc/apk/repositories.d/distfeeds.list"
test -f "$R_FRESH/etc/apk/keys/openwrt-25.12.pem"
grep -Fq 'distfeeds.list: managed-inactive' "$R_FRESH/log"

# Case 2b: Keep-config upgrade with exact known legacy PKU default (SHA256 d97e5028...).
R_LEGACY="$TMP/apk-legacy"
make_apk_root "$R_LEGACY"
cat > "$R_LEGACY/etc/apk/repositories.d/distfeeds.list" <<'EOF'
# Add custom APK repositories to /etc/apk/repositories.d/customfeeds.list
http://mirrors.pku.edu.cn/immortalwrt/releases/25.12.2/packages/aarch64_cortex-a53/base/packages.adb
http://mirrors.pku.edu.cn/immortalwrt/releases/25.12.2/packages/aarch64_cortex-a53/luci/packages.adb
http://mirrors.pku.edu.cn/immortalwrt/releases/25.12.2/packages/aarch64_cortex-a53/packages/packages.adb
http://mirrors.pku.edu.cn/immortalwrt/releases/25.12.2/packages/aarch64_cortex-a53/routing/packages.adb
http://mirrors.pku.edu.cn/immortalwrt/releases/25.12.2/packages/aarch64_cortex-a53/telephony/packages.adb
EOF
test "$(sha256sum "$R_LEGACY/etc/apk/repositories.d/distfeeds.list" | awk '{print $1}')" = "d97e50283811542f53adb5bd007ef2bfe0b1647a57f8d5048e1f98be61c555e5"
AP8220_ROOT="$R_LEGACY" AP8220_LOG_FILE="$R_LEGACY/log" sh "$HERE/99-ap8220-apk-feeds"
cmp "$HERE/distfeeds.list" "$R_LEGACY/etc/apk/repositories.d/distfeeds.list"
grep -Fq 'distfeeds.list: migrated-known-legacy-default' "$R_LEGACY/log"
if grep -Eq 'http://|https://|mirrors\.pku' "$R_LEGACY/log"; then
  echo "FAIL: URL leaked into log" >&2
  exit 1
fi
# Idempotent second run.
AP8220_ROOT="$R_LEGACY" AP8220_LOG_FILE="$R_LEGACY/log2" sh "$HERE/99-ap8220-apk-feeds"
cmp "$HERE/distfeeds.list" "$R_LEGACY/etc/apk/repositories.d/distfeeds.list"
grep -Fq 'distfeeds.list: managed-inactive' "$R_LEGACY/log2"

# Case 2c: User custom feeds (with credentials in URL) preserved untouched, secrets hidden in log.
R_CUSTOM="$TMP/apk-custom"
make_apk_root "$R_CUSTOM"
printf 'https://alice:topsecret123@repo.internal.example/ap8220/packages.adb\n' > "$R_CUSTOM/etc/apk/repositories.d/distfeeds.list"
printf 'https://bob:anothersecret@custom.example/packages.adb\n' >> "$R_CUSTOM/etc/apk/repositories.d/customfeeds.list"
cp "$R_CUSTOM/etc/apk/repositories.d/distfeeds.list" "$R_CUSTOM/dist.orig"
cp "$R_CUSTOM/etc/apk/repositories.d/customfeeds.list" "$R_CUSTOM/custom.orig"
AP8220_ROOT="$R_CUSTOM" AP8220_LOG_FILE="$R_CUSTOM/log" sh "$HERE/99-ap8220-apk-feeds"
cmp "$R_CUSTOM/dist.orig" "$R_CUSTOM/etc/apk/repositories.d/distfeeds.list"
cmp "$R_CUSTOM/custom.orig" "$R_CUSTOM/etc/apk/repositories.d/customfeeds.list"
grep -Fq 'distfeeds.list: custom-preserved' "$R_CUSTOM/log"
grep -Fq 'customfeeds.list: custom-preserved' "$R_CUSTOM/log"
if grep -Eq 'topsecret123|anothersecret|https://|repo\.internal' "$R_CUSTOM/log"; then
  echo "FAIL: Custom URL or credential leaked into log" >&2
  exit 1
fi

# Case 2d: Mixed legacy + custom in distfeeds.list -> preserved + risk warning, no URL in log.
R_MIXED="$TMP/apk-mixed"
make_apk_root "$R_MIXED"
cat > "$R_MIXED/etc/apk/repositories.d/distfeeds.list" <<'EOF'
http://mirrors.pku.edu.cn/immortalwrt/releases/25.12.2/packages/aarch64_cortex-a53/base/packages.adb
https://user:mixsecret@myrepo.example/packages.adb
EOF
cp "$R_MIXED/etc/apk/repositories.d/distfeeds.list" "$R_MIXED/dist.orig"
printf 'http://mirrors.pku.edu.cn/immortalwrt/releases/25.12.2/packages/aarch64_cortex-a53/luci/packages.adb\n' > "$R_MIXED/etc/apk/repositories"
cp "$R_MIXED/etc/apk/repositories" "$R_MIXED/repos.orig"
AP8220_ROOT="$R_MIXED" AP8220_LOG_FILE="$R_MIXED/log" sh "$HERE/99-ap8220-apk-feeds"
cmp "$R_MIXED/dist.orig" "$R_MIXED/etc/apk/repositories.d/distfeeds.list"
cmp "$R_MIXED/repos.orig" "$R_MIXED/etc/apk/repositories"
grep -Fq 'warn distfeeds.list: risk-mixed-legacy-and-custom-preserved' "$R_MIXED/log"
grep -Fq 'warn repositories: risk-legacy-default-url-present-preserved' "$R_MIXED/log"
if grep -Eq 'mixsecret|http://|https://|mirrors\.pku' "$R_MIXED/log"; then
  echo "FAIL: Mixed URL or credential leaked into log" >&2
  exit 1
fi

# ---------------------------------------------------------------------------
# Part 3: 99-ap8220-coremark-cleanup isolated fixture tests
# ---------------------------------------------------------------------------
R_CRON="$TMP/cron-clean"
mkdir -p "$R_CRON/etc/crontabs"
cat > "$R_CRON/etc/crontabs/root" <<'EOF'
# Keep comments even if they mention coremark
15 3 * * * /usr/bin/my-backup.sh
0 4 * * * /etc/coremark.sh
0 5 * * * /etc/coremark.sh --custom-user-schedule
EOF
chmod 0600 "$R_CRON/etc/crontabs/root"
printf '(CpuMark : 12345.67 Scores)\n' > "$R_CRON/etc/bench.log"
cp "$R_CRON/etc/bench.log" "$R_CRON/bench.orig"

# Run 1: removes ONLY the exact default line, keeps comment, other jobs, mode 0600, and bench.log.
AP8220_ROOT="$R_CRON" AP8220_LOG_FILE="$R_CRON/log1" sh "$HERE/99-ap8220-coremark-cleanup"
cat > "$R_CRON/expected" <<'EOF'
# Keep comments even if they mention coremark
15 3 * * * /usr/bin/my-backup.sh
0 5 * * * /etc/coremark.sh --custom-user-schedule
EOF
cmp "$R_CRON/expected" "$R_CRON/etc/crontabs/root"
test "$(stat -c %a "$R_CRON/etc/crontabs/root")" = "600"
cmp "$R_CRON/bench.orig" "$R_CRON/etc/bench.log"
grep -Fq 'crontabs/root: removed-exact-legacy-coremark-entry' "$R_CRON/log1"

# Run 2 (idempotency): output identical, mode preserved, logged as unchanged.
AP8220_ROOT="$R_CRON" AP8220_LOG_FILE="$R_CRON/log2" sh "$HERE/99-ap8220-coremark-cleanup"
cmp "$R_CRON/expected" "$R_CRON/etc/crontabs/root"
test "$(stat -c %a "$R_CRON/etc/crontabs/root")" = "600"
cmp "$R_CRON/bench.orig" "$R_CRON/etc/bench.log"
grep -Fq 'crontabs/root: unchanged' "$R_CRON/log2"

# Guard: if /etc/coremark.sh exists, crontab is untouched.
R_CRON_KEEP="$TMP/cron-keep"
mkdir -p "$R_CRON_KEEP/etc/crontabs"
printf '0 4 * * * /etc/coremark.sh\n' > "$R_CRON_KEEP/etc/crontabs/root"
printf '#!/bin/sh\n' > "$R_CRON_KEEP/etc/coremark.sh"
AP8220_ROOT="$R_CRON_KEEP" AP8220_LOG_FILE="$R_CRON_KEEP/log" sh "$HERE/99-ap8220-coremark-cleanup"
grep -Fxq '0 4 * * * /etc/coremark.sh' "$R_CRON_KEEP/etc/crontabs/root"
grep -Fq 'crontabs/root: skipped-coremark-present' "$R_CRON_KEEP/log"

# ---------------------------------------------------------------------------
# Part 3b: 99-ap8220-system-tuning isolated fixture tests
# ---------------------------------------------------------------------------
mkdir -p "$TMP/sys-bin"
cat > "$TMP/sys-bin/uci" <<'EOF'
#!/bin/sh
case "$2:$3" in
  'get:system.@system[0].log_size') printf '%s\n' "${MOCK_LOG_SIZE:-}" ;;
  set:*) printf '%s\n' "$3" >> "$UCI_OUT" ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$TMP/sys-bin/uci"
for cur_size in '' 64 128 512 2048; do
  : > "$TMP/sys-uci.out"
  PATH="$TMP/sys-bin:$PATH" MOCK_LOG_SIZE="$cur_size" UCI_OUT="$TMP/sys-uci.out" sh "$HERE/99-ap8220-system-tuning"
  case "$cur_size" in
    ''|64|128) grep -Fxq 'system.@system[0].log_size=1024' "$TMP/sys-uci.out" ;;
    *) test ! -s "$TMP/sys-uci.out" ;;
  esac
done

# ---------------------------------------------------------------------------
# Part 4: policy/verify.sh positive and negative rootfs verification tests
# ---------------------------------------------------------------------------
V_OK="$TMP/verify-ok"
mkdir -p "$V_OK/etc/apk/repositories.d" "$V_OK/etc/apk/keys" \
         "$V_OK/etc/sysctl.d" "$V_OK/etc/uci-defaults" "$V_OK/usr/bin" \
         "$V_OK/usr/share/rpcd/ucode" \
         "$V_OK/usr/share/openclash/ui/zashboard" "$V_OK/etc/config" \
         "$V_OK/etc/init.d" "$V_OK/usr/share/ucode"
install -m 0755 /bin/true "$V_OK/usr/bin/apk"
printf 'key\n' > "$V_OK/etc/apk/keys/openwrt-25.12.pem"
cp "$HERE/distfeeds.list" "$V_OK/etc/apk/repositories.d/distfeeds.list"
printf '# customfeeds\n' > "$V_OK/etc/apk/repositories.d/customfeeds.list"
cp "$HERE/99-ap8220-tuning.conf" "$V_OK/etc/sysctl.d/99-ap8220-tuning.conf"
install -m 0755 "$HERE/99-ap8220-apk-feeds" "$V_OK/etc/uci-defaults/99-ap8220-apk-feeds"
install -m 0755 "$HERE/99-ap8220-coremark-cleanup" "$V_OK/etc/uci-defaults/99-ap8220-coremark-cleanup"
install -m 0755 "$HERE/99-ap8220-system-tuning" "$V_OK/etc/uci-defaults/99-ap8220-system-tuning"
printf "return { cpubench: readfile('/etc/bench.log') || '' };\n" > "$V_OK/usr/share/rpcd/ucode/luci"
printf '<html>zashboard</html>\n' > "$V_OK/usr/share/openclash/ui/zashboard/index.html"
printf "\toption default_dashboard 'zashboard'\n" > "$V_OK/etc/config/openclash"
cp "$MOCK_TREE/package/custom/luci-app-openclash/root/etc/init.d/openclash" "$V_OK/etc/init.d/openclash"
printf '#!/bin/sh\ndefault_dashboard=$(uci_get_config "default_dashboard" || echo "zashboard")\n' > "$V_OK/usr/share/openclash/yml_change.sh"
printf "config defaults\n\toption tcpcca\t\tbbr\n" > "$V_OK/etc/config/firewall"
printf '#!/bin/sh\nconfig_get tcpcca "$1" tcpcca bbr\n' > "$V_OK/etc/init.d/firewall"
printf 'tcpcca: [ "string", "bbr" ],\n' > "$V_OK/usr/share/ucode/fw4.uc"

cp "$MOCK_TREE/package/system/rpcd/files/rpcd.config" "$V_OK/etc/config/rpcd"
bash "$HERE/verify.sh" --rootfs-dir "$V_OK"

# Negative: active URL in distfeeds.list must fail.
V_BAD_FEED="$TMP/verify-bad-feed"
cp -a "$V_OK" "$V_BAD_FEED"
printf 'http://mirrors.pku.edu.cn/immortalwrt/releases/25.12.2/packages/aarch64_cortex-a53/base/packages.adb\n' \
  >> "$V_BAD_FEED/etc/apk/repositories.d/distfeeds.list"
if bash "$HERE/verify.sh" --rootfs-dir "$V_BAD_FEED" >/dev/null 2>&1; then
  echo "FAIL: verify.sh should fail when distfeeds.list has an active URL" >&2
  exit 1
fi

# Negative: leftover coremark binary must fail.
V_BAD_CM="$TMP/verify-bad-cm"
cp -a "$V_OK" "$V_BAD_CM"
mkdir -p "$V_BAD_CM/bin"
touch "$V_BAD_CM/bin/coremark"
if bash "$HERE/verify.sh" --rootfs-dir "$V_BAD_CM" >/dev/null 2>&1; then
  echo "FAIL: verify.sh should fail when /bin/coremark exists" >&2
  exit 1
fi

# Negative: missing APK keys must fail.
V_BAD_KEYS="$TMP/verify-bad-keys"
cp -a "$V_OK" "$V_BAD_KEYS"
rm -f "$V_BAD_KEYS/etc/apk/keys/"*.pem
if bash "$HERE/verify.sh" --rootfs-dir "$V_BAD_KEYS" >/dev/null 2>&1; then
  echo "FAIL: verify.sh should fail when APK keys are missing" >&2
  exit 1
fi

# Negative: bundled metacubexd UI must fail.
V_BAD_UI="$TMP/verify-bad-ui"
cp -a "$V_OK" "$V_BAD_UI"
mkdir -p "$V_BAD_UI/usr/share/openclash/ui/metacubexd"
touch "$V_BAD_UI/usr/share/openclash/ui/metacubexd/index.html"
if bash "$HERE/verify.sh" --rootfs-dir "$V_BAD_UI" >/dev/null 2>&1; then
  echo "FAIL: verify.sh should fail when metacubexd UI is present" >&2
  exit 1
fi

# Negative: firewall default tcpcca=cubic must fail.
V_BAD_CCA="$TMP/verify-bad-cca"
cp -a "$V_OK" "$V_BAD_CCA"
printf "config defaults\n\toption tcpcca\t\tcubic\n" > "$V_BAD_CCA/etc/config/firewall"
if bash "$HERE/verify.sh" --rootfs-dir "$V_BAD_CCA" >/dev/null 2>&1; then
  echo "FAIL: verify.sh should fail when firewall tcpcca defaults to cubic" >&2
  exit 1
fi

# Negative: unpatched OpenClash init script must fail.
V_BAD_OC="$TMP/verify-bad-oc"
cp -a "$V_OK" "$V_BAD_OC"
grep -v 'OpenClash Local V6 Tproxy' "$V_OK/etc/init.d/openclash" > "$V_BAD_OC/etc/init.d/openclash"
if bash "$HERE/verify.sh" --rootfs-dir "$V_BAD_OC" >/dev/null 2>&1; then
  echo "FAIL: verify.sh should fail when OpenClash local IPv6 TPROXY rule is missing" >&2
  exit 1
fi

# Negative: missing sysctl tuning must fail.
V_BAD_SYSCTL="$TMP/verify-bad-sysctl"
cp -a "$V_OK" "$V_BAD_SYSCTL"
rm -f "$V_BAD_SYSCTL/etc/sysctl.d/99-ap8220-tuning.conf"
if bash "$HERE/verify.sh" --rootfs-dir "$V_BAD_SYSCTL" >/dev/null 2>&1; then
  echo "FAIL: verify.sh should fail when 99-ap8220-tuning.conf is missing" >&2
  exit 1
fi

echo "option timeout 30" > "$V_OK/etc/config/rpcd"
if bash "$HERE/verify.sh" --rootfs-dir "$V_OK" >/dev/null 2>&1; then
  echo "FAIL: accepted short rpcd timeout" >&2
  exit 1
fi

echo "All AP8220 policy (APK feeds, CoreMark cleanup, sysctl & log_size tuning, OpenClash Zashboard + local IPv6 TPROXY, rpcd 120s, firewall4 BBR) offline tests PASSED."
