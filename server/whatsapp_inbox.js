import crypto from 'node:crypto';
import { FieldValue } from '@google-cloud/firestore';
import { orgWhatsApp } from './whatsapp_messages.js';
import { newSessionToken, sessionTokenHash } from './booking_session.js';
import { normalizeRole } from './secure_routes.js';
import {
  conversationRef, recordInbound, recordOutbound, recordStatus, recentMessages, windowOpen, aiPaused, toDate,
} from './whatsapp_conversations.js';
import { buildSystemPrompt, createTools, historyToContents, runAssistant } from './whatsapp_ai.js';

/**
 * Incoming WhatsApp messages (Meta Cloud API webhook) and the staff inbox.
 *
 * Meta calls POST /whatsapp/webhook for every message to a connected number.
 * The message is stored in the organization's conversation and, with the Mebs
 * AI add-on, answered by the AI (server/whatsapp_ai.js). Staff read and answer
 * conversations in the app (WhatsApp Mesajları); a staff reply or an AI
 * hand-off keeps the AI quiet in that conversation for AI_PAUSE_MS.
 *
 * Configuration (Cloud Run env, or per number in serverSecrets/whatsapp_{org}):
 *   WHATSAPP_VERIFY_TOKEN  – the "Verify token" entered in the Meta app's webhook settings
 *   WHATSAPP_APP_SECRET    – the Meta app secret; signs every webhook call
 *                            (appSecret in serverSecrets for a number on another Meta app)
 */

const GRAPH_API = 'https://graph.facebook.com/v21.0';
export const PERMISSION = 'can_manage_whatsapp_messages';
export const AI_PAUSE_MS = 12 * 3600 * 1000;
export const AI_DAILY_LIMIT = 300;
export const AI_HOURLY_LIMIT_PER_CONVERSATION = 20;
export const STAFF_ALERT_INTERVAL_MS = 10 * 60 * 1000;
export const SESSION_MS = 10 * 60 * 1000;
export const MAX_TEXT = 4000;
export const FALLBACK_REPLY = 'Mesajınızı aldık, ilgili arkadaşımız en kısa sürede size dönüş yapacak.';

const MEDIA_LABELS = { image: 'Görsel', video: 'Video', audio: 'Sesli mesaj', document: 'Belge', sticker: 'Çıkartma',
  location: 'Konum', contacts: 'Kişi kartı', reaction: 'Tepki' };

/** Constant-time check of Meta's X-Hub-Signature-256 against any configured app secret. */
export function verifySignature(rawBody, header, secrets) {
  const match = /^sha256=([0-9a-f]{64})$/i.exec(String(header || ''));
  if (!match || !rawBody) return false;
  const given = Buffer.from(match[1].toLowerCase(), 'hex');
  return secrets.filter(Boolean).some((secret) => {
    const expected = crypto.createHmac('sha256', secret).update(rawBody).digest();
    return expected.length === given.length && crypto.timingSafeEqual(expected, given);
  });
}

/** The text of a WhatsApp message; media and other types become a short label. */
export function messageText(message) {
  switch (message?.type) {
    case 'text': return { type: 'text', text: String(message.text?.body || '') };
    case 'button': return { type: 'button', text: String(message.button?.text || '') };
    case 'interactive': {
      const reply = message.interactive?.button_reply || message.interactive?.list_reply || {};
      return { type: 'interactive', text: String(reply.title || '') };
    }
    default: {
      const label = MEDIA_LABELS[message?.type] || 'Desteklenmeyen mesaj';
      const caption = message?.[message?.type]?.caption;
      return { type: String(message?.type || 'unknown'), text: `[${label}]${caption ? ` ${caption}` : ''}` };
    }
  }
}

/** Messages and delivery receipts in a webhook payload. */
export function parseWebhook(body) {
  const messages = [], statuses = [];
  for (const entry of Array.isArray(body?.entry) ? body.entry : []) {
    for (const change of Array.isArray(entry?.changes) ? entry.changes : []) {
      if (change?.field !== 'messages') continue;
      const value = change.value || {};
      const phoneNumberId = String(value.metadata?.phone_number_id || '');
      const names = new Map((value.contacts || []).map((c) => [String(c.wa_id), String(c.profile?.name || '')]));
      for (const message of value.messages || []) {
        if (!message?.id || !/^\d{6,20}$/.test(String(message.from || ''))) continue;
        messages.push({ phoneNumberId, id: String(message.id), from: String(message.from),
          name: names.get(String(message.from)) || '', timestamp: Number(message.timestamp) || 0,
          ...messageText(message) });
      }
      for (const status of value.statuses || []) {
        if (!status?.id || !status.recipient_id) continue;
        statuses.push({ phoneNumberId, id: String(status.id), waId: String(status.recipient_id),
          status: String(status.status || ''), error: status.errors?.[0]?.title || status.errors?.[0]?.message || '' });
      }
    }
  }
  return { messages, statuses };
}

/** '905321234567' → '5321234567' (Turkish mobile numbers only; others cannot book). */
export function localPhone(waId) {
  const digits = String(waId || '');
  return /^905\d{9}$/.test(digits) ? digits.slice(2) : null;
}

export async function sendText({ credentials, to, text, fetchImpl = fetch }) {
  const response = await fetchImpl(`${GRAPH_API}/${credentials.phoneNumberId}/messages`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${credentials.accessToken}` },
    body: JSON.stringify({ messaging_product: 'whatsapp', recipient_type: 'individual', to, type: 'text',
      text: { preview_url: false, body: text.slice(0, MAX_TEXT) } }),
  });
  let body = null;
  try { body = await response.json(); } catch (_) {}
  if (!response.ok) {
    const err = new Error('whatsapp_send_failed');
    err.detail = body?.error?.message || `HTTP ${response.status}`;
    err.code = body?.error?.code;
    throw err;
  }
  return body?.messages?.[0]?.id || null;
}

async function markRead({ credentials, messageId, fetchImpl }) {
  await fetchImpl(`${GRAPH_API}/${credentials.phoneNumberId}/messages`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${credentials.accessToken}` },
    body: JSON.stringify({ messaging_product: 'whatsapp', status: 'read', message_id: messageId }),
  });
}

async function findCustomer(db, orgId, phone) {
  const snap = await db.collection('kurumlar').doc(orgId).collection('danisanlar')
    .where('telefon', 'in', [phone, `0${phone}`, `90${phone}`, `+90${phone}`]).limit(1).get();
  const doc = snap.docs[0];
  if (!doc || doc.data().arsivlendi === true) return null;
  return { id: doc.id, name: [doc.data().adi, doc.data().soyadi].filter(Boolean).join(' ') };
}

/** Counts one use in a fixed window; false once the limit is reached. */
async function underLimit(db, key, limit, windowMs, now) {
  const ref = db.collection('apiRateLimits').doc(sessionTokenHash(key));
  return db.runTransaction(async (tx) => {
    const count = (await tx.get(ref)).data()?.count || 0;
    if (count >= limit) return false;
    tx.set(ref, { count: count + 1, expiresAt: new Date(now.getTime() + windowMs) });
    return true;
  });
}

/** Gemini through the platform key (same key and model settings as the booking assistant). */
export function geminiGenerator({ db, env = process.env, fetchImpl = fetch }) {
  return async (request) => {
    const key = env.GEMINI_API_KEY || (await db.collection('serverSecrets').doc('ai').get()).data()?.geminiApiKey;
    if (!key) throw new Error('ai_not_configured');
    const config = (await db.doc('sistem/ai_ayarlari').get()).data() || {};
    const model = env.GEMINI_TEXT_MODEL || config.geminiTextModel || 'gemini-2.5-flash';
    if (!/^[a-zA-Z0-9.-]+$/.test(model)) throw new Error('invalid_model');
    const response = await fetchImpl(`https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent`, {
      method: 'POST', headers: { 'Content-Type': 'application/json', 'x-goog-api-key': key },
      body: JSON.stringify(request), signal: AbortSignal.timeout(45000),
    });
    const body = await response.json();
    if (!response.ok) throw Object.assign(new Error('ai_failed'), { detail: body?.error?.message });
    return body;
  };
}

export function installWhatsAppInbox(app, deps) {
  const { db: getDb, logger, env = process.env, fetchImpl = (...args) => fetch(...args), authorizedStaff,
    callRoute, notifyStaff = async () => {}, now = () => new Date() } = deps;
  const generate = deps.generate || geminiGenerator({ db: getDb(), env, fetchImpl });

  // phone_number_id → { orgId, appSecret }, cached briefly.
  const numbers = new Map();
  async function orgForNumber(phoneNumberId) {
    const cached = numbers.get(phoneNumberId);
    if (cached && cached.until > Date.now()) return cached.value;
    const snap = await getDb().collection('serverSecrets').where('phoneNumberId', '==', phoneNumberId).limit(2).get();
    const docs = snap.docs.filter((doc) => doc.id.startsWith('whatsapp_'));
    const value = docs.length === 1
      ? { orgId: docs[0].id.slice('whatsapp_'.length), appSecret: String(docs[0].data().appSecret || '') } : null;
    numbers.set(phoneNumberId, { value, until: Date.now() + 5 * 60 * 1000 });
    return value;
  }

  // One reply at a time per conversation (on this instance).
  const queues = new Map();
  function serialized(key, task) {
    const run = (queues.get(key) || Promise.resolve()).then(task, task);
    const tail = run.catch(() => {});
    queues.set(key, tail);
    tail.then(() => { if (queues.get(key) === tail) queues.delete(key); });
    return run;
  }

  async function alertStaff(orgId, waId, conversation, title, { force = false } = {}) {
    const db = getDb(), ref = conversationRef(db, orgId, waId);
    const last = toDate(conversation?.staffAlertAt);
    if (!force && last && now().getTime() - last.getTime() < STAFF_ALERT_INTERVAL_MS) return;
    await ref.set({ staffAlertAt: now() }, { merge: true });
    const who = conversation?.customerName || conversation?.name || `+${waId}`;
    await notifyStaff({ orgId, waId, title, body: `${who}: ${String(conversation?.lastMessageText || '').slice(0, 100)}` })
      .catch((err) => logger?.warn?.({ err, orgId }, '[whatsapp] staff alert failed'));
  }

  async function reply(orgId, message) {
    const db = getDb(), ref = conversationRef(db, orgId, message.from);
    const sender = await orgWhatsApp(db, orgId, { env, now: now() });
    // Without the AI add-on (or a working connection) messages are only stored.
    if (!sender) return;
    const conversation = (await ref.get()).data() || {};
    // Several quick messages get one answer, for the newest.
    if (conversation.lastInboundId !== message.id) return;
    if (sender.orgData?.settings?.whatsappAiEnabled === false || aiPaused(conversation, now())) {
      await alertStaff(orgId, message.from, conversation, 'Yeni WhatsApp mesajı');
      return;
    }
    const allowed = await underLimit(db, `wa-ai:${orgId}:${now().toISOString().slice(0, 10)}`, AI_DAILY_LIMIT, 86400000, now()) &&
      await underLimit(db, `wa-ai:${orgId}:${message.from}:${now().toISOString().slice(0, 13)}`,
        AI_HOURLY_LIMIT_PER_CONVERSATION, 3600000, now());
    if (!allowed) {
      await alertStaff(orgId, message.from, conversation, 'WhatsApp mesajı yanıt bekliyor');
      return;
    }
    markRead({ credentials: sender.credentials, messageId: message.id, fetchImpl }).catch(() => {});

    const phone = localPhone(message.from);
    let token = null;
    const sessionRef = () => db.collection('verifiedPhoneSessions').doc(sessionTokenHash(token));
    try {
      if (phone) {
        // The sender's number is verified by WhatsApp: a short booking session for this reply.
        token = newSessionToken();
        await sessionRef().set({ phone, scope: `booking:${orgId}`, method: 'whatsapp_inbound',
          expiresAt: new Date(now().getTime() + SESSION_MS) });
      }
      const call = async (path, body) => callRoute(path, body, token);
      const api = {
        availability: (body) => call('/booking/availability', body),
        customer: async () => {
          const result = await call('/booking/customer', { orgId });
          return result.customer ? { id: result.customer.id, fullName: result.customer.fullName, phone } : null;
        },
        saveCustomer: (fullName) => call('/booking/customer/save', { orgId, fullName }),
        records: async (kind, customerId) => (await call('/booking/customer-records', { orgId, customerId, kind })).records || [],
        create: (body) => call('/booking/create', body),
        cancel: (reservationId) => call('/booking/cancel', { orgId, reservationId }),
      };
      const bootstrap = await call('/public/bootstrap', { orgId });
      if (!bootstrap.ok) throw new Error('bootstrap_failed');
      const profile = bootstrap.profile;
      const customer = phone ? await api.customer() : null;
      const [config, campaignSnap, history] = await Promise.all([
        db.doc('sistem/ai_ayarlari').get(),
        db.collection('kurumlar').doc(orgId).collection('kampanyalar').get(),
        recentMessages(db, orgId, message.from, 20),
      ]);
      const campaigns = campaignSnap.docs.map((doc) => doc.data()).filter((c) => {
        const end = toDate(c.son_tarih);
        return !end || end.getTime() > now().getTime();
      }).map((c) => ({ baslik: String(c.baslik || ''), aciklama: String(c.aciklama || '') }));

      const state = { customer, pending: conversation.pendingAction || null };
      const executeTool = createTools({
        api, orgId, services: bootstrap.services || [], settings: profile.bookingSettings || {}, state,
        inboundId: message.id, bookingPossible: Boolean(phone), now,
        save: ({ pending }) => ref.set({ pendingAction: pending || FieldValue.delete() }, { merge: true }),
        handoff: async (reason) => {
          await ref.set({ handoff: { at: now(), reason }, aiPausedUntil: new Date(now().getTime() + AI_PAUSE_MS) }, { merge: true });
          await alertStaff(orgId, message.from, { ...conversation, handoff: { reason } },
            'WhatsApp: personel bekleniyor', { force: true });
        },
      });
      const systemPrompt = buildSystemPrompt({ profile, services: bootstrap.services || [], rooms: bootstrap.rooms || [],
        campaigns, globalPrompt: String(config.data()?.globalSystemPrompt || '').trim(), customer,
        bookingPossible: Boolean(phone), now: now() });
      const result = await runAssistant({ generate, systemPrompt, contents: historyToContents(history), executeTool });
      const text = result.text || FALLBACK_REPLY;
      const messageId = await sendText({ credentials: sender.credentials, to: message.from, text, fetchImpl });
      await recordOutbound(db, orgId, message.from, { messageId, from: 'ai', text, at: now() });
      if (!result.text) await alertStaff(orgId, message.from, conversation, 'WhatsApp: AI yanıt veremedi', { force: true });
      await countAiReply(db, orgId, now());
    } catch (err) {
      logger?.error?.({ err, detail: err.detail, orgId }, '[whatsapp] AI reply failed');
      try {
        const messageId = await sendText({ credentials: sender.credentials, to: message.from, text: FALLBACK_REPLY, fetchImpl });
        await recordOutbound(db, orgId, message.from, { messageId, from: 'ai', text: FALLBACK_REPLY, at: now() });
      } catch (_) { /* the staff alert below still goes out */ }
      await ref.set({ handoff: { at: now(), reason: 'AI yanıt veremedi' } }, { merge: true }).catch(() => {});
      await alertStaff(orgId, message.from, conversation, 'WhatsApp: AI yanıt veremedi', { force: true });
    } finally {
      if (token) await sessionRef().delete().catch(() => {});
    }
  }

  async function handleMessage(orgId, message) {
    const db = getDb();
    const phone = localPhone(message.from);
    const customer = phone ? await findCustomer(db, orgId, phone) : null;
    const at = message.timestamp ? new Date(message.timestamp * 1000) : now();
    const stored = await recordInbound(db, orgId, { waId: message.from, messageId: message.id, name: message.name,
      text: message.text.slice(0, MAX_TEXT), type: message.type, at, customer });
    if (!stored) return; // Meta retried a message we already handled.
    await serialized(`${orgId}:${message.from}`, () => reply(orgId, message));
  }

  app.get('/whatsapp/webhook', (req, res) => {
    const expected = String(env.WHATSAPP_VERIFY_TOKEN || '');
    if (req.query['hub.mode'] === 'subscribe' && expected && req.query['hub.verify_token'] === expected) {
      return res.status(200).send(String(req.query['hub.challenge'] || ''));
    }
    return res.sendStatus(403);
  });

  app.post('/whatsapp/webhook', async (req, res) => {
    try {
      const { messages, statuses } = parseWebhook(req.body);
      const numberIds = [...new Set([...messages, ...statuses].map((m) => m.phoneNumberId))];
      const orgs = new Map();
      for (const id of numberIds) orgs.set(id, await orgForNumber(id));
      const secrets = [env.WHATSAPP_APP_SECRET, ...[...orgs.values()].map((o) => o?.appSecret)];
      if (!verifySignature(req.rawBody, req.headers['x-hub-signature-256'], secrets)) {
        logger?.warn?.('[whatsapp] webhook signature rejected');
        return res.sendStatus(401);
      }
      for (const status of statuses) {
        const org = orgs.get(status.phoneNumberId);
        if (org) await recordStatus(getDb(), org.orgId, { waId: status.waId, messageId: status.id,
          status: status.status, error: status.error }).catch(() => {});
      }
      for (const message of messages) {
        const org = orgs.get(message.phoneNumberId);
        if (!org) { logger?.warn?.({ phoneNumberId: message.phoneNumberId }, '[whatsapp] unknown number'); continue; }
        await handleMessage(org.orgId, message);
      }
      return res.sendStatus(200);
    } catch (err) {
      logger?.error?.({ err }, '[whatsapp] webhook failed');
      // 500 makes Meta retry; stored messages are skipped on the retry.
      return res.sendStatus(500);
    }
  });

  // ── Staff inbox ────────────────────────────────────────────────────────────
  const KNOWN = ['forbidden', 'invalid_request', 'whatsapp_unavailable', 'window_closed', 'not_found', 'whatsapp_send_failed'];
  function staffRoute(path, handler) {
    app.post(path, async (req, res) => {
      try {
        const orgId = String(req.body?.orgId || '').trim();
        const waId = String(req.body?.waId || '').trim();
        if (!orgId || orgId.includes('/') || !/^\d{6,20}$/.test(waId)) throw new Error('invalid_request');
        const actor = await authorizedStaff(req, orgId);
        const data = actor?.data() || {};
        const allowed = normalizeRole(data.rol) === 'YONETICI' || (Array.isArray(data.yetkiler) && data.yetkiler.includes(PERMISSION));
        if (!actor || !allowed) throw new Error('forbidden');
        const ref = conversationRef(getDb(), orgId, waId);
        const conversation = await ref.get();
        if (!conversation.exists) throw new Error('not_found');
        return res.json({ ok: true, ...(await handler({ orgId, waId, ref, conversation: conversation.data(), actor, body: req.body })) });
      } catch (err) {
        const code = KNOWN.includes(err.message) ? err.message : 'request_failed';
        if (code === 'request_failed' || code === 'whatsapp_send_failed') logger?.error?.({ err, detail: err.detail }, '[whatsapp] inbox request failed');
        const status = { forbidden: 403, not_found: 404, invalid_request: 400, whatsapp_send_failed: 502 }[code] || (code === 'request_failed' ? 500 : 409);
        return res.status(status).json({ ok: false, error: code });
      }
    });
  }

  staffRoute('/admin/whatsapp/send', async ({ orgId, waId, ref, conversation, actor, body }) => {
    const text = String(body.text || '').trim();
    if (!text || text.length > MAX_TEXT) throw new Error('invalid_request');
    if (!windowOpen(conversation, now())) throw new Error('window_closed');
    const sender = await orgWhatsApp(getDb(), orgId, { env, now: now() });
    if (!sender) throw new Error('whatsapp_unavailable');
    const messageId = await sendText({ credentials: sender.credentials, to: waId, text, fetchImpl });
    const staffName = [actor.data().adi, actor.data().soyadi].filter(Boolean).join(' ');
    await recordOutbound(getDb(), orgId, waId, { messageId, from: 'staff', text, at: now(), staffId: actor.id, staffName });
    // The staff member has taken over: the AI stays quiet in this conversation for a while.
    await ref.set({ aiPausedUntil: new Date(now().getTime() + AI_PAUSE_MS), unread: 0, handoff: FieldValue.delete(),
      pendingAction: FieldValue.delete() }, { merge: true });
    return {};
  });

  staffRoute('/admin/whatsapp/conversation', async ({ ref, body }) => {
    const action = String(body.action || '');
    const patches = {
      read: { unread: 0 },
      resume_ai: { aiPausedUntil: FieldValue.delete(), handoff: FieldValue.delete() },
      pause_ai: { aiPausedUntil: new Date(now().getTime() + AI_PAUSE_MS) },
    };
    if (!patches[action]) throw new Error('invalid_request');
    await ref.set(patches[action], { merge: true });
    return {};
  });
}

/** Monthly count of AI replies (shown with the AI add-on usage). */
async function countAiReply(db, orgId, now) {
  const period = new Intl.DateTimeFormat('en-CA', { timeZone: 'Europe/Istanbul', year: 'numeric', month: '2-digit' })
    .format(now).slice(0, 7);
  const ref = db.collection('kurumHesaplari').doc(orgId);
  await db.runTransaction(async (tx) => {
    const current = (await tx.get(ref)).data()?.whatsappAiReplies || {};
    const count = current.period === period ? Number(current.count || 0) : 0;
    tx.set(ref, { whatsappAiReplies: { period, count: count + 1 } }, { merge: true });
  }).catch(() => {});
}
