import test from 'node:test';
import assert from 'node:assert/strict';
import { installChannelAdminRoutes } from '../server/channel_admin.js';

function harness(rows, { env = {} } = {}) {
  const doc = (path) => ({
    id: path.split('/').pop(),
    async get() { const id = path.split('/').pop(); return { id, exists: rows.has(path), data: () => rows.get(path) }; },
    async set(value, options) { rows.set(path, options?.merge ? { ...(rows.get(path) || {}), ...value } : value); },
  });
  const db = {
    collection: (name) => ({
      doc: (id) => doc(`${name}/${id}`),
      async get() {
        const docs = [...rows.keys()].filter((k) => k.startsWith(`${name}/`) && k.split('/').length === 2)
          .map((k) => ({ id: k.split('/')[1], data: () => rows.get(k) }));
        return { docs };
      },
    }),
    async runTransaction(fn) {
      return fn({ get: (ref) => ref.get(), set: (ref, value, options) => ref.set(value, options) });
    },
  };
  const routes = new Map();
  const requests = [];
  installChannelAdminRoutes({ post: (path, handler) => routes.set(path, handler) }, {
    db: () => db, env,
    auth: () => ({ async verifyIdToken(token) {
      if (token === 'admin') return { uid: 'a1', platformAdmin: true };
      if (token === 'manager') return { uid: 'm1' };
      throw new Error('bad token');
    } }),
    fetchImpl: async (url, init) => { requests.push({ url, body: init?.body ? JSON.parse(init.body) : null }); return { ok: true, json: async () => ({}) }; },
  });
  const call = async (path, body, token = 'admin') => {
    let status = 200, payload;
    await routes.get(path)({ body, headers: { authorization: `Bearer ${token}` } },
      { status(v) { status = v; return this; }, json(v) { payload = v; return this; } });
    return { status, body: payload };
  };
  return { call, rows, requests };
}

const baseRows = () => new Map([
  ['kurumlar/o1', { kurumadi: 'Bekleyen Kurum' }],
  ['kurumlar/o2', { kurumadi: 'Bağlı Kurum' }],
  ['kurumlar/o3', { kurumadi: 'Talepsiz Kurum' }],
  ['kurumHesaplari/o1', { channels: { whatsapp: { status: 'requested', phone: '05551112233' } } }],
  ['kurumHesaplari/o2', { channels: { whatsapp: { status: 'connected' } } }],
  ['kurumHesaplari/o3', { channels: {} }],
  ['serverSecrets/whatsapp_o2', { phoneNumberId: '1234567890', wabaId: '99999999', accessToken: 'secret-token' }],
]);

test('only platform admins can use the channel screen', async () => {
  const { call } = harness(baseRows());
  assert.equal((await call('/admin/channels/list', {}, 'manager')).status, 403);
  assert.equal((await call('/admin/channels/list', {}, 'nope')).status, 401);
});

test('the list shows requests first and never returns access tokens', async () => {
  const { call } = harness(baseRows());
  const { body } = await call('/admin/channels/list', {});
  assert.deepEqual(body.items.map((i) => i.orgId), ['o1', 'o2']);
  assert.equal(body.items[0].whatsapp.status, 'requested');
  assert.equal(body.items[0].whatsapp.phone, '05551112233');
  assert.equal(body.items[1].whatsapp.hasToken, true);
  assert.equal(JSON.stringify(body).includes('secret-token'), false);
});

test('connecting WhatsApp needs the phone number id and a token; then it is saved', async () => {
  const { call, rows } = harness(baseRows());
  const missing = await call('/admin/channels/update', { orgId: 'o1', channel: 'whatsapp', status: 'connected' });
  assert.equal(missing.status, 400);
  assert.equal(missing.body.error, 'whatsapp_credentials_missing');
  assert.equal((await call('/admin/channels/update', { orgId: 'o1', channel: 'whatsapp', status: 'connected',
    phoneNumberId: 'abc' })).status, 400, 'ids are numeric');

  const ok = await call('/admin/channels/update', { orgId: 'o1', channel: 'whatsapp', status: 'connected',
    phoneNumberId: '111222333444', wabaId: '555666777', accessToken: 'tok-1' });
  assert.equal(ok.status, 200);
  assert.equal(rows.get('serverSecrets/whatsapp_o1').accessToken, 'tok-1');
  const channel = rows.get('kurumHesaplari/o1').channels.whatsapp;
  assert.equal(channel.status, 'connected');
  assert.equal(channel.phone, '05551112233', 'request details are kept');
  assert.ok(channel.connectedAt instanceof Date);
});

test('a platform-wide token is enough to connect', async () => {
  const { call } = harness(baseRows(), { env: { WHATSAPP_ACCESS_TOKEN: 'platform' } });
  const ok = await call('/admin/channels/update', { orgId: 'o1', channel: 'whatsapp', status: 'connected',
    phoneNumberId: '111222333444' });
  assert.equal(ok.status, 200);
});

test('test message and template upload use the organization account', async () => {
  const { call, requests } = harness(baseRows());
  assert.equal((await call('/admin/channels/test', { orgId: 'o2', phone: '0555 999 88 77' })).status, 200);
  assert.match(requests[0].url, /\/1234567890\/messages$/);
  assert.equal(requests[0].body.to, '905559998877');
  assert.equal(requests[0].body.template.name, 'randevu_bilgi');
  assert.equal(requests[0].body.template.components[0].parameters[4].text, 'Bağlı Kurum');

  const upload = await call('/admin/channels/templates/upload', { orgId: 'o2' });
  assert.equal(upload.status, 200);
  assert.equal(upload.body.results.length, 8);
  assert.ok(requests.slice(1).every((r) => r.url.endsWith('/99999999/message_templates')));
  assert.equal((await call('/admin/channels/templates/upload', { orgId: 'o1' })).body.error, 'waba_missing');
});

test('an own Meta app secret is stored write-only and validated', async () => {
  const { call, rows } = harness(baseRows(), { env: { WHATSAPP_APP_SECRET: 'p'.repeat(32) } });
  assert.equal((await call('/admin/channels/update', { orgId: 'o2', channel: 'whatsapp', status: 'connected',
    appSecret: 'short' })).status, 400);
  assert.equal((await call('/admin/channels/update', { orgId: 'o2', channel: 'whatsapp', status: 'connected',
    appSecret: 'a1'.repeat(16) })).status, 200);
  assert.equal(rows.get('serverSecrets/whatsapp_o2').appSecret, 'a1'.repeat(16));
  const { body } = await call('/admin/channels/list', {});
  const item = body.items.find((i) => i.orgId === 'o2');
  assert.deepEqual([item.whatsapp.hasAppSecret, item.whatsapp.ownAppSecret], [true, true]);
  assert.equal(JSON.stringify(body).includes('a1'.repeat(16)), false);
});
