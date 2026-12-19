#!/usr/bin/env bash
# Apply AP8220 default APK repository policy and CoreMark keep-config cleanup
# into package/base-files with strict anchor checks and idempotent re-runs.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OPENWRT_DIR="${1:-$PWD}"

MAKEFILE="$OPENWRT_DIR/package/base-files/Makefile"
test -f "$MAKEFILE" || { echo "ERROR: base-files Makefile not found: $MAKEFILE" >&2; exit 1; }

# 1. Patch package/base-files/Makefile to ship the managed comment-only distfeeds.list
#    instead of appending FeedSourcesAppendAPK / VERSION_SED_SCRIPT.
MAKEFILE="$MAKEFILE" python3 - <<'PY'
from pathlib import Path
import os

path = Path(os.environ["MAKEFILE"])
text = path.read_text()

old_block = (
    "\tmkdir -p $(1)/etc/apk/repositories.d\n"
    "\t$(call FeedSourcesAppendAPK,$(1)/etc/apk/repositories.d/distfeeds.list)\n"
    "\t$(VERSION_SED_SCRIPT) $(1)/etc/apk/repositories.d/distfeeds.list\n"
)
new_block = (
    "\tmkdir -p $(1)/etc/apk/repositories.d\n"
    "\t# AP8220-managed distfeeds.list\n"
    "\t$(INSTALL_DATA) ./files/etc/apk/repositories.d/distfeeds.list $(1)/etc/apk/repositories.d/distfeeds.list\n"
)

old_count = text.count(old_block)
new_count = text.count(new_block)
partial_marker = "# AP8220-managed distfeeds.list"

if old_count == 1 and new_count == 0 and partial_marker not in text:
    path.write_text(text.replace(old_block, new_block, 1))
    print(f"Patched {path} to install managed comment-only distfeeds.list.")
elif new_count == 1 and old_count == 0 and text.count(partial_marker) == 1:
    print(f"{path} already patched (idempotent).")
else:
    raise SystemExit(
        f"ERROR: Unexpected base-files Makefile APK distfeeds state in {path}: "
        f"old_count={old_count}, new_count={new_count}, marker_count={text.count(partial_marker)}"
    )
PY

# 2. Install managed comment-only distfeeds.list and safe keep-config uci-defaults scripts.
install -d "$OPENWRT_DIR/package/base-files/files/etc/apk/repositories.d"
install -d "$OPENWRT_DIR/package/base-files/files/etc/uci-defaults"

install -m 0644 "$HERE/distfeeds.list" \
  "$OPENWRT_DIR/package/base-files/files/etc/apk/repositories.d/distfeeds.list"
install -m 0755 "$HERE/99-ap8220-apk-feeds" \
  "$OPENWRT_DIR/package/base-files/files/etc/uci-defaults/99-ap8220-apk-feeds"
install -m 0755 "$HERE/99-ap8220-coremark-cleanup" \
  "$OPENWRT_DIR/package/base-files/files/etc/uci-defaults/99-ap8220-coremark-cleanup"

# 3. Syntax-check installed scripts and ensure zero active repo URLs in managed distfeeds.list.
sh -n "$OPENWRT_DIR/package/base-files/files/etc/uci-defaults/99-ap8220-apk-feeds"
sh -n "$OPENWRT_DIR/package/base-files/files/etc/uci-defaults/99-ap8220-coremark-cleanup"
if grep -Eq '^[[:space:]]*[^#[:space:]]' "$OPENWRT_DIR/package/base-files/files/etc/apk/repositories.d/distfeeds.list"; then
  echo "ERROR: Managed distfeeds.list must not contain active repository lines" >&2
  exit 1
fi

echo "Prepared AP8220 APK repository policy and CoreMark cleanup scripts."
