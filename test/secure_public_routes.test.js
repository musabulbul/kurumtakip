import test from 'node:test';
import assert from 'node:assert/strict';
import { installSecureRoutes, activeAccount } from '../server/secure_routes.js';

test('public bootstrap excludes organization secrets and forces verified phone access', async () => {
  const routes = new Map();
  const collection = (path) => ({
    doc(id) { return collection(`${path}/${id}`); },
    collection(name) { return collection(`${path}/${name}`); },
    where() { return this; },
    async get() {
      const docs = path === 'orgs/o/services' ? [{ id: 's', data: () => ({ name: 'Service', active: true,
        price: 100, smsApiPassword: 'service-secret', personelIds: [], personelBilgi: [{ phone: 'private-phone' }] }) }]
        : path === 'kurumlar/o/mekanlar' ? [{ id: 'room', data: () => ({ adi: 'Room', internalNotes: 'private' }) }] : [];
      return { docs, empty: !docs.length };
    },
  });
  installSecureRoutes({ post: (path, handler) => routes.set(path, handler) }, {
    db: () => ({ collection }), auth: () => {},
    resolveOrgData: async () => ({ bookingEnabled: true, workingHours: {},
      settings: { enabled: true, authMode: 'phone_only', showServicePrices: false, secret: 'settings-secret' },
      snap: { data: () => ({ kurumadi: 'Test Org', slug: 'test', smsApiPassword: 'org-secret' }) } }),
  });
  let status = 200, body;
  await routes.get('/public/bootstrap')({ body: { orgId: 'o' } }, {
    status(value) { status = value; return this; }, json(value) { body = value; return this; },
  });
  assert.equal(status, 200);
  assert.equal(body.profile.bookingSettings.authMode, 'birthdate');
  assert.equal(body.services[0].price, undefined);
  assert.deepEqual(body.services[0].personelBilgi, []);
  for (const secret of ['service-secret', 'private-phone', 'settings-secret', 'org-secret']) {
    assert.equal(JSON.stringify(body).includes(secret), false);
  }
});

test('inactive personnel statuses normalize Turkish text and whitespace', () => {
  assert.equal(activeAccount({ durum: ' PASİF ' }), false);
  assert.equal(activeAccount({ durum: 'AYRILDI' }), false);
  assert.equal(activeAccount({ durum: 'aktif' }), true);
});

test('platform admin comes from the protected staff field or the optional env list', async () => {
  const { isPlatformAdmin } = await import('../server/secure_routes.js');
  assert.equal(isPlatformAdmin({ rol: 'YÖNETİCİ', ustyonetici: 'admin' }, 'u1', {}), true);
  assert.equal(isPlatformAdmin({ rol: 'YÖNETİCİ' }, 'u1', {}), false, 'an org manager is not a platform admin');
  assert.equal(isPlatformAdmin({ rol: 'YÖNETİCİ' }, 'u1', { PLATFORM_ADMIN_UIDS: 'u0, u1' }), true);
  assert.equal(isPlatformAdmin({ ustyonetici: '' }, 'u1', { PLATFORM_ADMIN_UIDS: '' }), false);
});

test('account deletion needs a fresh sign-in, keeps the record anonymized and protects the last manager', async () => {
  const rows = new Map([
    ['kullanicilar/m1', { uid: 'u-m1', kurumkodu: 'o', rol: 'YÖNETİCİ', durum: 'aktif', email: 'm1@x.co', telefon: '+905' }],
    ['kullanicilar/s1', { uid: 'u-s1', kurumkodu: 'o', rol: 'ÇALIŞAN', durum: 'aktif', email: 's1@x.co' }],
  ]);
  const snap = (path) => ({ id: path.split('/').pop(), ref: ref(path), exists: rows.has(path), data: () => rows.get(path) });
  const ref = (path) => ({ path, id: path.split('/').pop() });
  const query = (filters) => ({
    where(field, _op, value) { return query([...filters, [field, value]]); },
    limit() { return this; },
    async get() {
      const docs = [...rows.keys()].filter((p) => p.startsWith('kullanicilar/') &&
        filters.every(([f, v]) => rows.get(p)[f] === v)).map(snap);
      return { docs, size: docs.length, empty: !docs.length };
    },
  });
  const db = {
    collection: () => query([]),
    async runTransaction(fn) {
      return fn({
        get: (target) => (target.path ? snap(target.path) : target.get()),
        update(target, patch) {
          const next = { ...rows.get(target.path) };
          for (const [k, v] of Object.entries(patch)) {
            if (v && v.constructor?.name?.includes('Delete')) delete next[k]; else next[k] = v;
          }
          rows.set(target.path, next);
        },
      });
    },
  };
  const deleted = [];
  let authTime = Math.floor(Date.now() / 1000);
  const routes = new Map();
  installSecureRoutes({ post: (path, handler) => routes.set(path, handler) }, {
    db: () => db,
    auth: () => ({
      verifyIdToken: async (token) => ({ uid: token, auth_time: authTime }),
      deleteUser: async (uid) => { deleted.push(uid); },
    }),
  });
  const call = async (uid) => {
    let status = 200, body;
    await routes.get('/account/delete')({ headers: { authorization: `Bearer ${uid}` }, body: {} }, {
      status(v) { status = v; return this; }, json(v) { body = v; return this; },
    });
    return { status, body };
  };
  assert.equal((await call('u-m1')).body.error, 'last_manager');
  authTime -= 3600;
  assert.equal((await call('u-s1')).body.error, 'reauth_required');
  authTime = Math.floor(Date.now() / 1000);
  assert.equal((await call('u-s1')).status, 200);
  assert.deepEqual(deleted, ['u-s1']);
  const s1 = rows.get('kullanicilar/s1');
  assert.equal(s1.durum, 'ayrildi');
  assert.equal(s1.email, undefined);
  assert.equal(s1.uid, undefined);
  // With no other active staff left, the last manager may delete their own account.
  assert.equal((await call('u-m1')).status, 200);
});

test('online cancellation closes the configured hours before the start', async () => {
  const { cancellationCutoffMs } = await import('../server/secure_routes.js');
  assert.equal(cancellationCutoffMs({}), 2 * 3600000, 'default is two hours');
  assert.equal(cancellationCutoffMs({ cancelHoursBefore: 24 }), 24 * 3600000);
  assert.equal(cancellationCutoffMs({ cancelHoursBefore: 0 }), 0, 'zero allows cancelling until the start');
  assert.equal(cancellationCutoffMs({ cancelHoursBefore: -5 }), 2 * 3600000);
});
