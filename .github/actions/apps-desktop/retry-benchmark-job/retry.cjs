// Only GitHub-generated runner failures. Never load code or logs from the triggering run.
module.exports = async function retry(github, context) {
  const run = context.payload.workflow_run;
  if (!run || run.run_attempt !== 1 || !['push', 'schedule', 'workflow_dispatch'].includes(run.event) ||
      run.head_repository?.full_name !== context.payload.repository.full_name ||
      run.head_branch !== context.payload.repository.default_branch ||
      !['failure', 'cancelled'].includes(run.conclusion)) return;
  const { actions, checks, repos } = github.rest;
  const jobs = await github.paginate(actions.listJobsForWorkflowRun, { ...context.repo, run_id: run.id });
  const lost = [];
  for (const job of jobs) {
    if (!/^(benchmarks \/ )?measure \([a-z][a-z0-9-]*\)$/.test(job.name) ||
        !['failure', 'cancelled'].includes(job.conclusion)) continue;
    const check = Number(job.check_run_url.split('/').pop());
    const annotations = await github.paginate(checks.listAnnotations, { ...context.repo, check_run_id: check });
    if (!annotations.some(({ message }) =>
      /^(The job was not acquired by Runner of type hosted|The hosted runner lost communication with the server)/i.test(message))) continue;
    lost.push(job.id);
  }
  if (!lost.length) return;
  const { data } = await repos.getBranch({ ...context.repo, branch: run.head_branch });
  if (data.commit.sha !== run.head_sha) return;
  // GitHub permits a single rerun request per attempt. Only batch when
  // every unsuccessful job is a confirmed infrastructure loss.
  if (lost.length > 1 && jobs.every(job => ['success', 'skipped'].includes(job.conclusion) || lost.includes(job.id))) {
    await github.request('POST /repos/{owner}/{repo}/actions/runs/{run_id}/rerun-failed-jobs',
      { ...context.repo, run_id: run.id });
  } else {
    await github.request('POST /repos/{owner}/{repo}/actions/jobs/{job_id}/rerun',
      { ...context.repo, job_id: lost[0] });
  }
};
