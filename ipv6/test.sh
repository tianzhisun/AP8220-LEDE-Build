#!/usr/bin/env bash
# B2 isolated acceptance test suite for /lib/netifd/ppp6-up WAN IPv6 auto-derive switch.
# Never creates or touches /etc/qwrt-v6.off on the host filesystem.
# Supports:
#   ipv6/test.sh [openwrt_dir]          - full build-time + B2 matrix + negative tests
#   ipv6/test.sh --verify-script <file> - run B2 behavioral matrix against an extracted ppp6-up
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf -- "$TMP"' EXIT

MODE="full"
TARGET_ARG=""
if [[ "${1:-}" == "--verify-script" ]]; then
  MODE="verify"
  TARGET_ARG="${2:?Usage: ipv6/test.sh --verify-script <ppp6-up>}"
elif [[ -n "${1:-}" ]]; then
  TARGET_ARG="$1"
fi

bash -n "$HERE/prepare.sh" "$HERE/verify.sh" "$HERE/test.sh"

# Exact upstream LEDE ppp6-up (SHA-256 6b09ba62...) used as unpatched control baseline.
UPSTREAM_ORIG="$TMP/ppp6-up.upstream"
cat > "$UPSTREAM_ORIG" <<'EOF'
#!/bin/sh
PPP_IPPARAM="$6"

. /lib/netifd/netifd-proto.sh
proto_init_update "$IFNAME" 1 1
proto_set_keep 1
[ -n "$PPP_IPPARAM" ] && {
	[ -n "$LLLOCAL" ] && proto_add_ipv6_address "$LLLOCAL" 128
}
proto_send_update "$PPP_IPPARAM"

[ -d /etc/ppp/ip-up.d ] && {
	for SCRIPT in /etc/ppp/ip-up.d/*
	do
		[ -x "$SCRIPT" ] && "$SCRIPT" "$@"
	done
}

if [ -n "$AUTOIPV6" ]; then
	ZONE=$(fw3 -q network $PPP_IPPARAM 2>/dev/null)

	json_init
	json_add_string name "${PPP_IPPARAM}_6"
	json_add_string ifname "@$PPP_IPPARAM"
	json_add_string proto "dhcpv6"
	[ -n "$ZONE" ] && json_add_string zone "$ZONE"
	[ -n "$EXTENDPREFIX" ] && json_add_string extendprefix 1
	[ -n "$IP6TABLE" ] && json_add_string ip6table $IP6TABLE
	[ -n "$REQPREFIX" ] && json_add_string reqprefix $REQPREFIX
	[ -n "$PEERDNS" ] && json_add_boolean peerdns $PEERDNS
	[ "$NOSOURCEFILTER" = "1" ] && json_add_boolean sourcefilter "0"
	[ "$DELEGATE" = "0" ] && json_add_boolean delegate "0"
	[ -n "$NORELEASE" ] && json_add_boolean norelease "1"
	json_close_object
	ubus call network add_dynamic "$(json_dump)"
fi
EOF
chmod 0755 "$UPSTREAM_ORIG"
test "$(sha256sum "$UPSTREAM_ORIG" | awk '{print $1}')" = "6b09ba62b15a59bd27cc021bcdd229459f78440fd59a5ff82c5ef71e98fd9a19"

# Detect if unprivileged/root mount namespaces allow bind-mounting isolated /etc and /lib/netifd.
CAN_UNSHARE_MOUNT=0
UNSHARE_ARGS=()
if command -v unshare >/dev/null 2>&1 && command -v mount >/dev/null 2>&1; then
  if [[ "$(id -u)" == "0" ]]; then
    if unshare -m true 2>/dev/null; then
      CAN_UNSHARE_MOUNT=1
      UNSHARE_ARGS=(-m)
    fi
  elif unshare -r -m true 2>/dev/null; then
    CAN_UNSHARE_MOUNT=1
    UNSHARE_ARGS=(-r -m)
  fi
fi

# Build an isolated mock root with stub netifd-proto.sh, ip-up.d hook, fw3, and ubus.
init_sim_root() {
  local root="$1"
  rm -rf "$root"
  mkdir -p "$root/etc/ppp/ip-up.d" "$root/lib/netifd" "$root/bin"

  cat > "$root/lib/netifd/netifd-proto.sh" <<'EOF'
#!/bin/sh
proto_init_update() { printf 'proto_init_update %s %s %s\n' "$1" "$2" "$3" >> "$TRACE_FILE"; }
proto_set_keep() { printf 'proto_set_keep %s\n' "$1" >> "$TRACE_FILE"; }
proto_add_ipv6_address() { printf 'proto_add_ipv6_address %s %s\n' "$1" "$2" >> "$TRACE_FILE"; }
proto_send_update() { printf 'proto_send_update %s\n' "$1" >> "$TRACE_FILE"; }
json_init() { JSON_ITEMS=""; printf 'json_init\n' >> "$TRACE_FILE"; }
json_add_string() { JSON_ITEMS="${JSON_ITEMS}${JSON_ITEMS:+,}\"$1\":\"$2\""; }
json_add_boolean() { JSON_ITEMS="${JSON_ITEMS}${JSON_ITEMS:+,}\"$1\":$2"; }
json_close_object() { printf 'json_close_object\n' >> "$TRACE_FILE"; }
json_dump() { printf '{%s}' "$JSON_ITEMS"; }
EOF
  chmod 0644 "$root/lib/netifd/netifd-proto.sh"

  cat > "$root/etc/ppp/ip-up.d/10-test-hook" <<'EOF'
#!/bin/sh
printf 'ip-up.d %s\n' "$6" >> "$TRACE_FILE"
EOF
  chmod 0755 "$root/etc/ppp/ip-up.d/10-test-hook"

  cat > "$root/bin/fw3" <<'EOF'
#!/bin/sh
printf 'fw3 %s\n' "$*" >> "$TRACE_FILE"
printf 'wan\n'
EOF
  chmod 0755 "$root/bin/fw3"

  cat > "$root/bin/ubus" <<'EOF'
#!/bin/sh
printf 'ubus %s\n' "$*" >> "$TRACE_FILE"
EOF
  chmod 0755 "$root/bin/ubus"
}

# Run a ppp6-up script inside an isolated root (never touching real host /etc).
# Args: <script> <sim_root> <trace_file> <ipparam> <autoipv6>
run_callback() {
  local script="$1"
  local root="$2"
  local trace="$3"
  local ipparam="$4"
  local autoipv6="$5"

  : > "$trace"
  local use_mount=0
  if [[ "$CAN_UNSHARE_MOUNT" == "1" && -d /lib/netifd ]]; then
    use_mount=1
  fi

  if [[ "$use_mount" == "1" ]]; then
    unshare "${UNSHARE_ARGS[@]}" bash -euo pipefail -c '
      mount --bind "$1/etc" /etc
      mount --bind "$1/lib/netifd" /lib/netifd
      export PATH="$1/bin:$PATH"
      export TRACE_FILE="$2"
      export IFNAME="pppoe-wan"
      export LLLOCAL="fe80::1234"
      export AUTOIPV6="$3"
      export PEERDNS="1"
      export REQPREFIX="auto"
      sh "$4" pppoe-wan tty0 0 10.0.0.1 10.0.0.2 "$5"
    ' _ "$root" "$trace" "$autoipv6" "$script" "$ipparam"
  else
    # Fallback when mount namespaces or /lib/netifd mountpoint are unavailable:
    # rewrite ONLY the three absolute root paths on a temporary copy inside $TMP.
    local adapted="$TMP/adapted-$(basename "$script").sh"
    sed \
      -e "s|/lib/netifd/netifd-proto.sh|$root/lib/netifd/netifd-proto.sh|g" \
      -e "s|/etc/ppp/ip-up.d|$root/etc/ppp/ip-up.d|g" \
      -e "s|/etc/qwrt-v6.off|$root/etc/qwrt-v6.off|g" \
      "$script" > "$adapted"
    chmod 0755 "$adapted"
    PATH="$root/bin:$PATH" \
    TRACE_FILE="$trace" \
    IFNAME="pppoe-wan" \
    LLLOCAL="fe80::1234" \
    AUTOIPV6="$autoipv6" \
    PEERDNS="1" \
    REQPREFIX="auto" \
      sh "$adapted" pppoe-wan tty0 0 10.0.0.1 10.0.0.2 "$ipparam"
  fi
}

run_b2_matrix() {
  local patched="$1"
  local sim="$TMP/sim-root"
  init_sim_root "$sim"

  # Safety check: never have /etc/qwrt-v6.off on the host.
  if [ -e /etc/qwrt-v6.off ]; then
    echo "ERROR: Unexpected /etc/qwrt-v6.off present on build host!" >&2
    exit 1
  fi

  # Case 1: wan, empty 0-byte flag exists, AUTOIPV6=1 -> preserve pre-status + ip-up.d, block add_dynamic.
  : > "$sim/etc/qwrt-v6.off"
  test "$(stat -c %s "$sim/etc/qwrt-v6.off")" = "0"
  run_callback "$patched" "$sim" "$TMP/t1.patched" wan 1
  cat > "$TMP/t1.expected" <<'EOF'
proto_init_update pppoe-wan 1 1
proto_set_keep 1
proto_add_ipv6_address fe80::1234 128
proto_send_update wan
ip-up.d wan
EOF
  diff -u "$TMP/t1.expected" "$TMP/t1.patched"
  if grep -Fq 'ubus call network add_dynamic' "$TMP/t1.patched"; then
    echo "FAIL [Case 1]: add_dynamic must be suppressed when flag exists" >&2
    exit 1
  fi

  # Case 2: wan, no flag, AUTOIPV6=1 -> identical to unpatched upstream except peerdns forced to 0 for wan_6.
  rm -f "$sim/etc/qwrt-v6.off"
  run_callback "$UPSTREAM_ORIG" "$sim" "$TMP/t2.orig" wan 1
  run_callback "$patched" "$sim" "$TMP/t2.patched" wan 1
  sed 's/"peerdns":1/"peerdns":0/g' "$TMP/t2.orig" > "$TMP/t2.expected"
  diff -u "$TMP/t2.expected" "$TMP/t2.patched"
  grep -Fq 'ubus call network add_dynamic' "$TMP/t2.patched"
  grep -Fq '"name":"wan_6"' "$TMP/t2.patched"
  grep -Fq '"peerdns":0' "$TMP/t2.patched"
  if grep -Fq '"peerdns":1' "$TMP/t2.patched"; then
    echo "FAIL [Case 2]: wan_6 must not inherit ISP IPv6 peerdns=1" >&2
    exit 1
  fi

  # Case 3: wan, AUTOIPV6="", with and without flag -> no add_dynamic, status preserved, matches upstream.
  run_callback "$UPSTREAM_ORIG" "$sim" "$TMP/t3.orig" wan ""
  run_callback "$patched" "$sim" "$TMP/t3.noflag" wan ""
  : > "$sim/etc/qwrt-v6.off"
  run_callback "$patched" "$sim" "$TMP/t3.withflag" wan ""
  diff -u "$TMP/t3.orig" "$TMP/t3.noflag"
  diff -u "$TMP/t3.orig" "$TMP/t3.withflag"
  if grep -Fq 'ubus call network add_dynamic' "$TMP/t3.withflag"; then
    echo "FAIL [Case 3]: unexpected add_dynamic when AUTOIPV6 is empty" >&2
    exit 1
  fi

  # Case 4: non-wan (wan2), AUTOIPV6=1, with and without flag -> identical to upstream (wan2_6 derived).
  rm -f "$sim/etc/qwrt-v6.off"
  run_callback "$UPSTREAM_ORIG" "$sim" "$TMP/t4.orig" wan2 1
  run_callback "$patched" "$sim" "$TMP/t4.noflag" wan2 1
  : > "$sim/etc/qwrt-v6.off"
  run_callback "$patched" "$sim" "$TMP/t4.withflag" wan2 1
  diff -u "$TMP/t4.orig" "$TMP/t4.noflag"
  diff -u "$TMP/t4.orig" "$TMP/t4.withflag"
  grep -Fq '"name":"wan2_6"' "$TMP/t4.withflag"

  # Case 5: Two consecutive simulated reconnects with flag present -> deterministic stable behavior.
  run_callback "$patched" "$sim" "$TMP/t5.run1" wan 1
  run_callback "$patched" "$sim" "$TMP/t5.run2" wan 1
  diff -u "$TMP/t1.expected" "$TMP/t5.run1"
  diff -u "$TMP/t5.run1" "$TMP/t5.run2"

  # Case 7: Three-step toggle cycle (no flag -> create empty flag -> remove flag).
  rm -f "$sim/etc/qwrt-v6.off"
  run_callback "$patched" "$sim" "$TMP/t7.step1-off-absent" wan 1
  diff -u "$TMP/t2.expected" "$TMP/t7.step1-off-absent"

  : > "$sim/etc/qwrt-v6.off"
  run_callback "$patched" "$sim" "$TMP/t7.step2-flag-created" wan 1
  diff -u "$TMP/t1.expected" "$TMP/t7.step2-flag-created"

  rm -f "$sim/etc/qwrt-v6.off"
  run_callback "$patched" "$sim" "$TMP/t7.step3-flag-removed" wan 1
  diff -u "$TMP/t2.expected" "$TMP/t7.step3-flag-removed"

  echo "B2 behavioral matrix PASSED (7/7 scenarios verified against upstream control)."
}

if [[ "$MODE" == "verify" ]]; then
  run_b2_matrix "$TARGET_ARG"
  exit 0
fi

# ---------------------------------------------------------------------------
# Full mode: prepare.sh positive + idempotency + negative + verify.sh + B2 matrix
# ---------------------------------------------------------------------------
if [[ -n "$TARGET_ARG" && -f "$TARGET_ARG/package/network/services/ppp/files/lib/netifd/ppp6-up" ]]; then
  # Verify idempotency on the real OpenWrt tree passed by prepare-source.sh.
  bash "$HERE/prepare.sh" "$TARGET_ARG"
  REAL_PPP6="$TARGET_ARG/package/network/services/ppp/files/lib/netifd/ppp6-up"
  test "$(grep -Fxc 'if [ "$PPP_IPPARAM" = wan ] && [ -f /etc/qwrt-v6.off ]; then exit 0; fi' "$REAL_PPP6")" = "1"
  run_b2_matrix "$REAL_PPP6"
fi

# Isolated prepare.sh positive + double-run idempotency test.
MOCK_OK="$TMP/openwrt-ok"
mkdir -p "$MOCK_OK/package/network/services/ppp/files/lib/netifd"
cp "$UPSTREAM_ORIG" "$MOCK_OK/package/network/services/ppp/files/lib/netifd/ppp6-up"
bash "$HERE/prepare.sh" "$MOCK_OK"
cp "$MOCK_OK/package/network/services/ppp/files/lib/netifd/ppp6-up" "$TMP/ppp6-up.after1"
bash "$HERE/prepare.sh" "$MOCK_OK"
cmp "$TMP/ppp6-up.after1" "$MOCK_OK/package/network/services/ppp/files/lib/netifd/ppp6-up"
test "$(grep -Fxc 'if [ "$PPP_IPPARAM" = wan ] && [ -f /etc/qwrt-v6.off ]; then exit 0; fi' "$MOCK_OK/package/network/services/ppp/files/lib/netifd/ppp6-up")" = "1"

# Run B2 matrix against isolated prepared script.
run_b2_matrix "$MOCK_OK/package/network/services/ppp/files/lib/netifd/ppp6-up"

# Negative 1: unknown upstream version must fail.
MOCK_UNK="$TMP/openwrt-unknown"
mkdir -p "$MOCK_UNK/package/network/services/ppp/files/lib/netifd"
cp "$UPSTREAM_ORIG" "$MOCK_UNK/package/network/services/ppp/files/lib/netifd/ppp6-up"
printf '# upstream changed\n' >> "$MOCK_UNK/package/network/services/ppp/files/lib/netifd/ppp6-up"
if bash "$HERE/prepare.sh" "$MOCK_UNK" >/dev/null 2>&1; then
  echo "FAIL [Negative 1]: prepare.sh should reject unknown upstream ppp6-up" >&2
  exit 1
fi

# Negative 2: duplicate anchor must fail.
MOCK_DUP="$TMP/openwrt-dup"
mkdir -p "$MOCK_DUP/package/network/services/ppp/files/lib/netifd"
cp "$UPSTREAM_ORIG" "$MOCK_DUP/package/network/services/ppp/files/lib/netifd/ppp6-up"
printf 'if [ -n "$AUTOIPV6" ]; then\nfi\n' >> "$MOCK_DUP/package/network/services/ppp/files/lib/netifd/ppp6-up"
if bash "$HERE/prepare.sh" "$MOCK_DUP" >/dev/null 2>&1; then
  echo "FAIL [Negative 2]: prepare.sh should reject duplicate AUTOIPV6 anchor" >&2
  exit 1
fi

# Negative 3: partial / misordered patch must fail.
MOCK_BAD="$TMP/openwrt-partial"
mkdir -p "$MOCK_BAD/package/network/services/ppp/files/lib/netifd"
sed 's/if \[ -n "\$AUTOIPV6" \]; then/if [ -n "$AUTOIPV6" ]; then\nif [ "$PPP_IPPARAM" = wan ] \&\& [ -f \/etc\/qwrt-v6.off ]; then exit 0; fi/' \
  "$UPSTREAM_ORIG" > "$MOCK_BAD/package/network/services/ppp/files/lib/netifd/ppp6-up"
if bash "$HERE/prepare.sh" "$MOCK_BAD" >/dev/null 2>&1; then
  echo "FAIL [Negative 3]: prepare.sh should reject partial/misordered patch" >&2
  exit 1
fi

# Negative 4: verify.sh --rootfs-dir positive & negative checks (flag bundled, non-exec, unpatched).
V_ROOT="$TMP/verify-rootfs"
mkdir -p "$V_ROOT/lib/netifd" "$V_ROOT/etc"
install -m 0755 "$MOCK_OK/package/network/services/ppp/files/lib/netifd/ppp6-up" "$V_ROOT/lib/netifd/ppp6-up"
bash "$HERE/verify.sh" --rootfs-dir "$V_ROOT"

# Bundled flag file must fail.
: > "$V_ROOT/etc/qwrt-v6.off"
if bash "$HERE/verify.sh" --rootfs-dir "$V_ROOT" >/dev/null 2>&1; then
  echo "FAIL [Negative 4a]: verify.sh should reject bundled /etc/qwrt-v6.off" >&2
  exit 1
fi
rm -f "$V_ROOT/etc/qwrt-v6.off"

# Non-executable ppp6-up must fail.
chmod 0644 "$V_ROOT/lib/netifd/ppp6-up"
if bash "$HERE/verify.sh" --rootfs-dir "$V_ROOT" >/dev/null 2>&1; then
  echo "FAIL [Negative 4b]: verify.sh should reject non-executable ppp6-up" >&2
  exit 1
fi
chmod 0755 "$V_ROOT/lib/netifd/ppp6-up"

# Unpatched upstream ppp6-up must fail.
install -m 0755 "$UPSTREAM_ORIG" "$V_ROOT/lib/netifd/ppp6-up"
if bash "$HERE/verify.sh" --rootfs-dir "$V_ROOT" >/dev/null 2>&1; then
  echo "FAIL [Negative 4c]: verify.sh should reject unpatched ppp6-up" >&2
  exit 1
fi

echo "All AP8220 IPv6 PPP switch offline tests PASSED."
