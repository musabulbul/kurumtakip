import crypto from 'node:crypto';
import { newSessionToken, sessionTokenHash } from './booking_session.js';

/**
 * Online booking sign-in.
 *
 * - The organization has the Mebs AI add-on and a connected WhatsApp Business
 *   number: a one-time code is sent over WhatsApp (Cloud API, an approved
 *   "authentication" template).
 * - Otherwise: phone number + birth date, checked against the customer record.
 *
 * Both paths end in the same verified booking session (verifiedPhoneSessions),
 * so every booking endpoint works the same way after sign-in. SMS is not used
 * for online booking.
 */

export const LOGIN_WHATSAPP = 'whatsapp';
export const LOGIN_BIRTHDATE = 'birthdate';
export const SESSION_LIFETIME_MS = 30 * 60 * 1000;
export const MAX_BIRTHDATE_FAILURES = 5;
const FAILURE_WINDOW_MS = 24 * 60 * 60 * 1000;
const GRAPH_API = 'https://graph.facebook.com/v21.0';

/** Customer birth date as YYYY-MM-DD from the formats the apps have stored. */
export function normalizeBirthDate(value) {
  if (value == null || value === '') return null;
  const date = value?.toDate instanceof Function ? value.toDate() : value instanceof Date ? value : null;
  if (date) {
    // Stored as a timestamp: the calendar day in Turkey.
    return Number.isFinite(date.getTime())
      ? new Intl.DateTimeFormat('en-CA', { timeZone: 'Europe/Istanbul' }).format(date)
      : null;
  }
  const text = String(value).trim();
  let y, m, d;
  let match = /^(\d{4})-(\d{1,2})-(\d{1,2})(?:$|T)/.exec(text);
  if (match) [, y, m, d] = match;
  else if ((match = /^(\d{1,2})[./-](\d{1,2})[./-](\d{4})$/.exec(text))) [, d, m, y] = match;
  else return null;
  const iso = `${y}-${String(m).padStart(2, '0')}-${String(d).padStart(2, '0')}`;
  const check = new Date(`${iso}T00:00:00Z`);
  return Number.isFinite(check.getTime()) && check.toISOString().slice(0, 10) === iso ? iso : null;
}

/** WhatsApp sign-in needs the AI add-on, a connected number and its API credentials. */
export function chooseLoginMethod({ aiActive, channelStatus, credentials }) {
  return aiActive === true && channelStatus === 'connected' &&
    credentials?.phoneNumberId && credentials?.accessToken ? LOGIN_WHATSAPP : LOGIN_BIRTHDATE;
}

export async function whatsappCredentials(db, orgId, env = process.env) {
  const secret = (await db.collection('serverSecrets').doc(`whatsapp_${orgId}`).get()).data() || {};
  return {
    phoneNumberId: String(secret.phoneNumberId || '').trim(),
    // A per-number token, or the platform's system-user token (Mebs as the tech provider).
    accessToken: String(secret.accessToken || env.WHATSAPP_ACCESS_TOKEN || '').trim(),
    template: String(secret.otpTemplate || env.WHATSAPP_OTP_TEMPLATE || 'giris_kodu').trim(),
    language: String(secret.otpTemplateLanguage || 'tr').trim(),
  };
}

export async function bookingLoginMethod(db, orgId, access, env = process.env) {
  if (access?.aiActive !== true) return { method: LOGIN_BIRTHDATE };
  const account = (await db.collection('kurumHesaplari').doc(orgId).get()).data() || {};
  const credentials = await whatsappCredentials(db, orgId, env);
  const method = chooseLoginMethod({ aiActive: true,
    channelStatus: account.channels?.whatsapp?.status, credentials });
  return { method, credentials };
}

/** Sends a one-time code with an approved WhatsApp authentication template. */
export async function sendWhatsAppCode({ credentials, phone, code, fetchImpl = fetch }) {
  const to = `90${phone}`;
  const response = await fetchImpl(`${GRAPH_API}/${credentials.phoneNumberId}/messages`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${credentials.accessToken}` },
    body: JSON.stringify({
      messaging_product: 'whatsapp', to, type: 'template',
      template: {
        name: credentials.template, language: { code: credentials.language },
        components: [
          { type: 'body', parameters: [{ type: 'text', text: code }] },
          // Authentication templates carry a "copy code" button that repeats the code.
          { type: 'button', sub_type: 'url', index: '0', parameters: [{ type: 'text', text: code }] },
        ],
      },
    }),
  });
  if (!response.ok) {
    let detail = '';
    try { detail = (await response.json())?.error?.message || ''; } catch (_) {}
    const err = new Error('whatsapp_send_failed');
    err.status = response.status;
    err.detail = detail;
    throw err;
  }
}

const phoneVariants = (phone) => [phone, `0${phone}`, `90${phone}`, `+90${phone}`];

export function installBookingLoginRoutes(app, deps) {
  const { db, logger, normalizePhone, orgAccess, reserveOtpSend, saveOtpChallenge,
    env = process.env, fetchImpl = (...args) => fetch(...args), now = () => Date.now() } = deps;

  async function openOrg(orgId) {
    if (!orgId || orgId.includes('/')) throw Object.assign(new Error('invalid_request'), { status: 400 });
    const access = await orgAccess(orgId);
    if (!access) throw Object.assign(new Error('org_not_found'), { status: 404 });
    if (!access.onlineBooking) throw Object.assign(new Error('booking_closed'), { status: 403 });
    return access;
  }

  function fail(res, err, route) {
    if (err.status && err.status < 500) return res.status(err.status).json({ ok: false, error: err.message });
    logger?.error?.({ err, detail: err.detail }, `[booking-login] ${route} failed`);
    return res.status(err.message === 'whatsapp_send_failed' ? 502 : 500)
      .json({ ok: false, error: err.message === 'whatsapp_send_failed' ? 'whatsapp_send_failed' : 'login_failed' });
  }

  // WhatsApp code (AI add-on with a connected number only).
  app.post('/booking/otp', async (req, res) => {
    try {
      const orgId = String(req.body?.orgId || '').trim();
      const phone = normalizePhone(req.body?.phone || '');
      if (!/^5\d{9}$/.test(phone)) throw Object.assign(new Error('invalid_phone'), { status: 400 });
      const access = await openOrg(orgId);
      const { method, credentials } = await bookingLoginMethod(db(), orgId, access, env);
      if (method !== LOGIN_WHATSAPP) throw Object.assign(new Error('otp_unavailable'), { status: 409 });
      if (!await reserveOtpSend(phone)) throw Object.assign(new Error('otp_rate_limited'), { status: 429 });
      const code = String(crypto.randomInt(100000, 1000000));
      await sendWhatsAppCode({ credentials, phone, code, fetchImpl });
      const challengeId = await saveOtpChallenge({ phone, scope: `booking:${orgId}`, code });
      return res.json({ ok: true, challengeId, channel: LOGIN_WHATSAPP });
    } catch (err) { return fail(res, err, 'otp'); }
  });

  // Phone number + birth date (organizations without WhatsApp sign-in).
  app.post('/booking/login', async (req, res) => {
    try {
      const orgId = String(req.body?.orgId || '').trim();
      const phone = normalizePhone(req.body?.phone || '');
      const birthDate = normalizeBirthDate(req.body?.birthDate);
      if (!/^5\d{9}$/.test(phone)) throw Object.assign(new Error('invalid_phone'), { status: 400 });
      if (!birthDate || birthDate > new Date(now()).toISOString().slice(0, 10) || birthDate < '1900-01-01') {
        throw Object.assign(new Error('invalid_birth_date'), { status: 400 });
      }
      const access = await openOrg(orgId);
      const { method } = await bookingLoginMethod(db(), orgId, access, env);
      if (method !== LOGIN_BIRTHDATE) throw Object.assign(new Error('use_whatsapp_code'), { status: 409 });

      const firestore = db();
      const attemptsRef = firestore.collection('bookingLoginAttempts')
        .doc(sessionTokenHash(`${orgId}:${phone}`));
      const attempts = (await attemptsRef.get()).data() || {};
      const started = attempts.windowStart;
      const windowStart = (started?.toDate instanceof Function ? started.toDate() : started)?.getTime?.() || 0;
      const failures = now() - windowStart < FAILURE_WINDOW_MS ? Number(attempts.failures || 0) : 0;
      if (failures >= MAX_BIRTHDATE_FAILURES) throw Object.assign(new Error('too_many_attempts'), { status: 429 });

      const customers = await firestore.collection('kurumlar').doc(orgId).collection('danisanlar')
        .where('telefon', 'in', phoneVariants(phone)).limit(1).get();
      const customer = customers.docs[0]?.data();
      if (customer?.arsivlendi === true) throw Object.assign(new Error('customer_archived'), { status: 410 });
      if (customer) {
        let onFile = normalizeBirthDate(customer.dogumtarihi);
        if (!onFile) {
          // No birth date on file: the first online sign-in records it, and later
          // sign-ins must match it. Only the first concurrent claim wins.
          const ref = customers.docs[0].ref;
          onFile = await firestore.runTransaction(async (tx) => {
            const current = normalizeBirthDate((await tx.get(ref)).data()?.dogumtarihi);
            if (current) return current;
            tx.update(ref, { dogumtarihi: birthDate, dogumtarihiOnlineGirildi: true,
              guncellenmeZamani: new Date(now()) });
            return birthDate;
          });
        }
        if (onFile !== birthDate) {
          await attemptsRef.set({
            failures: failures + 1,
            windowStart: new Date(failures === 0 ? now() : windowStart),
            expiresAt: new Date(now() + FAILURE_WINDOW_MS),
          });
          throw Object.assign(new Error('birth_date_mismatch'), { status: 400,
            remaining: MAX_BIRTHDATE_FAILURES - failures - 1 });
        }
      }
      if (failures > 0) await attemptsRef.delete();
      const sessionToken = newSessionToken();
      await firestore.collection('verifiedPhoneSessions').doc(sessionTokenHash(sessionToken)).set({
        phone, scope: `booking:${orgId}`, method: LOGIN_BIRTHDATE,
        // A new customer's record is created with the birth date used to sign in.
        ...(customer ? {} : { birthDate }),
        expiresAt: new Date(now() + SESSION_LIFETIME_MS),
      });
      return res.json({ ok: true, sessionToken, existingCustomer: Boolean(customer) });
    } catch (err) {
      if (err.message === 'birth_date_mismatch') {
        return res.status(400).json({ ok: false, error: err.message, remaining: Math.max(0, err.remaining) });
      }
      return fail(res, err, 'login');
    }
  });
}
