import test from 'node:test';
import assert from 'node:assert/strict';
import { createAiToolService } from '../server/ai_tools.js';

const at = (iso) => new Date(iso);

function fixture() {
  const rows = new Map([
    ['kullanicilar/admin', { uid: 'u1', kurumkodu: 'org1', rol: 'YÖNETİCİ', durum: 'aktif' }],
    ['kullanicilar/staff', { uid: 'u2', kurumkodu: 'org1', rol: 'PERSONEL', durum: 'aktif', yetkiler: ['can_search_students'] }],
    ['kullanicilar/plain', { uid: 'u3', kurumkodu: 'org1', rol: 'PERSONEL', durum: 'aktif', yetkiler: [] }],
    ['kullanicilar/other', { uid: 'u4', kurumkodu: 'org2', rol: 'YÖNETİCİ', durum: 'aktif' }],
    ['kurumlar/org1', { kurumadi: 'Salon', bookingEnabled: true, slug: 'salon', bookingSettings: { aiAssistantEnabled: false },
      workingHours: { 1: { isOpen: true, windows: [{ start: '09:00', end: '18:00' }] } }, privateSecret: 'must-not-leak' }],
    ['kurumlar/org1/danisanlar/d1', { adi: 'Ayşe', soyadi: 'Yılmaz', telefon: '+905551112233', bakiye: -250, aciklama: 'özel not' }],
    ['kurumlar/org1/danisanlar/d2', { adi: 'Işıl', soyadi: 'Demir', telefon: '05559998877', arsivlendi: true }],
    ['kurumlar/org1/danisanlar/d1/paketler/p1', { paketAdi: 'Lazer 6 seans', suresiz: true,
      islemler: [{ operationName: 'Lazer', seansSayisi: 6, yapilanSeans: 2 }] }],
    ['kurumlar/org1/danisanlar/d1/paketler/p2', { paketAdi: 'Eski', suresiz: true,
      islemler: [{ operationName: 'Bakım', seansSayisi: 1, yapilanSeans: 1 }] }],
    ['kurumlar/org1/rezervasyonlar/r1', { customerId: 'd1', customerName: 'Ayşe Yılmaz', date: at('2026-11-26T09:00:00Z'),
      startMinutes: 720, endMinutes: 780, operationName: 'Lazer', assignedUserId: 'admin', assignedUserName: 'Yönetici' }],
    ['kurumlar/org1/rezervasyonlar/r2', { customerId: 'd1', customerName: 'Ayşe Yılmaz', date: at('2026-11-26T12:00:00Z'),
      startMinutes: 900, endMinutes: 930, operationName: 'Bakım', assignedUserId: 'staff', status: 'iptal' }],
    ['kurumlar/org1/islemKategorileri/c1', { adi: 'Epilasyon' }],
    ['kurumlar/org1/islemKategorileri/c1/islemler/s1', { adi: 'Lazer', sureDakika: 45, fiyat: 900, onlineAktif: true }],
    ['kurumlar/org1/mekanlar/m1', { adi: 'Oda 1' }],
  ]);
  const value = (v) => (v?.toDate ? v.toDate().getTime() : v instanceof Date ? v.getTime() : v);
  const match = (data, [k, op, v]) => op === '==' ? data?.[k] === v
    : op === '>=' ? value(data?.[k]) >= value(v) : value(data?.[k]) < value(v);
  const snap = (path) => ({ id: path.split('/').at(-1), exists: rows.has(path), ref: ref(path), data: () => structuredClone(rows.get(path)) });
  function ref(path, filters = [], count = Infinity) {
    return { path, collection: (n) => ref(`${path}/${n}`), doc: (id) => ref(`${path}/${id}`),
      where: (k, op, v) => ref(path, [...filters, [k, op, v]], count), limit: (n) => ref(path, filters, n),
      async get() {
        if (path.split('/').length % 2 === 0) return snap(path);
        const docs = [...rows.keys()].filter((p) => p.startsWith(path + '/') && p.split('/').length === path.split('/').length + 1
          && filters.every((f) => match(rows.get(p), f))).slice(0, count).map(snap);
        return { docs, size: docs.length, empty: !docs.length };
      } };
  }
  const service = createAiToolService({ db: () => ({ collection: (n) => ref(n) }),
    auth: () => ({ async verifyIdToken(token) { if (!['u1', 'u2', 'u3', 'u4'].includes(token)) throw Error('bad'); return { uid: token }; } }) });
  const call = (uid, tool, args = {}, tenantId = 'org1') =>
    service.run({ headers: { authorization: `Bearer ${uid}` } }, { tenantId, tool, args });
  return { call };
}

test('customer search masks phones, skips archived records and needs the search permission', async () => {
  const { call } = fixture();
  const found = await call('u2', 'danisan_ara', { sorgu: 'ayse' });
  assert.deepEqual(found.result.sonuclar, [{ id: 'd1', ad: 'Ayşe Yılmaz', telefon: '••2233' }]);
  assert.equal((await call('u1', 'danisan_ara', { sorgu: 'isil' })).result.toplam, 0);
  assert.equal((await call('u1', 'danisan_ara', { sorgu: '2233' })).result.sonuclar[0].id, 'd1');
  await assert.rejects(call('u3', 'danisan_ara', { sorgu: 'ayse' }), /forbidden/);
  await assert.rejects(call('u1', 'danisan_ara', { sorgu: 'a' }), /invalid_arguments/);
});

test('customer summary lists active packages and upcoming visits without notes; balance needs price permission', async () => {
  const { call } = fixture();
  const manager = (await call('u1', 'danisan_ozeti', { danisanId: 'd1' })).result;
  assert.equal(manager.bakiyeTL, -250);
  assert.deepEqual(manager.aktifPaketler.map((p) => p.ad), ['Lazer 6 seans']);
  assert.equal(manager.aktifPaketler[0].islemler[0].kalan, 4);
  assert.equal(manager.gecmisPaketSayisi, 1);
  assert.equal(JSON.stringify(manager).includes('özel not'), false);
  assert.equal(JSON.stringify(manager).includes('5551112233'), false);
  const staff = (await call('u3', 'danisan_ozeti', { danisanId: 'd1' })).result;
  assert.equal('bakiyeTL' in staff, false);
  await assert.rejects(call('u1', 'danisan_ozeti', { danisanId: '../x' }), /invalid_arguments/);
});

test('day schedule is limited to own appointments without the view-all permission', async () => {
  const { call } = fixture();
  const all = (await call('u1', 'randevulari_listele', { tarih: '2026-11-26' })).result;
  assert.equal(all.aktifRandevuSayisi, 1);
  assert.equal(all.iptalSayisi, 1);
  assert.equal(all.randevular[0].baslangic, '12:00');
  const own = (await call('u2', 'randevulari_listele', { tarih: '2026-11-26' })).result;
  assert.deepEqual(own.randevular.map((r) => r.id), ['r2']);
  assert.equal(own.kapsam, 'yalnız size atanan randevular');
  assert.equal((await call('u1', 'randevulari_listele', { tarih: '2026-11-27' })).result.randevular.length, 0);
});

test('services hide prices without permission; org status is manager-only and leaks nothing else', async () => {
  const { call } = fixture();
  assert.equal((await call('u1', 'hizmetleri_listele')).result.hizmetler[0].fiyatTL, 900);
  assert.equal('fiyatTL' in (await call('u3', 'hizmetleri_listele')).result.hizmetler[0], false);
  const status = (await call('u1', 'kurum_durumu')).result;
  assert.equal(status.onlineRandevuAcik, true);
  assert.equal(status.onlineHizmetSayisi, 1);
  assert.equal(status.calismaSaatleri[0], 'Pazartesi: 09:00-18:00');
  assert.equal(JSON.stringify(status).includes('must-not-leak'), false);
  await assert.rejects(call('u3', 'kurum_durumu'), /forbidden/);
});

test('tenant isolation, unknown tools and bad tokens are rejected', async () => {
  const { call } = fixture();
  await assert.rejects(call('u4', 'hizmetleri_listele'), /forbidden/);
  await assert.rejects(call('u1', 'hizmetleri_listele', {}, 'org2'), /forbidden/);
  await assert.rejects(call('u1', 'randevu_sil'), /unknown_tool/);
  await assert.rejects(call('u1', 'toString'), /unknown_tool/);
  await assert.rejects(call('bad', 'hizmetleri_listele'), /unauthorized/);
});
