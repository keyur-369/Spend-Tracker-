const { applicationDefault, initializeApp } = require('firebase-admin/app');
const { getAuth } = require('firebase-admin/auth');

const projectId = 'spend-tracker-107cd';

async function main() {
  const [uid, option, ...extra] = process.argv.slice(2);
  if (!uid || uid.startsWith('-') || extra.length || (option && option !== '--apply')) {
    throw new Error('Usage: node set-supabase-claim.cjs FIREBASE_UID [--apply]');
  }

  const auth = getAuth(initializeApp({ credential: applicationDefault(), projectId }));
  const user = await auth.getUser(uid);
  if (user.disabled) throw new Error('The Firebase user is disabled.');
  const claims = user.customClaims || {};
  if (claims.role === 'authenticated') {
    console.log('The authenticated role is already present.');
    return;
  }
  if (Object.hasOwn(claims, 'role')) {
    throw new Error('This account already has a different role claim.');
  }
  if (option !== '--apply') {
    console.log('Firebase account verified. Run again with --apply to grant the role.');
    return;
  }

  await auth.setCustomUserClaims(uid, { ...claims, role: 'authenticated' });
  if ((await auth.getUser(uid)).customClaims?.role !== 'authenticated') {
    throw new Error('The new role could not be verified.');
  }
  console.log('Role verified. Use the Supabase upload action to refresh the ID token.');
}

main().catch((error) => {
  console.error(error.message);
  process.exitCode = 1;
});
