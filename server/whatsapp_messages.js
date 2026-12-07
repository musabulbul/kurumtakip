import { membership } from './membership.js';
import { chooseLoginMethod, whatsappCredentials, LOGIN_WHATSAPP } from './booking_login.js';
import { recordTemplate } from './whatsapp_conversations.js';
import { FieldValue } from '@google-cloud/firestore';

/**
 * Automatic WhatsApp notifications (Mebs AI add-on + connected WhatsApp number).
 *
 * Business-initiated WhatsApp messages must use templates approved by Meta, so
 * the text is fixed here and only the variables change. The same definitions
 * are used to send and to create the templates on a WhatsApp Business Account
 * (scripts/create_whatsapp_templates.mjs). Organizations without WhatsApp keep
 * the manual wa.me flow (and SMS, when the platform enabled it).
 */

const GRAPH_API = 'https://graph.facebook.com/v21.0';
export const TEMPLATE_LANGUAGE = 'tr';

const footer = 'Gelemeyecekseniz lütfen bizi önceden bilgilendirin.';

export const TEMPLATES = {
  reservation: {
    name: 'randevu_bilgi',
    category: 'UTILITY',
    body: 'Merhaba {{1}},\n\n{{2}} randevunuz oluşturulmuştur.\nTarih: {{3}}\nSaat: {{4}}\nYer: {{5}}\n\n' +
      'Değişiklik veya iptal için lütfen bizimle iletişime geçin.',
    example: ['Ayşe', 'Lazer Epilasyon', '08.12.2026', '15:30', 'Mebs Güzellik'],
  },
  reminder: {
    name: 'randevu_hatirlatma',
    category: 'UTILITY',
    body: `Merhaba {{1}},\n\n{{2}} randevunuzu hatırlatırız.\nTarih: {{3}}\nSaat: {{4}}\nYer: {{5}}\n\n${footer}`,
    example: ['Ayşe', 'Lazer Epilasyon', '08.12.2026', '15:30', 'Mebs Güzellik'],
  },
  change: {
    name: 'randevu_degisiklik',
    category: 'UTILITY',
    body: 'Merhaba {{1}},\n\n{{2}} randevunuz güncellenmiştir.\nYeni tarih: {{3}}\nYeni saat: {{4}}\nYer: {{5}}\n\n' +
      'Bu saat size uygun değilse lütfen bizimle iletişime geçin.',
    example: ['Ayşe', 'Lazer Epilasyon', '09.12.2026', '11:00', 'Mebs Güzellik'],
  },
  birthday: {
    name: 'dogum_gunu',
    category: 'MARKETING',
    body: 'Sevgili {{1}},\n\nDoğum gününüzü kutlar, sağlıklı ve mutlu bir yaş dileriz.\n\n' +
      '{{2}} ailesi olarak sizi görmekten her zaman mutluluk duyarız.',
    example: ['Ayşe', 'Mebs Güzellik'],
  },
};

/**
 * Same messages with the organization's own one-line note ("Not: …"), e.g.
 * "Lütfen randevudan 10 dakika önce gelin." The note is a variable, so changing
 * it needs no new approval. Used when messageSettings.whatsappNote is set.
 */
export const NOTE_MAX_LENGTH = 150;
const withNote = (template) => ({
  ...template,
  name: `${template.name}_not`,
  body: template.body.replace('Yer: {{5}}\n', 'Yer: {{5}}\nNot: {{6}}\n'),
  example: [...template.example, 'Lütfen randevudan 10 dakika önce gelin.'],
});
export const NOTE_TEMPLATES = {
  reservation: withNote(TEMPLATES.reservation),
  reminder: withNote(TEMPLATES.reminder),
  change: withNote(TEMPLATES.change),
};

/** The organization's note, cleaned to a single short line ('' when not set). */
export function orgNote(orgData) {
  const raw = orgData?.settings?.messageSettings?.whatsappNote;
  return String(raw || '').replace(/\s+/g, ' ').trim().slice(0, NOTE_MAX_LENGTH);
}

/**
 * Sends a reservation-type message ('reservation' | 'reminder' | 'change'),
 * with the organization's note when it has one. If the note template is not
 * approved (yet) on that account, the plain template is sent instead.
 */
export async function sendReservationTemplate({ sender, kind, to, params, fetchImpl }) {
  const note = orgNote(sender.orgData);
  if (note && NOTE_TEMPLATES[kind]) {
    try {
      const withNoteParams = [...params, note];
      const { messageId } = await sendTemplate({ credentials: sender.credentials, to, template: NOTE_TEMPLATES[kind],
        params: withNoteParams, fetchImpl });
      return { template: NOTE_TEMPLATES[kind], params: withNoteParams, messageId };
    } catch (_) { /* fall back to the plain template */ }
  }
  const { messageId } = await sendTemplate({ credentials: sender.credentials, to, template: TEMPLATES[kind], params, fetchImpl });
  return { template: TEMPLATES[kind], params, messageId };
}

/** The sign-in code template used by online booking (server/booking_login.js). */
export const AUTH_TEMPLATE = { name: 'giris_kodu', category: 'AUTHENTICATION' };

/** Meta API payloads that create the templates on a WhatsApp Business Account. */
export function templateDefinitions() {
  return [
    ...[...Object.values(TEMPLATES), ...Object.values(NOTE_TEMPLATES)].map((t) => ({
      name: t.name, language: TEMPLATE_LANGUAGE, category: t.category,
      components: [{ type: 'BODY', text: t.body, example: { body_text: [t.example] } }],
    })),
    {
      name: AUTH_TEMPLATE.name, language: TEMPLATE_LANGUAGE, category: AUTH_TEMPLATE.category,
      components: [
        { type: 'BODY', add_security_recommendation: true },
        { type: 'FOOTER', code_expiration_minutes: 5 },
        { type: 'BUTTONS', buttons: [{ type: 'OTP', otp_type: 'COPY_CODE', text: 'Kodu kopyala' }] },
      ],
    },
  ];
}

const cleanParam = (value, fallback) => {
  // Template parameters may not be empty or contain new lines/tabs or 4+ spaces.
  const text = String(value ?? '').replace(/[\n\t]+/g, ' ').replace(/ {4,}/g, ' ').trim();
  return (text || fallback).slice(0, 200);
};

export function firstName(customer) {
  return cleanParam(String(customer?.adi || '').trim().split(/\s+/)[0], 'Değerli müşterimiz');
}

export function serviceLabel(reservation) {
  const names = [reservation?.operationName,
    ...(Array.isArray(reservation?.operations) ? reservation.operations.map((op) => op?.operationName) : [])]
    .map((n) => String(n || '').trim()).filter(Boolean);
  return [...new Set(names)].join(', ');
}

export function formatDateTime(date, timeZone = 'Europe/Istanbul') {
  const day = new Intl.DateTimeFormat('tr-TR', { timeZone, day: '2-digit', month: '2-digit', year: 'numeric' }).format(date);
  const time = new Intl.DateTimeFormat('tr-TR', { timeZone, hour: '2-digit', minute: '2-digit', hour12: false }).format(date);
  return { day, time };
}

/** Variables of the reservation / reminder / change templates, in order. */
export function reservationParams({ customer, reservation, orgName, timeZone }) {
  const date = reservation.date?.toDate?.() || new Date(reservation.date);
  const { day, time } = formatDateTime(date, timeZone);
  const org = cleanParam(orgName, 'Kurumumuz');
  return [firstName(customer), cleanParam(serviceLabel(reservation), org), day, time, org];
}

export function birthdayParams({ customer, orgName }) {
  return [firstName(customer), cleanParam(orgName, 'Kurumumuz')];
}

export function whatsappPhone(value) {
  let digits = String(value || '').replace(/\D/g, '');
  if (digits.startsWith('90') && digits.length === 12) digits = digits.slice(2);
  if (digits.startsWith('0') && digits.length === 11) digits = digits.slice(1);
  return /^5\d{9}$/.test(digits) ? `90${digits}` : null;
}

export async function sendTemplate({ credentials, to, template, params, fetchImpl = fetch }) {
  const response = await fetchImpl(`${GRAPH_API}/${credentials.phoneNumberId}/messages`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${credentials.accessToken}` },
    body: JSON.stringify({
      messaging_product: 'whatsapp', to, type: 'template',
      template: { name: template.name, language: { code: TEMPLATE_LANGUAGE },
        components: [{ type: 'body', parameters: params.map((text) => ({ type: 'text', text })) }] },
    }),
  });
  if (!response.ok) {
    let error = {};
    try { error = (await response.json())?.error || {}; } catch (_) {}
    const err = new Error('whatsapp_send_failed');
    err.status = response.status;
    err.detail = error.message || '';
    err.code = error.code;
    throw err;
  }
  let messageId = null;
  try { messageId = (await response.json())?.messages?.[0]?.id || null; } catch (_) {}
  return { messageId };
}

/**
 * The organization's WhatsApp sender, or null when automatic WhatsApp is not
 * available (no AI add-on, number not connected or credentials missing).
 */
export async function orgWhatsApp(db, orgId, { org, env = process.env, now = new Date() } = {}) {
  const [orgSnap, accountSnap] = await Promise.all([
    org ? null : db.collection('kurumlar').doc(orgId).get(),
    db.collection('kurumHesaplari').doc(orgId).get(),
  ]);
  const orgData = org || orgSnap?.data() || {};
  const account = accountSnap.data() || {};
  const access = membership(orgData, account, now);
  if (!access.aiActive || access.locked) return null;
  const credentials = await whatsappCredentials(db, orgId, env);
  const method = chooseLoginMethod({ aiActive: true, channelStatus: account.channels?.whatsapp?.status, credentials });
  return method === LOGIN_WHATSAPP
    ? { credentials, orgName: String(orgData.kurumadi || orgData.name || ''), orgData }
    : null;
}

/** Monthly count of automatic WhatsApp messages (shown with the AI add-on usage). */
export async function countSent(db, orgId, now = new Date()) {
  const period = new Intl.DateTimeFormat('en-CA', { timeZone: 'Europe/Istanbul', year: 'numeric', month: '2-digit' })
    .format(now).slice(0, 7);
  const ref = db.collection('kurumHesaplari').doc(orgId);
  await db.runTransaction(async (tx) => {
    const current = (await tx.get(ref)).data()?.whatsappNotifications || {};
    const count = current.period === period ? Number(current.count || 0) : 0;
    tx.set(ref, { whatsappNotifications: { period, count: count + 1 },
      // A template went out: the Meta payment method works again.
      whatsappPaymentIssueAt: FieldValue.delete() }, { merge: true });
  });
}

/** Meta refuses paid templates while the WhatsApp account has no working payment method. */
export const PAYMENT_ERROR_CODE = 131042;

/** Marks the account so the app asks the manager to add a payment method in Meta. Never throws. */
export async function noteSendFailure(db, orgId, err, now = new Date()) {
  if (Number(err?.code) !== PAYMENT_ERROR_CODE) return;
  await db.collection('kurumHesaplari').doc(orgId).set({ whatsappPaymentIssueAt: now }, { merge: true }).catch(() => {});
}

/**
 * Sends one reservation message ('reservation' | 'reminder' | 'change') if the
 * organization has automatic WhatsApp. Never throws: returns { sent, reason }.
 */
export async function notifyReservation(db, orgId, kind, reservation, deps = {}) {
  const { logger, fetchImpl, env, now = new Date(), timeZone = 'Europe/Istanbul' } = deps;
  try {
    const sender = deps.sender !== undefined ? deps.sender : await orgWhatsApp(db, orgId, { env, now });
    if (!sender) return { sent: false, reason: 'whatsapp_unavailable' };
    const customerId = String(reservation.customerId || '');
    if (!customerId || customerId.includes('/') || customerId === '__blocked__') return { sent: false, reason: 'no_customer' };
    const customer = (await db.collection('kurumlar').doc(orgId).collection('danisanlar').doc(customerId).get()).data();
    if (!customer || customer.arsivlendi === true) return { sent: false, reason: 'no_customer' };
    const to = whatsappPhone(customer.telefon || customer.ogrencitel);
    if (!to) return { sent: false, reason: 'no_phone' };
    const sent = await sendReservationTemplate({ sender, kind, to, fetchImpl,
      params: reservationParams({ customer, reservation, orgName: sender.orgName, timeZone }) });
    await countSent(db, orgId, now).catch(() => {});
    // Kept in the conversation: the customer may answer the message ("gelemeyeceğim").
    await recordTemplate(db, orgId, to, sent, logger);
    return { sent: true };
  } catch (err) {
    await noteSendFailure(db, orgId, err, now);
    logger?.warn?.({ err, detail: err.detail, orgId, kind }, '[whatsapp] notification failed');
    return { sent: false, reason: 'send_failed' };
  }
}

const graphError = (body, status) => body?.error?.error_user_msg || body?.error?.message || `HTTP ${status}`;

/** Creates our templates on a WhatsApp Business Account; existing ones are skipped. */
export async function uploadTemplates({ wabaId, token, fetchImpl = fetch }) {
  const results = [];
  for (const definition of templateDefinitions()) {
    const response = await fetchImpl(`${GRAPH_API}/${wabaId}/message_templates`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` },
      body: JSON.stringify(definition),
    });
    const body = await response.json().catch(() => ({}));
    const message = graphError(body, response.status);
    if (response.ok) results.push({ name: definition.name, result: 'submitted', status: body.status || 'PENDING' });
    else if (/already exists|name.*taken|ya existe|zaten/i.test(message)) results.push({ name: definition.name, result: 'exists' });
    else results.push({ name: definition.name, result: 'failed', message });
  }
  return results;
}

/** Review status of our templates on a WhatsApp Business Account (missing ones included). */
export async function templateStatuses({ wabaId, token, fetchImpl = fetch }) {
  const response = await fetchImpl(
    `${GRAPH_API}/${wabaId}/message_templates?fields=name,status,language,rejected_reason&limit=200`,
    { headers: { Authorization: `Bearer ${token}` } });
  const body = await response.json().catch(() => ({}));
  if (!response.ok) {
    const err = new Error('whatsapp_api_error');
    err.detail = graphError(body, response.status);
    throw err;
  }
  const remote = new Map((body.data || []).filter((t) => t.language === TEMPLATE_LANGUAGE).map((t) => [t.name, t]));
  return templateDefinitions().map(({ name }) => ({
    name, status: remote.get(name)?.status || 'MISSING',
    ...(remote.get(name)?.rejected_reason && remote.get(name).rejected_reason !== 'NONE'
      ? { rejectedReason: remote.get(name).rejected_reason } : {}),
  }));
}
