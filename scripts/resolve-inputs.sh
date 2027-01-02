#!/usr/bin/env bash
# Resolve upstream SHAs, enforce security fix guards, and compute input fingerprint.
set -euo pipefail

VARIANT=""
WORKFLOW_FILE=""
MARKER_FILE=""
EVENT_NAME="${GITHUB_EVENT_NAME:-workflow_dispatch}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --variant) VARIANT="$2"; shift 2 ;;
    --workflow) WORKFLOW_FILE="$2"; shift 2 ;;
    --marker-file) MARKER_FILE="$2"; shift 2 ;;
    --event-name) EVENT_NAME="$2"; shift 2 ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
done

case "$VARIANT" in
  wifi|nowifi) ;;
  *) echo "ERROR: --variant must be wifi or nowifi (got: '$VARIANT')" >&2; exit 1 ;;
esac
test -f "$WORKFLOW_FILE" || { echo "ERROR: workflow file not found: $WORKFLOW_FILE" >&2; exit 1; }

SOURCE_REPO="https://github.com/coolsnowwolf/lede.git"
SOURCE_BRANCH="master"

LATEST_SHA="$(git ls-remote "$SOURCE_REPO" "refs/heads/$SOURCE_BRANCH" | awk '{print $1}')"
if [[ ! "$LATEST_SHA" =~ ^[0-9a-f]{40}$ ]]; then
  echo "ERROR: cannot get latest Lean source commit." >&2
  exit 1
fi

# Track only the relevant package paths, not every packages-feed commit.
OPENCLASH_SHA="$(git ls-remote https://github.com/vernesong/OpenClash.git refs/heads/master | awk '{print $1}')"
TAILSCALE_SHA="$(gh api 'repos/openwrt/packages/commits?sha=master&path=net/tailscale&per_page=1' --jq '.[0].sha')"
OPENVPN_SHA="$(gh api 'repos/openwrt/packages/commits?sha=master&path=net/openvpn&per_page=1' --jq '.[0].sha')"
OPENVPN_LUCI_SHA="$(gh api 'repos/openwrt/luci/commits?sha=master&path=protocols/luci-proto-openvpn&per_page=1' --jq '.[0].sha')"
TAILSCALE_LUCI_SHA="$(gh api 'repos/openwrt/luci/commits?sha=openwrt-25.12&path=applications/luci-app-tailscale-community&per_page=1' --jq '.[0].sha')"

for sha in "$LATEST_SHA" "$OPENCLASH_SHA" "$TAILSCALE_SHA" "$OPENVPN_SHA" "$OPENVPN_LUCI_SHA" "$TAILSCALE_LUCI_SHA"; do
  [[ "$sha" =~ ^[0-9a-f]{40}$ ]] || { echo "ERROR: Invalid upstream SHA: $sha" >&2; exit 1; }
done

# Require the upstream 25.12 fix for GHSA-xwc5-mx58-rh35.
FIX_SHA="$(gh api repos/openwrt/luci/commits/756692b --jq .sha)"
[[ "$FIX_SHA" =~ ^[0-9a-f]{40}$ ]]
case "$(gh api "repos/openwrt/luci/compare/$FIX_SHA...$TAILSCALE_LUCI_SHA" --jq .status)" in
  ahead|identical) ;;
  *) echo "ERROR: Tailscale LuCI source does not include required security fix" >&2; exit 1 ;;
esac

# Require the upstream generateKey quoting fix.
OVPN_FIX=e4ff45ecbc6ad212951815c8c99b2749fbd7de6b
case "$(gh api "repos/openwrt/luci/compare/$OVPN_FIX...$OPENVPN_LUCI_SHA" --jq .status)" in
  ahead|identical) ;;
  *) echo "ERROR: Missing OpenVPN LuCI security fix" >&2; exit 1 ;;
esac

HAS_RAM97=false
RAM97_SHA=none
if [[ "$VARIANT" == "nowifi" && -f ram97/nowifi.dtsi && -f ram97/verify.sh ]]; then
  HAS_RAM97=true
  RAM97_SHA="$(git rev-parse HEAD:ram97)"
fi

OVPN_TREE="$(git rev-parse HEAD:openvpn)"
NSS_SHA="$(git rev-parse HEAD:nss)"
TS_TREE="$(git rev-parse HEAD:tailscale)"
POLICY_SHA="$(git rev-parse HEAD:policy)"
SCRIPTS_SHA="$(git rev-parse HEAD:scripts)"
CONFIGS_SHA="$(git rev-parse HEAD:configs)"
CACHE_SHA="$(git rev-parse HEAD:.github/actions/lede-cache)"
IPV6_SHA="$(git rev-parse HEAD:ipv6)"
WORKFLOW_SHA="$(sha256sum "$WORKFLOW_FILE" | awk '{print $1}')"

TMP_TS="$(mktemp)"
trap 'rm -f "$TMP_TS"' EXIT
bash tailscale/stable.sh > "$TMP_TS"
TS_STABLE="$(sed -n 's/^ts_stable=//p' "$TMP_TS")"
TS_HASH="$(sed -n 's/^ts_hash=//p' "$TMP_TS")"
TS_INPUTS="${TS_TREE}:$(sha256sum < "$TMP_TS")"

INPUTS_SHA="$(printf '%s\n' \
  "$IPV6_SHA" \
  "$VARIANT" "$HAS_RAM97" \
  "$LATEST_SHA" "$OPENCLASH_SHA" "$TAILSCALE_SHA" "$OPENVPN_SHA" \
  "$OPENVPN_LUCI_SHA" "$TAILSCALE_LUCI_SHA" \
  "$WORKFLOW_SHA" "$SCRIPTS_SHA" "$CONFIGS_SHA" \
  "$OVPN_TREE" "$NSS_SHA" "$POLICY_SHA" "$RAM97_SHA" "$CACHE_SHA" "$TS_INPUTS" \
  | sha256sum | awk '{print $1}')"

SHOULD_BUILD=true
if [[ -n "$MARKER_FILE" ]]; then
  LAST_BUILT="$(cat "$MARKER_FILE" 2>/dev/null || true)"
  if [[ "$EVENT_NAME" != "workflow_dispatch" && "$INPUTS_SHA" == "$LAST_BUILT" ]]; then
    SHOULD_BUILD=false
  fi
fi

echo "Variant=$VARIANT RAM97=$HAS_RAM97 ShouldBuild=$SHOULD_BUILD"
echo "Lean=$LATEST_SHA OpenClash=$OPENCLASH_SHA Tailscale=$TS_STABLE($TAILSCALE_SHA) OpenVPN=$OPENVPN_SHA OpenVPNLuCI=$OPENVPN_LUCI_SHA TailscaleLuCI=$TAILSCALE_LUCI_SHA"

emit_outputs() {
  echo "should_build=$SHOULD_BUILD"
  echo "has_ram97=$HAS_RAM97"
  echo "source_sha=$LATEST_SHA"
  echo "source_short=${LATEST_SHA:0:12}"
  echo "openclash_sha=$OPENCLASH_SHA"
  echo "ts_stable=$TS_STABLE"
  echo "ts_hash=$TS_HASH"
  echo "tailscale_sha=$TAILSCALE_SHA"
  echo "tailscale_luci_sha=$TAILSCALE_LUCI_SHA"
  echo "openvpn_sha=$OPENVPN_SHA"
  echo "openvpn_luci_sha=$OPENVPN_LUCI_SHA"
  echo "inputs_sha=$INPUTS_SHA"
  echo "nss_sha=$NSS_SHA"
  echo "policy_sha=$POLICY_SHA"
  echo "ovpn_local_sha=$OVPN_TREE"
  echo "ts_local_sha=$TS_TREE"
  echo "ram97_sha=$RAM97_SHA"
  echo "scripts_sha=$SCRIPTS_SHA"
  echo "configs_sha=$CONFIGS_SHA"
  echo "ipv6_sha=$IPV6_SHA"
}

if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  emit_outputs >> "$GITHUB_OUTPUT"
else
  emit_outputs
fi
