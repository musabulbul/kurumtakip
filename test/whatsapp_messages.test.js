import test from 'node:test';
import assert from 'node:assert/strict';
import { TEMPLATES, NOTE_TEMPLATES, orgNote, sendReservationTemplate, templateDefinitions, reservationParams, birthdayParams, whatsappPhone, sendTemplate,
  notifyReservation, orgWhatsApp } from '../server/whatsapp_messages.js';

test('templates follow Meta rules: numbered, separated variables, not at start or end, examples match', () => {
  for (const template of [...Object.values(TEMPLATES), ...Object.values(NOTE_TEMPLATES)]) {
    const vars = [...template.body.matchAll(/\{\{(\d+)\}\}/g)].map((m) => Number(m[1]));
    assert.deepEqual(vars, vars.map((_, i) => i + 1), `${template.name}: sequential variables`);
    assert.equal(template.example.length, vars.length, `${template.name}: one example per variable`);
    assert.doesNotMatch(template.body.trim(), /^\{\{|\}\}$/, `${template.name}: no variable at start/end`);
    assert.doesNotMatch(template.body, /\}\}\s*\{\{/, `${template.name}: no adjacent variables`);
    assert.match(template.name, /^[a-z0-9_]+$/);
  }
  const names = templateDefinitions().map((t) => t.name);
  assert.deepEqual(names, ['randevu_bilgi', 'randevu_hatirlatma', 'randevu_degisiklik', 'dogum_gunu',
    'randevu_bilgi_not', 'randevu_hatirlatma_not', 'randevu_degisiklik_not', 'giris_kodu']);
  for (const template of Object.values(NOTE_TEMPLATES)) assert.match(template.body, /\nNot: \{\{6\}\}\n/);
});

test('parameters are never empty and fall back sensibly', () => {
  const reservation = { date: new Date('2026-12-08T12:30:00Z'), operations: [{ operationName: 'Lazer' }, { operationName: 'Lazer' }] };
  assert.deepEqual(reservationParams({ customer: { adi: 'Ayşe Nur' }, reservation, orgName: 'Mebs Güzellik' }),
    ['Ayşe', 'Lazer', '08.12.2026', '15:30', 'Mebs Güzellik']);
  const bare = reservationParams({ customer: {}, reservation: { date: reservation.date }, orgName: '' });
  assert.deepEqual(bare, ['Değerli müşterimiz', 'Kurumumuz', '08.12.2026', '15:30', 'Kurumumuz']);
  assert.deepEqual(birthdayParams({ customer: { adi: 'Ali' }, orgName: 'X\nY' }), ['Ali', 'X Y']);
});

test('phone numbers become international mobile numbers', () => {
  assert.equal(whatsappPhone('+90 555 111 22 33'), '905551112233');
  assert.equal(whatsappPhone('05551112233'), '905551112233');
  assert.equal(whatsappPhone('0212 111 22 33'), null);
});

test('a template message carries the body parameters', async () => {
  let request;
  await sendTemplate({ credentials: { phoneNumberId: 'pn', accessToken: 't' }, to: '905551112233',
    template: TEMPLATES.change, params: ['a', 'b', 'c', 'd', 'e'],
    fetchImpl: async (url, init) => { request = { url, body: JSON.parse(init.body), auth: init.headers.Authorization }; return { ok: true }; } });
  assert.match(request.url, /\/pn\/messages$/);
  assert.equal(request.auth, 'Bearer t');
  assert.equal(request.body.template.name, 'randevu_degisiklik');
  assert.equal(request.body.template.language.code, 'tr');
  assert.deepEqual(request.body.template.components[0].parameters.map((p) => p.text), ['a', 'b', 'c', 'd', 'e']);
});

function fakeDb(rows) {
  const doc = (path) => ({
    async get() { return { exists: rows.has(path), data: () => rows.get(path) }; },
    collection: (name) => ({ doc: (id) => doc(`${path}/${name}/${id}`) }),
  });
  return {
    collection: (name) => ({ doc: (id) => doc(`${name}/${id}`) }),
    async runTransaction(fn) {
      return fn({ async get(ref) { return ref.get(); }, set(ref, value) { rows.set('tx', value); } });
    },
  };
}

test('reservation notices go out only with automatic WhatsApp and a mobile number', async () => {
  const rows = new Map([['kurumlar/o/danisanlar/c1', { adi: 'Ayşe', telefon: '05551112233' }],
    ['kurumlar/o/danisanlar/c2', { adi: 'Ali', telefon: '02121112233' }]]);
  const sent = [];
  const sender = { credentials: { phoneNumberId: 'pn', accessToken: 't' }, orgName: 'Mebs' };
  const fetchImpl = async (_url, init) => { sent.push(JSON.parse(init.body)); return { ok: true }; };
  const reservation = { customerId: 'c1', date: new Date('2026-12-08T12:30:00Z'), operationName: 'Lazer' };
  assert.deepEqual(await notifyReservation(fakeDb(rows), 'o', 'reservation', reservation, { sender: null, fetchImpl }),
    { sent: false, reason: 'whatsapp_unavailable' });
  assert.deepEqual(await notifyReservation(fakeDb(rows), 'o', 'reservation', reservation, { sender, fetchImpl }), { sent: true });
  assert.equal(sent[0].template.name, 'randevu_bilgi');
  assert.equal(sent[0].to, '905551112233');
  assert.deepEqual(await notifyReservation(fakeDb(rows), 'o', 'change', { ...reservation, customerId: 'c2' }, { sender, fetchImpl }),
    { sent: false, reason: 'no_phone' });
  const failing = async () => ({ ok: false, status: 400, json: async () => ({ error: { message: 'bad' } }) });
  assert.deepEqual(await notifyReservation(fakeDb(rows), 'o', 'reminder', reservation, { sender, fetchImpl: failing }),
    { sent: false, reason: 'send_failed' });
});

test('automatic WhatsApp needs the AI add-on and a connected number with credentials', async () => {
  const future = new Date('2027-06-01T00:00:00Z');
  const base = (account) => fakeDb(new Map([
    ['kurumHesaplari/o', account],
    ['serverSecrets/whatsapp_o', { phoneNumberId: 'pn', accessToken: 't' }],
  ]));
  const org = { kurumadi: 'Mebs', bitisTarihi: '01.06.2027' };
  const now = new Date('2026-12-06T10:00:00Z');
  const connected = { channels: { whatsapp: { status: 'connected' } }, aiAddon: { endsAt: future } };
  assert.equal((await orgWhatsApp(base(connected), 'o', { org, now, env: {} }))?.orgName, 'Mebs');
  assert.equal(await orgWhatsApp(base({ ...connected, aiAddon: null }), 'o', { org, now, env: {} }), null);
  assert.equal(await orgWhatsApp(base({ ...connected, channels: { whatsapp: { status: 'requested' } } }), 'o', { org, now, env: {} }), null);
});

test('the organization note is one short line and selects the note template, falling back when not approved', async () => {
  assert.equal(orgNote({ settings: { messageSettings: { whatsappNote: '  Lütfen\n10 dk önce   gelin. ' } } }), 'Lütfen 10 dk önce gelin.');
  assert.equal(orgNote({}), '');
  assert.equal(orgNote({ settings: { messageSettings: { whatsappNote: 'x'.repeat(400) } } }).length, 150);

  const calls = [];
  const sender = { credentials: { phoneNumberId: 'pn', accessToken: 't' },
    orgData: { settings: { messageSettings: { whatsappNote: 'Lütfen 10 dk önce gelin.' } } } };
  const params = ['Ayşe', 'Lazer', '08.12.2026', '15:30', 'Mebs'];
  await sendReservationTemplate({ sender, kind: 'reminder', to: '905551112233', params,
    fetchImpl: async (_u, init) => { calls.push(JSON.parse(init.body).template); return { ok: true }; } });
  assert.equal(calls[0].name, 'randevu_hatirlatma_not');
  assert.equal(calls[0].components[0].parameters[5].text, 'Lütfen 10 dk önce gelin.');

  calls.length = 0;
  await sendReservationTemplate({ sender, kind: 'reminder', to: '905551112233', params,
    fetchImpl: async (_u, init) => {
      const template = JSON.parse(init.body).template;
      calls.push(template);
      return template.name.endsWith('_not') ? { ok: false, status: 404, json: async () => ({}) } : { ok: true };
    } });
  assert.deepEqual(calls.map((t) => t.name), ['randevu_hatirlatma_not', 'randevu_hatirlatma']);
  assert.equal(calls[1].components[0].parameters.length, 5);

  calls.length = 0;
  await sendReservationTemplate({ sender: { ...sender, orgData: {} }, kind: 'change', to: '905551112233', params,
    fetchImpl: async (_u, init) => { calls.push(JSON.parse(init.body).template); return { ok: true }; } });
  assert.deepEqual(calls.map((t) => t.name), ['randevu_degisiklik']);
});
