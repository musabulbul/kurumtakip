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
  assert.equal(body.profile.bookingSettings.authMode, 'otp');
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
