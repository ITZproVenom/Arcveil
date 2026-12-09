replace_asset() {
  local tag="$1" file="$2" title="$3" notes="$4"
  if ! gh release view "$tag" >/dev/null 2>&1; then
    gh release create "$tag" "$file" --target "$GITHUB_SHA" --title "$title" --notes-file "$notes" --prerelease
    return
  fi
  local staged="Arcveil-candidate-$GITHUB_RUN_ID-$GITHUB_RUN_ATTEMPT.ipa"
  local previous="Arcveil-previous-$GITHUB_RUN_ID-$GITHUB_RUN_ATTEMPT.ipa"
  local release_id old_id new_id
  release_id=$(gh api "repos/$GITHUB_REPOSITORY/releases/tags/$tag" --jq .id) || return 1
  old_id=$(gh api "repos/$GITHUB_REPOSITORY/releases/$release_id/assets" --jq '.[] | select(.name == "Arcveil-unsigned.ipa") | .id' | head -n1) || return 1
  mkdir -p publish-staging || return 1
  cp "$file" "publish-staging/$staged" || return 1
  gh release upload "$tag" "publish-staging/$staged" || return 1
  new_id=$(gh api "repos/$GITHUB_REPOSITORY/releases/$release_id/assets" --jq ".[] | select(.name == \"$staged\") | .id" | head -n1) || return 1
  test -n "$new_id" && test "$new_id" != "$old_id" || return 1
  if [ -n "$old_id" ]; then
    gh api --method PATCH "repos/$GITHUB_REPOSITORY/releases/assets/$old_id" -f name="$previous" >/dev/null || return 1
  fi
  if ! gh api --method PATCH "repos/$GITHUB_REPOSITORY/releases/assets/$new_id" -f name=Arcveil-unsigned.ipa >/dev/null; then
    if [ -n "$old_id" ]; then
      gh api --method PATCH "repos/$GITHUB_REPOSITORY/releases/assets/$old_id" -f name=Arcveil-unsigned.ipa >/dev/null || true
    fi
    return 1
  fi
  gh release edit "$tag" --title "$title" --notes-file "$notes" --prerelease || return 1
  if [ -n "$old_id" ]; then
    gh api --method DELETE "repos/$GITHUB_REPOSITORY/releases/assets/$old_id" || echo "Previous asset retained"
  fi
}
