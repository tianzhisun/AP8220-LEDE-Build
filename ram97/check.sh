#!/bin/bash
set -eo pipefail
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
auto=package/lean/automount/files/15-automount
ecm=package/qca/qca-nss-ecm/files/qca-nss-ecm.init
sh -n "$auto"
sh -n "$ecm"
if grep -q 'zzz-move-automount' package/lean/automount/Makefile; then exit 1; fi
if grep -Eq 'sysctl -w net.bridge|NAT loopback|/etc/sysctl.d/' "$ecm"; then exit 1; fi
# Only simulate device events. Never mount or unmount runner devices.
(
    block() { echo scan >> "$tmp/events"; echo '/dev/sda1: TYPE="ext4"'; }
    mkdir() { exit 1; }
    chmod() { exit 1; }
    mount() { exit 1; }
    umount() { exit 1; }
    ACTION=add
    for dev in loop0 mtdblock0 ubiblock0_1 sda; do
        DEVPATH=/devices/block/$dev
        . "$auto"
    done
    test ! -f "$tmp/events"
    DEVPATH=/devices/block/sda/sda1
    grep() { if [[ "$*" == *"/proc/mounts"* ]]; then return 1; fi; command grep "$@"; }
    . "$auto"
    test "$(wc -l < "$tmp/events")" = 1
)
(
    . "$ecm"
    sysctl() { test "$1" = -n; echo "$setting"; }
    logger() { echo "$*" >> "$tmp/warnings"; }
    setting=0
    check_bridge_policy
    test ! -f "$tmp/warnings"
    setting=1
    check_bridge_policy
    test "$(wc -l < "$tmp/warnings")" = 3
)
echo 'RAM97 hotplug filtering and bridge diagnostics passed'
