#!/usr/bin/env bash
# Run from the source repository root on a Mac with full Git history.
set -euo pipefail
export LC_ALL=C
lib=$(cd "$(dirname "$0")/../lib" && pwd)
source "$lib/verify.sh"
source "$lib/github.sh"

mode=${1:-}
project=${2:-}
version=${3:-}
branch=${FEED_BRANCH:-mac-updates}
[[ $project =~ ^[A-Za-z0-9_-]+(/[A-Za-z0-9_.-]+)*$ && $project != *..* ]] || fail "Invalid app directory"
[[ $branch =~ ^[a-zA-Z0-9_-]+$ ]] || fail "Invalid feed branch"
case $mode in
  preflight)
    [[ $# == 2 && ${PUBLISH:-false} == false ]] || fail "Preflight cannot publish. Specify a release version to publish."
    repo=${GITHUB_REPOSITORY:?}
    commit=$(git rev-parse HEAD)
    version=$(git show "$commit:$project/Config/Generated/macos.xcconfig" | awk '$1=="MARKETING_VERSION" {print $3}')
    ;;
  local)
    [[ $# == 3 || ( ${4:-} == --draft && ( $# == 4 || ( $# == 5 && ${5:-} == --prerelease ) ) ) ]] ||
      fail "Usage: local APP VERSION [--draft [--prerelease]]"
    origin=$(git remote get-url origin)
    case $origin in
      https://github.com/*) repo=${origin#https://github.com/} ;;
      git@github.com:*) repo=${origin#git@github.com:} ;;
      *) fail "Expected a GitHub origin" ;;
    esac
    repo=${repo%.git}
    ;;
  ci)
    [[ $# == 3 && ( ${PUBLISH:-false} == false || ${PUBLISH:-false} == true ) ]] || fail "Invalid release options"
    prerelease=${PRERELEASE-false}
    [[ $prerelease == false || $prerelease == true ]] || fail "Invalid prerelease option"
    repo=${GITHUB_REPOSITORY:?}
    ;;
  *) fail "Choose local, ci or preflight" ;;
esac
# App-specific checks can source the same digest-verified toolkit used for packaging.
lock="$project/tools/distribution.lock.json"
if [[ -f "$lock" ]]; then
  installer="$lib/../../../apps-apple/setup-benchmark-tools/install.py"
  VX_DISTRIBUTION_TOOLS=$(python3 -I -B "$installer" "$lock" distribution)
  export VX_DISTRIBUTION_TOOLS
fi

valid_version "$version" || fail "Expected a version such as 1.2.3"
tag=v$version
[[ $repo =~ ^[a-zA-Z0-9_-]+/[a-zA-Z0-9_.-]+$ ]] || fail "Invalid GitHub repository"
feed_url="https://raw.githubusercontent.com/$repo/$branch/appcast.xml"
download_url="https://github.com/$repo/releases/download/"
work=$(mktemp -d)
mountpoint="$work/mount"
cleanup() {
  if [[ -d $mountpoint ]]; then
    hdiutil detach "$mountpoint" -quiet || rmdir "$mountpoint" || return 1
  fi
  rm -rf "$work"
}
trap cleanup EXIT
assets="$work/assets"
mkdir "$assets"
if [[ $mode == preflight ]]; then
  read_settings
  "$ssl" pkey -pubin -inform DER -in "$work/key.der" -pubcheck -noout
  api 'releases?per_page=1' | jq -e 'type == "array"' >/dev/null
  tag_sha=$(ref_sha "tags/$tag")
  feed_sha=$(ref_sha "heads/$branch")
  echo "$product $version ($build) at $commit, signing team $team, bundle $bundle"
  echo "GitHub Releases accessible. Tag $tag: ${tag_sha:-absent}. Feed $branch: ${feed_sha:-absent}."
  echo "Read-only preflight complete. No draft or signed package was verified."
elif [[ $mode == local ]]; then
  source_dir=${APPLE_RELEASES_DIR:?Set APPLE_RELEASES_DIR to the signed release directory}
  receipt="$source_dir/.vx/$version.json"
  [[ -f $receipt ]] || fail "Missing package receipt at $receipt"
  commit=$(jq -er .commit "$receipt")
  read_settings
  jq -e --arg version "$version" --arg feed "$feed_url" --arg base "$download_url" --arg key "$key" '
    .version == $version and (.macos.release.sparkle |
      .downloadBaseUrl == $base and .feedUrl == $feed and .publicKey == $key)
  ' "$receipt" >/dev/null || fail "Package receipt mismatch"
  verify_assets "$source_dir"
  if [[ ${4:-} == --draft ]]; then
    flags=(--draft)
    if [[ ${5:-} == --prerelease ]]; then flags+=(--prerelease --latest=false); fi
    gh release create "$tag" --repo "$repo" --target "$commit" "${flags[@]}" \
      --title "$product for Mac $version" \
      --notes "Download $dmg for macOS $minimum or later. The ZIP and appcast are for automatic updates." \
      "$assets"/*
  else
    echo "Verified locally. Add --draft to upload a draft."
  fi
else
  verify_release
  if [[ ${PUBLISH:-false} == true ]]; then
    publish_release
  else
    echo "Verified $tag $commit without publishing."
  fi
fi
