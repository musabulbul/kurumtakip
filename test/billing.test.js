import test from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { createBillingService, validTckn, validateBillingProfile } from '../server/billing.js';
import { addMonths, describeAccount, parseLegacyEnd, purchasePatch, CATALOG } from '../server/billing_catalog.js';
import { authorizationHeader, createIyzicoClient, signatureMatches } from '../server/iyzico.js';
import { createStripeClient, formEncode, stripeConfigFromEnv, verifyWebhook } from '../server/stripe.js';
import crypto from 'node:crypto';

const NOW = new Date('2026-11-23T12:00:00Z');
const PROFILE = { type: 'bireysel', name: 'Ayşe', surname: 'Yılmaz', identityNumber: '10000000146', email: 'a@example.com',
  phone: '0532 111 22 33', address: 'Atatürk Cad. 1', city: 'İstanbul', district: 'Kadıköy' };

function fixture({ org = { kurumadi: 'Kurum', bitisTarihi: '10.12.2026' }, account, useStripe = false } = {}) {
  const rows = new Map([
    ['kullanicilar/admin', { uid: 'u1', kurumkodu: 'org1', rol: 'YÖNETİCİ', durum: 'aktif' }],
    ['kullanicilar/staff', { uid: 'u2', kurumkodu: 'org1', rol: 'PERSONEL', durum: 'aktif' }],
    ['kullanicilar/other', { uid: 'u3', kurumkodu: 'org2', rol: 'YÖNETİCİ', durum: 'aktif' }],
    ['kurumlar/org1', org],
  ]);
  if (account) rows.set('kurumHesaplari/org1', account);
  const merge = (path, data) => rows.set(path, { ...(rows.get(path) || {}), ...structuredClone(data) });
  const snap = (path) => ({ id: path.split('/').at(-1), exists: rows.has(path), ref: ref(path),
    data: () => rows.has(path) ? structuredClone(rows.get(path)) : undefined });
  function ref(path, filters = [], count = Infinity) {
    return { path,
      collection: (name) => ref(`${path}/${name}`), doc: (id) => ref(`${path}/${id}`),
      where: (key, _, value) => ref(path, [...filters, [key, value]], count),
      orderBy: () => ref(path, filters, count), limit: (n) => ref(path, filters, n),
      async get() {
        if (path.split('/').length % 2 === 0) return snap(path);
        const docs = [...rows.keys()].filter((p) => p.startsWith(path + '/') && p.split('/').length === path.split('/').length + 1 &&
          filters.every(([k, v]) => rows.get(p)?.[k] === v)).slice(0, count).map(snap);
        return { docs, size: docs.length, empty: !docs.length };
      },
      async create(data) { if (rows.has(path)) throw Error('already_exists'); rows.set(path, structuredClone(data)); },
      async set(data) { merge(path, data); },
      async update(data) { if (!rows.has(path)) throw Error('missing'); merge(path, data); },
    };
  }
  const db = { collection: ref, async runTransaction(fn) {
    const writes = [];
    const tx = { async get(q) { assert.equal(writes.length, 0, 'reads precede writes'); return q.get(); },
      set: (r, d) => writes.push([r.path, d]), update: (r, d) => writes.push([r.path, d]) };
    const result = await fn(tx);
    for (const [path, data] of writes) merge(path, data);
    return result;
  } };
  const calls = [];
  const iyzico = {
    paid: true, paidPrice: null,
    async initializeCheckout(request) { calls.push(request); return { token: `tok-${request.orderId}`, paymentPageUrl: 'https://pay.example/x' }; },
    async retrieveCheckout({ orderId, token }) {
      calls.push({ retrieve: orderId });
      const order = rows.get(`kurumHesaplari/org1/odemeler/${orderId}`);
      return { paid: this.paid, paymentId: 'p1', currency: 'TRY', basketId: orderId, conversationId: orderId,
        paidPrice: this.paidPrice ?? order.total, token, reason: this.paid ? 'SUCCESS' : 'FAILURE' };
    },
  };
  const sessions = new Map();
  const stripe = {
    async createCheckout(request) {
      calls.push(request);
      const id = `cs_test_${request.orderId.replaceAll('-', '')}`;
      sessions.set(id, { id, status: 'complete', paid: true, currency: 'TRY', amountTotal: request.item.price * 100,
        orderId: request.orderId, orgId: request.orgId, paymentId: `pi_${sessions.size + 1}` });
      return { sessionId: id, paymentPageUrl: `https://checkout.stripe.test/${id}` };
    },
    async retrieveCheckout(id) { calls.push({ retrieve: id }); return { ...sessions.get(id) }; },
  };
  const service = createBillingService({ db: () => db, iyzico: useStripe ? null : iyzico, stripe: useStripe ? stripe : null, apiBaseUrl: 'https://api.example', adminWebUrl: 'https://admin.example',
    now: () => NOW, auth: () => ({ async verifyIdToken(token) { if (!['u1', 'u2', 'u3'].includes(token)) throw Error('bad'); return { uid: token }; } }) });
  const req = (uid = 'u1') => ({ headers: { authorization: `Bearer ${uid}`, 'x-forwarded-for': '1.2.3.4, 85.10.20.30' } });
  return { rows, service, req, iyzico, calls, sessions };
}

test('TCKN checksum and billing profile validation keep the stored identity when left blank', () => {
  assert.equal(validTckn('10000000146'), true);
  assert.equal(validTckn('10000000147'), false);
  const p = validateBillingProfile(PROFILE);
  assert.equal(p.phone, '+905321112233');
  assert.equal(validateBillingProfile({ ...PROFILE, identityNumber: '' }, p).identityNumber, '10000000146');
  assert.throws(() => validateBillingProfile({ ...PROFILE, type: 'kurumsal' }), /invalid_billing_profile/);
  assert.throws(() => validateBillingProfile({ ...PROFILE, phone: '212 000 00 00' }), /invalid_billing_profile/);
});

test('only active managers of the same organization can read the account; identity number is masked', async () => {
  const f = fixture();
  await assert.rejects(f.service.account(f.req('u2'), 'org1'), /forbidden/);
  await assert.rejects(f.service.account(f.req('u3'), 'org1'), /forbidden/);
  await assert.rejects(f.service.account({ headers: {} }, 'org1'), /unauthorized/);
  const saved = await f.service.saveProfile(f.req(), { orgId: 'org1', profile: PROFILE });
  assert.equal(saved.billingProfile.identityNumber, undefined);
  assert.equal(saved.billingProfile.identityNumberHint, '•••••••••46');
  assert.equal(saved.plan.source, 'legacy');
  assert.equal(saved.plan.active, true);
  assert.equal(saved.aiAddon.active, false);
  assert.equal(saved.catalog.length, 6);
});

test('checkout requires a profile, reuses the same pending order and never trusts client prices', async () => {
  const f = fixture();
  const requestId = randomUUID();
  await assert.rejects(f.service.checkout(f.req(), { orgId: 'org1', itemCode: 'mini_yearly', requestId }), /terms_required/);
  await assert.rejects(f.service.checkout(f.req(), { orgId: 'org1', itemCode: 'mini_yearly', requestId, acceptTerms: true }), /billing_profile_required/);
  await f.service.saveProfile(f.req(), { orgId: 'org1', profile: PROFILE });
  const second = randomUUID();
  const body = { orgId: 'org1', itemCode: 'mini_yearly', requestId: second, price: 1, acceptTerms: true };
  const first = await f.service.checkout(f.req(), body);
  const again = await f.service.checkout(f.req(), body);
  assert.equal(first.paymentPageUrl, again.paymentPageUrl);
  assert.equal(f.calls.length, 1);
  assert.equal(f.calls[0].price, 2388);
  assert.equal(f.calls[0].buyer.ip, '85.10.20.30');
  assert.match(f.calls[0].callbackUrl, /^https:\/\/api\.example\/billing\/iyzico\/callback\?org=org1&order=/);
  await assert.rejects(f.service.checkout(f.req(), { ...body, itemCode: 'standart_yearly' }), /idempotency_conflict/);
  await assert.rejects(f.service.checkout(f.req('u2'), { ...body, requestId: randomUUID() }), /forbidden/);
});

test('paid callback extends the legacy period by a year, mirrors bitisTarihi and is idempotent', async () => {
  const f = fixture();
  await f.service.saveProfile(f.req(), { orgId: 'org1', profile: PROFILE });
  const orderId = randomUUID();
  await f.service.checkout(f.req(), { orgId: 'org1', itemCode: 'standart_yearly', requestId: orderId, acceptTerms: true });
  assert.equal(await f.service.settle({ org: 'org1', order: orderId }, { token: 'tok-wrong-token' }), 'https://admin.example/?hesap=odeme&durum=hata');
  const ok = await f.service.settle({ org: 'org1', order: orderId }, { token: `tok-${orderId}` });
  assert.equal(ok, 'https://admin.example/?hesap=odeme&durum=basarili');
  const account = f.rows.get('kurumHesaplari/org1');
  assert.equal(account.plan.code, 'standart');
  assert.equal(account.plan.endsAt.toISOString(), addMonths(parseLegacyEnd('10.12.2026'), 12).toISOString());
  assert.equal(f.rows.get('kurumlar/org1').bitisTarihi, '10.12.2027');
  assert.equal(f.rows.get(`kurumHesaplari/org1/odemeler/${orderId}`).status, 'paid');
  await f.service.settle({ org: 'org1', order: orderId }, { token: `tok-${orderId}` });
  assert.equal(f.calls.filter((c) => c.retrieve).length, 1, 'a settled order is not retrieved or applied twice');
});

test('failed or mismatched payments grant nothing', async () => {
  const f = fixture();
  await f.service.saveProfile(f.req(), { orgId: 'org1', profile: PROFILE });
  const failed = randomUUID(), cheap = randomUUID();
  await f.service.checkout(f.req(), { orgId: 'org1', itemCode: 'mini_yearly', requestId: failed, acceptTerms: true });
  f.iyzico.paid = false;
  assert.match(await f.service.settle({ org: 'org1', order: failed }, { token: `tok-${failed}` }), /durum=hata/);
  f.iyzico.paid = true; f.iyzico.paidPrice = 1;
  await f.service.checkout(f.req(), { orgId: 'org1', itemCode: 'mini_yearly', requestId: cheap, acceptTerms: true });
  assert.match(await f.service.settle({ org: 'org1', order: cheap }, { token: `tok-${cheap}` }), /durum=inceleme/);
  assert.equal(f.rows.get('kurumHesaplari/org1').plan, undefined);
  assert.equal(f.rows.get('kurumlar/org1').bitisTarihi, '10.12.2026');
});

test('AI add-on needs an active plan; plan switches during an active term go to support', () => {
  const expiredOrg = { bitisTarihi: '01.01.2026' };
  assert.throws(() => purchasePatch({}, expiredOrg, CATALOG.ai_monthly, NOW), /plan_required/);
  const active = { plan: { code: 'mini', endsAt: new Date('2027-03-01T00:00:00Z') } };
  assert.throws(() => purchasePatch(active, {}, CATALOG.standart_yearly, NOW), /plan_change_requires_support/);
  const ai = purchasePatch({ ...active, aiAddon: { endsAt: new Date('2026-12-05T00:00:00Z') } }, {}, CATALOG.ai_monthly, NOW);
  assert.equal(ai.account.aiAddon.endsAt.toISOString(), '2027-01-05T00:00:00.000Z');
  const described = describeAccount({ ...active, aiAddon: ai.account.aiAddon, usage: { period: '2026-10', whatsappUsed: 900 } }, {}, NOW);
  assert.deepEqual(described.usage, { period: '2026-11', whatsappIncluded: 1000, whatsappUsed: 0 });
  assert.equal(addMonths(new Date('2026-01-31T10:00:00Z'), 1).toISOString(), '2026-02-28T10:00:00.000Z');
});

test('iyzico client signs requests like iyzipay and rejects forged responses', async () => {
  const config = { apiKey: 'k', secretKey: 's', baseUrl: 'https://sandbox.example' };
  const header = authorizationHeader(config, '/p', { a: 1 }, 'r1');
  const expected = crypto.createHmac('sha256', 's').update('r1/p{"a":1}').digest('hex');
  assert.equal(header, `IYZWSv2 ${Buffer.from(`apiKey:k&randomKey:r1&signature:${expected}`).toString('base64')}`);
  const sign = (values) => crypto.createHmac('sha256', 's').update(values.join(':')).digest('hex');
  assert.equal(signatureMatches(['a', 'b'], 's', sign(['a', 'b'])), true);
  assert.equal(signatureMatches(['a', 'c'], 's', sign(['a', 'b'])), false);
  const detail = { status: 'success', paymentStatus: 'SUCCESS', paymentId: '9', currency: 'TRY', basketId: 'o', conversationId: 'o',
    paidPrice: 399.0, price: 399.0, token: 't' };
  const fetchWith = (body) => async (url, init) => {
    assert.match(init.headers.Authorization, /^IYZWSv2 /);
    return { json: async () => body };
  };
  const good = { ...detail, signature: sign(['SUCCESS', '9', 'TRY', 'o', 'o', 399, 399, 't']) };
  assert.equal((await createIyzicoClient(config, fetchWith(good)).retrieveCheckout({ orderId: 'o', token: 't' })).paid, true);
  await assert.rejects(createIyzicoClient(config, fetchWith({ ...good, paidPrice: 1 })).retrieveCheckout({ orderId: 'o', token: 't' }),
    /invalid_signature/);
});

test('channel connection requests need a manager and an active AI add-on, and validate input', async () => {
  const f = fixture({ account: { plan: { code: 'standart', endsAt: new Date('2027-12-01T00:00:00Z') } } });
  await assert.rejects(f.service.requestChannel(f.req(), { orgId: 'org1', channel: 'whatsapp', phone: '0532 111 22 33' }), /ai_addon_required/);
  f.rows.set('kurumHesaplari/org1', { ...f.rows.get('kurumHesaplari/org1'), aiAddon: { endsAt: new Date('2027-01-01T00:00:00Z') } });
  await assert.rejects(f.service.requestChannel(f.req('u2'), { orgId: 'org1', channel: 'whatsapp', phone: '05321112233' }), /forbidden/);
  await assert.rejects(f.service.requestChannel(f.req(), { orgId: 'org1', channel: 'whatsapp', phone: '0212 000 00 00' }), /invalid_channel/);
  await assert.rejects(f.service.requestChannel(f.req(), { orgId: 'org1', channel: 'sms' }), /invalid_request/);
  const result = await f.service.requestChannel(f.req(), { orgId: 'org1', channel: 'whatsapp', phone: '0532 111 22 33' });
  assert.deepEqual(result.channels.whatsapp, { status: 'requested', phone: '+905321112233' });
  const ig = await f.service.requestChannel(f.req(), { orgId: 'org1', channel: 'instagram', username: '@guzellik.salonu' });
  assert.equal(ig.channels.instagram.username, 'guzellik.salonu');
  assert.equal(ig.channels.whatsapp.status, 'requested', 'requesting one channel keeps the other');
});

test('identity number is optional in the profile, but iyzico checkout still needs it', async () => {
  const noId = validateBillingProfile({ ...PROFILE, identityNumber: '' });
  assert.equal(noId.identityNumber, '');
  assert.throws(() => validateBillingProfile({ ...PROFILE, identityNumber: '12345' }), /invalid_billing_profile/);
  const f = fixture();
  await f.service.saveProfile(f.req(), { orgId: 'org1', profile: { ...PROFILE, identityNumber: '' } });
  await assert.rejects(f.service.checkout(f.req(), { orgId: 'org1', itemCode: 'mini_yearly', requestId: randomUUID(), acceptTerms: true }),
    /identity_required/);
});

test('Stripe checkout records the accepted terms and settles once through the return redirect', async () => {
  const f = fixture({ useStripe: true });
  const account = await f.service.saveProfile(f.req(), { orgId: 'org1', profile: { ...PROFILE, identityNumber: '' } });
  assert.equal(account.paymentProvider, 'stripe');
  assert.equal(account.paymentsEnabled, true);
  const orderId = randomUUID();
  const started = await f.service.checkout(f.req(), { orgId: 'org1', itemCode: 'standart_yearly', requestId: orderId, acceptTerms: true });
  assert.match(started.paymentPageUrl, /^https:\/\/checkout\.stripe\.test\//);
  const request = f.calls[0];
  assert.equal(request.item.price, 5988);
  assert.equal(request.email, 'a@example.com');
  assert.equal(request.successUrl, `https://api.example/billing/stripe/return?org=org1&order=${orderId}&session_id={CHECKOUT_SESSION_ID}`);
  assert.equal(request.cancelUrl, 'https://admin.example/?hesap=odeme&durum=iptal');
  assert.ok(request.expiresAt - NOW >= 30 * 60 * 1000, 'Stripe needs at least 30 minutes');
  const order = f.rows.get(`kurumHesaplari/org1/odemeler/${orderId}`);
  assert.equal(order.provider, 'stripe');
  assert.equal(order.terms.version, '2026-12-07');
  assert.equal(order.terms.ip, '85.10.20.30');

  const sessionId = order.sessionId;
  assert.match(await f.service.stripeReturn({ org: 'org1', order: orderId, session_id: 'cs_test_someoneelse123' }), /durum=hata/);
  assert.equal(await f.service.stripeReturn({ org: 'org1', order: orderId, session_id: sessionId }),
    'https://admin.example/?hesap=odeme&durum=basarili');
  assert.equal(f.rows.get('kurumHesaplari/org1').plan.code, 'standart');
  assert.equal(f.rows.get('kurumlar/org1').bitisTarihi, '10.12.2027');
  assert.equal(f.rows.get(`kurumHesaplari/org1/odemeler/${orderId}`).status, 'paid');
  // The webhook for the same session arrives later and changes nothing.
  const event = { type: 'checkout.session.completed', data: { object: { id: sessionId, status: 'complete', payment_status: 'paid',
    currency: 'try', amount_total: 598800, client_reference_id: orderId, metadata: { orgId: 'org1' }, payment_intent: 'pi_1' } } };
  assert.equal(await f.service.stripeEvent(event), 'basarili');
  assert.equal(f.rows.get('kurumlar/org1').bitisTarihi, '10.12.2027');
});

test('Stripe webhook settles unpaid-at-return orders and rejects wrong amounts or unknown sessions', async () => {
  const f = fixture({ useStripe: true });
  await f.service.saveProfile(f.req(), { orgId: 'org1', profile: PROFILE });
  const processing = randomUUID(), cheap = randomUUID(), expired = randomUUID();
  for (const id of [processing, cheap, expired]) {
    await f.service.checkout(f.req(), { orgId: 'org1', itemCode: 'mini_yearly', requestId: id, acceptTerms: true });
  }
  const sid = (id) => f.rows.get(`kurumHesaplari/org1/odemeler/${id}`).sessionId;
  f.sessions.get(sid(processing)).paid = false;
  assert.match(await f.service.stripeReturn({ org: 'org1', order: processing, session_id: sid(processing) }), /durum=bekliyor/);
  assert.equal(f.rows.get('kurumHesaplari/org1').plan, undefined);
  const object = (id, extra = {}) => ({ id: sid(id), status: 'complete', payment_status: 'paid', currency: 'try', amount_total: 238800,
    client_reference_id: id, metadata: { orgId: 'org1' }, payment_intent: 'pi_9', ...extra });
  assert.equal(await f.service.stripeEvent({ type: 'checkout.session.async_payment_succeeded', data: { object: object(processing) } }), 'basarili');
  assert.equal(f.rows.get('kurumHesaplari/org1').plan.code, 'mini');
  const end = f.rows.get('kurumlar/org1').bitisTarihi;

  assert.equal(await f.service.stripeEvent({ type: 'checkout.session.completed', data: { object: object(cheap, { amount_total: 100 }) } }), 'inceleme');
  assert.equal(f.rows.get(`kurumHesaplari/org1/odemeler/${cheap}`).status, 'needs_review');
  assert.equal(await f.service.stripeEvent({ type: 'checkout.session.expired',
    data: { object: object(expired, { status: 'expired', payment_status: 'unpaid' }) } }), 'hata');
  assert.equal(f.rows.get(`kurumHesaplari/org1/odemeler/${expired}`).status, 'failed');
  assert.equal(await f.service.stripeEvent({ type: 'checkout.session.completed',
    data: { object: object(expired, { id: 'cs_test_forged' }) } }), 'hata', 'a session not created for the order is ignored');
  assert.equal(await f.service.stripeEvent({ type: 'invoice.paid', data: { object: {} } }), 'ignored');
  assert.equal(f.rows.get('kurumlar/org1').bitisTarihi, end, 'nothing else was granted');
});

test('Stripe client: config, form encoding, idempotent session creation and webhook signatures', async () => {
  assert.equal(stripeConfigFromEnv({ STRIPE_SECRET_KEY: 'sk_test_abc' }), null, 'the webhook secret is required too');
  assert.equal(stripeConfigFromEnv({ STRIPE_SECRET_KEY: 'sk_live_abc', STRIPE_WEBHOOK_SECRET: 'whsec_x' }).live, true);
  assert.equal(formEncode({ a: { b: [{ c: 1 }] }, d: undefined }).toString(), 'a%5Bb%5D%5B0%5D%5Bc%5D=1');

  let sent;
  const client = createStripeClient({ secretKey: 'sk_test_abc' }, async (url, init) => {
    sent = { url, init };
    return { ok: true, json: async () => ({ id: 'cs_test_1', url: 'https://checkout.stripe.com/c/pay/cs_test_1' }) };
  });
  const result = await client.createCheckout({ orderId: 'o1', orgId: 'org1', item: CATALOG.ai_monthly, email: 'a@example.com',
    successUrl: 'https://api.example/s?session_id={CHECKOUT_SESSION_ID}', cancelUrl: 'https://admin.example/c', expiresAt: new Date(NOW.getTime() + 31 * 60000) });
  assert.equal(result.sessionId, 'cs_test_1');
  assert.equal(sent.url, 'https://api.stripe.com/v1/checkout/sessions');
  assert.equal(sent.init.headers['Idempotency-Key'], 'checkout-o1');
  assert.equal(sent.init.headers.Authorization, 'Bearer sk_test_abc');
  const form = new URLSearchParams(sent.init.body);
  assert.equal(form.get('line_items[0][price_data][currency]'), 'try');
  assert.equal(form.get('line_items[0][price_data][unit_amount]'), '49900');
  assert.equal(form.get('client_reference_id'), 'o1');
  assert.equal(form.get('metadata[orgId]'), 'org1');
  assert.equal(form.get('success_url'), 'https://api.example/s?session_id={CHECKOUT_SESSION_ID}');
  const failing = createStripeClient({ secretKey: 'sk_test_abc' }, async () => ({ ok: false, json: async () => ({ error: { message: 'x' } }) }));
  await assert.rejects(failing.retrieveCheckout('cs_test_1'), /payment_provider_error/);
  await assert.rejects(client.retrieveCheckout('../account'), /invalid_request/);

  const body = Buffer.from(JSON.stringify({ type: 'checkout.session.completed' }));
  const t = 1_800_000_000;
  const sig = (secret, ts = t, payload = body) => crypto.createHmac('sha256', secret).update(`${ts}.${payload}`).digest('hex');
  assert.equal(verifyWebhook(body, `t=${t},v1=${sig('whsec_a')}`, 'whsec_a', t + 10).type, 'checkout.session.completed');
  assert.throws(() => verifyWebhook(body, `t=${t},v1=${sig('whsec_b')}`, 'whsec_a', t), /invalid_signature/);
  assert.throws(() => verifyWebhook(body, `t=${t},v1=${sig('whsec_a')}`, 'whsec_a', t + 301), /invalid_signature/, 'replays are rejected');
  assert.throws(() => verifyWebhook(Buffer.from('{"type":"x"}'), `t=${t},v1=${sig('whsec_a')}`, 'whsec_a', t), /invalid_signature/);
  assert.throws(() => verifyWebhook(undefined, `t=${t},v1=${sig('whsec_a')}`, 'whsec_a', t), /invalid_signature/);
});

test('Stripe webhook route verifies the raw body and acknowledges unknown events', async () => {
  const { default: express } = await import('express');
  const { installBillingRoutes } = await import('../server/billing.js');
  const app = express();
  app.use(express.json({ verify: (req, res, buf) => { if (req.originalUrl.startsWith('/billing/stripe/webhook')) req.rawBody = buf; } }));
  installBillingRoutes(app, { db: () => ({}), auth: () => ({}), stripe: { async createCheckout() {}, async retrieveCheckout() {} },
    stripeWebhookSecret: 'whsec_route', apiBaseUrl: 'https://api.example', adminWebUrl: 'https://admin.example' });
  const server = app.listen(0);
  try {
    const url = `http://127.0.0.1:${server.address().port}/billing/stripe/webhook`;
    const body = JSON.stringify({ type: 'customer.created', data: { object: {} } });
    const t = Math.floor(Date.now() / 1000);
    const sig = crypto.createHmac('sha256', 'whsec_route').update(`${t}.${body}`).digest('hex');
    const ok = await fetch(url, { method: 'POST', headers: { 'Content-Type': 'application/json', 'Stripe-Signature': `t=${t},v1=${sig}` }, body });
    assert.equal(ok.status, 200);
    assert.deepEqual(await ok.json(), { ok: true, result: 'ignored' });
    const bad = await fetch(url, { method: 'POST', headers: { 'Content-Type': 'application/json', 'Stripe-Signature': `t=${t},v1=${sig}` },
      body: body.replace('customer', 'charge') });
    assert.equal(bad.status, 400);
  } finally {
    server.close();
  }
});

test('monthly items cost the undiscounted price; yearly items carry the discount', () => {
  const perMonth = (code) => CATALOG[code].price / CATALOG[code].months;
  assert.deepEqual([perMonth('mini_monthly'), perMonth('mini_yearly')], [349, 199]);
  assert.deepEqual([perMonth('standart_monthly'), perMonth('standart_yearly')], [699, 499]);
  assert.deepEqual([perMonth('ai_monthly'), perMonth('ai_yearly')], [499, 399]);
  const monthly = purchasePatch({}, {}, CATALOG.standart_monthly, NOW);
  assert.equal(monthly.account.plan.code, 'standart');
  assert.equal(monthly.account.plan.endsAt.toISOString(), addMonths(NOW, 1).toISOString());
  // Same plan: a yearly purchase extends the running monthly term.
  const yearly = purchasePatch({ plan: monthly.account.plan }, {}, CATALOG.standart_yearly, NOW);
  assert.equal(yearly.account.plan.endsAt.toISOString(), addMonths(addMonths(NOW, 1), 12).toISOString());
  const ai = purchasePatch({ plan: yearly.account.plan }, {}, CATALOG.ai_yearly, NOW);
  assert.equal(ai.account.aiAddon.endsAt.toISOString(), addMonths(NOW, 12).toISOString());
});
