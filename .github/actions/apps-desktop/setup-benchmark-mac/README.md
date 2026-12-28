# Hosted Mac benchmarks

Use this composite action after a full checkout with tags. Pass the candidate marketing version as `version` and optionally a `tag-prefix` (default `v`). The highest lower published three-part version wins, including published pre-releases with numeric tags. Drafts and bare tags are excluded. Missing history fails closed.

Outputs are `baseline` (detached checkout path), `version` and `sha`. Generate the previous project from that checkout and build both apps with the same Xcode, benchmark flags and separate DerivedData. Measure both serially in this job with the candidate VxBenchmark adapter. Never cache scores or signed apps. Use ephemeral trusted runners and contents read permission. XcodeGen downloads have three attempts, a SHA-256 cache key and verification before extraction. Override both XcodeGen inputs together.

Run `python3 -B -m unittest discover -s .github/actions/apps-desktop/setup-benchmark-mac`.
