import test from 'node:test';
import assert from 'node:assert/strict';

const enabled = Boolean(process.env.FIRESTORE_EMULATOR_HOST);
const project = 'demo-kurum';
const base = `http://${process.env.FIRESTORE_EMULATOR_HOST}/v1/projects/${project}/databases/(default)/documents`;
function token(uid, staffDocId) {
  const encode = (value) => Buffer.from(JSON.stringify(value)).toString('base64url');
  return `${encode({ alg: 'none', typ: 'JWT' })}.${encode({ aud: project, iss: `https://securetoken.google.com/${project}`,
    sub: uid, user_id: uid, iat: Math.floor(Date.now() / 1000), exp: Math.floor(Date.now() / 1000) + 3600,
    firebase: { sign_in_provider: 'custom' }, staffDocId })}.`;
}
const fields = (data) => Object.fromEntries(Object.entries(data).map(([key, value]) => [key,
  typeof value === 'boolean' ? { booleanValue: value } : Array.isArray(value) ? { arrayValue: { values: value.map((item) => ({ stringValue: item })) } } : { stringValue: value }]));
const write = (path, data, auth = 'owner') => fetch(`${base}/${path}`, {
  method: 'PATCH', headers: { 'Content-Type': 'application/json', ...(auth ? { Authorization: `Bearer ${auth}` } : {}) }, body: JSON.stringify({ fields: fields(data) }),
});
const read = (path, auth) => fetch(`${base}/${path}`, { headers: auth ? { Authorization: `Bearer ${auth}` } : {} });

test('private data is isolated by institution and user cannot elevate privileges', { skip: !enabled }, async () => {
  await write('kullanicilar/a', { uid: 'uid-a', kurumkodu: 'org-a', rol: 'PERSONEL', durum: 'aktif', yetkiler: [] });
  await write('kullanicilar/b', { uid: 'uid-b', kurumkodu: 'org-b', rol: 'YÖNETİCİ', durum: 'aktif', yetkiler: [] });
  await write('kurumlar/org-a/danisanlar/c', { adi: 'Private A', kurumId: 'org-a' });
  await write('kurumlar/org-b/danisanlar/c', { adi: 'Private B', kurumId: 'org-b' });
  const a = token('uid-a', 'a');
  assert.equal((await read('kurumlar/org-a/danisanlar/c')).status, 403);
  assert.equal((await read('kurumlar/org-a/danisanlar/c', a)).status, 200);
  assert.equal((await read('kurumlar/org-b/danisanlar/c', a)).status, 403);
  assert.equal((await write('kullanicilar/a', { uid: 'uid-a', kurumkodu: 'org-a', rol: 'YÖNETİCİ', durum: 'aktif' }, a)).status, 403);
  assert.equal((await read('kurumlar/org-a/danisanlar/c', token('uid-a', 'b'))).status, 403);
  await write('kullanicilar/a', { uid: 'uid-a', kurumkodu: 'org-a', rol: 'PERSONEL', durum: 'pasif' });
  assert.equal((await read('kurumlar/org-a/danisanlar/c', a)).status, 403);
  await write('serverSecrets/ai', { geminiApiKey: 'test-only' });
  assert.equal((await read('serverSecrets/ai', token('uid-b', 'b'))).status, 403);
  assert.equal((await write('kurumlar/org-a/rezervasyonlar/x', { customerId: 'fake' }, '')).status, 403);
});

test('salary records are private and staff edit only their own contact fields', { skip: !enabled }, async () => {
  await write('kullanicilar/m', { uid: 'uid-m', kurumkodu: 'org-p', rol: 'YÖNETİCİ', durum: 'aktif', yetkiler: [] });
  await write('kullanicilar/s', { uid: 'uid-s', kurumkodu: 'org-p', rol: 'ÇALIŞAN', durum: 'aktif', yetkiler: [] });
  await write('kullanicilar/t', { uid: 'uid-t', kurumkodu: 'org-p', rol: 'ÇALIŞAN', durum: 'aktif', yetkiler: [] });
  await write('kullanicilar/s/ozel/maas', { not: 'private' });
  await write('kullanicilar/s/izinler/i1', { tur: 'yillik' });
  const m = token('uid-m', 'm'), s = token('uid-s', 's'), t = token('uid-t', 't');
  assert.equal((await read('kullanicilar/s/ozel/maas', m)).status, 200);
  assert.equal((await read('kullanicilar/s/ozel/maas', s)).status, 200);
  assert.equal((await read('kullanicilar/s/ozel/maas', t)).status, 403);
  assert.equal((await read('kullanicilar/s/izinler/i1', t)).status, 200);
  assert.equal((await fetch(`${base}/kullanicilar/s?updateMask.fieldPaths=telefon`, {
    method: 'PATCH', headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${s}` },
    body: JSON.stringify({ fields: { telefon: { stringValue: '+905' } } }) })).status, 200);
  assert.equal((await fetch(`${base}/kullanicilar/t?updateMask.fieldPaths=uid`, {
    method: 'PATCH', headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${m}` },
    body: JSON.stringify({ fields: { uid: { stringValue: 'someone-else' } } }) })).status, 403);
});

test('staff without reservation edit rights may only mark a WhatsApp reminder', { skip: !enabled }, async () => {
  await write('kullanicilar/w', { uid: 'uid-w', kurumkodu: 'org-w', rol: 'ÇALIŞAN', durum: 'aktif', yetkiler: [] });
  await write('kurumlar/org-w/rezervasyonlar/r1', { customerId: 'c1' });
  const w = token('uid-w', 'w');
  const patch = (field, value) => fetch(`${base}/kurumlar/org-w/rezervasyonlar/r1?updateMask.fieldPaths=${field}`, {
    method: 'PATCH', headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${w}` },
    body: JSON.stringify({ fields: { [field]: value } }) });
  assert.equal((await patch('whatsappHatirlatma', { mapValue: { fields: { count: { integerValue: '1' } } } })).status, 200);
  assert.equal((await patch('customerId', { stringValue: 'other' })).status, 403);
});

test('WhatsApp conversations are read by managers and permitted staff, written only by the backend', { skip: !enabled }, async () => {
  await write('kullanicilar/wm', { uid: 'uid-wm', kurumkodu: 'org-wa', rol: 'YÖNETİCİ', durum: 'aktif', yetkiler: [] });
  await write('kullanicilar/wp', { uid: 'uid-wp', kurumkodu: 'org-wa', rol: 'ÇALIŞAN', durum: 'aktif', yetkiler: ['can_manage_whatsapp_messages'] });
  await write('kullanicilar/wn', { uid: 'uid-wn', kurumkodu: 'org-wa', rol: 'ÇALIŞAN', durum: 'aktif', yetkiler: [] });
  await write('kurumlar/org-wa/whatsappKonusmalar/905321234567', { name: 'Ayşe' });
  await write('kurumlar/org-wa/whatsappKonusmalar/905321234567/mesajlar/m1', { text: 'Merhaba' });
  const conversation = 'kurumlar/org-wa/whatsappKonusmalar/905321234567';
  for (const [user, allowed] of [[token('uid-wm', 'wm'), 200], [token('uid-wp', 'wp'), 200], [token('uid-wn', 'wn'), 403]]) {
    assert.equal((await read(conversation, user)).status, allowed);
    assert.equal((await read(`${conversation}/mesajlar/m1`, user)).status, allowed);
  }
  assert.equal((await write(conversation, { name: 'X' }, token('uid-wm', 'wm'))).status, 403);
  assert.equal((await write(`${conversation}/mesajlar/m2`, { text: 'sahte' }, token('uid-wp', 'wp'))).status, 403);
});
