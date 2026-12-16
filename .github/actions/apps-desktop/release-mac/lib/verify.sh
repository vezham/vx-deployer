#!/usr/bin/env bash
# Both the local uploader and CI check the exact same release contract.
fail() { echo "$*" >&2; exit 1; }
valid_version() { [[ $1 =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; }

setting() {
  awk -F ' = ' -v name="$1" '$1 == name {print substr($0, length(name) + 4)}' "$work/macos.xcconfig"
}

read_settings() {
  [[ $commit =~ ^[0-9a-f]{40}$ ]] || fail "Target the full signed commit SHA"
  [[ $(git rev-parse --is-shallow-repository) == false ]] || fail "Full Git history is required"
  git merge-base --is-ancestor "$commit" HEAD || fail "Target commit is outside the checked-out history"
  git show "$commit:$project/Config/Generated/macos.xcconfig" > "$work/macos.xcconfig"
  [[ $(setting MARKETING_VERSION) == "$version" ]] || fail "Version differs from the signed commit"
  [[ $(setting VX_SPARKLE_FEED_URL | sed 's|$(VX_URL_SLASH)|/|g') == "$feed_url" ]] ||
    fail "Repackage with the expected feed $feed_url"
  build=$(git rev-list --count "$commit")
  product=$(setting VX_MAC_PRODUCT_NAME)
  minimum=$(setting MACOSX_DEPLOYMENT_TARGET)
  team=$(setting DEVELOPMENT_TEAM)
  bundle=$(setting PRODUCT_BUNDLE_IDENTIFIER)
  key=$(setting VX_SPARKLE_PUBLIC_KEY)
  [[ $product =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ && $minimum =~ ^[0-9.]+$ &&
     $team =~ ^[A-Z0-9]{10}$ && $bundle =~ ^[A-Za-z0-9.-]+$ ]] || fail "Invalid signing or product settings"
  dmg="$product-$version.dmg"
  zip="$product-$version.zip"
  prepare_key
}

find_openssl() {
  for ssl in openssl /opt/homebrew/opt/openssl@3/bin/openssl /usr/local/opt/openssl@3/bin/openssl; do
    if [[ $("$ssl" version 2>/dev/null) == 'OpenSSL 3.'* ]]; then break; fi
  done
  [[ $("$ssl" version 2>/dev/null) == 'OpenSSL 3.'* ]] || fail "Install OpenSSL 3 for Sparkle verification"
}

prepare_key() {
  find_openssl
  [[ $key =~ ^[A-Za-z0-9+/]{43}=$ ]] || fail "Invalid Sparkle public key"
  # Ed25519 SubjectPublicKeyInfo header followed by the 32-byte Sparkle key.
  printf '302a300506032b6570032100' | xxd -r -p > "$work/key.der"
  printf '%s' "$key" | "$ssl" base64 -d -A >> "$work/key.der"
}

verify_signature() {
  local file=$1 length=$2 signature=$3
  [[ -s $file && $(stat -f '%z' "$file") == "$length" ]] || fail "Wrong size for ${file##*/}"
  [[ $signature =~ ^[A-Za-z0-9+/]{86}==$ ]] || fail "Missing or invalid Sparkle signature"
  printf '%s' "$signature" | "$ssl" base64 -d -A > "$work/signature"
  "$ssl" pkeyutl -verify -rawin -pubin -inkey "$work/key.der" -keyform DER \
    -sigfile "$work/signature" -in "$file" >/dev/null || fail "Invalid Sparkle signature for ${file##*/}"
}

sparkle="namespace-uri()='http://www.andymatuschak.org/xml-namespaces/sparkle'"
items=/rss/channel/item
xpath() { xmllint --nonet --xpath "$2" "$1"; }
feed_build() { xpath "$1" "string($items[1]/*[$sparkle and local-name()='version'])"; }

enclosures() {
  local feed=$assets/appcast.xml count count_delta i item number label full deltas j node previous name url length signature
  if grep -q '<!DOCTYPE' "$feed"; then fail "Unexpected appcast doctype"; fi
  count=$(xpath "$feed" "count($items)")
  [[ $count -gt 0 && $(xpath "$feed" 'count(/rss/channel)') == 1 ]] || fail "Invalid appcast"
  for ((i=1; i<=count; i++)); do
    item="$items[$i]"
    number=$(xpath "$feed" "string($item/*[$sparkle and local-name()='version'])")
    label=$(xpath "$feed" "string($item/*[$sparkle and local-name()='shortVersionString'])")
    valid_version "$label" && [[ $number =~ ^[1-9][0-9]*$ ]] || fail "Invalid appcast item"
    if (( i == 1 )); then
      [[ $number == "$build" && $label == "$version" ]] || fail "Unexpected appcast version or build"
    else
      [[ $number -lt $build ]] || fail "Duplicate or newer appcast build"
    fi
    full="$item/enclosure"
    deltas="$item/*[$sparkle and local-name()='deltas']/enclosure"
    [[ $(xpath "$feed" "count($full)") == 1 &&
       $(xpath "$feed" "count($item//enclosure) = count($deltas) + 1") == true ]] || fail "Invalid update enclosures"
    count_delta=$(xpath "$feed" "count($deltas)")
    for ((j=0; j<=count_delta; j++)); do
      if (( j == 0 )); then
        node=$full
        name="$product-$label.zip"
        [[ $(xpath "$feed" "count($node/@*[$sparkle and local-name()='deltaFrom'])") == 0 ]] || fail "Missing full ZIP"
      else
        node="($deltas)[$j]"
        previous=$(xpath "$feed" "string($node/@*[$sparkle and local-name()='deltaFrom'])")
        [[ $previous =~ ^[1-9][0-9]*$ && $previous -lt $number ]] || fail "Invalid delta version"
        name="$product$number-$previous.delta"
      fi
      url=$(xpath "$feed" "string($node/@url)")
      [[ $url == "${download_url}v$label/$name" ]] || fail "Unexpected download URL for $name"
      if (( i == 1 )); then
        stage_file "$name" "$name"
        length=$(xpath "$feed" "string($node/@length)")
        signature=$(xpath "$feed" "string($node/@*[$sparkle and local-name()='edSignature'])")
        verify_signature "$assets/$name" "$length" "$signature"
      fi
    done
  done
}

stage_file() {
  local name=$1
  if [[ -n $source_dir ]]; then
    cp "$source_dir/$2" "$assets/$name"
  fi
  [[ -f $assets/$name && ! -L $assets/$name ]] || fail "Missing asset $name"
  echo "$name" >> "$work/expected"
}

verify_assets() (
  unset GH_TOKEN GITHUB_TOKEN
  source_dir=${1:-}
  stage_file appcast.xml appcast.xml
  stage_file "$dmg" "dmg/$dmg"
  enclosures
  sort "$work/expected" > "$work/sorted"
  (
    cd "$assets"
    while IFS= read -r name; do shasum -a 256 "$name"; done < "$work/sorted"
  ) > "$work/checksums"
  if [[ -n $source_dir ]]; then
    cp "$work/checksums" "$assets/SHA256SUMS.txt"
  fi
  echo SHA256SUMS.txt >> "$work/expected"
  (cd "$assets" && ls -1A) | sort > "$work/actual"
  sort "$work/expected" | cmp -s - "$work/actual" || fail "Unexpected, duplicate or missing assets"
  cmp -s "$work/checksums" "$assets/SHA256SUMS.txt" || fail "Release checksum mismatch"
  verify_macos
  hdiutil detach "$mountpoint" -quiet
  if [[ -d $mountpoint ]]; then rmdir "$mountpoint"; fi
  cat "$work/checksums"
)

verify_app() {
  local app=$1 plist="$1/Contents/Info.plist"
  [[ $(plutil -extract CFBundleShortVersionString raw "$plist") == "$version" &&
     $(plutil -extract CFBundleVersion raw "$plist") == "$build" &&
     $(plutil -extract SUFeedURL raw "$plist") == "$feed_url" &&
     $(plutil -extract SUPublicEDKey raw "$plist") == "$key" ]] || fail "Incorrect app or update settings"
  codesign --verify --deep --strict -R="$requirement and identifier \"$bundle\"" "$app"
  if [[ -f $project/tools/mac-check-release.sh ]]; then
    zsh "$project/tools/mac-check-release.sh" "$app"
  fi
  xcrun stapler validate "$app"
  spctl --assess --type execute "$app"
  codesign -d --verbose=4 "$app" 2>&1 | grep '^CDHash=' > "$2"
}

verify_macos() {
  local requirement="anchor apple generic and certificate leaf[subject.OU] = \"$team\""
  codesign --verify --strict -R="$requirement and identifier \"$bundle.dmg\"" "$assets/$dmg"
  xcrun stapler validate "$assets/$dmg"
  spctl --assess --type open --context context:primary-signature "$assets/$dmg"
  ditto -x -k "$assets/$zip" "$work/unpacked"
  verify_app "$work/unpacked/$product.app" "$work/zip.hash"
  mkdir "$mountpoint"
  hdiutil attach "$assets/$dmg" -readonly -nobrowse -mountpoint "$mountpoint" >/dev/null
  verify_app "$mountpoint/$product.app" "$work/dmg.hash"
  cmp -s "$work/zip.hash" "$work/dmg.hash" || fail "DMG and ZIP contain different apps"
}
