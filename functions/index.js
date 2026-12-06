const { initializeApp } = require('firebase-admin/app');
const { getAuth } = require('firebase-admin/auth');
const { HttpsError, onCall } = require('firebase-functions/v2/https');

initializeApp();

exports.ensureSupabaseAccess = onCall(
  { region: 'us-central1', maxInstances: 4 },
  async ({ auth }) => {
    const project = 'spend-tracker-107cd';
    if (!auth || auth.token.aud !== project ||
        auth.token.iss !== `https://securetoken.google.com/${project}` ||
        auth.token.firebase?.tenant) {
      throw new HttpsError('unauthenticated', 'Sign in to Spend Tracker first.');
    }
    const firebase = getAuth();
    const user = await firebase.getUser(auth.uid);
    if (user.disabled || auth.token.auth_time * 1000 < Date.parse(user.tokensValidAfterTime)) {
      throw new HttpsError('permission-denied', 'Sign in again.');
    }
    const claims = user.customClaims ?? {};
    if (claims.role && claims.role !== 'authenticated') {
      throw new HttpsError('failed-precondition', 'Ask the project administrator to review this access role.');
    }
    if (claims.role !== 'authenticated') {
      await firebase.setCustomUserClaims(user.uid, { ...claims, role: 'authenticated' });
    }
    return { ready: true };
  }
);
