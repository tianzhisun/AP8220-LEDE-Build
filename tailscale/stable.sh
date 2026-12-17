#!/usr/bin/env bash
set -euo pipefail
base=https://pkgs.tailscale.com/stable
get() { curl --proto '=https' -fsSL --retry 3 --max-time 45 "$1"; }
file=$(get "$base/?mode=json&os=linux" | jq -er '.Tarballs.arm64')
[[ $file =~ ^tailscale_([0-9]+\.[0-9]*[02468]\.[0-9]+)_arm64\.tgz$ ]]
version=${BASH_REMATCH[1]}
hash=$(get "$base/$file.sha256")
[[ $hash =~ ^[0-9a-f]{64}$ ]]
echo "ts_stable=$version"
echo "ts_hash=$hash"
