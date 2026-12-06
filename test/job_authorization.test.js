import test from 'node:test';
import assert from 'node:assert/strict';
import { jobAuthorization } from '../server/job_authorization.js';

const email = 'scheduler@example.iam.gserviceaccount.com';
const audience = 'https://service.example';

async function execute({ authorization, configuredAudience = audience, configuredEmail = email,
  payload = { email, email_verified: true }, invalid = false } = {}) {
  let status = 200, body, executions = 0, verifiedOptions;
  const guard = jobAuthorization({
    audience: configuredAudience, serviceAccountEmail: configuredEmail,
    verifyIdToken: async (options) => {
      verifiedOptions = options;
      if (invalid) throw new Error('signature, audience or expiry invalid');
      return { getPayload: () => payload };
    },
  });
  await guard({ headers: { authorization } }, {
    status(code) { status = code; return this; },
    json(value) { body = value; return this; },
  }, () => { executions++; });
  return { status, body, executions, verifiedOptions };
}

test('missing job identity configuration prevents execution', async () => {
  for (const config of [{ configuredAudience: '' }, { configuredEmail: '' }, { configuredEmail: 'staff@example.com' }]) {
    const result = await execute({ ...config, authorization: 'Bearer token' });
    assert.equal(result.status, 503);
    assert.equal(result.executions, 0);
    assert.equal(result.verifiedOptions, undefined);
  }
});

test('missing or malformed authorization is rejected before running the job', async () => {
  for (const authorization of [undefined, '', 'Basic token', 'Bearer a b']) {
    const result = await execute({ authorization });
    assert.equal(result.status, 401);
    assert.equal(result.executions, 0);
  }
});

test('invalid Google identity token cannot run the job', async () => {
  const result = await execute({ authorization: 'Bearer token', invalid: true });
  assert.equal(result.status, 401);
  assert.equal(result.executions, 0);
});

test('a different or unverified service account cannot run the job', async () => {
  for (const payload of [{ email: 'other@example.iam.gserviceaccount.com', email_verified: true },
    { email, email_verified: false }, undefined]) {
    const result = await execute({ authorization: 'Bearer token', payload: payload ?? {} });
    assert.equal(result.status, 403);
    assert.equal(result.executions, 0);
  }
});

test('configured account is checked against the exact audience and runs once', async () => {
  const result = await execute({ authorization: 'Bearer token' });
  assert.equal(result.status, 200);
  assert.equal(result.executions, 1);
  assert.deepEqual(result.verifiedOptions, { idToken: 'token', audience });
});
