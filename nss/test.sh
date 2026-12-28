#!/bin/bash
# Test the patched init and migration with simulated UCI and module operations.
set -eo pipefail
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
sed "s|/sys/|$tmp/sys/|g; s|/etc/sysctl.d/|$tmp/|g" \
  package/qca/qca-nss-ecm/files/qca-nss-ecm.init > "$tmp/init"
. "$tmp/init"
config_load() { :; }
config_get() {
  case "$3" in
    acceleration_engine) printf -v "$1" '%s' "${engine:-$4}" ;;
    accel_delay_pkts) printf -v "$1" '%s' "${test_delay:-$4}" ;;
    *) return 1 ;;
  esac
}
uci_get() { echo 0; }
logger() { :; }
sleep() { :; }
sysctl() { return 1; }
uci() {
  case "$2:$3" in
    get:ecm.global.acceleration_engine) echo "$engine" ;;
    get:firewall.*.flow_offloading) echo "$flow" ;;
    get:network.globals.packet_steering) echo "$ps_val" ;;
    set:*) echo "$3" >> "$tmp/changes" ;;
    *) return 1 ;;
  esac
}
insmod() {
  test "$1" = ecm && test "$2" = "front_end_selection=$expected" || return 1
  mkdir "$tmp/sys/module/ecm"
}
rmmod() { rmdir "$tmp/sys/module/ecm"; }
disable_bridge_filtering() { :; }
mkdir -p "$tmp/sys/module" "$tmp/sys/kernel/debug/ecm/ecm_db"
for engine in auto nss disabled; do
  for ps_val in '' 1 2 0; do
    : > "$tmp/changes"
    ( . files/etc/uci-defaults/zzzz-ap8220-nss )
    if [ "$engine" = disabled ]; then
      test ! -s "$tmp/changes"
    else
      grep -Fxq 'firewall.@defaults[0].flow_offloading=0' "$tmp/changes"
      grep -Fxq 'firewall.@defaults[0].flow_offloading_hw=0' "$tmp/changes"
      if [ "$ps_val" = '' ] || [ "$ps_val" = 1 ]; then
        grep -Fxq 'network.globals.packet_steering=0' "$tmp/changes"
      else
        if grep -Fq 'network.globals.packet_steering=' "$tmp/changes"; then
          echo "FAIL: explicit packet_steering=$ps_val must be preserved" >&2
          exit 1
        fi
      fi
    fi
  done
done
flow=0 engine=auto expected=0
start
test -d "$tmp/sys/module/ecm"
engine=disabled
reload
test ! -d "$tmp/sys/module/ecm"
start
test ! -d "$tmp/sys/module/ecm"
engine=nss expected=1
reload
test -d "$tmp/sys/module/ecm"
flow=1
reload
test ! -d "$tmp/sys/module/ecm"
flow=0 engine=auto expected=0
reload
test -d "$tmp/sys/module/ecm"

# Absent debugfs was exercised above. Now verify canonical decimal input and fallback.
delay_file="$tmp/sys/kernel/debug/ecm/ecm_classifier_default/accel_delay_pkts"
mkdir -p "$(dirname "$delay_file")"
touch "$delay_file"
for test_delay in {0..128}; do
  set_accel_delay
  test "$(cat "$delay_file")" = "$test_delay"
done
for test_delay in '' 129 -1 08 1.5 +1 '1 2' x 9999999999999; do
  echo 0 > "$delay_file"
  set_accel_delay
  test "$(cat "$delay_file")" = 24
done
test_delay=0
reload
test "$(cat "$delay_file")" = 0

# Verify patched qca-nss-ecm.defaults under both fw4 (cleanup only) and non-fw4 (legacy include).
defaults_src=package/qca/qca-nss-ecm/files/qca-nss-ecm.defaults
sh -n "$defaults_src"
mkdir -p "$tmp/sbin" "$tmp/bin"
cat > "$tmp/bin/uci" <<'EOF'
#!/bin/sh
cat >> "$UCI_LOG"
EOF
chmod +x "$tmp/bin/uci"

# Case 1: fw4 present -> only deletes stale firewall.qcanssecm and commits, no family/reload.
touch "$tmp/sbin/fw4"
sed "s|/sbin/fw4|$tmp/sbin/fw4|g" "$defaults_src" > "$tmp/ecm.defaults"
: > "$tmp/uci-fw4.log"
PATH="$tmp/bin:$PATH" UCI_LOG="$tmp/uci-fw4.log" sh "$tmp/ecm.defaults"
grep -Fq 'delete firewall.qcanssecm' "$tmp/uci-fw4.log"
grep -Fq 'commit firewall' "$tmp/uci-fw4.log"
if grep -Eq 'family=|reload=|set firewall\.qcanssecm' "$tmp/uci-fw4.log"; then
  echo "FAIL: qca-nss-ecm.defaults must not register legacy fw3 include under fw4" >&2
  exit 1
fi

# Case 2: fw4 absent -> retains legacy fw3 registration.
rm -f "$tmp/sbin/fw4"
: > "$tmp/uci-fw3.log"
PATH="$tmp/bin:$PATH" UCI_LOG="$tmp/uci-fw3.log" sh "$tmp/ecm.defaults"
grep -Fq 'set firewall.qcanssecm=include' "$tmp/uci-fw3.log"

# Verify qca-nss-drv.sysctl has no active obsolete sysctl keys.
drv_sysctl=package/qca/qca-nss-drv/files/qca-nss-drv.sysctl
test -f "$drv_sysctl"
if grep -Eq '^[[:space:]]*[^#[:space:]]' "$drv_sysctl"; then
  echo "FAIL: qca-nss-drv.sysctl still contains active entries" >&2
  exit 1
fi

echo 'Verified ECM migration, fw4 defaults guard, NSS sysctl cleanup, module selection, disable, conflict guard and re-enable'

# Verify the existing read-only status endpoint without calling host firewall tools.
helper=feeds/luci/applications/luci-app-firewall/root/usr/libexec/luci-firewall-status
sed -n '/^ecm_delay=null/,$p' "$helper" | sed "s|/sys/|$tmp/sys/|g" > "$tmp/status"
nat_mode=disabled tcp_cca=bbr hnat_available=false ppe_bind_rate_available=false
ecm_available=true
for value in 0 24 128 129 1.5 bogus; do
  echo "$value" > "$delay_file"
  case "$value" in 0|24|128) want="$value" ;; *) want=null ;; esac
  ( . "$tmp/status" ) | python3 -c 'import json,sys; assert json.load(sys.stdin)["ecm_delay"] == json.loads(sys.argv[1])' "$want"
done
rm "$delay_file"
( . "$tmp/status" ) | python3 -c 'import json,sys; assert json.load(sys.stdin)["ecm_delay"] is None'
echo 'Verified active ECM delay, invalid and unavailable runtime values'
