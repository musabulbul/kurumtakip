import { membership } from './membership.js';
import { describeChannels } from './billing_catalog.js';
import { uploadTemplates, templateStatuses, sendTemplate, TEMPLATES, whatsappPhone } from './whatsapp_messages.js';

/**
 * Platform admin: WhatsApp Business / Instagram connection requests.
 *
 * Organizations request a connection from Settings → WhatsApp ve Instagram
 * (kurumHesaplari/{org}.channels.*.status = 'requested'). Here the platform
 * admin enters the Meta identifiers, marks the channel connected, creates the
 * message templates on the organization's WhatsApp Business Account and sends a
 * test message. Access tokens are write-only: they are never returned.
 */

const CHANNELS = ['whatsapp', 'instagram'];
const STATUSES = ['none', 'requested', 'connected'];
const KNOWN = ['unauthorized', 'forbidden', 'invalid_request', 'not_found', 'whatsapp_credentials_missing',
  'waba_missing', 'whatsapp_api_error', 'invalid_phone'];

const iso = (value) => {
  const date = value?.toDate instanceof Function ? value.toDate() : value ? new Date(value) : null;
  return date && Number.isFinite(date.getTime()) ? date.toISOString() : null;
};
const isId = (value) => /^\d{5,30}$/.test(String(value || ''));

export function installChannelAdminRoutes(app, { db: getDb, auth: getAuth, logger, env = process.env,
  fetchImpl = (...args) => fetch(...args), now = () => new Date() }) {
  async function requireAdmin(req) {
    const token = /^Bearer (\S+)$/i.exec(String(req.headers.authorization || ''))?.[1];
    if (!token) throw new Error('unauthorized');
    let identity;
    try { identity = await getAuth().verifyIdToken(token); } catch (_) { throw new Error('unauthorized'); }
    if (identity.platformAdmin !== true) throw new Error('forbidden');
    return identity;
  }

  const orgIdOf = (body) => {
    const orgId = String(body?.orgId || '').trim();
    if (!orgId || orgId.includes('/')) throw new Error('invalid_request');
    return orgId;
  };

  async function secrets(db, orgId) {
    const data = (await db.collection('serverSecrets').doc(`whatsapp_${orgId}`).get()).data() || {};
    const token = String(data.accessToken || env.WHATSAPP_ACCESS_TOKEN || '').trim();
    return { phoneNumberId: String(data.phoneNumberId || ''), wabaId: String(data.wabaId || ''), token,
      ownToken: Boolean(String(data.accessToken || '').trim()),
      // Webhook signatures: the number's own Meta app secret, or the platform's.
      hasAppSecret: Boolean(String(data.appSecret || env.WHATSAPP_APP_SECRET || '').trim()),
      ownAppSecret: Boolean(String(data.appSecret || '').trim()) };
  }

  function route(path, handler) {
    app.post(path, async (req, res) => {
      try {
        const identity = await requireAdmin(req);
        return res.json({ ok: true, ...(await handler(req.body || {}, identity)) });
      } catch (err) {
        const code = KNOWN.includes(err.message) ? err.message : 'request_failed';
        if (code === 'request_failed') logger?.error?.({ err }, '[channels] admin request failed');
        const status = { unauthorized: 401, forbidden: 403, not_found: 404, whatsapp_api_error: 502 }[code] ||
          (code === 'request_failed' ? 500 : 400);
        return res.status(status).json({ ok: false, error: code, ...(err.detail ? { detail: err.detail } : {}) });
      }
    });
  }

  // Organizations with a request or a connection (or one organization by id).
  route('/admin/channels/list', async (body) => {
    const db = getDb();
    const accounts = body.orgId
      ? [await db.collection('kurumHesaplari').doc(orgIdOf(body)).get()]
      : (await db.collection('kurumHesaplari').get()).docs;
    const items = [];
    for (const account of accounts) {
      const data = account.data?.() || {};
      const channels = describeChannels(data.channels);
      if (!body.orgId && CHANNELS.every((c) => channels[c].status === 'none')) continue;
      const org = (await db.collection('kurumlar').doc(account.id).get()).data() || {};
      const wa = await secrets(db, account.id);
      const stored = data.channels || {};
      items.push({
        orgId: account.id,
        orgName: String(org.kurumadi || org.name || account.id),
        aiActive: membership(org, data, now()).aiActive,
        whatsapp: { ...channels.whatsapp, requestedAt: iso(stored.whatsapp?.requestedAt),
          connectedAt: iso(stored.whatsapp?.connectedAt), phoneNumberId: wa.phoneNumberId, wabaId: wa.wabaId,
          hasToken: Boolean(wa.token), ownToken: wa.ownToken, hasAppSecret: wa.hasAppSecret, ownAppSecret: wa.ownAppSecret,
          // Self-service signups that stopped half way show Meta's reason here.
          setupError: stored.whatsapp?.setupError || null, selfService: stored.whatsapp?.source === 'embedded_signup' },
        instagram: { ...channels.instagram, requestedAt: iso(stored.instagram?.requestedAt),
          connectedAt: iso(stored.instagram?.connectedAt) },
      });
    }
    // Waiting requests first.
    const waiting = (item) => CHANNELS.some((c) => item[c].status === 'requested');
    items.sort((a, b) => Number(waiting(b)) - Number(waiting(a)) || a.orgName.localeCompare(b.orgName, 'tr'));
    return { items };
  });

  route('/admin/channels/update', async (body, identity) => {
    const db = getDb();
    const orgId = orgIdOf(body);
    const channel = String(body.channel || '');
    const status = String(body.status || '');
    if (!CHANNELS.includes(channel) || !STATUSES.includes(status)) throw new Error('invalid_request');
    if (!(await db.collection('kurumlar').doc(orgId).get()).exists) throw new Error('not_found');

    if (channel === 'whatsapp') {
      const patch = {};
      for (const key of ['phoneNumberId', 'wabaId']) {
        if (body[key] == null) continue;
        const value = String(body[key]).trim();
        if (value && !isId(value)) throw new Error('invalid_request');
        patch[key] = value;
      }
      const token = String(body.accessToken || '').trim();
      if (token) {
        if (token.length > 1000 || /\s/.test(token)) throw new Error('invalid_request');
        patch.accessToken = token;
      }
      const appSecret = String(body.appSecret || '').trim();
      if (appSecret) {
        if (!/^[0-9a-f]{32}$/i.test(appSecret)) throw new Error('invalid_request');
        patch.appSecret = appSecret;
      }
      const current = await secrets(db, orgId);
      const next = { phoneNumberId: patch.phoneNumberId ?? current.phoneNumberId, token: token || current.token };
      if (status === 'connected' && (!next.phoneNumberId || !next.token)) throw new Error('whatsapp_credentials_missing');
      if (Object.keys(patch).length) {
        await db.collection('serverSecrets').doc(`whatsapp_${orgId}`).set(
          { ...patch, updatedAt: now(), updatedBy: identity.uid }, { merge: true });
      }
    }

    const label = channel === 'whatsapp' ? 'phone' : 'username';
    const ref = db.collection('kurumHesaplari').doc(orgId);
    await db.runTransaction(async (tx) => {
      const stored = (await tx.get(ref)).data()?.channels || {};
      const entry = { ...(stored[channel] || {}), status, updatedAt: now(), updatedBy: identity.uid };
      if (body[label] != null) entry[label] = String(body[label]).trim().slice(0, 100);
      if (status === 'connected' && stored[channel]?.status !== 'connected') entry.connectedAt = now();
      tx.set(ref, { channels: { ...stored, [channel]: entry }, updatedAt: now() }, { merge: true });
    });
    return {};
  });

  async function waba(body) {
    const orgId = orgIdOf(body);
    const wa = await secrets(getDb(), orgId);
    if (!wa.wabaId) throw new Error('waba_missing');
    if (!wa.token) throw new Error('whatsapp_credentials_missing');
    return wa;
  }

  route('/admin/channels/templates/upload', async (body) => {
    const wa = await waba(body);
    return { results: await uploadTemplates({ wabaId: wa.wabaId, token: wa.token, fetchImpl }) };
  });

  route('/admin/channels/templates/status', async (body) => {
    const wa = await waba(body);
    return { templates: await templateStatuses({ wabaId: wa.wabaId, token: wa.token, fetchImpl }) };
  });

  // Sends the "reservation created" template with sample values to a test phone.
  route('/admin/channels/test', async (body) => {
    const orgId = orgIdOf(body);
    const to = whatsappPhone(body.phone);
    if (!to) throw new Error('invalid_phone');
    const wa = await secrets(getDb(), orgId);
    if (!wa.phoneNumberId || !wa.token) throw new Error('whatsapp_credentials_missing');
    const org = (await getDb().collection('kurumlar').doc(orgId).get()).data() || {};
    const sample = [...TEMPLATES.reservation.example];
    sample[4] = String(org.kurumadi || sample[4]);
    try {
      await sendTemplate({ credentials: { phoneNumberId: wa.phoneNumberId, accessToken: wa.token }, to,
        template: TEMPLATES.reservation, params: sample, fetchImpl });
    } catch (err) {
      const error = new Error('whatsapp_api_error');
      error.detail = err.detail || err.message;
      throw error;
    }
    return {};
  });
}
