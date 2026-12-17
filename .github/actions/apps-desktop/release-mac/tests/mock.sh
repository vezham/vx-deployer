#!/usr/bin/env bash
# Loaded only by tests/run.sh in a child Bash. No network, Git writes or disk images.
git() {
  case $1 in
    remote) echo "git@github.com:$GITHUB_REPOSITORY.git" ;;
    rev-parse) echo false ;;
    merge-base) [[ $3 == "$sha" ]] ;;
    show) [[ $2 == "$sha:apps/sample/Config/Generated/macos.xcconfig" ]] && cat config ;;
    rev-list) echo 20 ;;
    *) exit 91 ;;
  esac
}

codesign() {
  if [[ $1 == -d ]]; then
    if [[ $scenario == different-app && $3 == */mount/* ]]; then echo CDHash=4321; else echo CDHash=1234; fi
  fi
}
plutil() {
  case $2 in
    CFBundleShortVersionString) echo 1.2.3 ;;
    CFBundleVersion) echo 20 ;;
    SUFeedURL) echo "$feed_url" ;;
    SUPublicEDKey) echo "$key" ;;
    *) exit 92 ;;
  esac
}
ditto() { :; }
hdiutil() { :; }
xcrun() { :; }
spctl() { :; }
sleep() { :; }

gh() {
  if [[ $1 == release ]]; then
    [[ $* == "release create v1.2.3 --repo example/project --target $sha --draft "* ]] || exit 93
    for f in "$@"; do
      if [[ -f $f ]]; then cp "$f" draft/; fi
    done
    if [[ $* == *" --prerelease --latest=false "* ]]; then
      echo draft-prerelease >> log
    elif [[ $* == *" --prerelease"* ]]; then exit 93
    else echo draft >> log; fi
    return
  fi
  [[ $1 == api && $2 == repos/example/project/* ]] || exit 94
  local route=${2#repos/example/project/}
  case $route in
    'releases?per_page=100') jq '[[.]]' release.json ;;
    releases/assets/*)
      local file
      file=$(jq -r --argjson id "${route##*/}" '.assets[] | select(.id == $id).name' release.json)
      cat "draft/$file" ;;
    releases/10)
      if [[ ${3:-} == --method && ${4:-} == PATCH ]]; then
        [[ $* == *draft=false* ]] || exit 95
        if [[ $* == *" -F prerelease=true -f make_latest=false" ]]; then
          echo publish-prerelease >> log
        elif [[ $* == *" -F prerelease=false -f make_latest=true" ]]; then
          echo publish >> log
        else exit 95; fi
        jq --arg scenario "$scenario" '.draft=false | if $scenario=="wrong-type" then .prerelease=(.prerelease|not) else . end' release.json
      elif [[ $scenario == changed ]]; then
        jq '.assets[0].size += 1' release.json
      else
        cat release.json
      fi ;;
    git/matching-refs/tags/v1.2.3)
      if [[ $scenario == wrong-tag ]]; then
        echo '[{"ref":"refs/tags/v1.2.3","object":{"sha":"other"}}]'
      elif grep -q publish log || [[ $scenario == retry ]]; then
        printf '[{"ref":"refs/tags/v1.2.3","object":{"sha":"%s"}}]\n' "$sha"
      else echo '[]'; fi ;;
    git/matching-refs/heads/mac-updates)
      if [[ -f previous ]]; then
        echo '[{"ref":"refs/heads/mac-updates","object":{"sha":"parent"}}]'
      else echo '[]'; fi ;;
    git/commits/parent) echo '{"tree":{"sha":"tree"}}' ;;
    git/trees/tree) echo '{"tree":[{"type":"blob","path":"appcast.xml","sha":"blob"}]}' ;;
    git/blobs/blob) jq -n --arg content "$(base64 < previous)" '{content:$content}' ;;
    git/trees)
      jq -e --rawfile feed draft/appcast.xml '.tree[0].content == $feed' >/dev/null
      echo '{"sha":"newtree"}' ;;
    git/commits)
      jq -e '.tree == "newtree" and (.parents == [] or .parents == ["parent"])' >/dev/null
      echo '{"sha":"newcommit"}' ;;
    git/refs) [[ $* == *'POST -f ref=refs/heads/mac-updates -f sha=newcommit' ]] && echo create >> log ;;
    git/refs/heads/mac-updates) [[ $* == *'PATCH -f sha=newcommit -F force=false' ]] && echo advance >> log ;;
    *) echo "Unexpected call to $route" >&2; exit 96 ;;
  esac
}

curl() {
  if [[ $5 == "$feed_url" ]]; then
    echo feed >> log
  else
    [[ $5 == "$download_url"v1.2.3/* && $scenario != offline ]] || return 1
    echo asset >> log
  fi
  cp "draft/${5##*/}" "$7"
}
