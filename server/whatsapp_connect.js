import crypto from 'node:crypto';
import { resolveStaff, validOrgId } from './staff_actor.js';
import { membership } from './membership.js';
import { uploadTemplates, templateStatuses } from './whatsapp_messages.js';

/**
 * Self-service WhatsApp connection (Meta Embedded Signup; Mebs is a Meta Tech Provider).
 *
 * The organization's manager taps "WhatsApp'ı bağla" in the app:
 *   1. /channels/whatsapp/connect/start  → a one-time ticket and the URL of
 *      web/whatsapp-baglan.html (opened in a browser tab, also from mobile).
 *   2. The page reads the Meta app id and configuration with the ticket
 *      (/channels/whatsapp/connect/session) and runs Meta's signup popup: the
 *      manager signs in to Facebook, picks the business, adds and verifies the number.
 *   3. /channels/whatsapp/connect/finish receives Meta's code with the ticket:
 *      the code becomes the business's access token, the number is registered,
 *      the WhatsApp Business Account is subscribed to our webhook and the message
 *      templates are submitted for approval.
 *
 * The WhatsApp account belongs to the organization; Meta bills its template
 * messages to the payment method the organization adds in Meta. Without one,
 * templates fail with error 131042 and the app asks the manager to add it.
 *
 * Configuration (Cloud Run env): META_APP_ID, META_ES_CONFIG_ID (Facebook Login
 * for Business configuration of the Embedded Signup) and WHATSAPP_APP_SECRET.
 */

const GRAPH = 'https://graph.facebook.com/v21.0';
export const GRAPH_VERSION = 'v21.0';
export const TICKET_LIFETIME_MS = 20 * 60 * 1000;
export const CONNECT_PAGE = 'whatsapp-baglan.html';
const isId = (value) => /^\d{5,30}$/.test(String(value || ''));
const hash = (value) => crypto.createHash('sha256').update(value).digest('hex');

export function signupConfig(env = process.env) {
  const appId = String(env.META_APP_ID || '').trim();
  const configId = String(env.META_ES_CONFIG_ID || '').trim();
  const secret = String(env.WHATSAPP_APP_SECRET || '').trim();
  return isId(appId) && isId(configId) && secret ? { appId, configId, secret } : null;
}

function graphError(body, status) {
  const error = body?.error || {};
  return Object.assign(new Error('meta_setup_failed'), {
    detail: String(error.error_user_msg || error.message || `HTTP ${status}`).slice(0, 300),
    code: error.code,
  });
}

async function graph(fetchImpl, method, path, { token, body, query } = {}) {
  const url = new URL(`${GRAPH}/${path}`);
  for (const [key, value] of Object.entries(query || {})) url.searchParams.set(key, value);
  const response = await fetchImpl(url.toString(), {
    method,
    headers: { ...(token ? { Authorization: `Bearer ${token}` } : {}), ...(body ? { 'Content-Type': 'application/json' } : {}) },
    ...(body ? { body: JSON.stringify(body) } : {}),
  });
  let data = null;
  try { data = await response.json(); } catch (_) {}
  if (!response.ok) throw graphError(data, response.status);
  return data || {};
}

export function installWhatsAppConnectRoutes(app, { db: getDb, auth, logger, env = process.env,
  fetchImpl = (...args) => fetch(...args), now = () => new Date(),
  adminWebUrl = 'https://kurumtakip-admin.web.app' }) {
  const KNOWN = ['unauthorized', 'forbidden', 'invalid_request', 'not_found', 'signup_unavailable', 'ai_addon_required',
    'ticket_invalid', 'number_in_use', 'meta_setup_failed', 'not_connected'];
  const STATUS = { unauthorized: 401, forbidden: 403, not_found: 404, signup_unavailable: 503, ai_addon_required: 402,
    ticket_invalid: 410, number_in_use: 409, meta_setup_failed: 502, not_connected: 409 };
  function route(path, handler) {
    app.post(path, async (req, res) => {
      res.set?.('Cache-Control', 'no-store');
      try {
        return res.json({ ok: true, ...(await handler(req, req.body || {})) });
      } catch (err) {
        const code = KNOWN.includes(err.message) ? err.message : 'request_failed';
        if (code === 'request_failed' || code === 'meta_setup_failed') {
          logger?.error?.({ err, detail: err.detail }, '[whatsapp-connect] request failed');
        }
        return res.status(STATUS[code] || (code === 'request_failed' ? 500 : 400))
          .json({ ok: false, error: code, ...(err.detail ? { detail: err.detail } : {}) });
      }
    });
  }

  const accountRef = (orgId) => getDb().collection('kurumHesaplari').doc(orgId);
  const secretRef = (orgId) => getDb().collection('serverSecrets').doc(`whatsapp_${orgId}`);
  const ticketRef = (ticket) => getDb().collection('whatsappConnectTickets').doc(hash(ticket));

  async function access(orgId) {
    const [org, account] = await Promise.all([getDb().collection('kurumlar').doc(orgId).get(), accountRef(orgId).get()]);
    if (!org.exists) throw new Error('not_found');
    return { org: org.data(), account: account.data() || {}, aiActive: membership(org.data(), account.data() || {}, now()).aiActive };
  }

  async function setChannel(orgId, patch) {
    const ref = accountRef(orgId);
    await getDb().runTransaction(async (tx) => {
      const stored = (await tx.get(ref)).data()?.channels || {};
      tx.set(ref, { channels: { ...stored, whatsapp: { ...(stored.whatsapp || {}), ...patch, updatedAt: now() } },
        updatedAt: now() }, { merge: true });
    });
  }

  // 1. The manager starts: a one-time ticket for the browser page.
  route('/channels/whatsapp/connect/start', async (req, body) => {
    const orgId = String(body.orgId || '');
    const { identity } = await resolveStaff({ db: getDb, auth }, req, orgId, { manager: true });
    if (!signupConfig(env)) throw new Error('signup_unavailable');
    if (!(await access(orgId)).aiActive) throw new Error('ai_addon_required');
    const ticket = crypto.randomBytes(32).toString('hex');
    await ticketRef(ticket).set({ orgId, uid: identity.uid, coexistence: body.coexistence === true,
      createdAt: now(), expiresAt: new Date(now().getTime() + TICKET_LIFETIME_MS) });
    return { url: `${adminWebUrl}/${CONNECT_PAGE}#t=${ticket}` };
  });

  async function liveTicket(ticket) {
    if (!/^[0-9a-f]{64}$/.test(String(ticket || ''))) throw new Error('ticket_invalid');
    const snap = await ticketRef(ticket).get();
    const data = snap.data();
    const expires = data?.expiresAt?.toDate?.() || (data?.expiresAt ? new Date(data.expiresAt) : null);
    if (!data || data.usedAt || !expires || expires.getTime() <= now().getTime()) throw new Error('ticket_invalid');
    return data;
  }

  // 2. The page asks what to show and which Meta app to open.
  route('/channels/whatsapp/connect/session', async (req, body) => {
    const ticket = await liveTicket(body.ticket);
    const config = signupConfig(env);
    if (!config) throw new Error('signup_unavailable');
    const { org } = await access(ticket.orgId);
    return { appId: config.appId, configId: config.configId, graphVersion: GRAPH_VERSION,
      orgName: String(org.kurumadi || org.name || ''), coexistence: ticket.coexistence === true };
  });

  // 3. Meta's popup finished: set the number up for the organization.
  route('/channels/whatsapp/connect/finish', async (req, body) => {
    const config = signupConfig(env);
    if (!config) throw new Error('signup_unavailable');
    const code = String(body.code || '');
    const wabaId = String(body.wabaId || ''), phoneNumberId = String(body.phoneNumberId || '');
    if (!code || code.length > 2000 || !isId(wabaId) || !isId(phoneNumberId)) throw new Error('invalid_request');
    // The ticket is used once, even when a later step fails (the manager starts again).
    const ref = ticketRef(String(body.ticket || ''));
    const ticket = await liveTicket(body.ticket);
    await getDb().runTransaction(async (tx) => {
      if ((await tx.get(ref)).data()?.usedAt) throw new Error('ticket_invalid');
      tx.set(ref, { usedAt: now() }, { merge: true });
    });
    const { orgId, uid } = ticket;
    const coexistence = ticket.coexistence === true;
    if (!(await access(orgId)).aiActive) throw new Error('ai_addon_required');
    const taken = await getDb().collection('serverSecrets').where('phoneNumberId', '==', phoneNumberId).limit(5).get();
    if (taken.docs.some((doc) => doc.id !== `whatsapp_${orgId}`)) throw new Error('number_in_use');

    const { access_token: token } = await graph(fetchImpl, 'GET', 'oauth/access_token', {
      query: { client_id: config.appId, client_secret: config.secret, code } });
    if (!token) throw Object.assign(new Error('meta_setup_failed'), { detail: 'Meta erişim anahtarı vermedi.' });
    // The number must belong to the account the business shared with us.
    const numbers = await graph(fetchImpl, 'GET', `${wabaId}/phone_numbers`, { token,
      query: { fields: 'id,display_phone_number,verified_name,name_status' } });
    const number = (numbers.data || []).find((n) => String(n.id) === phoneNumberId);
    if (!number) throw Object.assign(new Error('meta_setup_failed'), { detail: 'Numara bu WhatsApp hesabında bulunamadı.' });

    const pin = String(crypto.randomInt(0, 1000000)).padStart(6, '0');
    await secretRef(orgId).set({ phoneNumberId, wabaId, accessToken: token, businessId: String(body.businessId || ''),
      pin, coexistence, source: 'embedded_signup', connectedBy: uid, updatedAt: now() });
    const phone = String(number.display_phone_number || '');
    try {
      await graph(fetchImpl, 'POST', `${wabaId}/subscribed_apps`, { token });
      // A number kept in the WhatsApp Business app is already registered by Meta.
      if (!coexistence) {
        await graph(fetchImpl, 'POST', `${phoneNumberId}/register`, { token,
          body: { messaging_product: 'whatsapp', pin } });
      }
    } catch (err) {
      // Platform admins see the request in Kanal Talepleri and finish it by hand.
      await setChannel(orgId, { status: 'requested', phone, requestedAt: now(), requestedBy: uid,
        setupError: err.detail || 'Meta kurulumu tamamlanamadı.' });
      throw err;
    }
    let templates = [];
    try {
      templates = await uploadTemplates({ wabaId, token, fetchImpl });
    } catch (err) {
      logger?.warn?.({ err, orgId }, '[whatsapp-connect] templates not submitted');
    }
    await setChannel(orgId, { status: 'connected', phone, verifiedName: String(number.verified_name || ''),
      connectedAt: now(), connectedBy: uid, source: 'embedded_signup', coexistence, setupError: null });
    return { phone, verifiedName: String(number.verified_name || ''),
      templatesSubmitted: templates.filter((t) => t.result !== 'failed').length };
  });

  // The organization's view: number, display name review, templates and payment.
  route('/channels/whatsapp/status', async (req, body) => {
    const orgId = String(body.orgId || '');
    await resolveStaff({ db: getDb, auth }, req, orgId, { manager: true });
    const { account, aiActive } = await access(orgId);
    const channel = account.channels?.whatsapp || {};
    const result = { signupAvailable: Boolean(signupConfig(env)), aiActive,
      status: ['requested', 'connected'].includes(channel.status) ? channel.status : 'none',
      phone: String(channel.phone || ''), verifiedName: String(channel.verifiedName || ''),
      setupError: channel.setupError || null, paymentIssue: Boolean(account.whatsappPaymentIssueAt) };
    if (result.status !== 'connected') return result;
    const secret = (await secretRef(orgId).get()).data() || {};
    const token = String(secret.accessToken || env.WHATSAPP_ACCESS_TOKEN || '');
    if (!token || !isId(secret.phoneNumberId)) return result;
    try {
      const number = await graph(fetchImpl, 'GET', secret.phoneNumberId, { token,
        query: { fields: 'display_phone_number,verified_name,name_status,quality_rating' } });
      Object.assign(result, { verifiedName: String(number.verified_name || result.verifiedName),
        nameStatus: String(number.name_status || ''), quality: String(number.quality_rating || '') });
    } catch (_) { /* shown without Meta's live details */ }
    if (isId(secret.wabaId)) {
      try {
        const list = await templateStatuses({ wabaId: secret.wabaId, token, fetchImpl });
        const count = (status) => list.filter((t) => t.status === status).length;
        result.templates = { total: list.length, approved: count('APPROVED'),
          pending: count('PENDING') + count('IN_APPEAL'), rejected: count('REJECTED'), missing: count('MISSING') };
      } catch (_) { /* idem */ }
    }
    return result;
  });

  // The manager disconnects: Meta stops sending us messages; credentials are removed.
  route('/channels/whatsapp/disconnect', async (req, body) => {
    const orgId = String(body.orgId || '');
    if (!validOrgId(orgId)) throw new Error('invalid_request');
    const { identity } = await resolveStaff({ db: getDb, auth }, req, orgId, { manager: true });
    const secret = (await secretRef(orgId).get()).data() || {};
    if (secret.source === 'embedded_signup' && secret.accessToken) {
      const token = secret.accessToken;
      await graph(fetchImpl, 'DELETE', `${secret.wabaId}/subscribed_apps`, { token }).catch(() => {});
      // The number can be used in the WhatsApp app again (a coexistence number never left it).
      if (!secret.coexistence) {
        await graph(fetchImpl, 'POST', `${secret.phoneNumberId}/deregister`, { token }).catch(() => {});
      }
    }
    await secretRef(orgId).delete();
    await setChannel(orgId, { status: 'none', disconnectedAt: now(), disconnectedBy: identity.uid });
    return {};
  });
}
