import { installOnboardingRoutes } from './server/onboarding.js';
import { installServiceCatalogRoutes } from './server/service_catalog.js';
import { installAiToolRoutes } from './server/ai_tools.js';
import { installBillingRoutes } from './server/billing.js';
import { createIyzicoClient, iyzicoConfigFromEnv } from './server/iyzico.js';
import { createStripeClient, stripeConfigFromEnv } from './server/stripe.js';
import express from 'express';
import crypto from 'crypto';
import pino from 'pino';
import cors from 'cors';
import { Firestore } from '@google-cloud/firestore';
import { initializeApp, getApps } from 'firebase-admin/app';
import { getMessaging } from 'firebase-admin/messaging';
import { getAuth } from 'firebase-admin/auth';
import { newSessionToken, sessionTokenHash, sessionMatches, sessionOwnsCustomer } from './server/booking_session.js';
import { reservationConflicts, localBookingTime, fitsWorkingHours, staffCanWork, packageAllowsBooking, reservedPackageSessions, requestedPackageGroups, consumeUnreservedPackageSession, patchOperationMaterials, dayStartInZone, parseBookingTime } from './server/booking_rules.js';
import { OAuth2Client } from 'google-auth-library';
import { jobAuthorization } from './server/job_authorization.js';
import { installSecureRoutes, publicServices, normalizeRole } from './server/secure_routes.js';
import { membership } from './server/membership.js';
import { installBookingLoginRoutes, bookingLoginMethod, sendWhatsAppCode } from './server/booking_login.js';
import { platformWhatsAppFromEnv, sendRegistrationCode } from './server/registration_otp.js';
import { installChannelAdminRoutes } from './server/channel_admin.js';
import { orgWhatsApp, sendTemplate, sendReservationTemplate, TEMPLATES, reservationParams, birthdayParams, whatsappPhone, countSent, notifyReservation, noteSendFailure } from './server/whatsapp_messages.js';
import { loadCatalog, loadCustomerHistory, serviceRule, hasRule, ruleNote, checkEligibility } from './server/service_eligibility.js';
import { recordTemplate } from './server/whatsapp_conversations.js';
import { installWhatsAppInbox, PERMISSION as WHATSAPP_PERMISSION } from './server/whatsapp_inbox.js';
import { installWhatsAppConnectRoutes } from './server/whatsapp_connect.js';

const app = express();
// Cloud Run's front end appends the caller address to X-Forwarded-For; trust
// exactly that hop so req.ip (rate limits) is the real client, not the proxy.
app.set('trust proxy', 1);
app.use(
  cors({
    origin: true,
    methods: ['GET', 'POST', 'OPTIONS'],
    allowedHeaders: ['Content-Type', 'Authorization']
  })
);
app.options('*', cors());
app.use(express.json({
  // Meta (X-Hub-Signature-256) and Stripe (Stripe-Signature) sign the exact bytes of each webhook call.
  verify: (req, res, buf) => {
    if (req.originalUrl.startsWith('/whatsapp/webhook') || req.originalUrl.startsWith('/billing/stripe/webhook')) req.rawBody = buf;
  },
}));

const jobIdentityClient = new OAuth2Client();
const authorizeScheduledJob = jobAuthorization({
  audience: (process.env.JOBS_OIDC_AUDIENCE || '').trim(),
  serviceAccountEmail: (process.env.JOBS_SERVICE_ACCOUNT_EMAIL || '').trim(),
  verifyIdToken: (options) => jobIdentityClient.verifyIdToken(options),
});

if (!globalThis.crypto) {
  globalThis.crypto = crypto.webcrypto;
}

const logger = pino({ level: process.env.LOG_LEVEL || 'info' });

let firestore;
function getFirestore() {
  if (!firestore) firestore = new Firestore();
  return firestore;
}

let messaging;
function getMessagingService() {
  if (!messaging) {
    if (getApps().length === 0) initializeApp();
    messaging = getMessaging();
  }
  return messaging;
}

async function authorizedStaff(req, orgId) {
  try {
    const match = /^Bearer (\S+)$/i.exec(String(req.headers.authorization || ''));
    if (!match || !orgId) return null;
    if (getApps().length === 0) initializeApp();
    const decoded = await getAuth().verifyIdToken(match[1]);
    const users = await getFirestore().collection('kullanicilar')
      .where('uid', '==', decoded.uid).limit(1).get();
    if (users.empty) return null;
    const data = users.docs[0].data() || {};
    if (String(data.kurumkodu || '') !== orgId && decoded.platformAdmin !== true) return null;
    const status = String(data.durum || 'aktif').trim().toLowerCase();
    if (status === 'pasif' || status === 'ayrildi') return null;
    return users.docs[0];
  } catch (_) {
    return null;
  }
}

async function sendFcmToUser({ userId, title, body }) {
  if (!userId) return { ok: false, reason: 'user_id_missing' };
  try {
    const db = getFirestore();
    const userDoc = await db.collection('kullanicilar').doc(userId).get();
    if (!userDoc.exists) {
      logger.warn({ userId }, '[FCM] user document not found');
      return { ok: false, reason: 'user_not_found' };
    }
    const fcmToken = (userDoc.data() || {}).fcmToken;
    if (!fcmToken) {
      logger.warn({ userId }, '[FCM] token not found on user document');
      return { ok: false, reason: 'token_missing' };
    }
    const messageId = await getMessagingService().send({
      token: fcmToken,
      notification: { title, body },
      android: { notification: { sound: 'default', priority: 'high' } },
      apns: { payload: { aps: { sound: 'default' } } },
    });
    logger.info({ userId, messageId }, '[FCM] push sent');
    return { ok: true, reason: 'sent', messageId };
  } catch (e) {
    logger.warn({ err: e, userId }, '[FCM] sendFcmToUser error');
    return { ok: false, reason: 'send_error', error: String(e?.message || e) };
  }
}

const PORT = process.env.PORT || 8080;
const FIRESTORE_COLLECTION = process.env.FIRESTORE_COLLECTION || 'kurumlar';
const SMS_PROVIDER_COLLECTION = process.env.SMS_PROVIDER_COLLECTION || 'sms_providers';
const SMS_PROVIDER_FIELD = process.env.SMS_PROVIDER_FIELD || 'smsProviderId';
const DEFAULT_TIME_ZONE = process.env.DEFAULT_TIME_ZONE || 'Europe/Istanbul';
const BOOKING_ORGS_COLLECTION = process.env.BOOKING_ORGS_COLLECTION || 'orgs';
const BOOKING_SERVICES_SUBCOLLECTION = process.env.BOOKING_SERVICES_SUBCOLLECTION || 'services';
const BOOKINGS_COLLECTION = process.env.BOOKINGS_COLLECTION || 'bookings';
const BOOKING_LOCKS_COLLECTION = process.env.BOOKING_LOCKS_COLLECTION || 'bookingLocks';
const OTP_COLLECTION = 'otpChallenges';
const OTP_LIFETIME_MS = 5 * 60 * 1000;

app.use(['/booking/otp', '/booking/login', '/sms/registration-otp', '/registration/check'], async (req, res, next) => {
  try {
    const id = sessionTokenHash(`public:${req.ip}:${Math.floor(Date.now() / 600000)}`);
    const ref = getFirestore().collection('apiRateLimits').doc(id);
    const allowed = await getFirestore().runTransaction(async (tx) => {
      const doc = await tx.get(ref), count = Number(doc.data()?.count || 0);
      if (count >= 30) return false;
      tx.set(ref, { count: count + 1, expiresAt: new Date(Date.now() + 3600000) });
      return true;
    });
    if (!allowed) return res.status(429).json({ ok: false, error: 'rate_limited' });
    return next();
  } catch (_) { return res.status(503).json({ ok: false, error: 'temporarily_unavailable' }); }
});

async function reserveOtpSend(phone) {
  const normalized = normalizePhone(phone);
  if (normalized.length < 10 || normalized.length > 15) return false;
  const id = crypto.createHash('sha256').update(normalized).digest('hex');
  const ref = getFirestore().collection('otpRateLimits').doc(id);
  return getFirestore().runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    const now = Date.now();
    const data = snap.data() || {};
    const dayStart = data.dayStart?.toDate?.().getTime() || 0;
    const sameDay = now - dayStart < 24 * 60 * 60 * 1000;
    const count = sameDay ? Number(data.count || 0) : 0;
    const lastSent = data.lastSent?.toDate?.().getTime() || 0;
    if (now - lastSent < 60 * 1000 || count >= 10) return false;
    tx.set(ref, {
      dayStart: new Date(sameDay ? dayStart : now),
      lastSent: new Date(now), count: count + 1,
    });
    return true;
  });
}

async function saveOtpChallenge({ phone, scope, code }) {
  const id = crypto.randomUUID();
  const salt = crypto.randomBytes(16).toString('hex');
  const codeHash = crypto.createHash('sha256').update(`${salt}:${code}`).digest('hex');
  await getFirestore().collection(OTP_COLLECTION).doc(id).set({
    phone: normalizePhone(phone), scope, salt, codeHash,
    attempts: 0, expiresAt: new Date(Date.now() + OTP_LIFETIME_MS),
  });
  return id;
}

async function verifiedBookingSession(req, orgId) {
  const token = /^Bearer ([0-9a-f]{64})$/i.exec(String(req.headers.authorization || ''))?.[1];
  if (!token) return null;
  const snap = await getFirestore().collection('verifiedPhoneSessions').doc(sessionTokenHash(token)).get();
  const session = snap.data();
  return sessionMatches(session, orgId) ? session : null;
}

app.post('/booking/customer/save', async (req, res) => {
  const orgId = String(req.body?.orgId || '').trim();
  const fullName = String(req.body?.fullName || '').trim();
  if (!orgId || orgId.includes('/') || !fullName || fullName.length > 200) {
    return res.status(400).json({ ok: false, error: 'invalid_request' });
  }
  try {
    const session = await verifiedBookingSession(req, orgId);
    if (!session) return res.status(403).json({ ok: false, error: 'session_expired_or_invalid' });
    const phone = session.phone;
    const ref = getFirestore().collection('kurumlar').doc(orgId).collection('danisanlar');
    // Deterministic ID protects concurrent first registrations for the same phone.
    const newRef = ref.doc(`online_${sessionTokenHash(phone)}`);
    const parts = fullName.split(/\s+/);
    const surname = parts.length > 1 ? parts.pop() : '';
    const payload = {
      telefon: `+90${phone}`, adi: parts.join(' '), soyadi: surname,
      kurumkodu: orgId, guncellenmeZamani: new Date(),
    };
    for (const [input, field, maxLength] of [['address', 'adres', 1000], ['gender', 'cinsiyet', 30]]) {
      if (req.body[input] != null) {
        if (typeof req.body[input] !== 'string' || req.body[input].length > maxLength) {
          return res.status(400).json({ ok: false, error: 'invalid_request' });
        }
        payload[field] = req.body[input].trim();
      }
    }
    if (session.birthDate) {
      // Signed in with phone + birth date: the record keeps that birth date.
      payload.dogumtarihi = session.birthDate;
    } else if (req.body.birthDate != null) {
      const date = String(req.body.birthDate);
      const parsed = new Date(date);
      if (!/^\d{4}-\d{2}-\d{2}$/.test(date) || !Number.isFinite(parsed.getTime()) ||
          parsed.toISOString().slice(0, 10) !== date || parsed > new Date()) {
        return res.status(400).json({ ok: false, error: 'invalid_request' });
      }
      payload.dogumtarihi = date;
    }
    const customerId = await getFirestore().runTransaction(async (tx) => {
      const existing = await tx.get(ref.where('telefon', 'in', [phone, `0${phone}`, `90${phone}`, `+90${phone}`]).limit(1));
      const target = existing.empty ? newRef : existing.docs[0].ref;
      const current = existing.empty ? await tx.get(newRef) : existing.docs[0];
      if (current.data()?.arsivlendi === true) throw new Error('customer_archived');
      tx.set(target, {
        ...payload,
        ...(!current.exists ? { id: target.id, ekleyen: 'Online',
          kayittarihi: new Date().toISOString().slice(0, 10), olusturulmaZamani: new Date() } : {}),
      }, { merge: true });
      return target.id;
    });
    return res.json({ ok: true, customerId });
  } catch (err) {
    logger.error({ err }, '[booking] customer save failed');
    return res.status(500).json({ ok: false, error: 'customer_save_failed' });
  }
});

app.post('/sms/verify-otp', async (req, res) => {
  const challengeId = String(req.body?.challengeId || '').trim();
  const code = String(req.body?.code || '').trim();
  const phone = normalizePhone(req.body?.phone || '');
  const scope = String(req.body?.scope || '').trim();
  if (!/^[0-9a-f-]{36}$/.test(challengeId) || !/^\d{6}$/.test(code) || !phone || !scope) {
    return res.status(400).json({ ok: false, error: 'invalid_request' });
  }
  try {
    const ref = getFirestore().collection(OTP_COLLECTION).doc(challengeId);
    const sessionToken = newSessionToken();
    const verified = await getFirestore().runTransaction(async (tx) => {
      const snap = await tx.get(ref);
      if (!snap.exists) return false;
      const data = snap.data();
      const hash = crypto.createHash('sha256').update(`${data.salt}:${code}`).digest('hex');
      const match = data.codeHash.length === hash.length &&
        crypto.timingSafeEqual(Buffer.from(data.codeHash, 'hex'), Buffer.from(hash, 'hex'));
      if (data.phone !== phone || data.scope !== scope ||
          data.expiresAt.toDate() <= new Date() || data.attempts >= 5) return false;
      if (match) {
        tx.delete(ref);
        tx.set(getFirestore().collection('verifiedPhoneSessions').doc(sessionTokenHash(sessionToken)), {
          phone, scope, expiresAt: new Date(Date.now() + 30 * 60 * 1000),
        });
      }
      else tx.update(ref, { attempts: data.attempts + 1 });
      return match;
    });
    return res.status(verified ? 200 : 400).json({
      ok: verified,
      ...(verified ? { sessionToken } : {}),
    });
  } catch (err) {
    logger.error({ err }, '[sms] verify otp error');
    return res.status(500).json({ ok: false, error: 'verification_failed' });
  }
});

app.post('/booking/customer', async (req, res) => {
  const orgId = String(req.body?.orgId || '').trim();
  const token = /^Bearer ([0-9a-f]{64})$/i.exec(String(req.headers.authorization || ''))?.[1];
  if (!token || !orgId) return res.status(401).json({ ok: false, error: 'unauthorized' });
  try {
    const sessionDoc = await getFirestore().collection('verifiedPhoneSessions')
      .doc(sessionTokenHash(token)).get();
    const session = sessionDoc.data();
    if (!sessionMatches(session, orgId)) {
      return res.status(403).json({ ok: false, error: 'session_expired_or_invalid' });
    }
    const phone = session.phone;
    const result = await getFirestore().collection('kurumlar').doc(orgId)
      .collection('danisanlar').where('telefon', 'in', [phone, `0${phone}`, `90${phone}`, `+90${phone}`])
      .limit(1).get();
    const doc = result.docs[0];
    const data = doc?.data() || {};
    if (data.arsivlendi === true) return res.status(410).json({ ok: false, error: 'customer_archived' });
    return res.json({ ok: true, customer: doc ? {
      id: doc.id, orgId, phone,
      fullName: [data.adi, data.soyadi].filter(Boolean).join(' '),
      birthDate: data.dogumtarihi?.toDate?.().toISOString() || data.dogumtarihi || null,
      gender: data.cinsiyet || null, address: data.adres || null,
      bakiye: typeof data.bakiye === 'number' ? data.bakiye : 0,
    } : null });
  } catch (err) {
    logger.error({ err }, '[booking] customer lookup failed');
    return res.status(500).json({ ok: false, error: 'customer_lookup_failed' });
  }
});
// Which online services the signed-in customer may book (shown after sign-in).
app.post('/booking/eligibility', async (req, res) => {
  const orgId = String(req.body?.orgId || '').trim();
  const customerId = String(req.body?.customerId || '').trim();
  if (!orgId || !customerId || orgId.includes('/') || customerId.includes('/')) {
    return res.status(400).json({ ok: false, error: 'invalid_request' });
  }
  try {
    const db = getFirestore();
    const session = await verifiedBookingSession(req, orgId);
    const customer = await db.collection('kurumlar').doc(orgId).collection('danisanlar').doc(customerId).get();
    if (!session || !customer.exists || !sessionOwnsCustomer(session, orgId, customer.data()?.telefon)) {
      return res.status(403).json({ ok: false, error: 'session_expired_or_invalid' });
    }
    const catalog = await loadCatalog(db, orgId);
    const history = await loadCustomerHistory(db, orgId, customerId, catalog);
    const blocked = {};
    for (const [id, { data }] of catalog.operations) {
      if (data.onlineAktif !== true) continue;
      const rule = serviceRule(data);
      if (!hasRule(rule)) continue;
      const verdict = checkEligibility(rule, history, id, ruleNote(rule, catalog));
      if (!verdict.ok) blocked[id] = { reason: verdict.reason, message: verdict.message };
    }
    return res.json({ ok: true, blocked });
  } catch (err) {
    logger.error({ err }, '[booking] eligibility failed');
    return res.status(500).json({ ok: false, error: 'eligibility_failed' });
  }
});

const PERMISSION_RECEIVE_ALL_RESERVATION_NOTIFICATIONS =
  'can_receive_all_reservation_notifications';

app.post('/booking/customer-records', async (req, res) => {
  const orgId = String(req.body?.orgId || '').trim();
  const customerId = String(req.body?.customerId || '').trim();
  const kind = String(req.body?.kind || '');
  const token = /^Bearer ([0-9a-f]{64})$/i.exec(String(req.headers.authorization || ''))?.[1];
  if (!token) return res.status(401).json({ ok: false, error: 'unauthorized' });
  if (!orgId || !customerId || orgId.includes('/') || customerId.includes('/') ||
      !['packages', 'reservations', 'statement'].includes(kind)) {
    return res.status(400).json({ ok: false, error: 'invalid_request' });
  }
  try {
    const db = getFirestore();
    const session = (await db.collection('verifiedPhoneSessions').doc(sessionTokenHash(token)).get()).data();
    if (!sessionMatches(session, orgId)) {
      return res.status(403).json({ ok: false, error: 'session_expired_or_invalid' });
    }
    const customerRef = db.collection('kurumlar').doc(orgId).collection('danisanlar').doc(customerId);
    const customer = await customerRef.get();
    if (!customer.exists || customer.data().arsivlendi === true || !sessionOwnsCustomer(session, orgId, customer.data()?.telefon)) {
      return res.status(403).json({ ok: false, error: 'forbidden' });
    }
    // Return only the fields used by the customer portal, never whole documents.
    const fields = {
      packages: ['paketAdi', 'suresiz', 'bitisTarihi', 'islemler'],
      reservations: ['date', 'startMinutes', 'endMinutes', 'operationName', 'status', 'locationName'],
      operations: ['operationPrice', 'operationName', 'entryType', 'performedByName', 'completedAt', 'createdAt'],
      payments: ['amount', 'type', 'createdAt'],
      statementPackages: ['fiyat', 'paketAdi', 'adi', 'createdAt', 'baslamaTarihi'],
    };
    function jsonValue(value) {
      if (value?.toDate instanceof Function) return value.toDate().toISOString();
      if (Array.isArray(value)) return value.map(jsonValue);
      if (value && typeof value === 'object') return Object.fromEntries(
        Object.entries(value).map(([key, item]) => [key, jsonValue(item)])
      );
      return value;
    }
    const project = (snap, type) => snap.docs.map((doc) => {
      const data = doc.data();
      return { id: doc.id, ...Object.fromEntries(fields[type]
        .filter((key) => data[key] !== undefined)
        .map((key) => [key, jsonValue(data[key])])) };
    });
    if (kind === 'packages') {
      const snap = await customerRef.collection('paketler').where('durum', '==', 'aktif').get();
      return res.json({ ok: true, records: project(snap, 'packages') });
    }
    if (kind === 'reservations') {
      const snap = await db.collection('kurumlar').doc(orgId).collection('rezervasyonlar')
        .where('customerId', '==', customerId).get();
      const records = project(snap, 'reservations').sort((a, b) =>
        String(b.date || '').localeCompare(String(a.date || ''))).slice(0, 10);
      return res.json({ ok: true, records });
    }
    const [operations, payments, packages] = await Promise.all([
      customerRef.collection('islemler').get(), customerRef.collection('odemeler').get(),
      customerRef.collection('paketler').get(),
    ]);
    return res.json({ ok: true, records: {
      operations: project(operations, 'operations'), payments: project(payments, 'payments'),
      packages: project(packages, 'statementPackages'),
    } });
  } catch (err) {
    logger.error({ err }, '[booking] customer records failed');
    return res.status(500).json({ ok: false, error: 'records_failed' });
  }
});

function asMap(value) {
  if (value && typeof value === 'object' && !Array.isArray(value)) {
    return value;
  }
  return {};
}

/**
 * Org belgesini önce `orgs` koleksiyonunda, bulamazsa `kurumlar` koleksiyonunda arar.
 * Flutter'ın OrgPublicService ile aynı mantık.
 * @returns {{ snap: FirebaseFirestore.DocumentSnapshot, ref: FirebaseFirestore.DocumentReference, bookingEnabled: boolean, settings: object } | null}
 */
async function orgMembership(db, orgId, kurumData) {
  const [org, account] = await Promise.all([
    kurumData ? null : db.collection('kurumlar').doc(orgId).get(),
    db.collection('kurumHesaplari').doc(orgId).get(),
  ]);
  return membership(kurumData || org?.data() || {}, account.data() || {});
}

async function resolveOrgData(db, orgId) {
  if (!orgId) return null;

  // Önce `orgs` koleksiyonuna bak
  const orgsSnap = await db.collection(BOOKING_ORGS_COLLECTION).doc(orgId).get();
  if (orgsSnap.exists) {
    const raw = orgsSnap.data() || {};
    const access = await orgMembership(db, orgId);
    return {
      snap: orgsSnap,
      ref: orgsSnap.ref,
      membership: access,
      // An expired membership closes online booking (manual use continues).
      bookingEnabled: raw.bookingEnabled === true && access.onlineBooking,
      settings: asMap(raw.bookingSettings),
      workingHours: asMap(raw.workingHours),
    };
  }

  // Fallback: `kurumlar` koleksiyonu (legacy)
  const legacySnap = await db.collection('kurumlar').doc(orgId).get();
  if (!legacySnap.exists) return null;

  const raw = legacySnap.data() || {};
  const rootSettings = asMap(raw.settings);
  const onlineBooking = asMap(rootSettings.onlineBooking);
  const settings = Object.keys(asMap(raw.bookingSettings)).length > 0
    ? asMap(raw.bookingSettings)
    : onlineBooking;
  const bookingEnabled = raw.bookingEnabled === true || settings.enabled === true;
  const workingHours = Object.keys(asMap(raw.workingHours)).length > 0
    ? asMap(raw.workingHours)
    : asMap(onlineBooking.workingHours);
  if (Object.keys(workingHours).length === 0) {
    const days = { mon: 1, tue: 2, wed: 3, thu: 4, fri: 5, sat: 6, sun: 7 };
    const formatMinutes = (minutes) => `${String(Math.floor(minutes / 60)).padStart(2, '0')}:${String(minutes % 60).padStart(2, '0')}`;
    for (const [key, value] of Object.entries(asMap(rootSettings.sessionHours))) {
      const day = days[key.toLowerCase()];
      const start = Number(value?.startMinutes), end = Number(value?.endMinutes);
      if (day && Number.isInteger(start) && Number.isInteger(end) && start >= 0 && end > start && end <= 1440) {
        workingHours[String(day)] = { isOpen: true, windows: [{ start: formatMinutes(start), end: formatMinutes(end) }] };
      }
    }
  }

  const access = await orgMembership(db, orgId, raw);
  return {
    snap: legacySnap,
    ref: legacySnap.ref,
    membership: access,
    bookingEnabled: bookingEnabled && access.onlineBooking,
    settings,
    workingHours,
  };
}

function normalizePhone(value) {
  if (!value) return '';
  let digits = String(value).replace(/\D/g, '');
  if (digits.startsWith('90') && digits.length === 12) digits = digits.slice(2);
  if (digits.startsWith('0') && digits.length === 11) digits = digits.slice(1);
  return digits;
}

function buildShortName(fullName) {
  const parts = String(fullName || '').trim().split(/\s+/).filter(Boolean);
  if (parts.length === 0) return '-';
  if (parts.length === 1) return parts[0];
  return `${parts[0]} ${parts[parts.length - 1][0].toUpperCase()}`;
}

function joinUrl(baseUrl, path) {
  const rawPath = String(path || '').trim();
  if (/^https?:\/\//i.test(rawPath)) return rawPath;
  const trimmedBase = String(baseUrl || '').replace(/\/+$/, '');
  const trimmedPath = rawPath.replace(/^\/+/, '');
  if (!trimmedBase) return trimmedPath;
  if (!trimmedPath) return trimmedBase;
  return `${trimmedBase}/${trimmedPath}`;
}

function interpolateTemplate(value, variables) {
  if (typeof value !== 'string') return value;
  return value.replace(/\{\{\s*([a-zA-Z0-9_]+)\s*\}\}/g, (match, key) => {
    if (Object.prototype.hasOwnProperty.call(variables, key)) {
      return String(variables[key] ?? '');
    }
    return match;
  });
}

function resolveParamKey(paramMap, key, fallback) {
  const mapped = String(paramMap?.[key] || '').trim();
  return mapped || fallback || key;
}

function parseProviderBody(rawText) {
  try {
    return JSON.parse(rawText);
  } catch (_) {
    return null;
  }
}

function extractProviderError(decoded) {
  if (!decoded || typeof decoded !== 'object' || Array.isArray(decoded)) return null;
  const status = String(decoded.status || '').trim().toLowerCase();
  const description = String(decoded.description || '').trim();
  const message = String(decoded.message || '').trim();
  const error = String(decoded.error || '').trim();
  const code = Number(decoded.code);
  const hasErrorStatus = status === 'error' || status === 'failed';
  const hasErrorCode = Number.isFinite(code) && code >= 400;
  if (!hasErrorStatus && !hasErrorCode) return null;
  return description || message || error || 'sms_provider_business_error';
}

function extractCredit(decoded) {
  if (!decoded || typeof decoded !== 'object' || Array.isArray(decoded)) return null;
  const data = asMap(decoded.data);
  const raw = data.credit ?? decoded.credit ?? data.smsCredit ?? data.smsKredi ?? data.smsBalance;
  if (raw === null || raw === undefined) return null;
  const numeric = Number(String(raw).replace(',', '.'));
  return Number.isFinite(numeric) ? numeric : null;
}

function hasExplicitPermission(userData, permissionKey) {
  if (!permissionKey) return false;
  const raw = userData?.yetkiler;
  if (!Array.isArray(raw)) return false;
  return raw
    .map((item) => String(item || '').trim().toLowerCase())
    .includes(String(permissionKey).trim().toLowerCase());
}

function buildCredentials(kurumData) {
  return {
    username: String(kurumData.smsApiUsername || kurumData.smsUsername || '').trim(),
    password: String(kurumData.smsApiPassword || kurumData.smsPassword || '').trim(),
    apiKey: String(
      kurumData.smsApiPassword ||
        kurumData.smsPassword ||
        kurumData.smsApiKey ||
        kurumData.smsKey ||
        ''
    ).trim(),
    sender: String(kurumData.smsApiBaslik || kurumData.smsSender || '').trim(),
    tur: String(kurumData.smsApiTur || kurumData.smsType || 'turkce').trim() || 'turkce',
    messageContentType: String(
      kurumData.smsApiIcerikTuru || kurumData.smsContentType || 'bilgi'
    ).trim() || 'bilgi'
  };
}

function buildSmsPayload({
  provider,
  credentials,
  message,
  recipients,
  personalizedMessages,
  sendDate,
  expireDate
}) {
  const paramMap = asMap(provider?.paramMap);
  const payload = {};

  const normalizedRecipients = (recipients || [])
    .map(normalizePhone)
    .filter((value) => value);

  const normalizedPersonalized = (personalizedMessages || [])
    .map((entry) => ({
      phone: normalizePhone(entry.phone || entry.receiver || entry.recipient),
      message: entry.message || entry.text || ''
    }))
    .filter((entry) => entry.phone && entry.message);

  const usePersonalized = normalizedPersonalized.length > 0;
  if (usePersonalized) {
    const messagesField = resolveParamKey(paramMap, 'messages', 'Messages');
    const receiverField = resolveParamKey(paramMap, 'receiver', 'Receiver');
    const messageField = resolveParamKey(paramMap, 'message', 'Message');
    payload[messagesField] = normalizedPersonalized.map((entry) => ({
      [receiverField]: entry.phone,
      [messageField]: entry.message
    }));
  } else {
    const messageField = resolveParamKey(paramMap, 'message', 'Message');
    const receiversField = resolveParamKey(paramMap, 'receivers', 'Receivers');
    payload[messageField] = String(message || '');
    payload[receiversField] = normalizedRecipients;
  }

  if (sendDate) {
    payload[resolveParamKey(paramMap, 'sendDate', 'SendDate')] = sendDate;
  }
  if (expireDate) {
    payload[resolveParamKey(paramMap, 'expireDate', 'ExpireDate')] = expireDate;
  }

  if (credentials?.username) {
    payload[resolveParamKey(paramMap, 'username', 'api_id')] = credentials.username;
  }
  if (credentials?.password) {
    payload[resolveParamKey(paramMap, 'password', 'Password')] = credentials.password;
  }
  if (credentials?.apiKey) {
    payload[resolveParamKey(paramMap, 'apiKey', 'api_key')] = credentials.apiKey;
  }
  if (credentials?.sender) {
    payload[resolveParamKey(paramMap, 'sender', 'sender')] = credentials.sender;
  }
  if (credentials?.tur) {
    payload[resolveParamKey(paramMap, 'messageType', 'message_type')] = credentials.tur;
  }
  if (credentials?.messageContentType) {
    payload[resolveParamKey(paramMap, 'messageContentType', 'message_content_type')] =
      credentials.messageContentType;
  }

  const templateVariables = {
    username: credentials?.username || '',
    password: credentials?.password || '',
    apiKey: credentials?.apiKey || '',
    sender: credentials?.sender || '',
    tur: credentials?.tur || 'turkce',
    messageType: credentials?.tur || 'turkce',
    messageContentType: credentials?.messageContentType || 'bilgi',
    sendDate: sendDate || '',
    expireDate: expireDate || '',
    message: String(message || '')
  };
  const extraParams =
    provider?.extraParams || provider?.defaultPayload || provider?.payloadDefaults || {};
  if (extraParams && typeof extraParams === 'object') {
    for (const [key, value] of Object.entries(extraParams)) {
      payload[key] = interpolateTemplate(value, templateVariables);
    }
  }

  return payload;
}

async function getKurumData(kurumId) {
  if (!kurumId) throw new Error('kurum_id_missing');
  const doc = await getFirestore().collection(FIRESTORE_COLLECTION).doc(kurumId).get();
  if (!doc.exists) throw new Error('kurum_not_found');
  const secrets = await getFirestore().collection('serverSecrets').doc(`sms_${doc.id}`).get();
  return { id: doc.id, data: { ...doc.data(), ...secrets.data() }, ref: doc.ref };
}

/**
 * SMS is off for organizations unless a platform admin enables it
 * (`kurumlar.smsAktif`), e.g. when the business already owns an SMS sender
 * name and credits. WhatsApp is the default channel.
 */
function orgSmsEnabled(kurumData) {
  return kurumData?.smsAktif === true;
}

/** The platform's own SMS account (registration and booking verification codes). */
async function getSystemKurumData() {
  const systemKurumId = process.env.SYSTEM_KURUM_ID || '';
  if (systemKurumId) return (await getKurumData(systemKurumId)).data;
  const query = await getFirestore().collection(FIRESTORE_COLLECTION)
    .where('slug', '==', process.env.SYSTEM_KURUM_SLUG || 'mebs').limit(1).get();
  if (query.empty) throw new Error('system_kurum_not_found');
  return (await getKurumData(query.docs[0].id)).data;
}

async function getSmsProviderData(providerId) {
  if (!providerId) throw new Error('sms_provider_missing');
  const doc = await getFirestore().collection(SMS_PROVIDER_COLLECTION).doc(providerId).get();
  if (!doc.exists) throw new Error('sms_provider_not_found');
  return { id: doc.id, data: doc.data() || {} };
}

async function syncCreditToInstitution(kurumRef, decodedBody) {
  const credit = extractCredit(decodedBody);
  if (!Number.isFinite(credit)) return;
  const normalized = Number.isInteger(credit) ? credit : Number(credit.toFixed(2));
  await kurumRef.set(
    {
      smsCredit: normalized,
      smsKredi: normalized,
      smsBalance: normalized
    },
    { merge: true }
  );
}

async function requestProvider({ providerData, credentials, payload, usePersonalized }) {
  const sendConfig = asMap(providerData.send);
  const oneToMany = asMap(sendConfig.oneToMany || sendConfig.one_to_many || sendConfig.send_1_n);
  const manyToMany = asMap(sendConfig.manyToMany || sendConfig.many_to_many || sendConfig.send_n_n);
  const selected = usePersonalized && Object.keys(manyToMany).length > 0 ? manyToMany : oneToMany;
  const baseUrl = String(providerData.baseUrl || providerData.base_url || '').trim();
  const sendPath = String(selected.path || sendConfig.path || '').trim();
  const method = String(selected.method || sendConfig.method || 'POST').trim().toUpperCase();
  if (!baseUrl || !sendPath) {
    const err = new Error('sms_provider_config_invalid');
    err.httpStatus = 422;
    throw err;
  }

  const headers = {
    'Content-Type': String(selected.contentType || sendConfig.contentType || sendConfig.content_type || 'application/json')
  };
  const headerConfig = asMap(providerData.headers);
  for (const [key, value] of Object.entries(headerConfig)) {
    headers[key] = interpolateTemplate(value, credentials);
  }

  const url = joinUrl(baseUrl, sendPath);
  const response = await fetch(url, {
    method,
    headers,
    body: method === 'GET' ? undefined : JSON.stringify(payload)
  });
  const text = await response.text();
  const decoded = parseProviderBody(text);
  return { url, method, response, text, decoded };
}

async function fetchProviderUserInfo({ providerData, credentials }) {
  const paramMap = asMap(providerData.paramMap);
  const payload = {};
  const usernameKey = resolveParamKey(paramMap, 'username', 'api_id');
  const apiKeyKey = resolveParamKey(paramMap, 'apiKey', 'api_key');
  payload[usernameKey] = credentials.username;
  payload[apiKeyKey] = credentials.apiKey;

  const baseUrl = String(providerData.baseUrl || providerData.base_url || '').trim();
  const infoPath = String(providerData.userInfoPath || '/api/v1/user/information').trim();
  if (!baseUrl || !infoPath) {
    const err = new Error('sms_provider_config_invalid');
    err.httpStatus = 422;
    throw err;
  }

  const url = joinUrl(baseUrl, infoPath);
  const response = await fetch(url, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(payload)
  });
  const text = await response.text();
  const decoded = parseProviderBody(text);
  return { url, response, text, decoded };
}

function resolveTimeZone(kurumData) {
  const candidates = [
    kurumData?.timeZone,
    kurumData?.timezone,
    kurumData?.saatDilimi,
    asMap(kurumData?.settings)?.timeZone,
    asMap(kurumData?.settings)?.timezone
  ]
    .map((value) => String(value || '').trim())
    .filter(Boolean);

  for (const candidate of candidates) {
    try {
      new Intl.DateTimeFormat('tr-TR', { timeZone: candidate }).format(new Date());
      return candidate;
    } catch (_) {
      // Invalid timezone values are ignored and fallback is used.
    }
  }

  return DEFAULT_TIME_ZONE;
}

function getDatePartsInTimeZone(date, timeZone) {
  const formatter = new Intl.DateTimeFormat('en-GB', {
    timeZone,
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
    hour12: false
  });
  const parts = formatter.formatToParts(date);
  const lookup = Object.fromEntries(parts.map((part) => [part.type, part.value]));
  return {
    year: Number(lookup.year),
    month: Number(lookup.month),
    day: Number(lookup.day),
    hour: Number(lookup.hour),
    minute: Number(lookup.minute)
  };
}

function formatDateTR(date, timeZone = DEFAULT_TIME_ZONE) {
  return new Intl.DateTimeFormat('tr-TR', {
    timeZone,
    day: '2-digit',
    month: '2-digit',
    year: 'numeric'
  }).format(date);
}

function formatTimeTR(date, timeZone = DEFAULT_TIME_ZONE) {
  return new Intl.DateTimeFormat('tr-TR', {
    timeZone,
    hour: '2-digit',
    minute: '2-digit',
    hour12: false
  }).format(date);
}

function toName(student, nameFormat = 'first') {
  const name = String(student.adi || '').trim();
  const surname = String(student.soyadi || '').trim();
  if (nameFormat === 'full') {
    return [name, surname].filter(Boolean).join(' ').trim() || 'Danışan';
  }
  return name || [name, surname].filter(Boolean).join(' ').trim() || 'Danışan';
}

function composeReminderMessage({ student, reservation, settings, timeZone }) {
  const salutation = String(settings.salutation || 'Sevgili').trim();
  const name = toName(student, settings.nameFormat);
  const body = String(settings.body || 'randevunuzu hatırlatırız.').trim();
  const includeOperation = settings.includeOperation !== false;
  const operationName = String(
    reservation.operationName ||
      (Array.isArray(reservation.operations) && reservation.operations[0]?.operationName) ||
      ''
  ).trim();
  const date = reservation.date?.toDate ? reservation.date.toDate() : null;
  const dateLabel = date ? formatDateTR(date, timeZone) : 'Belirtilen tarihte';
  const timeLabel = date ? formatTimeTR(date, timeZone) : 'belirtilen saatte';
  const operationSegment = includeOperation && operationName ? ` ${operationName}` : '';
  return `${salutation} ${name}. ${dateLabel} tarihinde saat ${timeLabel} için${operationSegment} ${body}`;
}

function composeBirthdayMessage({ student, settings }) {
  const salutation = String(settings.salutation || 'Sevgili').trim();
  const name = toName(student, settings.nameFormat);
  const body = String(settings.body || 'doğum gününüzü kutlar, sağlıklı ve mutlu yıllar dileriz.').trim();
  return `${salutation} ${name}. ${body}`;
}

function parseBirthDate(value, timeZone = DEFAULT_TIME_ZONE) {
  if (!value) return null;
  if (typeof value === 'string') {
    const raw = value.trim();
    const ymd = raw.match(/^(\d{4})[-./](\d{2})[-./](\d{2})$/);
    if (ymd) return { month: Number(ymd[2]), day: Number(ymd[3]) };
    const dmy = raw.match(/^(\d{2})[-./](\d{2})[-./](\d{4})$/);
    if (dmy) return { month: Number(dmy[2]), day: Number(dmy[1]) };
    const parsed = new Date(raw);
    if (!Number.isNaN(parsed.getTime())) {
      const parts = getDatePartsInTimeZone(parsed, timeZone);
      return { month: parts.month, day: parts.day };
    }
    return null;
  }
  if (value?.toDate) {
    const d = value.toDate();
    const parts = getDatePartsInTimeZone(d, timeZone);
    return { month: parts.month, day: parts.day };
  }
  if (typeof value === 'number') {
    const parsed = new Date(value);
    if (!Number.isNaN(parsed.getTime())) {
      const parts = getDatePartsInTimeZone(parsed, timeZone);
      return { month: parts.month, day: parts.day };
    }
  }
  if (typeof value === 'object' && value && Number.isFinite(value._seconds)) {
    const parsed = new Date(Number(value._seconds) * 1000);
    if (!Number.isNaN(parsed.getTime())) {
      const parts = getDatePartsInTimeZone(parsed, timeZone);
      return { month: parts.month, day: parts.day };
    }
  }
  return null;
}

function minutesOfDayInTimeZone(date, timeZone = DEFAULT_TIME_ZONE) {
  const parts = getDatePartsInTimeZone(date, timeZone);
  return parts.hour * 60 + parts.minute;
}

function dateKeyInTimeZone(date, timeZone = DEFAULT_TIME_ZONE) {
  const parts = getDatePartsInTimeZone(date, timeZone);
  const mm = String(parts.month).padStart(2, '0');
  const dd = String(parts.day).padStart(2, '0');
  return `${parts.year}-${mm}-${dd}`;
}

function isNowInWindow(nowMinutes, startMinutes, endMinutes) {
  if (startMinutes <= endMinutes) {
    return nowMinutes >= startMinutes && nowMinutes <= endMinutes;
  }
  return nowMinutes >= startMinutes || nowMinutes <= endMinutes;
}

app.get('/health', (req, res) => {
  res.status(200).json({ ok: true });
});

app.post('/sms/send', async (req, res) => {
  const requestId = crypto.randomUUID();
  const startedAt = Date.now();
  logger.info({ requestId, route: 'sms/send' }, '[sms] request received');
  try {
    const body = req.body || {};
    const kurumId = String(body.kurum_id || body.kurumId || '').trim();
    const staff = await authorizedStaff(req, kurumId);
    if (!staff || normalizeRole(staff.data().rol) !== 'YONETICI') {
      return res.status(403).json({ error: 'forbidden' });
    }
    const message = body.message ?? body.text ?? '';
    const recipients = body.recipients || body.phones || [];
    const personalizedMessages =
      body.personalized_messages || body.personalizedMessages || body.messages || [];
    const sendDate = body.send_date || body.sendDate || '';
    const expireDate = body.expire_date || body.expireDate || '';
    const messageContentTypeOverride =
      String(body.message_content_type || body.messageContentType || '').trim();

    if ((!message || String(message).trim() === '') && (!personalizedMessages || personalizedMessages.length === 0)) {
      return res.status(400).json({ error: 'message_required' });
    }

    const kurum = await getKurumData(kurumId);
    const kurumData = kurum.data || {};
    if (!orgSmsEnabled(kurumData)) return res.status(403).json({ error: 'sms_disabled' });

    const providerId =
      String(body.provider_id || body.providerId || kurumData[SMS_PROVIDER_FIELD] || kurumData.smsProviderId || '').trim();
    if (!providerId) return res.status(422).json({ error: 'sms_provider_missing' });

    const provider = await getSmsProviderData(providerId);
    const credentials = buildCredentials(kurumData);
    if (messageContentTypeOverride) {
      credentials.messageContentType = messageContentTypeOverride;
    }
    const payload = buildSmsPayload({
      provider: provider.data,
      credentials,
      message,
      recipients,
      personalizedMessages,
      sendDate,
      expireDate
    });

    const providerRequest = await requestProvider({
      providerData: provider.data,
      credentials,
      payload,
      usePersonalized: Array.isArray(personalizedMessages) && personalizedMessages.length > 0
    });

    logger.info(
      {
        requestId,
        providerId,
        url: providerRequest.url,
        status: providerRequest.response.status,
        durationMs: Date.now() - startedAt
      },
      '[sms] provider response'
    );

    if (!providerRequest.response.ok) {
      return res.status(502).json({
        error: 'sms_provider_failed',
        status: providerRequest.response.status,
        body: providerRequest.text
      });
    }

    const businessError = extractProviderError(providerRequest.decoded);
    if (businessError) {
      return res.status(422).json({
        error: 'sms_provider_business_error',
        message: businessError,
        body: providerRequest.decoded || providerRequest.text
      });
    }

    try {
      const userInfo = await fetchProviderUserInfo({ providerData: provider.data, credentials });
      if (userInfo.response.ok) {
        await syncCreditToInstitution(kurum.ref, userInfo.decoded);
      }
    } catch (creditErr) {
      logger.warn({ requestId, creditErr }, '[sms] credit sync failed');
    }

    return res.status(200).json({
      ok: true,
      provider_id: providerId,
      provider_status: providerRequest.response.status,
      provider_response: providerRequest.decoded || { body: providerRequest.text }
    });
  } catch (err) {
    logger.error({ err, requestId }, '[sms] error');
    if (err.message === 'kurum_id_missing') return res.status(400).json({ error: 'kurum_id_required' });
    if (err.message === 'kurum_not_found') return res.status(404).json({ error: 'kurum_not_found' });
    if (err.message === 'sms_provider_missing') return res.status(422).json({ error: 'sms_provider_missing' });
    if (err.message === 'sms_provider_not_found') return res.status(404).json({ error: 'sms_provider_not_found' });
    if (err.message === 'sms_provider_config_invalid') return res.status(422).json({ error: 'sms_provider_config_invalid' });
    return res.status(500).json({ error: 'sms_send_failed', detail: err.message });
  }
});

app.post('/registration/check', async (req, res) => {
  try {
    const body = req.body || {};
    const email = String(body.email || '').trim().toLowerCase();
    const phone = String(body.phone || '').trim();

    const db = getFirestore();
    const results = await Promise.all([
      email
        ? db.collection('kullanicilar').where('email', '==', email).limit(1).get()
        : Promise.resolve(null),
      phone
        ? db.collection('kullanicilar').where('telefon', '==', phone).limit(1).get()
        : Promise.resolve(null),
    ]);

    return res.status(200).json({
      ok: true,
      emailExists: results[0] ? !results[0].empty : false,
      phoneExists: results[1] ? !results[1].empty : false,
    });
  } catch (err) {
    logger.error({ err }, '[registration] check error');
    return res.status(500).json({ error: 'check_failed', detail: err.message });
  }
});

/** Sends a registration code from the platform's SMS account; throws on failure. */
async function sendRegistrationSms(phone, code) {
  let kurumData;
  try {
    kurumData = await getSystemKurumData();
  } catch (_) {
    throw Object.assign(new Error('system_kurum_not_found'), { status: 404 });
  }
  const providerId = String(kurumData[SMS_PROVIDER_FIELD] || '').trim();
  if (!providerId) throw Object.assign(new Error('sms_provider_missing'), { status: 422 });
  const provider = await getSmsProviderData(providerId);
  const credentials = buildCredentials(kurumData);
  const message = `Mebs Kurum Takip uygulamasi kayit islemi icin dogrulama kodunuz: ${code}`;
  const payload = buildSmsPayload({ provider: provider.data, credentials, message, recipients: [phone], usePersonalized: false });
  const providerRequest = await requestProvider({ providerData: provider.data, credentials, payload, usePersonalized: false });
  logger.info({ providerId, status: providerRequest.response.status }, '[sms] registration otp provider response');
  if (!providerRequest.response.ok) throw Object.assign(new Error('sms_provider_failed'), { status: 502 });
  const businessError = extractProviderError(providerRequest.decoded);
  if (businessError) throw Object.assign(new Error('sms_provider_business_error'), { status: 422, detail: businessError });
}

const platformWhatsApp = platformWhatsAppFromEnv();

app.post('/sms/registration-otp', async (req, res) => {
  const requestId = crypto.randomUUID();
  logger.info({ requestId, route: 'sms/registration-otp' }, '[sms] registration otp request received');
  try {
    const body = req.body || {};
    const phone = normalizePhone(String(body.phone || '').trim());
    if (!phone) return res.status(400).json({ error: 'phone_required' });
    if (!await reserveOtpSend(phone)) {
      return res.status(429).json({ error: 'otp_rate_limited' });
    }
    const code = String(crypto.randomInt(100000, 1000000));
    const channel = await sendRegistrationCode({
      phone, code, preferSms: body.channel === 'sms', whatsapp: platformWhatsApp,
      sendWhatsApp: sendWhatsAppCode, sendSms: sendRegistrationSms, logger,
    });
    const challengeId = await saveOtpChallenge({ phone, scope: 'registration', code });
    return res.status(200).json({ ok: true, challengeId, channel });
  } catch (err) {
    logger.error({ err, requestId }, '[sms] registration otp error');
    if (err.status) return res.status(err.status).json({ error: err.message, ...(err.detail ? { message: err.detail } : {}) });
    if (err.message === 'sms_provider_not_found') return res.status(404).json({ error: 'sms_provider_not_found' });
    return res.status(500).json({ error: 'registration_otp_failed', detail: err.message });
  }
});

app.post('/sms/user-info', async (req, res) => {
  const requestId = crypto.randomUUID();
  logger.info({ requestId, route: 'sms/user-info' }, '[sms] user-info request received');
  try {
    const body = req.body || {};
    const kurumId = String(body.kurum_id || body.kurumId || '').trim();
    const staff = await authorizedStaff(req, kurumId);
    if (!staff || normalizeRole(staff.data().rol) !== 'YONETICI') {
      return res.status(403).json({ error: 'forbidden' });
    }
    const kurum = await getKurumData(kurumId);
    const kurumData = kurum.data || {};
    if (!orgSmsEnabled(kurumData)) return res.status(403).json({ error: 'sms_disabled' });
    const providerId = String(body.provider_id || body.providerId || kurumData[SMS_PROVIDER_FIELD] || '').trim();
    if (!providerId) return res.status(422).json({ error: 'sms_provider_missing' });

    const provider = await getSmsProviderData(providerId);
    const credentials = buildCredentials(kurumData);
    const infoResponse = await fetchProviderUserInfo({ providerData: provider.data, credentials });

    if (!infoResponse.response.ok) {
      return res.status(502).json({
        error: 'sms_provider_failed',
        status: infoResponse.response.status,
        body: infoResponse.text
      });
    }

    const businessError = extractProviderError(infoResponse.decoded);
    if (businessError) {
      return res.status(422).json({
        error: 'sms_provider_business_error',
        message: businessError,
        body: infoResponse.decoded || infoResponse.text
      });
    }

    await syncCreditToInstitution(kurum.ref, infoResponse.decoded);
    const credit = extractCredit(infoResponse.decoded);

    return res.status(200).json({
      ok: true,
      provider_id: providerId,
      credit,
      data: infoResponse.decoded?.data || infoResponse.decoded || null,
      provider_response: infoResponse.decoded || { body: infoResponse.text }
    });
  } catch (err) {
    logger.error({ err, requestId }, '[sms] user-info error');
    if (err.message === 'kurum_id_missing') return res.status(400).json({ error: 'kurum_id_required' });
    if (err.message === 'kurum_not_found') return res.status(404).json({ error: 'kurum_not_found' });
    if (err.message === 'sms_provider_missing') return res.status(422).json({ error: 'sms_provider_missing' });
    if (err.message === 'sms_provider_not_found') return res.status(404).json({ error: 'sms_provider_not_found' });
    if (err.message === 'sms_provider_config_invalid') return res.status(422).json({ error: 'sms_provider_config_invalid' });
    return res.status(500).json({ error: 'sms_user_info_failed', detail: err.message });
  }
});

app.post('/jobs/reminders/send', authorizeScheduledJob, async (req, res) => {
  const requestId = crypto.randomUUID();
  const startedAt = Date.now();
  const body = req.body || {};
  const kurumId = String(body.kurum_id || body.kurumId || '').trim();
  const now = new Date();
  const results = [];

  try {
    let kurumDocs = [];
    if (kurumId) {
      const one = await getFirestore().collection(FIRESTORE_COLLECTION).doc(kurumId).get();
      if (one.exists) kurumDocs = [one];
    } else {
      const snap = await getFirestore().collection(FIRESTORE_COLLECTION).get();
      kurumDocs = snap.docs;
    }

    for (const kurumDoc of kurumDocs) {
      const kurumData = (await getKurumData(kurumDoc.id)).data;
      const providerId = String(kurumData[SMS_PROVIDER_FIELD] || kurumData.smsProviderId || '').trim();
      if ((await orgMembership(getFirestore(), kurumDoc.id, kurumData)).locked) continue;
      // WhatsApp (AI add-on + connected number) first; SMS only where the platform enabled it.
      const whatsapp = await orgWhatsApp(getFirestore(), kurumDoc.id, { org: kurumData, now });
      const smsOn = Boolean(providerId) && orgSmsEnabled(kurumData);
      if (!whatsapp && !smsOn) continue;
      const timeZone = resolveTimeZone(kurumData);

      const settings = asMap(asMap(kurumData.settings).messageSettings);
      const reminder = asMap(settings.reminder);
      if (reminder.enabled === false) continue;

      const hoursBefore = Number(reminder.hoursBefore || 1);
      const sendWindow = asMap(reminder.sendWindow);
      const startMinutes = Number(sendWindow.startMinutes ?? 9 * 60);
      const endMinutes = Number(sendWindow.endMinutes ?? 21 * 60);
      const nowMinutes = minutesOfDayInTimeZone(now, timeZone);
      if (!isNowInWindow(nowMinutes, startMinutes, endMinutes)) {
        continue;
      }

      const provider = whatsapp ? null : await getSmsProviderData(providerId);
      const credentials = whatsapp ? null : buildCredentials(kurumData);
      const reservationsSnap = await kurumDoc.ref.collection('rezervasyonlar').get();
      const studentCache = new Map();
      let sent = 0;
      let skipped = 0;

      for (const reservationDoc of reservationsSnap.docs) {
        const reservation = reservationDoc.data() || {};
        const reservationDate = reservation.date?.toDate ? reservation.date.toDate() : null;
        if (!reservationDate || ['iptal', 'cancelled', 'blocked'].includes(String(reservation.status || ''))) {
          skipped += 1;
          continue;
        }

        const targetDate = new Date(reservationDate.getTime() - hoursBefore * 60 * 60 * 1000);
        const diffMs = now.getTime() - targetDate.getTime();
        if (diffMs < 0 || diffMs > 15 * 60 * 1000) {
          skipped += 1;
          continue;
        }

        const reminderKey = `${hoursBefore}:${reservationDate.toISOString()}`;
        const reminderMeta = asMap(reservation.reminderSms);
        if (String(reminderMeta.lastSentKey || '') === reminderKey) {
          skipped += 1;
          continue;
        }

        const customerId = String(reservation.customerId || '').trim();
        if (!customerId) {
          skipped += 1;
          continue;
        }

        let student = studentCache.get(customerId);
        if (!student) {
          const studentDoc = await kurumDoc.ref.collection('danisanlar').doc(customerId).get();
          if (!studentDoc.exists) {
            skipped += 1;
            continue;
          }
          student = studentDoc.data() || {};
          studentCache.set(customerId, student);
        }
        if (student.arsivlendi === true) {
          skipped += 1;
          continue;
        }

        const phone = normalizePhone(student.telefon || student.ogrencitel || '');
        if (!phone) {
          skipped += 1;
          continue;
        }

        if (whatsapp) {
          const to = whatsappPhone(student.telefon || student.ogrencitel);
          if (!to) { skipped += 1; continue; }
          try {
            const sentTemplate = await sendReservationTemplate({ sender: whatsapp, kind: 'reminder', to,
              params: reservationParams({ customer: student, reservation, orgName: whatsapp.orgName, timeZone }) });
            await recordTemplate(getFirestore(), kurumDoc.id, to, sentTemplate, logger);
          } catch (err) {
            await noteSendFailure(getFirestore(), kurumDoc.id, err);
            logger.warn({ err, detail: err.detail, kurumId: kurumDoc.id }, '[jobs] whatsapp reminder failed');
            skipped += 1;
            continue;
          }
          sent += 1;
          await countSent(getFirestore(), kurumDoc.id, now).catch(() => {});
          const previous = asMap(reservation.whatsappHatirlatma);
          await reservationDoc.ref.set({
            reminderSms: { lastSentAt: new Date(), lastSentKey: reminderKey, channel: 'whatsapp' },
            // Shown as "sent" in the calendar list, like a manual reminder.
            whatsappHatirlatma: { sentAt: new Date(), byName: 'Otomatik', byUserId: '', auto: true,
              count: Number(previous.count || 0) + 1 },
          }, { merge: true });
          continue;
        }

        const message = composeReminderMessage({
          student,
          reservation,
          settings: reminder,
          timeZone
        });
        const payload = buildSmsPayload({
          provider: provider.data,
          credentials,
          message,
          recipients: [phone],
          personalizedMessages: []
        });
        const sendResponse = await requestProvider({
          providerData: provider.data,
          credentials,
          payload,
          usePersonalized: false
        });

        if (sendResponse.response.ok && !extractProviderError(sendResponse.decoded)) {
          sent += 1;
          await reservationDoc.ref.set(
            {
              reminderSms: {
                lastSentAt: new Date(),
                lastSentKey: reminderKey
              }
            },
            { merge: true }
          );
        }
      }

      results.push({ kurumId: kurumDoc.id, sent, skipped, total: reservationsSnap.size });
    }

    return res.status(200).json({
      ok: true,
      requestId,
      durationMs: Date.now() - startedAt,
      results
    });
  } catch (err) {
    logger.error({ err, requestId }, '[jobs] reminders error');
    return res.status(500).json({ ok: false, error: 'reminders_job_failed', detail: err.message });
  }
});

app.post('/jobs/birthdays/send', authorizeScheduledJob, async (req, res) => {
  const requestId = crypto.randomUUID();
  const startedAt = Date.now();
  const body = req.body || {};
  const kurumId = String(body.kurum_id || body.kurumId || '').trim();
  const now = new Date();
  const results = [];

  try {
    let kurumDocs = [];
    if (kurumId) {
      const one = await getFirestore().collection(FIRESTORE_COLLECTION).doc(kurumId).get();
      if (one.exists) kurumDocs = [one];
    } else {
      const snap = await getFirestore().collection(FIRESTORE_COLLECTION).get();
      kurumDocs = snap.docs;
    }

    for (const kurumDoc of kurumDocs) {
      const kurumData = (await getKurumData(kurumDoc.id)).data;
      const providerId = String(kurumData[SMS_PROVIDER_FIELD] || kurumData.smsProviderId || '').trim();
      const timeZone = resolveTimeZone(kurumData);
      const today = getDatePartsInTimeZone(now, timeZone);
      const result = { kurumId: kurumDoc.id, sent: 0, skipped: 0, total: 0 };
      const skipReasons = {};

      if ((await orgMembership(getFirestore(), kurumDoc.id, kurumData)).locked) {
        results.push({ ...result, reason: 'membership_locked', skipReasons });
        continue;
      }
      const whatsapp = await orgWhatsApp(getFirestore(), kurumDoc.id, { org: kurumData, now });
      if (!whatsapp && !providerId) {
        skipReasons.smsProvider = 1;
        results.push({ ...result, reason: 'sms_provider_missing', skipReasons });
        continue;
      }
      if (!whatsapp && !orgSmsEnabled(kurumData)) {
        results.push({ ...result, reason: 'sms_disabled', skipReasons });
        continue;
      }

      const settings = asMap(asMap(kurumData.settings).messageSettings);
      const birthday = asMap(settings.birthday);
      if (birthday.enabled !== true) {
        skipReasons.birthdayDisabled = 1;
        results.push({ ...result, reason: 'birthday_disabled', skipReasons });
        continue;
      }

      const sendTimeMinutes = Number(birthday.sendTimeMinutes ?? 9 * 60);
      const nowMinutes = minutesOfDayInTimeZone(now, timeZone);
      if (Math.abs(nowMinutes - sendTimeMinutes) > 15) {
        skipReasons.outOfWindow = 1;
        results.push({ ...result, reason: 'out_of_send_window', skipReasons });
        continue;
      }

      const provider = whatsapp ? null : await getSmsProviderData(providerId);
      const credentials = whatsapp ? null : buildCredentials(kurumData);
      const studentsSnap = await kurumDoc.ref.collection('danisanlar').get();
      result.total = studentsSnap.size;

      for (const studentDoc of studentsSnap.docs) {
        const student = studentDoc.data() || {};
        const birth = parseBirthDate(student.dogumtarihi, timeZone);
        if (student.arsivlendi === true || !birth || birth.month !== today.month || birth.day !== today.day) {
          result.skipped += 1;
          skipReasons.notBirthday = (skipReasons.notBirthday || 0) + 1;
          continue;
        }

        const sentKey = dateKeyInTimeZone(now, timeZone);
        if (String(student.birthdaySmsLastSentDate || '') === sentKey) {
          result.skipped += 1;
          skipReasons.alreadySentToday = (skipReasons.alreadySentToday || 0) + 1;
          continue;
        }

        const phone = normalizePhone(student.telefon || student.ogrencitel || '');
        if (!phone) {
          result.skipped += 1;
          skipReasons.phoneMissing = (skipReasons.phoneMissing || 0) + 1;
          continue;
        }

        if (whatsapp) {
          const to = whatsappPhone(student.telefon || student.ogrencitel);
          if (!to) {
            result.skipped += 1;
            skipReasons.phoneMissing = (skipReasons.phoneMissing || 0) + 1;
            continue;
          }
          try {
            const params = birthdayParams({ customer: student, orgName: whatsapp.orgName });
            const { messageId } = await sendTemplate({ credentials: whatsapp.credentials, to, template: TEMPLATES.birthday, params });
            await recordTemplate(getFirestore(), kurumDoc.id, to, { template: TEMPLATES.birthday, params, messageId }, logger);
          } catch (err) {
            await noteSendFailure(getFirestore(), kurumDoc.id, err);
            logger.warn({ err, detail: err.detail, kurumId: kurumDoc.id }, '[jobs] whatsapp birthday failed');
            result.skipped += 1;
            skipReasons.providerError = (skipReasons.providerError || 0) + 1;
            continue;
          }
          result.sent += 1;
          await countSent(getFirestore(), kurumDoc.id, now).catch(() => {});
          await studentDoc.ref.set({ birthdaySmsLastSentDate: sentKey, birthdaySmsLastSentAt: new Date(),
            birthdayChannel: 'whatsapp' }, { merge: true });
          continue;
        }

        const message = composeBirthdayMessage({ student, settings: birthday });
        const payload = buildSmsPayload({
          provider: provider.data,
          credentials,
          message,
          recipients: [phone],
          personalizedMessages: []
        });
        const sendResponse = await requestProvider({
          providerData: provider.data,
          credentials,
          payload,
          usePersonalized: false
        });

        if (sendResponse.response.ok && !extractProviderError(sendResponse.decoded)) {
          result.sent += 1;
          await studentDoc.ref.set(
            {
              birthdaySmsLastSentDate: sentKey,
              birthdaySmsLastSentAt: new Date()
            },
            { merge: true }
          );
        } else {
          result.skipped += 1;
          skipReasons.providerError = (skipReasons.providerError || 0) + 1;
        }
      }

      results.push({ ...result, skipReasons });
    }

    return res.status(200).json({
      ok: true,
      requestId,
      durationMs: Date.now() - startedAt,
      results
    });
  } catch (err) {
    logger.error({ err, requestId }, '[jobs] birthdays error');
    return res.status(500).json({ ok: false, error: 'birthdays_job_failed', detail: err.message });
  }
});

function parseIsoDate(value) {
  if (!value) return null;
  const parsed = new Date(value);
  if (Number.isNaN(parsed.getTime())) return null;
  return parsed;
}

function toDateKey(date) {
  const year = date.getFullYear().toString().padStart(4, '0');
  const month = String(date.getMonth() + 1).padStart(2, '0');
  const day = String(date.getDate()).padStart(2, '0');
  return `${year}-${month}-${day}`;
}

function parseTimeOfDay(value) {
  const parts = String(value || '').split(':');
  if (parts.length !== 2) return null;
  const hour = Number(parts[0]);
  const minute = Number(parts[1]);
  if (!Number.isFinite(hour) || !Number.isFinite(minute)) return null;
  if (hour < 0 || hour > 23 || minute < 0 || minute > 59) return null;
  return { hour, minute };
}

function withDayAndTime(day, hour, minute) {
  return new Date(day.getFullYear(), day.getMonth(), day.getDate(), hour, minute, 0, 0);
}

function overlaps(leftStart, leftEnd, rightStart, rightEnd) {
  return leftStart < rightEnd && leftEnd > rightStart;
}

function asDate(value) {
  if (!value) return null;
  if (value instanceof Date) return Number.isNaN(value.getTime()) ? null : value;
  if (value?.toDate) {
    const converted = value.toDate();
    return converted instanceof Date && !Number.isNaN(converted.getTime()) ? converted : null;
  }
  const parsed = new Date(value);
  return Number.isNaN(parsed.getTime()) ? null : parsed;
}

function buildLockIds({ orgId, staffId, startTime, endTime, stepMinutes }) {
  const safeStep = Number.isFinite(stepMinutes) && stepMinutes > 0 ? stepMinutes : 15;
  const lockIds = [];
  for (let cursor = new Date(startTime); cursor < endTime; ) {
    const staffPart = String(staffId || 'global').trim() || 'global';
    lockIds.push(`${orgId}_${staffPart}_${cursor.toISOString()}`);
    cursor = new Date(cursor.getTime() + safeStep * 60000);
  }
  return lockIds;
}

app.post('/booking/availability', async (req, res) => {
  const body = req.body || {};
  const orgId = String(body.orgId || '').trim();
  const serviceId = String(body.serviceId || '').trim();
  const date = parseIsoDate(body.date);
  const staffId = String(body.staffId || '').trim() || null;
  const mekanId = String(body.mekanId || '').trim() || null;
  const mekanIds = Array.isArray(body.mekanIds)
    ? body.mekanIds
        .map((value) => String(value || '').trim())
        .filter((value) => value)
    : [];
  const targetMekanIds = mekanIds.length > 0
    ? Array.from(new Set(mekanIds))
    : (mekanId ? [mekanId] : []);

  if (!orgId || !serviceId || !date) {
    return res.status(400).json({ ok: false, error: 'invalid_request' });
  }

  try {
    const db = getFirestore();
    const orgData = await resolveOrgData(db, orgId);
    if (!orgData) {
      return res.status(404).json({ ok: false, error: 'org_not_found' });
    }

    const { ref: orgRef, bookingEnabled, settings } = orgData;
    if (!bookingEnabled || settings.enabled === false) {
      return res.status(200).json({ ok: true, slots: [] });
    }

    const service = (await publicServices(db, orgId)).find((item) => item.id === serviceId);
    if (!service) return res.status(404).json({ ok: false, error: 'service_not_found' });
    // Rooms come from the service definition; client-sent rooms may only narrow them,
    // matching the assignment check in /booking/create.
    const serviceRooms = Array.isArray(service.mekanIds) ? service.mekanIds.map(String).filter(Boolean) : [];
    if (serviceRooms.length) {
      const narrowed = targetMekanIds.filter((id) => serviceRooms.includes(id));
      targetMekanIds.splice(0, targetMekanIds.length, ...(narrowed.length ? narrowed : serviceRooms));
    }
    const durationMinutes = Number(service.durationMinutes || 30);
    const slotMinutes = Number(settings.slotMinutes || 15);
    const minHoursBefore = Number(settings.minHoursBefore ?? 2);
    const allowSameDay = settings.allowSameDay !== false;
    const workingHours = orgData.workingHours;
    const closedDates = (workingHours.closedDates || []).map((value) => String(value));
    const dayKey = String(body.date).slice(0, 10);

    if (closedDates.includes(dayKey)) {
      return res.status(200).json({ ok: true, slots: [] });
    }

    const weekday = new Date(dayKey + 'T12:00:00Z').getUTCDay() || 7;
    const dayConfig = asMap(workingHours[String(weekday)]);
    if (dayConfig.isOpen === false) {
      return res.status(200).json({ ok: true, slots: [] });
    }

    const windows = Array.isArray(dayConfig.windows) ? dayConfig.windows : [];
    if (windows.length === 0) {
      return res.status(200).json({ ok: true, slots: [] });
    }

    const now = new Date();
    const minAllowed = new Date(now.getTime() + minHoursBefore * 3600000);
    if (!allowSameDay && localBookingTime(now, now, DEFAULT_TIME_ZONE).dayKey === dayKey) {
      return res.status(200).json({ ok: true, slots: [] });
    }

    const dayStart = dayStartInZone(dayKey, DEFAULT_TIME_ZONE);
    const dayEnd = new Date(dayStart.getTime() + 24 * 3600000);

    const rezervasyonlarSnap = await db
      .collection('kurumlar')
      .doc(orgId)
      .collection('rezervasyonlar')
      .where('date', '>=', dayStart)
      .where('date', '<', dayEnd)
      .get();

    const occupiedByMekan = new Map();
    const staffOccupied = [];
    const globalOccupied = [];

    for (const doc of rezervasyonlarSnap.docs) {
      const item = doc.data() || {};
      const status = String(item.status || '').trim();
      if (status === 'cancelled' || status === 'iptal') continue;

      const startMin = Number(item.startMinutes || 0);
      const endMin = Number(item.endMinutes || 0);
      if (!(endMin > startMin)) continue;

      const interval = {
        startTime: new Date(dayStart.getTime() + startMin * 60000),
        endTime: new Date(dayStart.getTime() + endMin * 60000),
      };
      if (!(interval.endTime > interval.startTime)) continue;

      const itemLocationId = String(item.locationId || '').trim();
      if (itemLocationId) {
        const list = occupiedByMekan.get(itemLocationId) || [];
        list.push(interval);
        occupiedByMekan.set(itemLocationId, list);
      } else {
        // Konumu olmayan bloklar/rezervasyonlar tüm mekanları etkiler.
        globalOccupied.push(interval);
      }

      const assignedUserId = String(item.assignedUserId || '').trim();
      if (staffId && assignedUserId === staffId) {
        staffOccupied.push(interval);
      }
    }

    const conflicts = (intervals, start, end) =>
      intervals.some((entry) => overlaps(start, end, entry.startTime, entry.endTime));

    let selectedStaff = null, staffLeaves = [];
    if (staffId) {
      const staffRef = db.collection('kullanicilar').doc(staffId);
      selectedStaff = (await staffRef.get()).data();
      staffLeaves = (await staffRef.collection('izinler').get()).docs.map((doc) => doc.data());
    }
    const slots = [];
    for (const rawWindow of windows) {
      const window = asMap(rawWindow);
      const startParts = parseTimeOfDay(window.start);
      const endParts = parseTimeOfDay(window.end);
      if (!startParts || !endParts) continue;

      const windowStart = new Date(dayStart.getTime() + (startParts.hour * 60 + startParts.minute) * 60000);
      const windowEnd = new Date(dayStart.getTime() + (endParts.hour * 60 + endParts.minute) * 60000);
      if (!(windowEnd > windowStart)) continue;

      for (let cursor = new Date(windowStart); ; ) {
        const slotEnd = new Date(cursor.getTime() + durationMinutes * 60000);
        if (slotEnd > windowEnd) break;
        if (cursor < minAllowed) {
          cursor = new Date(cursor.getTime() + slotMinutes * 60000);
          continue;
        }

        if (staffId && (!staffCanWork(selectedStaff, orgId, localBookingTime(cursor, slotEnd, DEFAULT_TIME_ZONE), staffLeaves, DEFAULT_TIME_ZONE) || conflicts(staffOccupied, cursor, slotEnd))) {
          cursor = new Date(cursor.getTime() + slotMinutes * 60000);
          continue;
        }

        if (targetMekanIds.length > 0) {
          let selectedMekanId = null;
          for (const currentMekanId of targetMekanIds) {
            const mekanOccupied = occupiedByMekan.get(currentMekanId) || [];
            const busy =
              conflicts(globalOccupied, cursor, slotEnd) ||
              conflicts(mekanOccupied, cursor, slotEnd);
            if (!busy) {
              selectedMekanId = currentMekanId;
              break;
            }
          }
          if (selectedMekanId) {
            slots.push({
              start: cursor.toISOString(),
              end: slotEnd.toISOString(),
              mekanId: selectedMekanId,
            });
          }
        } else {
          // Without a room, /booking/create treats any overlapping reservation
          // as a conflict (reservationConflicts), so availability must too.
          const anyRoomBusy = [...occupiedByMekan.values()].some((list) => conflicts(list, cursor, slotEnd));
          if (!conflicts(globalOccupied, cursor, slotEnd) && !anyRoomBusy) {
            slots.push({
              start: cursor.toISOString(),
              end: slotEnd.toISOString(),
            });
          }
        }
        cursor = new Date(cursor.getTime() + slotMinutes * 60000);
      }
    }

    return res.status(200).json({ ok: true, slots });
  } catch (err) {
    logger.error({ err }, '[booking] availability error');
    return res.status(500).json({ ok: false, error: 'availability_failed' });
  }
});

app.post('/booking/create', async (req, res) => {
  const body = req.body || {};
  const orgId = String(body.orgId || '').trim();
  const customerId = String(body.customerId || '').trim();
  let customerName = String(body.customerName || '').trim();
  let customerPhone = normalizePhone(body.customerPhone || '');
  const serviceId = String(body.serviceId || '').trim();
  let serviceName = String(body.serviceName || '').trim();
  const source = String(body.source || 'online').trim() || 'online';
  const notes = String(body.notes || '').trim();
  const staffId = String(body.staffId || '').trim();
  let staffName = String(body.staffName || '').trim();
  const mekanId = String(body.mekanId || '').trim();
  const paketId = String(body.paketId || '').trim();
  let paketAdi = String(body.paketAdi || '').trim();
  const paketOperationId = String(body.paketOperationId || '').trim();
  const requestId = String(body.requestId || '').trim();
  if ([staffId, mekanId, paketId, paketOperationId].some((id) => id.includes('/')) ||
      (paketId && paketOperationId !== serviceId) || (!paketId && paketOperationId)) {
    return res.status(400).json({ ok: false, error: 'invalid_request' });
  }
  if (requestId && !/^[a-zA-Z0-9_-]{16,100}$/.test(requestId)) {
    return res.status(400).json({ ok: false, error: 'invalid_request' });
  }

  const bookingDate = parseIsoDate(body.bookingDate);
  const startTime = parseBookingTime(body.startTime, DEFAULT_TIME_ZONE);
  const endTime = parseBookingTime(body.endTime, DEFAULT_TIME_ZONE);

  if (
    !orgId || orgId.includes('/') ||
    !customerId || customerId.includes('/') ||
    !customerName ||
    !customerPhone ||
    !serviceId || serviceId.includes('/') ||
    !serviceName ||
    !bookingDate ||
    !startTime ||
    !endTime
  ) {
    return res.status(400).json({ ok: false, error: 'invalid_request' });
  }
  if (!(endTime > startTime)) {
    return res.status(400).json({ ok: false, error: 'invalid_time_range' });
  }

  try {
    const db = getFirestore();
    const orgData = await resolveOrgData(db, orgId);
    if (!orgData) {
      return res.status(404).json({ ok: false, error: 'org_not_found' });
    }

    const { bookingEnabled, settings } = orgData;
    {
      const session = await verifiedBookingSession(req, orgId);
      const customer = await db.collection('kurumlar').doc(orgId).collection('danisanlar').doc(customerId).get();
      if (!session || !customer.exists || customer.data().arsivlendi === true || !sessionOwnsCustomer(session, orgId, customer.data()?.telefon)) {
        return res.status(403).json({ ok: false, error: 'session_expired_or_invalid' });
      }
      customerPhone = session.phone;
      const data = customer.data();
      customerName = [data.adi, data.soyadi].filter(Boolean).join(' ');
    }
    const requestFingerprint = sessionTokenHash(JSON.stringify({
      orgId, customerId, serviceId, staffId, mekanId, paketId, paketOperationId,
      start: startTime.toISOString(), end: endTime.toISOString(), notes,
    }));
    const reservationsRef = db
      .collection('kurumlar')
      .doc(orgId)
      .collection('rezervasyonlar');
    const rezervasyonRef = requestId
      ? reservationsRef.doc(`request_${sessionTokenHash(`${orgId}:${customerId}:${requestId}`)}`)
      : reservationsRef.doc();

    // Return an authorized prior result before applying today's availability rules.
    if (requestId) {
      const existing = await rezervasyonRef.get();
      if (existing.exists) {
        if (existing.data().requestFingerprint !== requestFingerprint) {
          return res.status(409).json({ ok: false, error: 'request_conflict' });
        }
        return res.status(200).json({ ok: true, bookingId: rezervasyonRef.id });
      }
    }
    if (!bookingEnabled || settings.enabled === false) {
      return res.status(403).json({ ok: false, error: 'booking_closed' });
    }

    let service = null;
    const categories = await db.collection('kurumlar').doc(orgId).collection('islemKategorileri').get();
    for (const category of categories.docs) {
      const operation = await category.ref.collection('islemler').doc(serviceId).get();
      if (operation.exists) {
        const data = operation.data();
        service = { ...data, active: data.onlineAktif === true,
          name: data.adi, durationMinutes: data.sureDakika ?? 30 };
        break;
      }
    }
    if (!service) {
      const snap = await orgData.ref.collection(BOOKING_SERVICES_SUBCOLLECTION).doc(serviceId).get();
      if (snap.exists) service = snap.data();
    }
    if (!service || service.active === false) {
      return res.status(422).json({ ok: false, error: 'service_unavailable' });
    }
    // Online rules: new-customer-only services, prerequisites (service or category).
    const rule = serviceRule(service);
    if (hasRule(rule)) {
      const catalog = await loadCatalog(db, orgId);
      const history = await loadCustomerHistory(db, orgId, customerId, catalog);
      const verdict = checkEligibility(rule, history, serviceId, ruleNote(rule, catalog));
      if (!verdict.ok) {
        return res.status(422).json({ ok: false, error: 'service_not_allowed', reason: verdict.reason, message: verdict.message });
      }
    }
    const duration = Number(service.durationMinutes ?? 30);
    if (!Number.isFinite(duration) || duration <= 0 ||
        endTime.getTime() - startTime.getTime() !== duration * 60000) {
      return res.status(422).json({ ok: false, error: 'invalid_duration' });
    }
    serviceName = String(service.name || serviceName);
    if ((Array.isArray(service.mekanIds) && service.mekanIds.length && !service.mekanIds.includes(mekanId)) ||
        (staffId && Array.isArray(service.personelIds) && service.personelIds.length && !service.personelIds.includes(staffId))) {
      return res.status(422).json({ ok: false, error: 'invalid_assignment' });
    }
    const localTime = localBookingTime(startTime, endTime, DEFAULT_TIME_ZONE);
    if (!fitsWorkingHours(localTime, orgData.workingHours)) {
      return res.status(422).json({ ok: false, error: 'outside_working_hours' });
    }

    const minHoursBefore = Number(settings.minHoursBefore ?? 2);
    const minAllowed = new Date(Date.now() + minHoursBefore * 3600000);
    if (startTime < minAllowed) {
      return res.status(422).json({ ok: false, error: 'too_close_to_now' });
    }
    // Same rule as /booking/availability.
    const nowLocal = new Date();
    if (settings.allowSameDay === false &&
        localBookingTime(nowLocal, nowLocal, DEFAULT_TIME_ZONE).dayKey === localTime.dayKey) {
      return res.status(422).json({ ok: false, error: 'too_close_to_now' });
    }

    const maxDaysAhead = Number(settings.maxDaysAhead ?? 30);
    const maxAllowed = new Date();
    maxAllowed.setDate(maxAllowed.getDate() + maxDaysAhead);
    if (startTime > maxAllowed) {
      return res.status(422).json({ ok: false, error: 'too_far_in_future' });
    }

    const stepMinutes = Number(settings.slotMinutes || 15);
    const lockIds = buildLockIds({ orgId, staffId, startTime, endTime, stepMinutes });

    // Mekan adını Firestore'dan çek (locationName için)
    let locationName = '';
    if (mekanId) {
      try {
        const mekanDoc = await db
          .collection('kurumlar').doc(orgId)
          .collection('mekanlar').doc(mekanId)
          .get();
        if (mekanDoc.exists) {
          locationName = String((mekanDoc.data() || {}).adi || '').trim();
        }
      } catch (_) {}
    }

    // startMinutes / endMinutes: gün başından itibaren dakika (timezone-agnostic)
    const dayStart = new Date(startTime.getTime() - localTime.startMinutes * 60000 -
      startTime.getUTCSeconds() * 1000 - startTime.getUTCMilliseconds());
    const dayEnd = new Date(dayStart.getTime() + 24 * 3600000);
    const { startMinutes, endMinutes } = localTime;

    const wasCreated = await db.runTransaction(async (tx) => {
      let reservedPackageRef = null;
      let reservedPackageRevision = 0;
      if (requestId) {
        const existing = await tx.get(rezervasyonRef);
        if (existing.exists) {
          if (existing.data().requestFingerprint !== requestFingerprint) {
            const err = new Error('request_conflict');
            err.code = 'request_conflict';
            throw err;
          }
          return false;
        }
      }
      // Aynı gün içindeki rezervasyonları oku ve çakışma kontrolü yap.
      if (staffId) {
        const staffRef = db.collection('kullanicilar').doc(staffId);
        const staff = await tx.get(staffRef);
        const leaves = await tx.get(staffRef.collection('izinler'));
        if (!staffCanWork(staff.data(), orgId, localTime, leaves.docs.map((doc) => doc.data()), DEFAULT_TIME_ZONE)) {
          const err = new Error('staff_unavailable');
          err.code = 'staff_unavailable';
          throw err;
        }
        staffName = [staff.data().adi, staff.data().soyadi].filter(Boolean).join(' ');
      }
      if (paketId) {
        const packageRef = db.collection('kurumlar').doc(orgId).collection('danisanlar')
          .doc(customerId).collection('paketler').doc(paketId);
        const packageDoc = await tx.get(packageRef);
        const customerRef = db.collection('kurumlar').doc(orgId).collection('danisanlar').doc(customerId);
        const pending = await tx.get(reservationsRef.where('customerId', '==', customerId));
        const completed = await tx.get(customerRef.collection('islemler').where('paketId', '==', paketId));
        const reserved = reservedPackageSessions(
          pending.docs.map((doc) => ({ ...doc.data(), id: doc.id })),
          completed.docs.map((doc) => doc.data()), customerId, paketId, serviceId,
        );
        if (!packageAllowsBooking(packageDoc.data(), serviceId, localTime.dayKey, DEFAULT_TIME_ZONE, reserved)) {
          const err = new Error('package_unavailable');
          err.code = 'package_unavailable';
          throw err;
        }
        paketAdi = String(packageDoc.data().paketAdi || '');
        reservedPackageRef = packageRef;
        reservedPackageRevision = Number(packageDoc.data().bookingRevision || 0);
      }
      const overlapQuery = db
        .collection('kurumlar')
        .doc(orgId)
        .collection('rezervasyonlar')
        .where('date', '>=', dayStart)
        .where('date', '<', dayEnd);

      const overlapSnap = await tx.get(overlapQuery);
      const overlapping = overlapSnap.docs.some((doc) => reservationConflicts(doc.data() || {}, {
        staffId, mekanId, startMinutes, endMinutes,
      }));
      if (overlapping) {
        const err = new Error('slot_unavailable');
        err.code = 'slot_unavailable';
        throw err;
      }

      const now = new Date();
      const lockRefs = lockIds.map((lockId) =>
        db.collection(BOOKING_LOCKS_COLLECTION).doc(lockId)
      );
      // Firestore transactions must finish every read before the first write.
      const lockSnaps = [];
      for (const lockRef of lockRefs) {
        lockSnaps.push(await tx.get(lockRef));
      }
      for (const lockSnap of lockSnaps) {
        if (lockSnap.exists) {
          // Süresi dolmuş kilitleri yoksay
          const lockData = lockSnap.data() || {};
          const expiresAt = lockData.expiresAt?.toDate?.() ?? new Date(0);
          if (expiresAt > now) {
            // A lock whose booking is already committed is stale: the overlap
            // check above already evaluated that reservation against this one
            // (e.g. a different room at the same time without staff).
            const lockBookingId = String(lockData.bookingId || '');
            const settled = lockBookingId && !lockBookingId.includes('/') &&
              (await tx.get(reservationsRef.doc(lockBookingId))).exists;
            if (!settled) {
              const err = new Error('slot_locked');
              err.code = 'slot_locked';
              throw err;
            }
          }
        }
      }
      if (reservedPackageRef) {
        // Serialize concurrent bookings against the same remaining package rights.
        tx.update(reservedPackageRef, { bookingRevision: reservedPackageRevision + 1 });
      }
      for (const lockRef of lockRefs) {
        tx.set(lockRef, {
          orgId,
          staffId: staffId || null,
          lockStart: startTime,
          lockEnd: endTime,
          bookingId: rezervasyonRef.id,
          createdAt: new Date(),
          expiresAt: new Date(startTime.getTime() + 2 * 3600000)
        });
      }

      const docData = {
        ...(requestId ? { requestFingerprint } : {}),
        date: startTime,
        startMinutes,
        endMinutes,
        customerId,
        customerName,
        customerShortName: buildShortName(customerName),
        customerPhone,
        operationName: serviceName,
        operationId: serviceId,
        status: 'online',
        source,
        olusturan: 'Online',
        createdByName: 'Online',
        createdAt: new Date(),
      };
      if (notes) docData.aciklama = notes;
      if (staffId) docData.assignedUserId = staffId;
      if (staffName) docData.assignedUserName = staffName;
      if (mekanId) docData.locationId = mekanId;
      if (locationName) docData.locationName = locationName;
      if (paketId) docData.paketId = paketId;
      if (paketAdi) docData.paketAdi = paketAdi;
      if (paketOperationId) docData.paketOperationId = paketOperationId;

      tx.set(rezervasyonRef, docData);
      return true;
    });

    if (!wasCreated) return res.status(200).json({ ok: true, bookingId: rezervasyonRef.id });

    // Confirmation to the customer over WhatsApp (AI add-on + connected number);
    // a booking made in a WhatsApp chat is confirmed in that chat by the AI.
    if (source !== 'whatsapp') {
      notifyReservation(db, orgId, 'reservation', { customerId, date: startTime, operationName: serviceName }, { logger })
        .catch(() => {});
    }

    // Kilitleri temizle — rezervasyon oluşturuldu, artık gerek yok (fire-and-forget).
    lockIds.forEach((lockId) => {
      db.collection(BOOKING_LOCKS_COLLECTION).doc(lockId).delete().catch(() => {});
    });

    // Yöneticilere bildirim gönder (fire-and-forget, hata rezervasyonu etkilemez).
    logger.info(
      {
        orgId,
        bookingId: rezervasyonRef.id,
        customerId,
        staffId: staffId || null,
      },
      '[booking] triggering notifications'
    );
    sendBookingNotificationToManagers({
      db,
      orgId,
      bookingId: rezervasyonRef.id,
      customerId,
      customerName,
      startTime,
      assignedUserId: staffId || '',
      assignedUserName: staffName || '',
    }).catch((e) => logger.warn({ err: e }, '[booking] notification error'));

    return res.status(200).json({ ok: true, bookingId: rezervasyonRef.id });
  } catch (err) {
    logger.error({ err }, '[booking] create error');
    if (['staff_unavailable', 'package_unavailable'].includes(err.code)) {
      return res.status(422).json({ ok: false, error: err.code });
    }
    if (err.code === 'request_conflict') {
      return res.status(409).json({ ok: false, error: 'request_conflict' });
    }
    if (err.code === 'slot_unavailable' || err.code === 'slot_locked') {
      return res.status(409).json({ ok: false, error: 'slot_not_available' });
    }
    return res.status(500).json({
      ok: false,
      error: 'booking_create_failed',
      detail: String(err?.message || 'unknown_error')
    });
  }
});

app.post('/admin/packages/use', async (req, res) => {
  const orgId = String(req.body?.orgId || '').trim();
  const customerId = String(req.body?.customerId || '').trim();
  const requestId = String(req.body?.requestId || '').trim();
  const payload = asMap(req.body?.payload);
  const packageId = String(payload.paketId || '').trim();
  const operationId = String(payload.operationId || '').trim();
  const locationId = String(payload.locationId || '').trim();
  if ([orgId, customerId, packageId, operationId, locationId].some((id) => !id || id.includes('/')) ||
      !/^[a-zA-Z0-9_-]{16,100}$/.test(requestId)) {
    return res.status(400).json({ ok: false, error: 'invalid_request' });
  }
  try {
    const actor = await authorizedStaff(req, orgId);
    if (!actor) return res.status(403).json({ ok: false, error: 'forbidden' });
    const actorData = actor.data();
    const manager = String(actorData.rol || '').normalize('NFD').replace(/\p{M}/gu, '').replaceAll('ı', 'i').toUpperCase() === 'YONETICI';
    if (!manager && !hasExplicitPermission(actorData, 'can_create_reservation')) {
      return res.status(403).json({ ok: false, error: 'forbidden' });
    }
    const db = getFirestore();
    const orgRef = db.collection('kurumlar').doc(orgId);
    const customerRef = orgRef.collection('danisanlar').doc(customerId);
    const packageRef = customerRef.collection('paketler').doc(packageId);
    const operationRef = customerRef.collection('islemler').doc(`direct_${sessionTokenHash(`${actor.id}:${requestId}`)}`);
    const assignedId = String(payload.assignedUserId || actor.id);
    if (assignedId.includes('/')) return res.status(400).json({ ok: false, error: 'invalid_request' });
    const fingerprint = sessionTokenHash(JSON.stringify([packageId, operationId, locationId, assignedId, String(payload.note || '')]));
    await db.runTransaction(async (tx) => {
      const previous = await tx.get(operationRef);
      if (previous.exists) {
        if (previous.data().requestFingerprint !== fingerprint) {
          const error = new Error('request_conflict'); error.code = 'request_conflict'; throw error;
        }
        return;
      }
      const customer = await tx.get(customerRef);
      const pkg = await tx.get(packageRef);
      const location = await tx.get(orgRef.collection('mekanlar').doc(locationId));
      const assigned = await tx.get(db.collection('kullanicilar').doc(assignedId));
      if (!customer.exists || !location.exists || !assigned.exists || assigned.data().kurumkodu !== orgId ||
          ['pasif', 'ayrildi'].includes(String(assigned.data().durum || '').toLowerCase())) {
        const error = new Error('invalid_assignment'); error.code = 'invalid_assignment'; throw error;
      }
      const reservations = await tx.get(orgRef.collection('rezervasyonlar').where('customerId', '==', customerId));
      const completed = await tx.get(customerRef.collection('islemler').where('paketId', '==', packageId));
      const reserved = reservedPackageSessions(reservations.docs.map((doc) => ({ ...doc.data(), id: doc.id })),
        completed.docs.map((doc) => doc.data()), customerId, packageId, operationId);
      const now = new Date();
      const update = consumeUnreservedPackageSession(pkg.data(), operationId,
        localBookingTime(now, now, DEFAULT_TIME_ZONE).dayKey, DEFAULT_TIME_ZONE, reserved);
      const definition = pkg.data().islemler.find((item) => item.operationId === operationId);
      tx.update(packageRef, { ...update, updatedAt: now, ...(update.durum === 'gecmis' ? { tamamlanmaZamani: now } : {}) });
      tx.update(customerRef, { sonislemtarihi: now });
      tx.set(operationRef, {
        kurumId: orgId, requestFingerprint: fingerprint, entryType: 'direct', operationPrice: 0,
        operationId, operationName: definition.operationName || '',
        operationCategoryId: definition.categoryId || '', operationCategoryName: definition.categoryName || '',
        locationName: location.data().adi || '', locationId,
        assignedUserId: assignedId, assignedUserName: [assigned.data().adi, assigned.data().soyadi].filter(Boolean).join(' '),
        // The selected staff member did the session (performance reports count it);
        // the signed-in user only recorded it.
        performedById: assignedId, performedByName: [assigned.data().adi, assigned.data().soyadi].filter(Boolean).join(' '),
        recordedById: actor.id, recordedByName: [actorData.adi, actorData.soyadi].filter(Boolean).join(' '),
        note: String(payload.note || '').slice(0, 2000), paketId: packageId,
        paketAdi: pkg.data().paketAdi || '', paketKodu: pkg.data().paketKodu || '', completedAt: now,
      });
    });
    return res.json({ ok: true, operationId: operationRef.id });
  } catch (err) {
    logger.error({ err }, '[admin] package usage failed');
    const known = ['package_unavailable', 'request_conflict', 'invalid_assignment'].includes(err.code);
    return res.status(known ? 409 : 500).json({ ok: false, error: known ? err.code : 'package_use_failed' });
  }
});

app.post('/admin/reservations/materials', async (req, res) => {
  const orgId = String(req.body?.orgId || '').trim();
  const customerId = String(req.body?.customerId || '').trim();
  const reservationId = String(req.body?.reservationId || '').trim();
  const input = asMap(req.body?.payload);
  const operationId = String(input.operationId || '');
  const packageId = String(input.paketId || '');
  const materials = input.malzemeler;
  if ([orgId, customerId, reservationId].some((id) => !id || id.includes('/')) ||
      !Number.isInteger(input.opIndex) || input.opIndex < 0 ||
      !Array.isArray(materials) || materials.length > 100 || materials.some((item) =>
        !item || typeof item.urunId !== 'string' || !item.urunId || item.urunId.includes('/') ||
        typeof item.miktar !== 'number' || !Number.isFinite(item.miktar) || item.miktar <= 0)) {
    return res.status(400).json({ ok: false, error: 'invalid_request' });
  }
  try {
    const actor = await authorizedStaff(req, orgId);
    if (!actor) return res.status(403).json({ ok: false, error: 'forbidden' });
    const actorData = actor.data();
    const manager = String(actorData.rol || '').normalize('NFD').replace(/\p{M}/gu, '').replaceAll('ı', 'i').toUpperCase() === 'YONETICI';
    const orgRef = getFirestore().collection('kurumlar').doc(orgId);
    const ref = orgRef.collection('rezervasyonlar').doc(reservationId);
    await getFirestore().runTransaction(async (tx) => {
      const current = await tx.get(ref);
      if (!current.exists || current.data().customerId !== customerId) {
        const error = new Error('reservation_conflict'); error.code = 'reservation_conflict'; throw error;
      }
      const raw = current.data();
      const operations = Array.isArray(raw.operations) && raw.operations.length ? raw.operations : [{
        operationId: raw.operationId || '', operationName: raw.operationName || '',
        paketId: raw.paketId || '', assignedUserId: raw.assignedUserId || '',
        assignedUserName: raw.assignedUserName || '', operationPrice: raw.operationPrice ?? null,
        paketAdi: raw.paketAdi || '', paketKodu: raw.paketKodu || '',
        operationCategoryId: raw.operationCategoryId || '', operationCategoryName: raw.operationCategoryName || '',
        note: raw.aciklama || raw.note || '', malzemeKullan: raw.malzemeKullan === true,
      }];
      // Check identity before permission checks so an outdated row cannot edit another service.
      patchOperationMaterials(operations, input.opIndex, operationId, packageId, []);
      if (!manager && operations[input.opIndex].assignedUserId !== actor.id) {
        const error = new Error('forbidden'); error.code = 'forbidden'; throw error;
      }
      const completed = await tx.get(orgRef.collection('danisanlar').doc(customerId)
        .collection('islemler').where('reservationId', '==', reservationId));
      if (completed.docs.some((doc) => doc.data().operationId === operationId && String(doc.data().paketId || '') === packageId)) {
        const error = new Error('operation_completed'); error.code = 'operation_completed'; throw error;
      }
      const normalized = [];
      for (const item of materials) {
        const product = await tx.get(orgRef.collection('tuketimUrunler').doc(item.urunId));
        if (!product.exists) { const error = new Error('invalid_material'); error.code = 'invalid_material'; throw error; }
        const data = product.data();
        normalized.push({ urunId: item.urunId, miktar: item.miktar,
          urunAdi: data.ad || '', cikisUnit: data.cikisUnit || '', icerikMiktari: data.icerikMiktari ?? 1 });
      }
      tx.update(ref, { operations: patchOperationMaterials(operations, input.opIndex, operationId, packageId, normalized),
        updatedAt: new Date(), updatedById: actor.id });
    });
    return res.json({ ok: true });
  } catch (err) {
    logger.error({ err }, '[admin] material edit failed');
    const known = ['reservation_conflict', 'forbidden', 'operation_completed', 'invalid_material'].includes(err.code);
    return res.status(err.code === 'forbidden' ? 403 : known ? 409 : 500).json({ ok: false, error: known ? err.code : 'material_save_failed' });
  }
});

app.post('/admin/reservations/save', async (req, res) => {
  const orgId = String(req.body?.orgId || '').trim();
  const customerId = String(req.body?.customerId || '').trim();
  const reservationId = String(req.body?.reservationId || '').trim();
  const mode = req.body?.mode;
  const raw = asMap(req.body?.payload);
  const operations = raw.operations;
  const date = parseIsoDate(raw.date);
  if ([orgId, customerId, reservationId].some((id) => !id || id.includes('/')) ||
      !['create', 'update'].includes(mode) || !date ||
      !Number.isInteger(raw.startMinutes) || !Number.isInteger(raw.endMinutes) ||
      raw.startMinutes < 0 || raw.endMinutes > 1440 || raw.endMinutes <= raw.startMinutes ||
      !Array.isArray(operations) || !operations.length || operations.length > 50 ||
      operations.some((op) => !op || typeof op !== 'object' ||
        [op.operationId, op.paketId].some((id) => id != null && (typeof id !== 'string' || id.includes('/'))))) {
    return res.status(400).json({ ok: false, error: 'invalid_request' });
  }
  try {
    const staff = await authorizedStaff(req, orgId);
    if (!staff) return res.status(403).json({ ok: false, error: 'forbidden' });
    const staffData = staff.data();
    const manager = String(staffData.rol || '').normalize('NFD').replace(/\p{M}/gu, '').replaceAll('ı', 'i').toUpperCase() === 'YONETICI';
    const permission = mode === 'create' ? 'can_create_reservation' : 'can_update_reservation';
    if (!manager && !hasExplicitPermission(staffData, permission)) {
      return res.status(403).json({ ok: false, error: 'forbidden' });
    }
    const db = getFirestore();
    const orgRef = db.collection('kurumlar').doc(orgId);
    const customerRef = orgRef.collection('danisanlar').doc(customerId);
    const reservationRef = orgRef.collection('rezervasyonlar').doc(reservationId);
    const dayKey = localBookingTime(date, date, DEFAULT_TIME_ZONE).dayKey;
    await db.runTransaction(async (tx) => {
      const existing = await tx.get(reservationRef);
      const customer = await tx.get(customerRef);
      if (!customer.exists || (mode === 'create' && customer.data().arsivlendi === true) || (mode === 'update' && (!existing.exists || existing.data().customerId !== customerId)) ||
          (mode === 'create' && existing.exists)) {
        const error = new Error('reservation_conflict'); error.code = 'reservation_conflict'; throw error;
      }
      const pending = await tx.get(orgRef.collection('rezervasyonlar').where('customerId', '==', customerId));
      const completed = await tx.get(customerRef.collection('islemler'));
      const completedData = completed.docs.map((doc) => doc.data());
      const pendingData = pending.docs.filter((doc) => doc.id !== reservationId)
        .map((doc) => ({ ...doc.data(), id: doc.id }));
      const packageGroups = requestedPackageGroups(operations, completedData, reservationId);
      const packageWrites = new Map();
      for (const group of packageGroups.values()) {
        if (!group.count) continue;
        const ref = customerRef.collection('paketler').doc(group.packageId);
        const snapshot = await tx.get(ref);
        const reserved = reservedPackageSessions(pendingData, completedData, customerId, group.packageId, group.operationId);
        if (!packageAllowsBooking(snapshot.data(), group.operationId, dayKey, DEFAULT_TIME_ZONE, reserved + group.count - 1)) {
          const error = new Error('package_unavailable'); error.code = 'package_unavailable'; throw error;
        }
        packageWrites.set(group.packageId, { ref, revision: Number(snapshot.data().bookingRevision || 0) });
      }
      const fields = ['locationId', 'locationName', 'startMinutes', 'endMinutes',
        'operationId', 'operationName', 'operationCategoryId', 'operationCategoryName',
        'operationPrice', 'assignedUserId', 'assignedUserName', 'assignedUserColor', 'operations'];
      const payload = Object.fromEntries(fields.filter((field) => raw[field] !== undefined).map((field) => [field, raw[field]]));
      payload.date = date;
      const name = [customer.data().adi, customer.data().soyadi].filter(Boolean).join(' ');
      Object.assign(payload, { customerId, customerName: name, customerShortName: buildShortName(name) });
      const actor = [staffData.adi, staffData.soyadi].filter(Boolean).join(' ');
      if (mode === 'create') Object.assign(payload, { createdAt: new Date(), createdById: staff.id, createdByName: actor });
      else Object.assign(payload, { updatedAt: new Date(), updatedById: staff.id, updatedByName: actor });
      for (const write of packageWrites.values()) tx.update(write.ref, { bookingRevision: write.revision + 1 });
      tx.set(reservationRef, payload, { merge: mode === 'update' });
    });
    // "Randevu bilgisini WhatsApp ile gönder": sent automatically where WhatsApp is
    // connected; otherwise the app opens WhatsApp with the prepared text.
    let notified = false;
    if (mode === 'create' && req.body?.notify === true) {
      notified = (await notifyReservation(db, orgId, 'reservation',
        { customerId, date, operationName: raw.operationName, operations }, { logger })).sent;
    }
    return res.json({ ok: true, reservationId, notified });
  } catch (err) {
    logger.error({ err }, '[admin] reservation save failed');
    if (['package_unavailable', 'reservation_conflict'].includes(err.code)) {
      return res.status(409).json({ ok: false, error: err.code });
    }
    return res.status(500).json({ ok: false, error: 'reservation_save_failed' });
  }
});

// Flutter fallback path'inden çağrılır: rezervasyon doğrudan Firestore'a yazılmış,
// sadece bildirim göndermesi isteniyor.
app.post('/notify-managers', async (req, res) => {
  const body = req.body || {};
  const orgId = String(body.orgId || '').trim();
  try {
    if (!await authorizedStaff(req, orgId)) {
      return res.status(403).json({ ok: false, error: 'forbidden' });
    }
  } catch (_) {
    return res.status(403).json({ ok: false, error: 'forbidden' });
  }
  const customerName = String(body.customerName || '').trim();
  const customerId = String(body.customerId || '').trim();
  const bookingId = String(body.bookingId || '').trim();
  const assignedUserId = String(body.assignedUserId || '').trim();
  const assignedUserName = String(body.assignedUserName || '').trim();
  const startTimeRaw = body.startTime;

  if (!orgId || !customerName) {
    return res.status(400).json({ ok: false, error: 'invalid_request' });
  }

  const startTime = startTimeRaw ? new Date(startTimeRaw) : new Date();

  try {
    const db = getFirestore();
    await sendBookingNotificationToManagers({
      db,
      orgId,
      bookingId,
      customerId,
      customerName,
      startTime,
      assignedUserId,
      assignedUserName,
    });
    return res.status(200).json({ ok: true });
  } catch (err) {
    logger.error({ err }, '[notify-managers] error');
    return res.status(500).json({ ok: false, error: 'notification_failed' });
  }
});

// Flutter admin uygulaması tarafından çağrılır: Firestore bildirimi yazıldıktan sonra
// FCM push bildirimi gönder.
app.post('/send-fcm', async (req, res) => {
  const body = req.body || {};
  const userId = String(body.userId || '').trim();
  try {
    const target = userId ? await getFirestore().collection('kullanicilar').doc(userId).get() : null;
    const orgId = target?.exists ? String(target.data()?.kurumkodu || '') : '';
    if (!await authorizedStaff(req, orgId)) {
      return res.status(403).json({ ok: false, error: 'forbidden' });
    }
  } catch (_) {
    return res.status(403).json({ ok: false, error: 'forbidden' });
  }
  const title = String(body.title || '').trim();
  const fcmBody = String(body.body || '').trim();
  if (!userId) return res.status(400).json({ ok: false, error: 'userId_required' });
  const result = await sendFcmToUser({ userId, title, body: fcmBody });
  if (result?.ok) {
    return res.status(200).json({ ok: true, result });
  }
  // Tanı için 200 dönmeye devam ediyoruz; client logları reason bilgisini alır.
  return res.status(200).json({ ok: false, result });
});

async function sendBookingNotificationToManagers({
  db,
  orgId,
  bookingId,
  customerId,
  customerName,
  startTime,
  assignedUserId = '',
  assignedUserName = '',
}) {
  const pad = (n) => String(n).padStart(2, '0');
  const dateStr = `${pad(startTime.getDate())}.${pad(startTime.getMonth() + 1)}.${startTime.getFullYear()} ${pad(startTime.getHours())}:${pad(startTime.getMinutes())}`;

  const usersSnap = await db
    .collection('kullanicilar')
    .where('kurumkodu', '==', orgId)
    .get();

  const veri = {
    rezervasyonId: bookingId,
    kurumkodu: orgId,
    ...(customerId ? { danisanId: customerId } : {}),
  };
  const baslik = 'Yeni Online Randevu';
  const mesaj = `${customerName} — ${dateStr}`;
  const assignedLabel = String(assignedUserName || assignedUserId || '').trim();
  const writes = [];
  const notifiedUserIds = new Set();

  for (const doc of usersSnap.docs) {
    const data = doc.data() || {};
    const rol = String(data.rol || '').trim().toUpperCase();
    if (rol !== 'YÖNETİCİ') continue;
    if (!hasExplicitPermission(data, PERMISSION_RECEIVE_ALL_RESERVATION_NOTIFICATIONS)) {
      continue;
    }

    // Bildirim çanı user.data['uid'] = doc.id olarak override edildiğinden doc.id kullan.
    writes.push(
      db.collection('kullanicilar').doc(doc.id).collection('bildirimler').add({
        baslik,
        mesaj,
        tip: 'rezervasyon',
        okundu: false,
        tarih: new Date(),
        veri,
      })
    );

    // FCM push bildirimi gönder (token yoksa sessizce atlanır).
    writes.push(sendFcmToUser({ userId: doc.id, title: baslik, body: mesaj }));
    notifiedUserIds.add(doc.id);
  }

  const trimmedAssignedUserId = String(assignedUserId || '').trim();
  if (trimmedAssignedUserId && !notifiedUserIds.has(trimmedAssignedUserId)) {
    const assignmentTitle = 'Yeni İşlem Ataması';
    const assignmentBody = `${customerName} için ${dateStr} tarihli online randevu ${
      assignedLabel || trimmedAssignedUserId
    } kişisine atandı.`;
    writes.push(
      db.collection('kullanicilar').doc(trimmedAssignedUserId).collection('bildirimler').add({
        baslik: assignmentTitle,
        mesaj: assignmentBody,
        tip: 'atama',
        okundu: false,
        tarih: new Date(),
        veri,
      })
    );
    writes.push(
      sendFcmToUser({
        userId: trimmedAssignedUserId,
        title: assignmentTitle,
        body: assignmentBody,
      })
    );
    logger.info(
      { orgId, bookingId, assignedUserId: trimmedAssignedUserId },
      '[booking] assignment notification queued'
    );
  }

  await Promise.all(writes);
}

installSecureRoutes(app, { db: getFirestore, auth: () => {
  if (getApps().length === 0) initializeApp();
  return getAuth();
}, resolveOrgData, authorizedStaff, verifiedBookingSession, sessionTokenHash, bookingLoginMethod });

installChannelAdminRoutes(app, { db: getFirestore, logger, auth: () => {
  if (getApps().length === 0) initializeApp();
  return getAuth();
} });

installBookingLoginRoutes(app, {
  db: getFirestore, logger, normalizePhone, reserveOtpSend, saveOtpChallenge,
  orgAccess: async (orgId) => {
    const org = await resolveOrgData(getFirestore(), orgId);
    return org ? { ...org.membership, onlineBooking: org.bookingEnabled } : null;
  },
});

installOnboardingRoutes(app, { db: getFirestore, auth: () => {
  if (getApps().length === 0) initializeApp();
  return getAuth();
} });

// Setup wizard service catalog; platform admins edit it without an app release.
installServiceCatalogRoutes(app, { db: getFirestore, auth: () => {
  if (getApps().length === 0) initializeApp();
  return getAuth();
} });

// Read-only tools for the Mebs AI support assistant; the user's own token and permissions apply.
installAiToolRoutes(app, { db: getFirestore, auth: () => {
  if (getApps().length === 0) initializeApp();
  return getAuth();
} });

// Incoming WhatsApp messages: AI replies and the staff inbox. The AI books through
// this service's own booking endpoints, so the online booking rules apply as is.
async function callOwnRoute(path, body, token) {
  const response = await fetch(`http://127.0.0.1:${PORT}${path}`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) },
    body: JSON.stringify(body), signal: AbortSignal.timeout(30000),
  });
  let data = {};
  try { data = await response.json(); } catch (_) {}
  return { status: response.status, ...data };
}

async function notifyWhatsAppStaff({ orgId, waId, title, body }) {
  const db = getFirestore();
  const users = await db.collection('kullanicilar').where('kurumkodu', '==', orgId).get();
  const writes = [];
  for (const doc of users.docs) {
    const data = doc.data() || {};
    const status = String(data.durum || 'aktif').trim().toLowerCase();
    if (status === 'pasif' || status === 'ayrildi') continue;
    const permitted = normalizeRole(data.rol) === 'YONETICI' ||
      (Array.isArray(data.yetkiler) && data.yetkiler.includes(WHATSAPP_PERMISSION));
    if (!permitted) continue;
    writes.push(db.collection('kullanicilar').doc(doc.id).collection('bildirimler').add({
      baslik: title, mesaj: body, tip: 'whatsapp', okundu: false, tarih: new Date(),
      veri: { kurumkodu: orgId, waId },
    }));
    writes.push(sendFcmToUser({ userId: doc.id, title, body }));
  }
  await Promise.all(writes);
}

installWhatsAppInbox(app, { db: getFirestore, logger, authorizedStaff, callRoute: callOwnRoute,
  notifyStaff: notifyWhatsAppStaff });

// Organizations connect their own WhatsApp number (Meta Embedded Signup).
installWhatsAppConnectRoutes(app, { db: getFirestore, logger, auth: () => {
  if (getApps().length === 0) initializeApp();
  return getAuth();
}, adminWebUrl: String(process.env.ADMIN_WEB_URL || 'https://kurumtakip-admin.web.app').trim().replace(/\/+$/, '') });

const iyzicoConfig = iyzicoConfigFromEnv();
const stripeConfig = stripeConfigFromEnv();
installBillingRoutes(app, {
  db: getFirestore,
  auth: () => {
    if (getApps().length === 0) initializeApp();
    return getAuth();
  },
  iyzico: iyzicoConfig ? createIyzicoClient(iyzicoConfig) : null,
  stripe: stripeConfig ? createStripeClient(stripeConfig) : null,
  stripeWebhookSecret: stripeConfig?.webhookSecret || '',
  apiBaseUrl: String(process.env.PUBLIC_API_BASE_URL || '').trim().replace(/\/+$/, ''),
  adminWebUrl: String(process.env.ADMIN_WEB_URL || 'https://kurumtakip-admin.web.app').trim().replace(/\/+$/, ''),
}, logger);

const server = app.listen(PORT, '0.0.0.0', () => {
  logger.info({ port: PORT }, 'SMS gateway service running');
});

process.on('SIGTERM', () => {
  logger.info('SIGTERM signal received.');
  server.close(() => {
    logger.info('Http server closed.');
  });
});

process.on('uncaughtException', (err) => {
  logger.error({ err }, 'Uncaught Exception');
});

process.on('unhandledRejection', (reason, promise) => {
  logger.error({ reason, promise }, 'Unhandled Rejection');
});
