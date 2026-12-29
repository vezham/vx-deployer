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
      identifier: com.example.app.benchmark
      sdk: iphonesimulator
      version: ${{ inputs.version || '' }}
      suite: full
```

The caller provides VxBenchmark's tools directory, defaulting to `packages-apple/vx-benchmark/tools`, and a trusted driver directory containing `benchmark.json`, `build-baseline.sh` and `ci.sh`. The app owns simulator setup and cleanup, test data and assertions. Use `macosx` for desktop. Call once per platform with a unique app name. Use separate iPhone and iPad suites when both run the same universal build. Pass a distinct `extra-inputs` glob for external build settings. Use `tag-prefix` for app-specific published versions. The workflow requires a previous published release.

The plan runs on Linux. The Mac jobs build or restore an ad hoc baseline, build the candidate, run comparisons and upload reports. Inspect the job summaries for exact cache hits. Manual diagnostics can specify a subset or a cold build. Versioned and scheduled runs require full coverage. A timeout, bad report, failing assertion or confirmed regression blocks the caller. Bind the release job with `needs: benchmarks` and require `needs.benchmarks.result == 'success'`. Keep signing and publishing credentials out of these jobs.
