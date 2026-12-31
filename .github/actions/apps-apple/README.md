# Apple app benchmarks

Call [apple-benchmarks.yml](../../workflows/apple-benchmarks.yml) from the app repository at a pinned commit. Keep everyday build, unit and integration checks in QA. Keep the schedule and manual dispatch in a separate caller. Pass the requested version and require success before any Apple release step. Never attach runner recovery to a publishing workflow.

```yaml
name: App benchmarks
on:
  schedule:
    - cron: '30 19 * * *'
  workflow_dispatch:
  workflow_call:
    inputs:
      version:
        type: string
        required: true
permissions:
  contents: read
jobs:
  benchmarks:
    if: github.ref_name == github.event.repository.default_branch
    uses: vezham/vx-deployer/.github/workflows/apple-benchmarks.yml@<commit>
    with:
      app: example-ios
      driver: apps/example/Benchmarks
      tools-lock: apps/example/Benchmarks/tools.lock.json
      identifier: com.example.app.benchmark
      sdk: iphonesimulator
      version: ${{ inputs.version || '' }}
      suite: full
```

Set `tools-lock` to a checked-in JSON file containing `{"version":"27.2.0","sha256":"<64 lowercase hex digits>"}`. Pin the SHA-256 digest of `vx-apple-benchmark-tools-<version>.zip` from the corresponding vx-apple-pkgs release. The [installer](setup-benchmark-tools/action.yml) checks the download and cached archive, then provides `VX_TOOLS` on Linux and macOS. Include the lock in the app's baseline inputs. For local or reserved Mac runs, run `python3 -B install.py path/to/tools.lock.json` from the installer directory and use the printed path. Set `VX_BENCHMARK_CACHE` to override the user cache. No npm installation is needed to run the Python helpers.

If the lock input is omitted, the workflow uses the existing `tools` directory, defaulting to `packages-apple/vx-benchmark/tools`.

The caller provides a trusted driver directory containing `benchmark.json`, `build-baseline.sh` and `ci.sh`. The app owns simulator setup and cleanup, test data and assertions. Use `macosx` for desktop. Call once per platform with a unique app name. Use separate iPhone and iPad suites when both run the same universal build. Pass a distinct `extra-inputs` glob for external build settings. Use `tag-prefix` for app-specific published versions. The workflow requires a previous published release.

The plan runs on Linux. The Mac jobs build or restore an ad hoc baseline, build the candidate, run comparisons and upload reports. Inspect the job summaries for exact cache hits. Manual diagnostics can specify a subset or a cold build. Versioned and scheduled runs require full coverage. A timeout, bad report, failing assertion or confirmed regression blocks the caller. Bind the release job with `needs: benchmarks` and require `needs.benchmarks.result == 'success'`. Keep signing and publishing credentials out of these jobs.

## Apple distribution tools

Use the distribution action on macOS before packaging or validating an app with the shared release scripts. Pass a JSON lock with the published vx-apple-pkgs version and the SHA-256 digest of its distribution ZIP. The action verifies the archive on every run and exports `VX_DISTRIBUTION_TOOLS`. For local development set that variable to the package checkout’s `vx/tools/release-apple` directory.

```yaml
- uses: vezham/vx-deployer/.github/actions/apps-apple/setup-distribution-tools@<commit>
  with:
    lock: apps/example/tools/distribution.lock.json
```

The release-mac action also resolves this lock automatically when it exists under the app’s `tools` directory. Packaging and the GitHub publishing decision remain separate.
