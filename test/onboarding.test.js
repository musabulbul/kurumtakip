import test from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { createOnboardingService } from '../server/onboarding.js';
import { validateSetup } from '../server/onboarding_validation.js';

function fixture() {
  const rows = new Map([
    ['kullanicilar/admin', { uid: 'u1', kurumkodu: 'org1', rol: 'YÖNETİCİ', durum: 'aktif', yetkiler: [] }],
    ['kullanicilar/staff', { uid: 'u2', kurumkodu: 'org1', rol: 'PERSONEL', durum: 'aktif', yetkiler: ['can_create_reservation'] }],
    ['kurumlar/org1', { kurumadi: 'Mevcut', bookingEnabled: false, privateSecret: 'must-not-leak' }],
    ['kurumlar/org2', { kurumadi: 'Başka' }],
  ]);
  const snap = (path) => ({ id: path.split('/').at(-1), exists: rows.has(path),
    ref: collection(path), data: () => structuredClone(rows.get(path)) });
  function collection(path, filters = [], count = Infinity) {
    return { path,
      collection: (name) => collection(`${path}/${name}`), doc: (id) => collection(`${path}/${id}`),
      where: (key, _, value) => collection(path, [...filters, [key, value]], count),
      limit: (n) => collection(path, filters, n),
      async get() {
        if (path.split('/').length % 2 === 0) return snap(path);
        const docs = [...rows.keys()].filter((p) => p.startsWith(path + '/') &&
          p.split('/').length === path.split('/').length + 1 &&
          filters.every(([k, v]) => rows.get(p)?.[k] === v)).slice(0, count).map(snap);
        return { docs, size: docs.length, empty: !docs.length };
      },
    };
  }
  let serial = Promise.resolve();
  const db = { collection, runTransaction(fn) {
    const run = serial.then(async () => {
      const writes = [];
      const tx = { async get(q) { assert.equal(writes.length, 0, 'all reads must precede writes'); return q.get(); },
        create(ref, data) { writes.push(['create', ref.path, data]); },
        set(ref, data) { writes.push(['set', ref.path, data]); },
        update(ref, data) { writes.push(['update', ref.path, data]); } };
      const result = await fn(tx);
      for (const [kind, path] of writes) if (kind === 'create' && rows.has(path)) throw Error('already_exists');
      for (const [kind, path, data] of writes) rows.set(path, kind === 'create' ? structuredClone(data) : { ...rows.get(path), ...structuredClone(data) });
      return result;
    });
    serial = run.catch(() => {}); return run;
  } };
  const revoked = new Set();
  const service = createOnboardingService({ db: () => db, auth: () => ({ async verifyIdToken(token, checkRevoked) {
    assert.equal(checkRevoked, true);
    if (revoked.has(token) || !['u1', 'u2'].includes(token)) throw Error('invalid');
    return { uid: token };
  } }) });
  const req = (uid = 'u1') => ({ headers: { authorization: `Bearer ${uid}` } });
  const save = (step, payload, revision, extra = {}) => service.apply(req(), {
    orgId: 'org1', step, payload, expectedRevision: revision, requestId: randomUUID(), ...extra });
  return { service, rows, req, save, revoked };
}

test('identity derives active tenant and permissions; denies spoofing, duplicate membership and revoked JWT', async () => {
  const f = fixture();
  assert.deepEqual(await f.service.identity(f.req('u2'), 'org1'), {
    userId: 'u2', tenantId: 'org1', active: true, role: 'PERSONEL', permissions: ['can_create_reservation'] });
  await assert.rejects(f.service.identity(f.req(), 'org2'), /forbidden/);
  await assert.rejects(f.service.state(f.req('u2'), 'org1'), /forbidden/);
  f.revoked.add('u1'); await assert.rejects(f.service.identity(f.req(), 'org1'), /unauthorized/);
  f.revoked.clear(); f.rows.set('kullanicilar/duplicate', { uid: 'u1', kurumkodu: 'org1', rol: 'YÖNETİCİ' });
  await assert.rejects(f.service.identity(f.req(), 'org1'), /forbidden/);
});

test('wizard persists stages and preserves business fields, closed dates and split shifts', async () => {
  const f = fixture();
  const p = { kurumadi: 'Salon', kurumturu: 'Güzellik salonu', il: 'Antalya', ilce: 'Muratpaşa' };
  await f.save('profile', p, 0);
  const hours = { closedDates: ['2026-12-01'] };
  for (let i = 1; i <= 7; i++) hours[i] = { isOpen: i <= 5,
    windows: [{ start: '09:00', end: '12:00' }, { start: '13:00', end: '18:00' }] };
  f.rows.get('kurumlar/org1').workingHours = hours;
  await f.save('hours', { days: { 6: { isOpen: true, windows: [{ start: '10:00', end: '15:00' }] } } }, 1);
  const room = 'Ana salon';
  await f.save('services', { items: [{ name: 'Bakım', room, price: 250, durationMinutes: 30 },
    { name: 'İşlem', room, price: 0, durationMinutes: 45 }] }, 2);
  await f.save('team', { confirmed: true }, 3);
  const done = await f.save('complete', { confirmed: true }, 4);
  assert.equal(done.progress.completed, true);
  assert.equal(done.progress.revision, 5);
  assert.equal(done.rooms.length, 1);
  assert.equal(done.services.length, 2);
  assert.equal(done.bookingEnabled, false);
  assert.deepEqual(done.workingHours.closedDates, ['2026-12-01']);
  assert.equal(done.workingHours['1'].windows.length, 2);
  assert.equal(JSON.stringify(done).includes('must-not-leak'), false);
  for (const [path, data] of f.rows) if (path.includes('/islemler/')) assert.equal(data.onlineAktif, false);
  const resumed = await f.service.state(f.req(), 'org1');
  assert.deepEqual(resumed.progress, done.progress);
});

test('same operation is idempotent, conflicting reuse and stale revisions do not mutate data', async () => {
  const f = fixture(), id = randomUUID();
  const body = { orgId: 'org1', step: 'services', expectedRevision: 0, requestId: id,
    payload: { items: [{ name: 'Bakım', room: 'Salon', price: 50, durationMinutes: 30 }] } };
  await Promise.all([f.service.apply(f.req(), body), f.service.apply(f.req(), body)]);
  assert.equal((await f.service.state(f.req(), 'org1')).services.length, 1);
  await assert.rejects(f.service.apply(f.req(), { ...body, payload: { items: [] } }), /idempotency_conflict/);
  await assert.rejects(f.service.apply(f.req(), { ...body, requestId: randomUUID() }), /revision_conflict/);
  assert.equal((await f.service.state(f.req(), 'org1')).progress.revision, 1);
});

test('invalid hours, incomplete setup, staff and inactive managers cannot change a tenant', async () => {
  const f = fixture();
  await assert.rejects(f.save('hours', { days: { 1: { isOpen: true, windows: [{ start: '18:00', end: '09:00' }] } } }, 0), /invalid_request/);
  await assert.rejects(f.save('complete', { confirmed: true }, 0), /setup_incomplete/);
  await assert.rejects(f.save('services', { items: [] }, 0), /services_required/);
  f.rows.get('kullanicilar/admin').durum = ' PASİF ';
  await assert.rejects(f.save('team', { confirmed: true }, 0), /forbidden/);
  assert.equal(f.rows.get('kurumlar/org1').onboarding, undefined);
  assert.throws(() => validateSetup({ orgId: '../other' }), /invalid_request/);
});
