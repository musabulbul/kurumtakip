import test from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import { Firestore } from '@google-cloud/firestore';
import { installWhatsAppInbox, AI_PAUSE_MS } from '../server/whatsapp_inbox.js';

// Runs against the Firestore emulator:
//   npx firebase emulators:exec --only firestore --project demo-kurum "node --test test/whatsapp_inbox.integration.test.js"
const enabled = Boolean(process.env.FIRESTORE_EMULATOR_HOST);
const SECRET = 'app-secret';
const WA = '905321234567';

function harness({ replies = [], orgSettings = {}, now = () => new Date() } = {}) {
  const db = new Firestore({ projectId: 'demo-kurum' });
  const org = `org-${crypto.randomUUID().slice(0, 8)}`;
  const number = String(Date.now()) + String(Math.floor(Math.random() * 1000));
  const routes = new Map();
  const graph = [], alerts = [], prompts = [], routeCalls = [];
  const queue = [...replies];
  installWhatsAppInbox({ get: (p, h) => routes.set(`GET ${p}`, h), post: (p, h) => routes.set(`POST ${p}`, h) }, {
    db: () => db, env: { WHATSAPP_APP_SECRET: SECRET, WHATSAPP_VERIFY_TOKEN: 'verify-me' }, now,
    fetchImpl: async (url, init) => {
      const body = JSON.parse(init.body);
      graph.push({ url, body });
      return { ok: true, json: async () => ({ messages: [{ id: `out-${graph.length}` }] }) };
    },
    generate: async (request) => {
      prompts.push(request);
      const next = queue.shift() ?? 'Merhaba, size nasıl yardımcı olabilirim?';
      return typeof next === 'string' ? { candidates: [{ content: { parts: [{ text: next }] } }] } : next;
    },
    callRoute: async (path, body, token) => {
      routeCalls.push({ path, body, token });
      if (path === '/public/bootstrap') {
        return { ok: true, profile: { name: 'Mebs', bookingSettings: {}, workingHours: {} }, services: [], rooms: [] };
      }
      if (path === '/booking/customer') return { ok: true, customer: { id: 'c1', fullName: 'Ayşe Yılmaz' } };
      return { ok: true };
    },
    authorizedStaff: async (req) => (req.headers.authorization === 'Bearer staff'
      ? { id: 'u1', data: () => ({ adi: 'Ece', soyadi: 'Kaya', rol: 'PERSONEL', yetkiler: ['can_manage_whatsapp_messages'] }) }
      : req.headers.authorization === 'Bearer other'
        ? { id: 'u2', data: () => ({ rol: 'PERSONEL', yetkiler: [] }) } : null),
    notifyStaff: async (alert) => { alerts.push(alert); },
  });

  async function seed() {
    const future = new Date(Date.now() + 30 * 86400000);
    await db.doc(`kurumlar/${org}`).set({ kurumadi: 'Mebs', bitisTarihi: '01.06.2099', settings: orgSettings });
    await db.doc(`kurumHesaplari/${org}`).set({ channels: { whatsapp: { status: 'connected' } }, aiAddon: { endsAt: future } });
    await db.doc(`serverSecrets/whatsapp_${org}`).set({ phoneNumberId: number, accessToken: 'tok' });
    await db.doc(`kurumlar/${org}/danisanlar/c1`).set({ adi: 'Ayşe', soyadi: 'Yılmaz', telefon: '+905321234567' });
  }

  async function webhook(payload, { signature } = {}) {
    const raw = Buffer.from(JSON.stringify(payload));
    const sig = signature ?? `sha256=${crypto.createHmac('sha256', SECRET).update(raw).digest('hex')}`;
    let status = 200;
    await routes.get('POST /whatsapp/webhook')({ body: payload, rawBody: raw, headers: { 'x-hub-signature-256': sig } },
      { sendStatus(v) { status = v; return this; } });
    return status;
  }
  const message = (id, text, extra = {}) => ({ entry: [{ changes: [{ field: 'messages', value: {
    metadata: { phone_number_id: number }, contacts: [{ wa_id: WA, profile: { name: 'Ayşe' } }],
    messages: [{ id, from: WA, timestamp: String(Math.floor(Date.now() / 1000)), type: 'text', text: { body: text } }], ...extra,
  } }] }] });

  async function staff(path, body, token = 'staff') {
    let status = 200, payload;
    await routes.get(`POST ${path}`)({ body: { orgId: org, waId: WA, ...body }, headers: { authorization: `Bearer ${token}` } },
      { status(v) { status = v; return this; }, json(v) { payload = v; return this; } });
    return { status, body: payload };
  }

  const conversation = async () => (await db.doc(`kurumlar/${org}/whatsappKonusmalar/${WA}`).get()).data();
  const messages = async () => (await db.collection(`kurumlar/${org}/whatsappKonusmalar/${WA}/mesajlar`).orderBy('at').get())
    .docs.map((d) => ({ id: d.id, ...d.data() }));
  const sentTexts = () => graph.filter((g) => g.body.type === 'text').map((g) => g.body.text.body);
  return { db, org, number, routes, graph, alerts, prompts, routeCalls, seed, webhook, message, staff, conversation, messages, sentTexts };
}

test('the webhook verification answers Meta only with the verify token', { skip: !enabled }, async () => {
  const h = harness();
  const call = (query) => { let status = 200, sent; h.routes.get('GET /whatsapp/webhook')({ query },
    { status(v) { status = v; return this; }, send(v) { sent = v; return this; }, sendStatus(v) { status = v; return this; } });
  return { status, sent }; };
  assert.deepEqual(call({ 'hub.mode': 'subscribe', 'hub.verify_token': 'verify-me', 'hub.challenge': '42' }), { status: 200, sent: '42' });
  assert.equal(call({ 'hub.mode': 'subscribe', 'hub.verify_token': 'nope', 'hub.challenge': '42' }).status, 403);
});

test('an unsigned call is rejected and nothing is stored', { skip: !enabled }, async () => {
  const h = harness();
  await h.seed();
  assert.equal(await h.webhook(h.message('wamid.bad', 'Merhaba'), { signature: 'sha256=' + '0'.repeat(64) }), 401);
  assert.equal(await h.conversation(), undefined);
  assert.equal(h.graph.length, 0);
});

test('a customer message is stored and answered once by the AI', { skip: !enabled }, async () => {
  const h = harness({ replies: ['Merhaba Ayşe Hanım, yarın 10:00 boş.'] });
  await h.seed();
  assert.equal(await h.webhook(h.message('wamid.1', 'Yarın lazer için yer var mı?')), 200);

  assert.deepEqual(h.sentTexts(), ['Merhaba Ayşe Hanım, yarın 10:00 boş.']);
  assert.equal(h.graph.find((g) => g.body.type === 'text').body.to, WA);
  assert.ok(h.graph.some((g) => g.body.status === 'read' && g.body.message_id === 'wamid.1'), 'marked as read');
  const stored = await h.messages();
  assert.deepEqual(stored.map((m) => [m.from, m.text]), [
    ['customer', 'Yarın lazer için yer var mı?'], ['ai', 'Merhaba Ayşe Hanım, yarın 10:00 boş.']]);
  const conversation = await h.conversation();
  assert.equal(conversation.customerId, 'c1');
  assert.equal(conversation.name, 'Ayşe');
  assert.equal(conversation.unread, 1);
  assert.equal(conversation.lastDirection, 'out');
  assert.match(JSON.stringify(h.prompts[0].system_instruction), /kayıtlı müşteri: Ayşe Yılmaz/);

  // The booking session used for this reply is gone afterwards.
  const token = h.routeCalls.find((c) => c.path === '/booking/customer').token;
  const session = await h.db.collection('verifiedPhoneSessions').doc(crypto.createHash('sha256').update(token).digest('hex')).get();
  assert.equal(session.exists, false);

  // Meta retries the same message: no second answer.
  assert.equal(await h.webhook(h.message('wamid.1', 'Yarın lazer için yer var mı?')), 200);
  assert.equal(h.sentTexts().length, 1);
  assert.equal((await h.conversation()).unread, 1);
});

test('a staff reply takes over; resuming lets the AI answer again', { skip: !enabled }, async () => {
  const h = harness({ replies: ['AI yanıtı 1', 'AI yanıtı 2'] });
  await h.seed();
  await h.webhook(h.message('wamid.a', 'Merhaba'));
  assert.equal((await h.staff('/admin/whatsapp/send', { text: 'Ben Ece, yardımcı olayım.' }, 'other')).status, 403);

  assert.equal((await h.staff('/admin/whatsapp/send', { text: 'Ben Ece, yardımcı olayım.' })).status, 200);
  const afterStaff = await h.conversation();
  assert.ok(afterStaff.aiPausedUntil.toDate().getTime() > Date.now() + AI_PAUSE_MS - 60000);
  assert.equal(afterStaff.unread, 0);
  const staffMessage = (await h.messages()).at(-1);
  assert.deepEqual([staffMessage.from, staffMessage.staffName], ['staff', 'Ece Kaya']);

  await h.webhook(h.message('wamid.b', 'Teşekkürler'));
  assert.deepEqual(h.sentTexts(), ['AI yanıtı 1', 'Ben Ece, yardımcı olayım.'], 'AI stays quiet');
  assert.equal(h.alerts.length, 1, 'staff are told instead');

  assert.equal((await h.staff('/admin/whatsapp/conversation', { action: 'resume_ai' })).status, 200);
  await h.webhook(h.message('wamid.c', 'Bir sorum daha var'));
  assert.equal(h.sentTexts().at(-1), 'AI yanıtı 2');
});

test('the AI hands the conversation to staff', { skip: !enabled }, async () => {
  const h = harness({ replies: [
    { candidates: [{ content: { parts: [{ functionCall: { name: 'personele_devret', args: { neden: 'İade talebi' } } }] } }] },
    'Mesajınızı ilgili arkadaşımıza ilettim.',
  ] });
  await h.seed();
  await h.webhook(h.message('wamid.h', 'Paket ücretimi iade almak istiyorum'));
  assert.deepEqual(h.sentTexts(), ['Mesajınızı ilgili arkadaşımıza ilettim.']);
  const conversation = await h.conversation();
  assert.equal(conversation.handoff.reason, 'İade talebi');
  assert.ok(conversation.aiPausedUntil.toDate() > new Date());
  assert.equal(h.alerts[0].title, 'WhatsApp: personel bekleniyor');
});

test('turning the AI off, a closed reply window and delivery receipts', { skip: !enabled }, async () => {
  const h = harness({ orgSettings: { whatsappAiEnabled: false } });
  await h.seed();
  await h.webhook(h.message('wamid.x', 'Merhaba'));
  assert.equal(h.sentTexts().length, 0, 'AI turned off by the organization');
  assert.equal(h.alerts.length, 1);

  assert.equal((await h.staff('/admin/whatsapp/send', { text: 'Merhaba' })).status, 200);
  const sentId = (await h.messages()).find((m) => m.from === 'staff').id;
  const receipt = (status) => h.webhook({ entry: [{ changes: [{ field: 'messages', value: { metadata: { phone_number_id: h.number },
    statuses: [{ id: sentId, recipient_id: WA, status }] } }] }] });
  await receipt('read');
  await receipt('delivered'); // arrives late: does not go back
  assert.equal((await h.messages()).find((m) => m.id === sentId).status, 'read');

  await h.db.doc(`kurumlar/${h.org}/whatsappKonusmalar/${WA}`).update({ lastInboundAt: new Date(Date.now() - 25 * 3600000) });
  const closed = await h.staff('/admin/whatsapp/send', { text: 'Geç yanıt' });
  assert.deepEqual([closed.status, closed.body.error], [409, 'window_closed']);
});
