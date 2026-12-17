# Signed Mac releases

Run the shared Bash entry point from the root of the app repository on macOS.
Use a full Git checkout, GitHub CLI, jq, OpenSSL 3 and the Xcode command line tools.
Set `VX_DEPLOYER_DIR` to your local checkout of this repository.

```sh
export APPLE_RELEASES_DIR="$HOME/Developer/Sample/releases/mac"
tool="$VX_DEPLOYER_DIR/.github/actions/apps-desktop/release-mac/bin/main.sh"
bash "$tool" local apps/sample 1.2.3
bash "$tool" local apps/sample 1.2.3 --draft
```

The first command verifies an existing release. Only `--draft` uploads files.
For a GitHub pre-release use `--draft --prerelease`, then pass `prerelease: 'true'`
to the action both for verification and publication. The default is a standard
release. The action rejects mismatches and leaves pre-releases off GitHub Latest.
Both release types update the configured Sparkle feed. The GitHub pre-release
label does not opt users in or out of that feed.
The packager must write `.vx/VERSION.json` with the source SHA, version and
`macos.release.sparkle` settings. The tool reads the product, team, bundle ID,
version, feed and public key from the commit's `Config/Generated/macos.xcconfig`.
The build number is the commit count. The origin must point to the public GitHub
repository that serves the updates.

Each draft contains `dmg/PRODUCT-VERSION.dmg`, `PRODUCT-VERSION.zip`, the latest
item's signed deltas, `appcast.xml` and a generated `SHA256SUMS.txt`, all at the
release root. Keep signing and notarization on the release Mac. Both paths verify
the signatures, app versions, stapled tickets, Gatekeeper assessments, update URLs
and matching code hashes. An app may provide `tools/mac-check-release.sh` to check
additional requirements for each app copy.

## GitHub Actions

Call the action from a manual workflow on the protected default branch with a
macOS runner, a full checkout, one concurrency group per feed and `contents: write`.
Use a boolean `publish` input that defaults to false.

```yaml
- uses: vezham/vx-deployer/.github/actions/apps-desktop/release-mac@timeline
  with:
    app-directory: apps/sample
    version: ${{ inputs.version }}
    publish: ${{ inputs.publish }}
    feed-branch: mac-updates
```

To check the setup before the first draft, use a separate job with `contents: read`,
set `preflight: 'true'` and omit the version. This checks the full checkout, committed
settings, Sparkle public key and GitHub release and ref access, then runs the fixture
tests. Preflight rejects publication and skips package verification.

The action verifies the draft by default. With `publish` enabled it rechecks the
release and tag, publishes the verified draft, downloads all assets anonymously,
then creates or advances a dedicated single-file feed branch. The default branch
for the feed is `mac-updates`. Set `FEED_BRANCH` locally if you use another name.

A failed public download leaves the release visible and the previous feed intact.
Rerun the same version to finish updating the feed. A changed feed requires a higher
build number. The action never force-pushes or replaces release assets.

Run `bash tests/run.sh` here for offline tests with temporary Ed25519 keys and
mocked Apple tools and GitHub responses.
