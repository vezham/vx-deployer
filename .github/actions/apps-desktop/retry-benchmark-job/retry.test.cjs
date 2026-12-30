const test = require('node:test');
const assert = require('node:assert/strict');
const retry = require('./retry.cjs');

test('retry only the first loss on the current trusted default branch', async () => {
  const repository = { full_name: 'org/repo', default_branch: 'main' };
  const run = { head_repository: repository, head_branch: 'main', event: 'push', run_attempt: 1, head_sha: 'a', conclusion: 'failure' };
  const job = { id: 5, name: 'benchmarks / measure (smoke)', conclusion: 'failure', check_run_url: 'https://api.github.com/check-runs/4' };
  let calls = 0;
  let message = 'The hosted runner lost communication with the server.';
  const github = {
    rest: { actions: { listJobsForWorkflowRun: 'jobs' }, checks: { listAnnotations: 'annotations' },
      repos: { getBranch: async () => ({ data: { commit: { sha: 'a' } } }) } },
    paginate: async (endpoint) => endpoint === 'jobs' ? [job] : [{ message }],
    request: async (_, params) => { assert.equal(params.job_id, 5); calls++; },
  };
  const check = (changes) => retry(github, { payload: { repository, workflow_run: { ...run, ...changes } } });
  for (const input of [{ run_attempt: 2 }, { event: 'pull_request' }, { head_sha: 'old' }, { head_repository: {} }]) await check(input);
  assert.equal(calls, 0);
  await check({});
  message = 'The job was not acquired by Runner of type hosted even after multiple attempts';
  await check({ conclusion: 'cancelled' });
  job.name = 'tests';
  await check({});
  job.name = 'measure (web)';
  message = 'Benchmark failed';
  await check({});
  assert.equal(calls, 2);
});

test('batch runner losses alongside successful and skipped jobs, never alongside test failures', async () => {
  const repository = { full_name: 'org/repo', default_branch: 'main' };
  const run = { id: 50, head_repository: repository, head_branch: 'main', event: 'schedule', run_attempt: 1,
    head_sha: 'a', conclusion: 'cancelled' };
  const jobs = ['ipad-1', 'mac'].map((suite, id) => ({
    id: id + 1, name: 'benchmarks / measure (' + suite + ')', conclusion: 'cancelled',
    check_run_url: 'https://api.github.com/check-runs/' + (id + 1),
  }));
  jobs.push({ name: 'benchmarks / plan', conclusion: 'success' });
  const calls = [];
  const github = {
    rest: { actions: { listJobsForWorkflowRun: 'jobs' }, checks: { listAnnotations: 'annotations' },
      repos: { getBranch: async () => ({ data: { commit: { sha: 'a' } } }) } },
    paginate: async endpoint => endpoint === 'jobs' ? jobs : [{ message: 'The job was not acquired by Runner of type hosted' }],
    request: async (_, params) => calls.push(params),
  };
  const context = { payload: { repository, workflow_run: run } };
  await retry(github, context);
  // Ark's reserved Mac route always skips the library job for benchmarks.
  jobs.push({ name: 'reserved / libraries', conclusion: 'skipped' });
  jobs.push({ id: 4, name: 'measure (mobile)', conclusion: 'cancelled',
    check_run_url: 'https://api.github.com/check-runs/4' });
  await retry(github, context);
  jobs.push({ name: 'benchmarks / measure (web)', conclusion: 'failure', check_run_url: 'https://api.github.com/check-runs/3' });
  github.paginate = async (endpoint, params) => endpoint === 'jobs' ? jobs : params.check_run_id === 3 ? [] :
    [{ message: 'The hosted runner lost communication with the server' }];
  await retry(github, context);
  assert.deepEqual(calls, [{ run_id: 50 }, { run_id: 50 }, { job_id: 1 }]);
});
