import express from 'express';
import { CATALOG, describeAccount, describeChannels, publicCatalog, purchasePatch, toDate } from './billing_catalog.js';
import { resolveStaff, validOrgId } from './staff_actor.js';

const ACCOUNTS = 'kurumHesaplari';
const ORDER_REUSE_MS = 25 * 60 * 1000;
const UUID = /^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/i;

const reject = (code = 'invalid_request') => { throw new Error(code); };
const text = (value, max, required = true) => {
  const v = typeof value === 'string' ? value.trim() : '';
  if ((required && !v) || v.length > max) reject('invalid_billing_profile');
  return v;
};

export function validTckn(value) {
  if (!/^[1-9]\d{10}$/.test(value)) return false;
  const d = [...value].map(Number);
  const odd = d[0] + d[2] + d[4] + d[6] + d[8], even = d[1] + d[3] + d[5] + d[7];
  return ((odd * 7 - even) % 10 + 10) % 10 === d[9] && d.slice(0, 10).reduce((a, b) => a + b, 0) % 10 === d[10];
}

export function validateBillingProfile(raw, previous) {
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) reject('invalid_billing_profile');
  const type = raw.type === 'kurumsal' ? 'kurumsal' : raw.type === 'bireysel' ? 'bireysel' : reject('invalid_billing_profile');
  const typedId = String(raw.identityNumber || '').replace(/\s/g, '');
  const identityNumber = typedId || previous?.identityNumber || '';
  if (!validTckn(identityNumber)) reject('invalid_billing_profile');
  const email = text(raw.email, 160);
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) reject('invalid_billing_profile');
  const phone = String(raw.phone || '').replace(/\D/g, '').replace(/^(90|0)/, '');
  if (!/^5\d{9}$/.test(phone)) reject('invalid_billing_profile');
  const profile = { type, name: text(raw.name, 60), surname: text(raw.surname, 60), identityNumber, email,
    phone: `+90${phone}`, address: text(raw.address, 300), city: text(raw.city, 60), district: text(raw.district, 60, false),
    companyTitle: '', taxOffice: '', taxNumber: '' };
  if (type === 'kurumsal') {
    profile.companyTitle = text(raw.companyTitle, 200);
    profile.taxOffice = text(raw.taxOffice, 80);
    profile.taxNumber = String(raw.taxNumber || '').replace(/\D/g, '');
    if (!/^\d{10}$/.test(profile.taxNumber)) reject('invalid_billing_profile');
  }
  return profile;
}

// Cloud Run appends the caller address as the last X-Forwarded-For entry.
const clientIp = (req) => {
  const forwarded = String(req.headers?.['x-forwarded-for'] || '').split(',').map((v) => v.trim()).filter(Boolean);
  const ip = (forwarded.at(-1) || String(req.ip || '')).replace(/^::ffff:/, '');
  return /^[\d.:a-f]{3,45}$/i.test(ip) ? ip : '127.0.0.1';
};

const maskProfile = (p) => p && { ...p, identityNumber: undefined, identityNumberHint: p.identityNumber ? `•••••••••${p.identityNumber.slice(-2)}` : '' };

export function createBillingService({ db, auth, iyzico, apiBaseUrl, adminWebUrl, now = () => new Date() }) {
  const accountRef = (orgId) => db().collection(ACCOUNTS).doc(orgId);
  const orgRef = (orgId) => db().collection('kurumlar').doc(orgId);

  async function account(req, orgId) {
    await resolveStaff({ db, auth }, req, orgId, { manager: true });
    const [acc, org, orders] = await Promise.all([accountRef(orgId).get(), orgRef(orgId).get(),
      accountRef(orgId).collection('odemeler').orderBy('createdAt', 'desc').limit(20).get()]);
    if (!org.exists) reject('not_found');
    const description = describeAccount(acc.data(), org.data(), now());
    return { ok: true, orgId, ...description, billingProfile: maskProfile(description.billingProfile),
      catalog: publicCatalog(), paymentsEnabled: !!iyzico,
      orders: orders.docs.map((o) => {
        const d = o.data();
        return { id: o.id, itemCode: d.itemCode, name: d.name, total: d.total, currency: d.currency, status: d.status,
          createdAt: toDate(d.createdAt)?.toISOString() || null, paidAt: toDate(d.paidAt)?.toISOString() || null };
      }) };
  }

  async function saveProfile(req, body) {
    const orgId = body?.orgId;
    const { identity } = await resolveStaff({ db, auth }, req, orgId, { manager: true });
    const ref = accountRef(orgId);
    const previous = (await ref.get()).data()?.billingProfile;
    const profile = validateBillingProfile(body.profile, previous);
    await ref.set({ billingProfile: profile, profileUpdatedBy: identity.uid, updatedAt: now() }, { merge: true });
    return account(req, orgId);
  }

  async function checkout(req, body) {
    const orgId = body?.orgId, item = CATALOG[body?.itemCode];
    if (!item || !UUID.test(String(body?.requestId || ''))) reject();
    const { identity } = await resolveStaff({ db, auth }, req, orgId, { manager: true });
    if (!iyzico || !apiBaseUrl) reject('billing_not_configured');
    const orderId = body.requestId.toLowerCase();
    const orderRef = accountRef(orgId).collection('odemeler').doc(orderId);
    const [acc, org, existing] = await Promise.all([accountRef(orgId).get(), orgRef(orgId).get(), orderRef.get()]);
    if (!org.exists) reject('not_found');
    if (existing.exists) {
      const d = existing.data();
      const fresh = now() - (toDate(d.createdAt)?.getTime() || 0) < ORDER_REUSE_MS;
      if (d.itemCode !== item.code || d.createdBy !== identity.uid) reject('idempotency_conflict');
      if (d.status === 'pending' && fresh && d.paymentPageUrl) return { ok: true, orderId, paymentPageUrl: d.paymentPageUrl };
      reject('order_closed');
    }
    const profile = acc.data()?.billingProfile;
    if (!profile) reject('billing_profile_required');
    purchasePatch(acc.data(), org.data(), item, now()); // Fails early when the purchase is not allowed.
    await orderRef.create({ itemCode: item.code, name: item.name, total: item.price, currency: 'TRY',
      status: 'initializing', createdBy: identity.uid, createdAt: now() });
    const contactName = profile.type === 'kurumsal' ? profile.companyTitle : `${profile.name} ${profile.surname}`;
    const address = { contactName, city: profile.city, country: 'Turkey',
      address: [profile.address, profile.district].filter(Boolean).join(', ') };
    try {
      const callbackUrl = `${apiBaseUrl}/billing/iyzico/callback?org=${encodeURIComponent(orgId)}&order=${orderId}`;
      const { token, paymentPageUrl } = await iyzico.initializeCheckout({ orderId, price: item.price, items: [item], callbackUrl, address,
        buyer: { id: orgId, name: profile.name, surname: profile.surname, identityNumber: profile.identityNumber,
          email: profile.email, gsmNumber: profile.phone, registrationAddress: address.address, city: profile.city,
          country: 'Turkey', ip: clientIp(req) } });
      await orderRef.update({ status: 'pending', token, paymentPageUrl, updatedAt: now() });
      return { ok: true, orderId, paymentPageUrl };
    } catch (error) {
      await orderRef.update({ status: 'failed', failure: 'initialize', updatedAt: now() }).catch(() => {});
      throw error.message === 'payment_provider_error' ? error : new Error('payment_provider_error');
    }
  }

  /**
   * Records a WhatsApp Business / Instagram connection request. Connecting these
   * channels is part of the Mebs AI add-on; support completes the Meta setup.
   */
  async function requestChannel(req, body) {
    const orgId = body?.orgId, channel = body?.channel;
    if (!['whatsapp', 'instagram'].includes(channel)) reject();
    const { identity } = await resolveStaff({ db, auth }, req, orgId, { manager: true });
    let entry;
    if (channel === 'whatsapp') {
      const phone = String(body.phone || '').replace(/\D/g, '').replace(/^(90|0)/, '');
      if (!/^5\d{9}$/.test(phone)) reject('invalid_channel');
      entry = { phone: `+90${phone}` };
    } else {
      const username = String(body.username || '').trim().replace(/^@/, '');
      if (!/^[A-Za-z0-9._]{1,30}$/.test(username)) reject('invalid_channel');
      entry = { username };
    }
    const ref = accountRef(orgId), org = orgRef(orgId);
    await db().runTransaction(async (tx) => {
      const [acc, orgDoc] = await Promise.all([tx.get(ref), tx.get(org)]);
      if (!orgDoc.exists) reject('not_found');
      if (!describeAccount(acc.data(), orgDoc.data(), now()).aiAddon.active) reject('ai_addon_required');
      const current = describeChannels(acc.data()?.channels)[channel];
      if (current.status === 'connected') reject('channel_connected');
      const channels = { ...(acc.data()?.channels || {}),
        [channel]: { ...entry, status: 'requested', requestedAt: now(), requestedBy: identity.uid } };
      tx.set(ref, { channels, updatedAt: now() }, { merge: true });
    });
    return account(req, orgId);
  }

  /** Handles iyzico's browser POST; returns the admin web URL to redirect to. */
  async function settle(query, body) {
    const result = (state) => `${adminWebUrl}/?hesap=odeme&durum=${state}`;
    const orgId = query?.org, orderId = String(query?.order || '').toLowerCase(), token = String(body?.token || '');
    if (!validOrgId(orgId) || !UUID.test(orderId) || !/^[\w-]{10,200}$/.test(token) || !iyzico) return result('hata');
    const orderRef = accountRef(orgId).collection('odemeler').doc(orderId);
    const order = await orderRef.get();
    if (!order.exists || order.data().token !== token) return result('hata');
    if (order.data().status === 'paid') return result('basarili');
    const detail = await iyzico.retrieveCheckout({ orderId, token });
    const item = CATALOG[order.data().itemCode];
    if (!detail.paid || !item) {
      await orderRef.update({ status: 'failed', failure: String(detail.reason || 'not_paid').slice(0, 60), updatedAt: now() });
      return result('hata');
    }
    if (detail.basketId !== orderId || detail.conversationId !== orderId || detail.currency !== 'TRY' ||
        Math.abs(detail.paidPrice - order.data().total) > 0.005) {
      await orderRef.update({ status: 'needs_review', failure: 'amount_or_reference_mismatch', paymentId: detail.paymentId, updatedAt: now() });
      return result('inceleme');
    }
    let state = 'basarili';
    await db().runTransaction(async (tx) => {
      const [live, acc, org] = await Promise.all([tx.get(orderRef), tx.get(accountRef(orgId)), tx.get(orgRef(orgId))]);
      if (live.data()?.status === 'paid') return;
      const settled = { paymentId: detail.paymentId, paidAt: now(), updatedAt: now() };
      let patch;
      try { patch = purchasePatch(acc.data(), org.data(), item, now()); } catch (error) {
        // Money was taken but the entitlement cannot be applied automatically.
        state = 'inceleme';
        tx.update(orderRef, { ...settled, status: 'needs_review', failure: error.message });
        return;
      }
      tx.set(accountRef(orgId), { ...patch.account, updatedAt: now() }, { merge: true });
      if (patch.org && org.exists) tx.update(orgRef(orgId), patch.org);
      tx.update(orderRef, { ...settled, status: 'paid' });
    });
    return result(state);
  }

  return { account, saveProfile, checkout, settle, requestChannel };
}

const KNOWN = ['unauthorized', 'forbidden', 'not_found', 'invalid_request', 'invalid_billing_profile', 'billing_profile_required',
  'billing_not_configured', 'plan_change_requires_support', 'plan_required', 'idempotency_conflict', 'order_closed',
  'payment_provider_error', 'invalid_channel', 'ai_addon_required', 'channel_connected'];
const STATUS = { unauthorized: 401, forbidden: 403, not_found: 404, idempotency_conflict: 409, order_closed: 409,
  billing_not_configured: 503, payment_provider_error: 502, ai_addon_required: 402, channel_connected: 409 };

export function installBillingRoutes(app, dependencies, logger) {
  const service = createBillingService(dependencies);
  const route = (path, fn) => app.post(path, async (req, res) => {
    res.set?.('Cache-Control', 'no-store');
    try { return res.json(await fn(req)); } catch (e) {
      const code = KNOWN.includes(e.message) ? e.message : 'temporarily_unavailable';
      if (code === 'temporarily_unavailable' || code === 'payment_provider_error') logger?.error?.({ err: e }, 'billing failure');
      return res.status(STATUS[code] || (code === 'temporarily_unavailable' ? 503 : 400)).json({ ok: false, error: code });
    }
  });
  route('/billing/account', (req) => service.account(req, req.body?.orgId));
  route('/billing/profile', (req) => service.saveProfile(req, req.body));
  route('/billing/checkout', (req) => service.checkout(req, req.body));
  route('/billing/channels/request', (req) => service.requestChannel(req, req.body));
  app.post('/billing/iyzico/callback', express.urlencoded({ extended: false, limit: '8kb' }), async (req, res) => {
    let target;
    try { target = await service.settle(req.query, req.body); } catch (e) {
      logger?.error?.({ err: e }, 'billing callback failure');
      target = `${dependencies.adminWebUrl}/?hesap=odeme&durum=inceleme`;
    }
    res.set('Cache-Control', 'no-store');
    return res.redirect(303, target);
  });
}
