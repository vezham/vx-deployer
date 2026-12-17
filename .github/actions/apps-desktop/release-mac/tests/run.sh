#!/usr/bin/env bash
# Exercise the real CLI and cryptography against isolated inputs and mock services.
set -euo pipefail
export LC_ALL=C
action=$(cd "$(dirname "$0")/.." && pwd)
sandbox=$(mktemp -d)
trap 'rm -rf "$sandbox"' EXIT
cd "$sandbox"
mkdir -p package/{.vx,dmg} draft
unset GH_TOKEN GITHUB_TOKEN
export APPLE_RELEASES_DIR="$sandbox/package" GITHUB_REPOSITORY=example/project FEED_BRANCH=mac-updates
export sha=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
export feed_url="https://raw.githubusercontent.com/$GITHUB_REPOSITORY/mac-updates/appcast.xml"
export download_url="https://github.com/$GITHUB_REPOSITORY/releases/download/"
export scenario=normal PUBLISH=false PRERELEASE=false
run() {
  : > log
  BASH_ENV="$action/tests/mock.sh" bash "$action/bin/main.sh" "$1" apps/sample 1.2.3 "${@:2}" > output
}
reject() {
  local error=$1
  shift
  if run "$@" 2>error; then cat output error log; echo "Expected failure for $error"; exit 1; fi
  grep -q "$error" error || { cat error; exit 1; }
  [[ ! -s log ]]
  echo "PASS rejected $error"
}
assert_log() {
  [[ $(paste -sd, log) == "$1" ]] || { echo "Expected $1, got"; cat log; exit 1; }
}
source "$action/lib/verify.sh"
find_openssl
"$ssl" genpkey -algorithm Ed25519 -out private.pem
key=$("$ssl" pkey -in private.pem -pubout -outform DER | tail -c 32 | "$ssl" base64 -A)
export key
sign() { "$ssl" pkeyutl -sign -rawin -inkey private.pem -in "$1" | "$ssl" base64 -A; }
cat > config <<CONFIG
MARKETING_VERSION = 1.2.3
VX_MAC_PRODUCT_NAME = Sample
MACOSX_DEPLOYMENT_TARGET = 26.0
PRODUCT_BUNDLE_IDENTIFIER = com.example.sample
DEVELOPMENT_TEAM = A123456789
VX_SPARKLE_FEED_URL = $(echo "$feed_url" | sed 's|/|$(VX_URL_SLASH)|g')
VX_SPARKLE_PUBLIC_KEY = $key
CONFIG
jq -n --arg sha "$sha" --arg key "$key" --arg feed "$feed_url" --arg base "$download_url" \
  '{commit:$sha,version:"1.2.3",macos:{release:{sparkle:{feedUrl:$feed,publicKey:$key,downloadBaseUrl:$base}}}}' \
  > package/.vx/1.2.3.json
printf data > package/dmg/Sample-1.2.3.dmg
printf zip > package/Sample-1.2.3.zip
printf delta > package/Sample20-19.delta
echo private > package/notes.log
cat > original <<XML
<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
<channel><item><sparkle:version>20</sparkle:version><sparkle:shortVersionString>1.2.3</sparkle:shortVersionString>
<enclosure url="${download_url}v1.2.3/Sample-1.2.3.zip" length="3" sparkle:edSignature="$(sign package/Sample-1.2.3.zip)"/>
<sparkle:deltas><enclosure url="${download_url}v1.2.3/Sample20-19.delta" sparkle:deltaFrom="19"
 length="5" sparkle:edSignature="$(sign package/Sample20-19.delta)"/></sparkle:deltas></item></channel></rss>
XML
cp original package/appcast.xml
run local
assert_log ''
echo 'PASS local verification made no uploads'
reject 'Usage' local --publish
reject 'Usage' local --prerelease
PRERELEASE=yes reject 'Invalid prerelease option' ci
PUBLISH=yes reject "Invalid release options" ci
sed -i "" "s|example/project|example/previous|" package/.vx/1.2.3.json
reject "Package receipt mismatch" local --draft
sed -i "" "s|example/previous|example/project|" package/.vx/1.2.3.json
scenario=different-app reject 'different apps' local
sed 's/project/wrong/g' original > package/appcast.xml
reject 'Unexpected download URL' local
sed 's/>20</>21</' original > package/appcast.xml
reject 'Unexpected appcast version' local
cp original package/appcast.xml
printf wrong > package/Sample20-19.delta
reject 'Invalid Sparkle signature' local --draft
printf delta > package/Sample20-19.delta
run local --draft
assert_log draft
[[ $(ls -1 draft | paste -sd, -) == 'SHA256SUMS.txt,Sample-1.2.3.dmg,Sample-1.2.3.zip,Sample20-19.delta,appcast.xml' ]]
echo 'PASS draft upload includes only public assets'

record() {
  ls -1 draft | jq -Rn --arg sha "$sha" --argjson draft "$1" --argjson prerelease "${2:-false}" \
    '{id:10, target_commitish:$sha, tag_name:"v1.2.3", draft:$draft, prerelease:$prerelease,
      assets:([inputs] | to_entries | map({name:.value,id:.key,state:"uploaded",size:10}))}' > release.json
}
record true
run ci
assert_log ''
echo 'PASS verification made no GitHub writes'
printf fake > draft/Sample-1.2.3.dmg
reject 'checksum mismatch' ci
printf data > draft/Sample-1.2.3.dmg
touch draft/extra
record true
reject 'Unexpected, duplicate or missing' ci
rm draft/extra
record true
export PUBLISH=true
jq '.assets[0].name = "../unexpected"' release.json > invalid.json
mv invalid.json release.json
reject "safely named assets" ci
record true
scenario=wrong-tag reject 'Tag mismatch' ci
scenario=changed reject 'Release changed' ci
sed 's/>20</>21</' original > previous
reject 'newer or equal' ci
rm previous
if scenario=offline run ci 2>error; then exit 1; fi
grep -q 'Public download missing' error
assert_log publish
echo 'PASS failed public download leaves feed untouched'
downloads=asset,asset,asset,asset,asset
run ci
assert_log "publish,$downloads,create,feed"
echo 'PASS first release verifies all assets before creating the feed'
record false
sed 's/>20</>19</' original > previous
scenario=retry run ci
assert_log "$downloads,advance,feed"
cp original previous
scenario=retry run ci
assert_log "$downloads,feed"
echo 'PASS retries repair the feed once without republishing'

rm previous
run local --draft --prerelease
assert_log draft-prerelease
PRERELEASE=true reject 'Release type mismatch' ci
record true true
reject 'Release type mismatch' ci
export PRERELEASE=true
PUBLISH=false run ci
assert_log ''
if scenario=wrong-type run ci 2>error; then exit 1; fi
grep -q 'Could not confirm publication' error
assert_log publish-prerelease
run ci
assert_log "publish-prerelease,$downloads,create,feed"
record false true
cp original previous
scenario=retry run ci
assert_log "$downloads,feed"
echo 'PASS explicit pre-release publishes without Latest, verifies downloads and supports feed repair'
