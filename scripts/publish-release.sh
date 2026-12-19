#!/usr/bin/env bash
# Atomically create a GitHub Release as draft, upload assets with --clobber retries
# (preventing HTTP 422 ReleaseAsset.name already exists on transient retry), then publish.
set -euo pipefail

TAG=""
TITLE=""
NOTES_FILE=""
TARGET=""
ASSETS_DIR=""
PRERELEASE=false
LATEST="false"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --tag) TAG="$2"; shift 2 ;;
    --title) TITLE="$2"; shift 2 ;;
    --notes-file) NOTES_FILE="$2"; shift 2 ;;
    --target) TARGET="$2"; shift 2 ;;
    --assets-dir) ASSETS_DIR="$2"; shift 2 ;;
    --prerelease) PRERELEASE=true; shift ;;
    --latest) LATEST="$2"; shift 2 ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
done

: "${TAG:?--tag is required}"
: "${TITLE:?--title is required}"
: "${NOTES_FILE:?--notes-file is required}"
: "${TARGET:?--target is required}"
: "${ASSETS_DIR:?--assets-dir is required}"
test -f "$NOTES_FILE"
test -d "$ASSETS_DIR"

# 1. Create draft release if it does not exist yet.
if ! gh release view "$TAG" >/dev/null 2>&1; then
  create_args=(
    "$TAG"
    --draft
    --title "$TITLE"
    --notes-file "$NOTES_FILE"
    --target "$TARGET"
  )
  if [[ "$PRERELEASE" == "true" ]]; then
    create_args+=(--prerelease)
  fi
  gh release create "${create_args[@]}"
fi

# 2. Upload each asset with --clobber and bounded retries.
shopt -s nullglob
files=("$ASSETS_DIR"/*)
shopt -u nullglob
if [[ ${#files[@]} -eq 0 ]]; then
  echo "ERROR: No assets found in $ASSETS_DIR" >&2
  exit 1
fi

for f in "${files[@]}"; do
  [[ -f "$f" ]] || continue
  uploaded=false
  for attempt in 1 2 3; do
    if gh release upload "$TAG" "$f" --clobber; then
      uploaded=true
      break
    fi
    echo "Upload failed for $(basename "$f") (attempt $attempt/3); retrying in $((attempt * 10))s..." >&2
    sleep $((attempt * 10))
  done
  if [[ "$uploaded" != "true" ]]; then
    echo "ERROR: Failed to upload $(basename "$f") after 3 attempts" >&2
    exit 1
  fi
done

# 3. Publish the draft release atomically.
edit_args=(
  "$TAG"
  --draft=false
  --title "$TITLE"
  --notes-file "$NOTES_FILE"
)
if [[ "$PRERELEASE" == "true" ]]; then
  edit_args+=(--prerelease)
elif [[ "$LATEST" == "true" ]]; then
  edit_args+=(--latest)
else
  edit_args+=(--latest=false)
fi
gh release edit "${edit_args[@]}"
