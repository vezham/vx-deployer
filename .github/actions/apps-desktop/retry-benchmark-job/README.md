# Recover a lost runner

Call from a default-branch workflow_run completion listener restricted to trusted QA and benchmark workflows. Grant actions write, checks read and contents read. Pin the action revision and do not check out the triggering branch. The action retries one measure job and its dependents only for GitHub runner acquisition or communication loss on the first attempt at the current default branch tip. When several jobs are lost and all other jobs succeeded or were skipped, one request retries the lost jobs together. It ignores ordinary cancellation, test failures, stale commits and PR workflows. Never attach this to publishing workflows.

Run `node --test .github/actions/apps-desktop/retry-benchmark-job/retry.test.cjs`.
