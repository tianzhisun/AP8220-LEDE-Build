#!/bin/bash
# Test the patched init and migration with simulated UCI and module operations.
set -eo pipefail
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
sed "s|/sys/|$tmp/sys/|g; s|/etc/sysctl.d/|$tmp/|g" \
  package/qca/qca-nss-ecm/files/qca-nss-ecm.init > "$tmp/init"
. "$tmp/init"
config_load() { :; }
config_get() { printf -v "$1" '%s' "${engine:-$4}"; }
uci_get() { echo 0; }
logger() { :; }
sleep() { :; }
sysctl() { return 1; }
uci() {
  case "$2:$3" in
    get:ecm.global.acceleration_engine) echo "$engine" ;;
    get:firewall.*.flow_offloading) echo "$flow" ;;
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
  : > "$tmp/changes"
  ( . files/etc/uci-defaults/zzzz-ap8220-nss )
  if [ "$engine" = disabled ]; then
    test ! -s "$tmp/changes"
  else
    grep -Fxq 'firewall.@defaults[0].flow_offloading=0' "$tmp/changes"
    grep -Fxq 'firewall.@defaults[0].flow_offloading_hw=0' "$tmp/changes"
  fi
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
echo 'Verified ECM migration, module selection, disable, conflict guard and re-enable'
