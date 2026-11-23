import { activeAccount, normalizeRole } from './secure_routes.js';

export const validOrgId = (value) => typeof value === 'string' && /^[\w-]{1,128}$/.test(value);

/**
 * Resolves the calling staff member from a Firebase ID token and checks that
 * they belong to `orgId`. Tenant impersonation is intentionally not accepted.
 */
export async function resolveStaff({ db, auth }, req, orgId, { manager = false } = {}) {
  if (!validOrgId(orgId)) throw new Error('invalid_request');
  const token = /^Bearer (\S+)$/i.exec(String(req.headers?.authorization || ''))?.[1];
  if (!token) throw new Error('unauthorized');
  let identity;
  try { identity = await auth().verifyIdToken(token, true); } catch { throw new Error('unauthorized'); }
  const users = await db().collection('kullanicilar').where('uid', '==', identity.uid).limit(2).get();
  if (users.docs.length !== 1) throw new Error('forbidden');
  const staff = users.docs[0], data = staff.data();
  if (!activeAccount(data) || data.kurumkodu !== orgId ||
      (manager && normalizeRole(data.rol) !== 'YONETICI')) throw new Error('forbidden');
  return { staff, identity, data };
}

/** Re-checks inside a transaction that the actor is still an active manager of `orgId`. */
export function assertLiveManager(snapshot, identity, orgId) {
  const d = snapshot.data();
  if (!d || d.uid !== identity.uid || d.kurumkodu !== orgId || !activeAccount(d) ||
      normalizeRole(d.rol) !== 'YONETICI') throw new Error('forbidden');
}
