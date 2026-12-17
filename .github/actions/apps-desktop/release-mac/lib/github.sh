#!/usr/bin/env bash
# Read the draft by ID because GitHub may not have created its tag yet.
api() { local endpoint=$1; shift; gh api "repos/$repo/$endpoint" "$@"; }

ref_sha() {
  api "git/matching-refs/$1" |
    jq -er --arg ref "refs/$1" 'map(select(.ref == $ref)) | .[0].object.sha // ""'
}

identity() {
  jq -cS '{id,tag_name,target_commitish,draft,prerelease,
           assets: ([.assets[] | {id,name,size,state,digest}] | sort_by(.id))}' "$1"
}

verify_release() {
  local selected="$work/release.json" id name
  api 'releases?per_page=100' --paginate --slurp |
    jq -e --arg tag "$tag" '[.[][] | select(.tag_name == $tag)] |
      if length == 1 then .[0] else error("Expected exactly one release for " + $tag) end' > "$selected"
  jq -e --argjson expected "$prerelease" '.prerelease == $expected' "$selected" >/dev/null ||
    fail "Release type mismatch: expected prerelease=$prerelease"
  jq -e '(.draft | type == "boolean") and
    (.id | type == "number") and (.assets | length > 0) and
    all(.assets[]; .state == "uploaded" and (.id | type == "number") and
        (.name | test("^[a-zA-Z0-9][a-zA-Z0-9._-]*\\z")))' "$selected" >/dev/null ||
      fail "Expected a release with complete, safely named assets"
  release_path="releases/$(jq -r .id "$selected")"
  draft=$(jq -r .draft "$selected")
  commit=$(jq -er .target_commitish "$selected")
  read_settings
  original_tag=$(ref_sha "tags/$tag")
  [[ $original_tag == "$commit" || ( $draft == true && -z $original_tag ) ]] || fail "Tag mismatch"

  jq -r '.assets[] | [.id, .name] | @tsv' "$selected" > "$work/files"
  while IFS=$'\t' read -r id name; do
    [[ ! -e $assets/$name ]] || fail "Duplicate asset $name"
    api "releases/assets/$id" -H 'Accept: application/octet-stream' > "$assets/$name"
  done < "$work/files"
  verify_assets
  check_feed
}

check_feed() {
  local tree blob old_build
  parent=$(ref_sha "heads/$branch")
  changed=true
  if [[ -n $parent ]]; then
    tree=$(api "git/commits/$parent" | jq -er .tree.sha)
    blob=$(api "git/trees/$tree" | jq -er '
      select(.truncated != true) | .tree |
      select(length == 1 and .[0].type == "blob" and .[0].path == "appcast.xml") | .[0].sha') ||
      fail "Expected a dedicated appcast branch"
    api "git/blobs/$blob" | jq -er .content | base64 -D > "$work/previous.xml"
    if cmp -s "$work/previous.xml" "$assets/appcast.xml"; then
      changed=false
    else
      old_build=$(feed_build "$work/previous.xml")
      [[ $old_build =~ ^[1-9][0-9]*$ && $build -gt $old_build ]] || fail "Refusing to replace a newer or equal build"
    fi
  fi
}

advance_feed() {
  # Create an independent single-file history. Never force the ref past a concurrent edit.
  local tree new_sha
  tree=$(jq -n --rawfile feed "$assets/appcast.xml" \
    '{tree:[{path:"appcast.xml", mode:"100644", type:"blob", content:$feed}]}' |
    api git/trees --method POST --input - | jq -er .sha)
  new_sha=$(jq -n --arg message "Update Sparkle to $tag" --arg tree "$tree" --arg parent "$parent" \
    '{message:$message, tree:$tree, parents:([$parent] | map(select(length > 0)))}' |
    api git/commits --method POST --input - | jq -er .sha)
  if [[ -n $parent ]]; then
    api "git/refs/heads/$branch" --method PATCH -f sha="$new_sha" -F force=false >/dev/null
  else
    api git/refs --method POST -f ref="refs/heads/$branch" -f sha="$new_sha" >/dev/null
  fi
}

verify_public() {
  local url=$1 file=$2 delay
  for delay in 0 5 15 45 90 150; do
    sleep "$delay"
    if curl --disable -fsSL --max-time 90 "$url" -o "$work/public" && cmp -s "$file" "$work/public"; then
      echo "Verified public download $url"
      return
    fi
  done
  fail "Public download missing or changed at $url"
}

publish_release() {
  local file current_tag current_parent
  api "$release_path" > "$work/current.json"
  [[ $(identity "$work/release.json") == "$(identity "$work/current.json")" ]] || fail "Release changed during verification"
  current_tag=$(ref_sha "tags/$tag")
  [[ $current_tag == "$original_tag" ]] || fail "Tag changed during verification"
  current_parent=$(ref_sha "heads/$branch")
  [[ $current_parent == "$parent" ]] || fail "Feed branch changed during verification"
  if [[ $draft == true ]]; then
    local latest=true
    if [[ $prerelease == true ]]; then latest=false; fi
    api "$release_path" --method PATCH -F draft=false -F prerelease="$prerelease" -f make_latest="$latest" |
      jq -e --argjson expected "$prerelease" '.draft == false and .prerelease == $expected' >/dev/null ||
      fail "Could not confirm publication and release type"
  fi
  [[ $(ref_sha "tags/$tag") == "$commit" ]] || fail "Published tag mismatch"
  for file in "$assets"/*; do
    verify_public "$download_url$tag/${file##*/}" "$file"
  done
  if [[ $changed == true ]]; then advance_feed; fi
  verify_public "$feed_url" "$assets/appcast.xml"
  echo "Published https://github.com/$repo/releases/tag/$tag"
}
