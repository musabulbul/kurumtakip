import test from 'node:test';
import assert from 'node:assert/strict';
import { installWhatsAppConnectRoutes, signupConfig } from '../server/whatsapp_connect.js';
import { noteSendFailure } from '../server/whatsapp_messages.js';

const ENV = { META_APP_ID: '1234567890', META_ES_CONFIG_ID: '9876543210', WHATSAPP_APP_SECRET: 's'.repeat(32) };
const FUTURE = new Date(Date.now() + 30 * 86400000);

function harness({ env = ENV, rows: extra = [], meta = {} } = {}) {
  const rows = new Map([
    ['kurumlar/o1', { kurumadi: 'Mebs Güzellik', bitisTarihi: '01.06.2099' }],
    ['kurumHesaplari/o1', { aiAddon: { endsAt: FUTURE } }],
    ['kullanicilar/m1', { uid: 'uid-m', kurumkodu: 'o1', rol: 'YÖNETİCİ', durum: 'aktif' }],
    ['kullanicilar/p1', { uid: 'uid-p', kurumkodu: 'o1', rol: 'PERSONEL', durum: 'aktif' }],
    ...extra,
  ]);
  const doc = (path) => ({
    id: path.split('/').pop(),
    async get() { return { id: path.split('/').pop(), exists: rows.has(path), data: () => rows.get(path) }; },
    async set(value, options) { rows.set(path, options?.merge ? { ...(rows.get(path) || {}), ...value } : value); },
    async delete() { rows.delete(path); },
  });
  const query = (name, filters = []) => ({
    where: (field, op, value) => query(name, [...filters, [field, value]]),
    limit: () => query(name, filters),
    async get() {
      const docs = [...rows.entries()].filter(([k]) => k.startsWith(`${name}/`) && k.split('/').length === 2)
        .filter(([, v]) => filters.every(([f, value]) => v[f] === value))
        .map(([k, v]) => ({ id: k.split('/')[1], data: () => v }));
      return { docs, empty: !docs.length };
    },
  });
  const db = {
    collection: (name) => ({ doc: (id) => doc(`${name}/${id}`), ...query(name) }),
    async runTransaction(fn) { return fn({ get: (ref) => ref.get(), set: (ref, v, o) => ref.set(v, o) }); },
  };
  const calls = [];
  const fetchImpl = async (url, init = {}) => {
    const { pathname, searchParams } = new URL(url);
    const path = pathname.replace('/v21.0/', '');
    init = { ...init, method: init.method || 'GET' };
    calls.push({ method: init.method, path, query: Object.fromEntries(searchParams), body: init.body ? JSON.parse(init.body) : null,
      token: init.headers?.Authorization });
    const reply = (status, body) => ({ ok: status < 400, status, json: async () => body });
    const custom = meta[`${init.method} ${path}`];
    if (custom) return reply(...custom);
    if (path === 'oauth/access_token') return reply(200, { access_token: 'business-token' });
    if (path === '555000111/phone_numbers') {
      return reply(200, { data: [{ id: '777000222', display_phone_number: '+90 532 123 45 67', verified_name: 'Mebs Güzellik' }] });
    }
    if (path === '555000111/message_templates' && init.method === 'GET') {
      return reply(200, { data: [{ name: 'randevu_bilgi', language: 'tr', status: 'APPROVED' },
        { name: 'randevu_hatirlatma', language: 'tr', status: 'PENDING' }] });
    }
    if (path === '777000222' && init.method === 'GET') {
      return reply(200, { verified_name: 'Mebs Güzellik', name_status: 'APPROVED', quality_rating: 'GREEN' });
    }
    return reply(200, { success: true, id: 'x' });
  };
  const routes = new Map();
  installWhatsAppConnectRoutes({ post: (p, h) => routes.set(p, h) }, {
    db: () => db, env, fetchImpl,
    auth: () => ({ async verifyIdToken(token) {
      if (token === 'manager') return { uid: 'uid-m' };
      if (token === 'staff') return { uid: 'uid-p' };
      throw new Error('bad');
    } }),
  });
  const call = async (path, body, token) => {
    let status = 200, payload;
    await routes.get(path)({ body, headers: token ? { authorization: `Bearer ${token}` } : {} },
      { set() {}, status(v) { status = v; return this; }, json(v) { payload = v; return this; } });
    return { status, body: payload };
  };
  const ticketOf = (url) => /#t=([0-9a-f]{64})$/.exec(url)[1];
  return { rows, calls, call, ticketOf };
}

test('signup needs the Meta app, its configuration and the app secret', () => {
  assert.deepEqual(signupConfig(ENV), { appId: '1234567890', configId: '9876543210', secret: 's'.repeat(32) });
  assert.equal(signupConfig({ ...ENV, META_ES_CONFIG_ID: '' }), null);
  assert.equal(signupConfig({ ...ENV, WHATSAPP_APP_SECRET: '' }), null);
});

test('only managers of an organization with the AI add-on start a connection', async () => {
  const { call } = harness();
  assert.equal((await call('/channels/whatsapp/connect/start', { orgId: 'o1' }, 'staff')).status, 403);
  assert.equal((await call('/channels/whatsapp/connect/start', { orgId: 'o1' })).status, 401);
  const noAi = harness({ rows: [['kurumHesaplari/o1', {}]] });
  assert.equal((await noAi.call('/channels/whatsapp/connect/start', { orgId: 'o1' }, 'manager')).body.error, 'ai_addon_required');
  const notConfigured = harness({ env: {} });
  assert.equal((await notConfigured.call('/channels/whatsapp/connect/start', { orgId: 'o1' }, 'manager')).status, 503);

  const { body } = await call('/channels/whatsapp/connect/start', { orgId: 'o1', coexistence: true }, 'manager');
  assert.match(body.url, /^https:\/\/kurumtakip-admin\.web\.app\/whatsapp-baglan\.html#t=[0-9a-f]{64}$/);
});

test('the whole signup: token, number check, webhook, registration, templates', async () => {
  const { call, rows, calls, ticketOf } = harness();
  const ticket = ticketOf((await call('/channels/whatsapp/connect/start', { orgId: 'o1' }, 'manager')).body.url);

  const session = await call('/channels/whatsapp/connect/session', { ticket });
  assert.deepEqual(session.body, { ok: true, appId: '1234567890', configId: '9876543210', graphVersion: 'v21.0',
    orgName: 'Mebs Güzellik', coexistence: false });

  const done = await call('/channels/whatsapp/connect/finish', { ticket, code: 'meta-code', wabaId: '555000111',
    phoneNumberId: '777000222', businessId: '444' });
  assert.equal(done.status, 200);
  assert.equal(done.body.phone, '+90 532 123 45 67');
  assert.ok(done.body.templatesSubmitted > 0);

  const exchange = calls.find((c) => c.path === 'oauth/access_token');
  assert.deepEqual(exchange.query, { client_id: '1234567890', client_secret: 's'.repeat(32), code: 'meta-code' });
  assert.ok(calls.some((c) => c.method === 'POST' && c.path === '555000111/subscribed_apps' && c.token === 'Bearer business-token'));
  const register = calls.find((c) => c.path === '777000222/register');
  assert.match(register.body.pin, /^\d{6}$/);
  assert.ok(calls.some((c) => c.method === 'POST' && c.path === '555000111/message_templates'));

  const secret = rows.get('serverSecrets/whatsapp_o1');
  assert.deepEqual([secret.phoneNumberId, secret.wabaId, secret.accessToken, secret.pin],
    ['777000222', '555000111', 'business-token', register.body.pin]);
  const channel = rows.get('kurumHesaplari/o1').channels.whatsapp;
  assert.deepEqual([channel.status, channel.phone, channel.verifiedName], ['connected', '+90 532 123 45 67', 'Mebs Güzellik']);

  // A ticket works once.
  assert.equal((await call('/channels/whatsapp/connect/finish', { ticket, code: 'again', wabaId: '555000111',
    phoneNumberId: '777000222' })).body.error, 'ticket_invalid');
  assert.equal((await call('/channels/whatsapp/connect/session', { ticket })).status, 410);
});

test('a number kept in the WhatsApp Business app is not registered again', async () => {
  const { call, calls, rows, ticketOf } = harness();
  const ticket = ticketOf((await call('/channels/whatsapp/connect/start', { orgId: 'o1', coexistence: true }, 'manager')).body.url);
  assert.equal((await call('/channels/whatsapp/connect/finish', { ticket, code: 'c', wabaId: '555000111',
    phoneNumberId: '777000222' })).status, 200);
  assert.equal(calls.some((c) => c.path === '777000222/register'), false);
  assert.equal(rows.get('kurumHesaplari/o1').channels.whatsapp.coexistence, true);
});

test('a number of another organization, a foreign number or a Meta failure is refused', async () => {
  const other = harness({ rows: [['serverSecrets/whatsapp_o2', { phoneNumberId: '777000222' }]] });
  let ticket = other.ticketOf((await other.call('/channels/whatsapp/connect/start', { orgId: 'o1' }, 'manager')).body.url);
  assert.equal((await other.call('/channels/whatsapp/connect/finish', { ticket, code: 'c', wabaId: '555000111',
    phoneNumberId: '777000222' })).body.error, 'number_in_use');

  const wrong = harness();
  ticket = wrong.ticketOf((await wrong.call('/channels/whatsapp/connect/start', { orgId: 'o1' }, 'manager')).body.url);
  const foreign = await wrong.call('/channels/whatsapp/connect/finish', { ticket, code: 'c', wabaId: '555000111',
    phoneNumberId: '999999999' });
  assert.deepEqual([foreign.status, foreign.body.error], [502, 'meta_setup_failed']);

  const failing = harness({ meta: { 'POST 777000222/register': [400, { error: { message: 'PIN hatalı', code: 133005 } }] } });
  ticket = failing.ticketOf((await failing.call('/channels/whatsapp/connect/start', { orgId: 'o1' }, 'manager')).body.url);
  const result = await failing.call('/channels/whatsapp/connect/finish', { ticket, code: 'c', wabaId: '555000111',
    phoneNumberId: '777000222' });
  assert.deepEqual([result.status, result.body.detail], [502, 'PIN hatalı']);
  const channel = failing.rows.get('kurumHesaplari/o1').channels.whatsapp;
  assert.deepEqual([channel.status, channel.setupError], ['requested', 'PIN hatalı'], 'left for the platform admin');
});

test('status shows the display name review, templates and a missing payment method', async () => {
  const { call, rows, ticketOf } = harness();
  assert.deepEqual((await call('/channels/whatsapp/status', { orgId: 'o1' }, 'manager')).body,
    { ok: true, signupAvailable: true, aiActive: true, status: 'none', phone: '', verifiedName: '', setupError: null, paymentIssue: false });
  const ticket = ticketOf((await call('/channels/whatsapp/connect/start', { orgId: 'o1' }, 'manager')).body.url);
  await call('/channels/whatsapp/connect/finish', { ticket, code: 'c', wabaId: '555000111', phoneNumberId: '777000222' });

  const db = { collection: () => ({ doc: () => ({ set: async (v) => {
    rows.set('kurumHesaplari/o1', { ...rows.get('kurumHesaplari/o1'), ...v }); } }) }) };
  await noteSendFailure(db, 'o1', { code: 131042 });
  await noteSendFailure(db, 'o1', { code: 131026 }); // other errors do not mark it

  const { body } = await call('/channels/whatsapp/status', { orgId: 'o1' }, 'manager');
  assert.equal(body.status, 'connected');
  assert.equal(body.nameStatus, 'APPROVED');
  assert.equal(body.paymentIssue, true);
  assert.equal(body.templates.approved, 1);
  assert.equal(body.templates.pending, 1);
  assert.equal(body.templates.total, 8);
  assert.equal((await call('/channels/whatsapp/status', { orgId: 'o1' }, 'staff')).status, 403);
});

test('disconnecting stops the webhook, frees the number and removes the credentials', async () => {
  const { call, rows, calls, ticketOf } = harness();
  const ticket = ticketOf((await call('/channels/whatsapp/connect/start', { orgId: 'o1' }, 'manager')).body.url);
  await call('/channels/whatsapp/connect/finish', { ticket, code: 'c', wabaId: '555000111', phoneNumberId: '777000222' });
  assert.equal((await call('/channels/whatsapp/disconnect', { orgId: 'o1' }, 'manager')).status, 200);
  assert.ok(calls.some((c) => c.method === 'DELETE' && c.path === '555000111/subscribed_apps'));
  assert.ok(calls.some((c) => c.path === '777000222/deregister'));
  assert.equal(rows.has('serverSecrets/whatsapp_o1'), false);
  assert.equal(rows.get('kurumHesaplari/o1').channels.whatsapp.status, 'none');
});
