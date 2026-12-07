import test from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import {
  buildSystemPrompt, calendarLines, createTools, historyToContents, runAssistant, PENDING_LIFETIME_MS,
} from '../server/whatsapp_ai.js';
import { localPhone, messageText, parseWebhook, verifySignature } from '../server/whatsapp_inbox.js';
import { renderTemplate } from '../server/whatsapp_conversations.js';
import { TEMPLATES } from '../server/whatsapp_messages.js';

const NOW = new Date('2026-12-07T09:00:00Z'); // Monday 12:00 in Istanbul
const services = [
  { id: 's1', name: 'Lazer Epilasyon', durationMinutes: 30, mekanIds: ['m1'], personelBilgi: [{ id: 'p1', ad: 'Ece Kaya' }] },
  { id: 's2', name: 'Cilt Bakımı', durationMinutes: 60, mekanIds: [] },
];

function fakeApi(overrides = {}) {
  const calls = [];
  const api = {
    availability: async (body) => { calls.push(['availability', body]); return { ok: true, slots: [
      { start: '2026-12-08T07:00:00.000Z', end: '2026-12-08T07:30:00.000Z', mekanId: 'm1' },
      { start: '2026-12-08T07:30:00.000Z', end: '2026-12-08T08:00:00.000Z', mekanId: 'm1' },
    ] }; },
    customer: async () => ({ id: 'c1', fullName: 'Ayşe Yılmaz', phone: '5321234567' }),
    saveCustomer: async (name) => { calls.push(['saveCustomer', name]); return { ok: true }; },
    records: async (kind) => (kind === 'reservations' ? [
      { id: 'r-past', date: '2026-12-01T07:00:00.000Z', operationName: 'Lazer Epilasyon', status: 'online' },
      { id: 'r-next', date: '2026-12-10T08:00:00.000Z', operationName: 'Cilt Bakımı', status: 'online', locationName: 'Oda 1' },
      { id: 'r-cancelled', date: '2026-12-11T08:00:00.000Z', operationName: 'Cilt Bakımı', status: 'iptal' },
    ] : [{ id: 'k1', paketAdi: '6 Seans Lazer', suresiz: true, islemler: [{ operationName: 'Lazer Epilasyon', seansSayisi: 6, yapilanSeans: 2 }] }]),
    create: async (body) => { calls.push(['create', body]); return { ok: true, bookingId: 'b1' }; },
    cancel: async (id) => { calls.push(['cancel', id]); return { ok: true }; },
    ...overrides,
  };
  return { api, calls };
}

function tools({ inboundId = 'msg-1', state, api, bookingPossible = true, now = () => NOW, handoff = async () => {} } = {}) {
  const saved = [];
  const run = createTools({ api, orgId: 'o1', services, settings: { cancelHoursBefore: 2 }, state, inboundId,
    bookingPossible, now, handoff, save: async (patch) => { saved.push(patch); } });
  return { run, saved };
}

test('webhook signatures are checked against the app secret', () => {
  const body = Buffer.from('{"entry":[]}');
  const sign = (secret) => `sha256=${crypto.createHmac('sha256', secret).update(body).digest('hex')}`;
  assert.equal(verifySignature(body, sign('app-secret'), ['app-secret']), true);
  assert.equal(verifySignature(body, sign('app-secret'), [undefined, 'other', 'app-secret']), true);
  assert.equal(verifySignature(body, sign('wrong'), ['app-secret']), false);
  assert.equal(verifySignature(body, 'sha256=zz', ['app-secret']), false);
  assert.equal(verifySignature(body, sign('app-secret'), [undefined, '']), false, 'no secret configured: rejected');
});

test('webhook payloads become messages and delivery receipts', () => {
  const { messages, statuses } = parseWebhook({ entry: [{ changes: [{ field: 'messages', value: {
    metadata: { phone_number_id: '111' },
    contacts: [{ wa_id: '905321234567', profile: { name: 'Ayşe' } }],
    messages: [
      { id: 'w1', from: '905321234567', timestamp: '1765098000', type: 'text', text: { body: 'Merhaba' } },
      { id: 'w2', from: '905321234567', timestamp: '1765098001', type: 'image', image: { caption: 'şu bölge' } },
      { id: 'w3', from: 'not-a-number', type: 'text', text: { body: 'x' } },
    ],
    statuses: [{ id: 'out-1', recipient_id: '905321234567', status: 'read' }],
  } }] }] });
  assert.deepEqual(messages.map((m) => [m.id, m.name, m.type, m.text]),
    [['w1', 'Ayşe', 'text', 'Merhaba'], ['w2', 'Ayşe', 'image', '[Görsel] şu bölge']]);
  assert.deepEqual(statuses, [{ phoneNumberId: '111', id: 'out-1', waId: '905321234567', status: 'read', error: '' }]);
  assert.deepEqual(messageText({ type: 'button', button: { text: 'Onaylıyorum' } }), { type: 'button', text: 'Onaylıyorum' });
});

test('only Turkish mobile numbers can book', () => {
  assert.equal(localPhone('905321234567'), '5321234567');
  assert.equal(localPhone('902161234567'), null);
  assert.equal(localPhone('4915112345678'), null);
});

test('history keeps turn order, labels staff and template messages and starts with the customer', () => {
  const contents = historyToContents([
    { direction: 'out', from: 'system', text: 'Randevunuzu hatırlatırız' },
    { direction: 'in', from: 'customer', text: 'Merhaba' },
    { direction: 'in', from: 'customer', text: 'yarın gelemeyeceğim' },
    { direction: 'out', from: 'staff', text: 'Tamam, iptal ettim' },
    { direction: 'out', from: 'ai', text: '' },
  ]);
  assert.deepEqual(contents, [
    { role: 'user', parts: [{ text: 'Merhaba\nyarın gelemeyeceğim' }] },
    { role: 'model', parts: [{ text: '(Personel) Tamam, iptal ettim' }] },
  ]);
});

test('the prompt carries the calendar, the services and who is writing', () => {
  const lines = calendarLines(NOW, 3);
  assert.deepEqual(lines, ['2026-12-07 Pazartesi (bugün)', '2026-12-08 Salı (yarın)', '2026-12-09 Çarşamba']);
  const profile = { name: 'Mebs Güzellik', slug: 'mebs', workingHours: { 1: { isOpen: true, windows: [{ start: '09:00', end: '18:00' }] } },
    bookingSettings: { showServicePrices: false, allowStaffSelection: true, aiExtraContext: 'Otopark var.' } };
  const prompt = buildSystemPrompt({ profile, services: [{ ...services[0], price: 500 }], customer: { fullName: 'Ayşe Yılmaz' },
    bookingPossible: true, now: NOW });
  assert.match(prompt, /kayıtlı müşteri: Ayşe Yılmaz/);
  assert.match(prompt, /Ece Kaya \(id: p1\)/);
  assert.match(prompt, /randevu\.mebs\.com\.tr\/mebs/);
  assert.match(prompt, /Otopark var\./);
  assert.match(prompt, /Pazartesi: 09:00-18:00/);
  assert.doesNotMatch(prompt, /500 TL/, 'prices hidden unless the organization shows them');
  assert.match(buildSystemPrompt({ profile, services, bookingPossible: false, now: NOW }), /Türkiye cep telefonu değil/);
});

test('a booking is created only when the customer answers the summary', async () => {
  const { api, calls } = fakeApi();
  const state = { customer: await api.customer(), pending: null };
  const first = tools({ inboundId: 'msg-1', state, api });
  const summary = await first.run('randevu_hazirla', { hizmet_adi: 'lazer', tarih: '2026-12-08', saat: '10:30', personel_id: 'p1' });
  assert.deepEqual(summary.ozet, { hizmet: 'Lazer Epilasyon', tarih: '08.12.2026', saat: '10:30', personel: 'Ece Kaya' });
  assert.equal(first.saved[0].pending.inboundId, 'msg-1');

  // The model may not confirm in the same turn it proposed.
  assert.match((await first.run('randevu_onayla')).hata, /onayı henüz gelmedi/);
  assert.equal(calls.some(([name]) => name === 'create'), false);

  const answer = tools({ inboundId: 'msg-2', state, api });
  assert.equal((await answer.run('randevu_onayla')).basarili, true);
  const [, body] = calls.find(([name]) => name === 'create');
  assert.equal(body.customerId, 'c1');
  assert.equal(body.serviceId, 's1');
  assert.equal(body.startTime, '2026-12-08T07:30:00.000Z');
  assert.equal(body.staffId, 'p1');
  assert.equal(body.mekanId, 'm1');
  assert.equal(body.source, 'whatsapp', 'no second confirmation template');
  assert.equal(body.requestId, first.saved[0].pending.id, 'retries do not double-book');
  assert.deepEqual(answer.saved.at(-1), { pending: null });
  assert.match((await answer.run('randevu_onayla')).hata, /Onaylanacak bir işlem yok/);
});

test('a time that is not free, an old summary or a booking error is reported', async () => {
  const { api } = fakeApi({ create: async () => ({ ok: false, error: 'slot_not_available' }) });
  const state = { customer: await api.customer(), pending: null };
  const busy = await tools({ state, api }).run('randevu_hazirla', { hizmet_adi: 'Lazer Epilasyon', tarih: '2026-12-08', saat: '15:00' });
  assert.deepEqual(busy.musait_saatler, ['10:00', '10:30']);

  await tools({ state, api }).run('randevu_hazirla', { hizmet_adi: 'Lazer Epilasyon', tarih: '2026-12-08', saat: '10:00' });
  const late = () => new Date(NOW.getTime() + PENDING_LIFETIME_MS + 1000);
  assert.match((await tools({ inboundId: 'msg-2', state, api, now: late }).run('randevu_onayla')).hata, /süresi doldu/);
  assert.match((await tools({ inboundId: 'msg-2', state, api }).run('randevu_onayla')).hata, /az önce doldu/);
});

test('a new customer is registered with first and last name before booking', async () => {
  let customer = null;
  const { api, calls } = fakeApi({ customer: async () => customer });
  const state = { customer: null, pending: null };
  const { run } = tools({ state, api });
  assert.match((await run('randevu_hazirla', { hizmet_adi: 'Cilt', tarih: '2026-12-08', saat: '10:00' })).hata, /kayıtlı değil/);
  assert.match((await run('musteri_kaydet', { ad_soyad: 'Ayşe' })).hata, /soyadı/);
  customer = { id: 'c9', fullName: 'Ayşe Demir', phone: '5321234567' };
  assert.deepEqual(await run('musteri_kaydet', { ad_soyad: '  Ayşe   Demir ' }), { basarili: true, ad_soyad: 'Ayşe Demir' });
  assert.deepEqual(calls.find(([name]) => name === 'saveCustomer'), ['saveCustomer', 'Ayşe Demir']);
  assert.equal(state.customer.id, 'c9');
});

test('a foreign number gets information but no booking', async () => {
  const { api } = fakeApi();
  const { run } = tools({ state: { customer: null, pending: null }, api, bookingPossible: false });
  assert.deepEqual((await run('musait_saatleri_getir', { hizmet_adi: 'Lazer', tarih: '2026-12-08' })).musait_saatler, ['10:00', '10:30']);
  assert.match((await run('musteri_kaydet', { ad_soyad: 'John Smith' })).hata, /WhatsApp üzerinden randevu/);
  assert.match((await run('rezervasyonlarim')).hata, /WhatsApp üzerinden randevu/);
});

test('upcoming reservations, packages and a confirmed cancellation', async () => {
  const { api, calls } = fakeApi({ cancel: async (id) => { calls.push(['cancel', id]); return { ok: false, error: 'cancellation_closed' }; } });
  const state = { customer: await api.customer(), pending: null };
  const { run } = tools({ state, api });
  assert.deepEqual((await run('rezervasyonlarim')).randevular,
    [{ id: 'r-next', hizmet: 'Cilt Bakımı', tarih: '10.12.2026', saat: '11:00', yer: 'Oda 1' }]);
  assert.deepEqual((await run('paketlerim')).paketler,
    [{ id: 'k1', ad: '6 Seans Lazer', bitis: 'süresiz', hizmetler: [{ hizmet: 'Lazer Epilasyon', sinirsiz: false, kalan: 4 }] }]);
  assert.match((await run('iptal_hazirla', { rezervasyon_id: 'r-past' })).hata, /bulunamadı/);
  assert.equal((await run('iptal_hazirla', { rezervasyon_id: 'r-next' })).ozet, 'Cilt Bakımı 10.12.2026 11:00');
  const answer = tools({ inboundId: 'msg-2', state, api });
  assert.match((await answer.run('iptal_onayla')).hata, /2 saatten az kaldığı/);
  assert.deepEqual(calls.at(-1), ['cancel', 'r-next']);
});

test('hand-off pauses the AI through the callback', async () => {
  const reasons = [];
  const { api } = fakeApi();
  const { run } = tools({ state: { customer: null, pending: null }, api, handoff: async (r) => reasons.push(r) });
  assert.equal((await run('personele_devret', { neden: 'Ödeme sorusu' })).basarili, true);
  assert.deepEqual(reasons, ['Ödeme sorusu']);
});

test('the assistant runs tools until it answers with text', async () => {
  const requests = [];
  const replies = [
    { candidates: [{ content: { parts: [{ functionCall: { name: 'musait_saatleri_getir', args: { hizmet_adi: 'Lazer', tarih: '2026-12-08' } } }] } }] },
    { candidates: [{ content: { parts: [{ text: 'Yarın 10:00 ve 10:30 boş.' }] } }] },
  ];
  const executed = [];
  const result = await runAssistant({
    generate: async (request) => { requests.push(JSON.parse(JSON.stringify(request))); return replies.shift(); },
    systemPrompt: 'test', contents: [{ role: 'user', parts: [{ text: 'yarın lazer?' }] }],
    executeTool: async (name, args) => { executed.push([name, args]); return { musait_saatler: ['10:00', '10:30'] }; },
  });
  assert.equal(result.text, 'Yarın 10:00 ve 10:30 boş.');
  assert.deepEqual(executed, [['musait_saatleri_getir', { hizmet_adi: 'Lazer', tarih: '2026-12-08' }]]);
  assert.equal(requests[1].contents.at(-1).parts[0].functionResponse.response.result.musait_saatler.length, 2);
  assert.ok(requests[0].tools[0].function_declarations.some((d) => d.name === 'randevu_onayla'));
});

test('template messages are stored with their variables filled in', () => {
  assert.match(renderTemplate(TEMPLATES.reminder, ['Ayşe', 'Lazer', '08.12.2026', '10:00', 'Mebs']),
    /^Merhaba Ayşe,\n\nLazer randevunuzu hatırlatırız\.\nTarih: 08\.12\.2026\nSaat: 10:00\nYer: Mebs/);
});
