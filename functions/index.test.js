const assert = require('node:assert/strict');
const fs = require('node:fs');
const test = require('node:test');
const vm = require('node:vm');

const project = 'spend-tracker-107cd';
const auth = {
  uid: 'test-user',
  token: { aud: project, iss: `https://securetoken.google.com/${project}`, auth_time: 1800000000 },
};

function functionUnderTest(user) {
  const updates = [];
  const lookups = [];
  const exports = {};
  class HttpsError extends Error {
    constructor(code, message) {
      super(message);
      this.code = code;
    }
  }
  const dependencies = {
    'firebase-admin/app': { initializeApp() {} },
    'firebase-admin/auth': {
      getAuth: () => ({
        async getUser(uid) { lookups.push(uid); return user; },
        async setCustomUserClaims(uid, claims) {
          updates.push([uid, JSON.parse(JSON.stringify(claims))]);
        },
      }),
    },
    'firebase-functions/v2/https': { HttpsError, onCall: (_, handler) => handler },
  };
  vm.runInNewContext(fs.readFileSync(require.resolve('./index'), 'utf8'), {
    exports, require: (name) => dependencies[name],
  });
  return { run: exports.ensureSupabaseAccess, updates, lookups };
}

test('grants only the requested Supabase role to the authenticated caller', async () => {
  const { run, updates, lookups } = functionUnderTest({
    uid: auth.uid, customClaims: { beta: true },
  });
  assert.equal((await run({ auth, data: { uid: 'other-user' } })).ready, true);
  assert.deepEqual(lookups, [auth.uid]);
  assert.deepEqual(updates, [[auth.uid, { beta: true, role: 'authenticated' }]]);
});

test('leaves an already authorized account unchanged', async () => {
  const { run, updates } = functionUnderTest({ uid: auth.uid, customClaims: { role: 'authenticated' } });
  assert.equal((await run({ auth })).ready, true);
  assert.deepEqual(updates, []);
});

test('rejects missing, wrong-project, tenant, and revoked sessions', async () => {
  const { run, updates } = functionUnderTest({
    uid: auth.uid, tokensValidAfterTime: new Date((auth.token.auth_time + 1) * 1000).toISOString(),
  });
  await assert.rejects(run({}), { code: 'unauthenticated' });
  await assert.rejects(run({ auth: { ...auth, token: { ...auth.token, aud: 'other-project' } } }),
    { code: 'unauthenticated' });
  await assert.rejects(run({ auth: { ...auth, token: { ...auth.token, firebase: { tenant: 'other' } } } }),
    { code: 'unauthenticated' });
  await assert.rejects(run({ auth }), { code: 'permission-denied' });
  assert.deepEqual(updates, []);
});

test('preserves a role managed separately by an administrator', async () => {
  const { run, updates } = functionUnderTest({ uid: auth.uid, customClaims: { role: 'restricted' } });
  await assert.rejects(run({ auth }), { code: 'failed-precondition' });
  assert.deepEqual(updates, []);
});
