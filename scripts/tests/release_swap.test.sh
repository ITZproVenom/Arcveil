#!/usr/bin/env bash
set -euo pipefail
source "$1"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
export GITHUB_REPOSITORY=owner/repo GITHUB_SHA=abcdef GITHUB_RUN_ID=1 GITHUB_RUN_ATTEMPT=1
printf ipa > Arcveil-unsigned.ipa
printf notes > notes.md
export calls="$tmp/calls" mode=upload_fail
gh() {
  printf '%s\n' "$*" >> "$calls"
  case "$1 $2" in
    "release view") return 0 ;;
    "release upload") if [ "$mode" = upload_fail ]; then return 1; fi ;;
    "release edit") return 0 ;;
    "api repos/owner/repo/releases/tags/latest-ios-beta") echo 100 ;;
    "api repos/owner/repo/releases/100/assets")
      case "$*" in *candidate*) echo 200 ;; *) echo 150 ;; esac ;;
    "api --method")
      if [ "$3" = PATCH ] && [[ "$4" == */200 ]] && [ "$mode" = rename_fail ]; then return 1; fi ;;
    *) return 1 ;;
  esac
}
if replace_asset latest-ios-beta Arcveil-unsigned.ipa Beta notes.md; then
  echo 'upload failure was ignored' >&2; exit 1
fi
if grep -q -- 'PATCH\|DELETE' "$calls"; then
  echo 'old asset touched despite upload failure' >&2; exit 1
fi
: > "$calls"
mode=rename_fail
if replace_asset latest-ios-beta Arcveil-unsigned.ipa Beta notes.md; then
  echo 'rename failure was ignored' >&2; exit 1
fi
grep -q 'releases/assets/150 -f name=Arcveil-unsigned.ipa' "$calls"
if grep -q -- 'DELETE' "$calls"; then echo 'old asset deleted after failure' >&2; exit 1; fi
: > "$calls"
mode=success
replace_asset latest-ios-beta Arcveil-unsigned.ipa Beta notes.md
grep -q 'DELETE repos/owner/repo/releases/assets/150' "$calls"
echo 'release swap failure and success checks passed'
