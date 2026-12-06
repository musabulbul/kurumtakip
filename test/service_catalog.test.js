import test from 'node:test';
import assert from 'node:assert/strict';
import { createServiceCatalog, validateCatalog } from '../server/service_catalog.js';

function fixture() {
  const rows = new Map([
    ['kullanicilar/admin', { uid: 'admin', kurumkodu: 'mebs', rol: 'YÖNETİCİ', ustyonetici: 'admin' }],
    ['kullanicilar/manager', { uid: 'manager', kurumkodu: 'org1', rol: 'YÖNETİCİ' }],
    ['kullanicilar/left', { uid: 'left', kurumkodu: 'org1', rol: 'PERSONEL', durum: 'ayrıldı' }],
  ]);
  const doc = (path) => ({
    path,
    async get() { return { exists: rows.has(path), data: () => structuredClone(rows.get(path)) }; },
  });
  const db = {
    collection: (name) => ({
      doc: (id) => doc(`${name}/${id}`),
      where: (key, _, value) => ({ limit: () => ({ async get() {
        const docs = [...rows.entries()].filter(([p, d]) => p.startsWith(name + '/') && d[key] === value)
          .map(([p, d]) => ({ id: p, data: () => structuredClone(d) }));
        return { docs };
      } }) }),
    }),
    async runTransaction(fn) {
      const writes = [];
      await fn({ get: (ref) => ref.get(), set: (ref, data) => writes.push([ref.path, data]) });
      for (const [p, d] of writes) rows.set(p, structuredClone(d));
    },
  };
  const auth = () => ({ async verifyIdToken(token) {
    if (!['admin', 'manager', 'left'].includes(token)) throw Error('bad');
    return { uid: token };
  } });
  const catalog = createServiceCatalog({ db: () => db, auth });
  const req = (uid, body = {}) => ({ headers: { authorization: `Bearer ${uid}` }, body });
  return { catalog, rows, req };
}

const sector = (over = {}) => ({
  id: 'hair', label: 'Kuaför', keywords: ['kuaför', 'Saç'],
  categories: [{ name: 'Saç kesimi', services: [{ name: 'Saç kesimi', minutes: 45 }, { name: 'Fön', minutes: 30 }] }],
  ...over,
});

test('catalog is empty until a platform admin saves; then every active staff reads it', async () => {
  const f = fixture();
  assert.deepEqual(await f.catalog.read(f.req('manager')), { ok: true, version: 0, sectors: null });
  const saved = await f.catalog.save(f.req('admin', { expectedVersion: 0, sectors: [sector()] }));
  assert.equal(saved.version, 1);
  assert.deepEqual(saved.sectors[0].keywords, ['kuaför', 'saç']);
  const read = await f.catalog.read(f.req('manager'));
  assert.equal(read.version, 1);
  assert.equal(read.sectors[0].categories[0].services[1].name, 'Fön');
  assert.equal(f.rows.get('sistem/hizmetKatalogu').updatedBy, 'admin');
});

test('only platform admins save; stale versions and departed staff are refused', async () => {
  const f = fixture();
  await assert.rejects(f.catalog.save(f.req('manager', { expectedVersion: 0, sectors: [sector()] })), /forbidden/);
  await assert.rejects(f.catalog.read(f.req('left')), /forbidden/);
  await assert.rejects(f.catalog.read(f.req('nobody')), /unauthorized/);
  await f.catalog.save(f.req('admin', { expectedVersion: 0, sectors: [sector()] }));
  await assert.rejects(f.catalog.save(f.req('admin', { expectedVersion: 0, sectors: [] })), /revision_conflict/);
  assert.equal((await f.catalog.read(f.req('admin'))).sectors.length, 1);
});

test('catalog shape is validated', () => {
  const bad = [
    'x',
    [sector({ id: 'Bad Id' })],
    [sector(), sector()],
    [sector({ label: '' })],
    [sector({ keywords: ['a', 'A'] })],
    [sector({ categories: [{ name: 'X', services: [{ name: 'Y', minutes: 2 }] }] })],
    [sector({ categories: [{ name: 'X', services: [{ name: 'Y', minutes: 30.5 }] }] })],
    [sector({ categories: [{ name: 'X', services: [{ name: 'Y', minutes: 30 }, { name: 'y', minutes: 40 }] }] })],
    [sector({ categories: [{ name: 'x'.repeat(81), services: [] }] })],
  ];
  for (const b of bad) assert.throws(() => validateCatalog(b), /invalid_request/, JSON.stringify(b).slice(0, 80));
  assert.equal(validateCatalog([]).length, 0);
});
