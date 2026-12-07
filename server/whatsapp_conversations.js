import { FieldValue } from '@google-cloud/firestore';

/**
 * WhatsApp conversations of an organization, as staff see them in the app
 * (WhatsApp Mesajları) and as the AI reads them for context.
 *
 *   kurumlar/{org}/whatsappKonusmalar/{waId}
 *     waId ('905321234567'), name (WhatsApp profile name), customerId?, customerName?
 *     lastMessageAt, lastMessageText, lastDirection ('in' | 'out'), lastInboundAt
 *     unread, aiPausedUntil?, handoff? { at, reason }
 *   .../mesajlar/{waMessageId}
 *     direction ('in' | 'out'), from ('customer' | 'ai' | 'staff' | 'system'),
 *     text, type, at, status?, staffId?, staffName?
 *
 * Only the backend writes here (Firestore rules: read for managers and staff
 * with can_manage_whatsapp_messages). A conversation appears in the list once
 * the customer has written: template messages to someone who never replied
 * are kept as context but do not set lastMessageAt.
 */

export const CONVERSATIONS = 'whatsappKonusmalar';
export const MESSAGES = 'mesajlar';
/** Free-form replies are allowed for 24 hours after the customer's last message. */
export const SERVICE_WINDOW_MS = 24 * 3600 * 1000;
export const PREVIEW_LENGTH = 120;

const preview = (text) => String(text || '').replace(/\s+/g, ' ').trim().slice(0, PREVIEW_LENGTH);
export const toDate = (value) => (value?.toDate instanceof Function ? value.toDate()
  : value instanceof Date ? value : value ? new Date(value) : null);

export function conversationRef(db, orgId, waId) {
  return db.collection('kurumlar').doc(orgId).collection(CONVERSATIONS).doc(waId);
}

/** The template's text with its variables filled in, as the customer received it. */
export function renderTemplate(template, params) {
  return String(template?.body || '').replace(/\{\{(\d+)\}\}/g, (_, n) => String(params?.[Number(n) - 1] ?? ''));
}

/**
 * Stores a customer message. Returns false when the message was already stored
 * (Meta retries webhooks), so each message is handled once.
 */
export async function recordInbound(db, orgId, { waId, messageId, name, text, type, at, customer }) {
  const ref = conversationRef(db, orgId, waId);
  try {
    await ref.collection(MESSAGES).doc(messageId).create({ direction: 'in', from: 'customer', text, type, at });
  } catch (err) {
    if (err.code === 6 || /already exists/i.test(String(err.message))) return false;
    throw err;
  }
  await ref.set({
    waId, ...(name ? { name } : {}),
    ...(customer ? { customerId: customer.id, customerName: customer.name } : {}),
    lastMessageAt: at, lastMessageText: preview(text), lastDirection: 'in', lastInboundAt: at,
    lastInboundId: messageId, unread: FieldValue.increment(1),
  }, { merge: true });
  return true;
}

/** Stores a message we sent (AI, staff or an automatic template). */
export async function recordOutbound(db, orgId, waId, { messageId, from, text, at = new Date(), staffId, staffName }) {
  const ref = conversationRef(db, orgId, waId);
  const id = messageId || ref.collection(MESSAGES).doc().id;
  await ref.collection(MESSAGES).doc(id).set({
    direction: 'out', from, text, type: 'text', at, status: 'sent',
    ...(staffId ? { staffId, staffName: staffName || '' } : {}),
  });
  const conversation = await ref.get();
  // Template-only threads stay out of the list until the customer writes.
  if (from === 'system' && !conversation.data()?.lastInboundAt) {
    await ref.set({ waId }, { merge: true });
    return id;
  }
  await ref.set({ waId, lastMessageAt: at, lastMessageText: preview(text), lastDirection: 'out' }, { merge: true });
  return id;
}

/** Records an automatic template message; never throws (sending already succeeded). */
export async function recordTemplate(db, orgId, waId, sent, logger) {
  if (!sent || !waId) return;
  try {
    await recordOutbound(db, orgId, waId, { messageId: sent.messageId, from: 'system',
      text: renderTemplate(sent.template, sent.params) });
  } catch (err) {
    logger?.warn?.({ err, orgId }, '[whatsapp] template not recorded');
  }
}

/** Delivery receipts from Meta: sent → delivered → read, or failed. */
const STATUS_ORDER = ['sent', 'delivered', 'read'];
export async function recordStatus(db, orgId, { waId, messageId, status, error }) {
  const ref = conversationRef(db, orgId, waId).collection(MESSAGES).doc(messageId);
  await db.runTransaction(async (tx) => {
    const current = await tx.get(ref);
    if (!current.exists) return;
    const previous = String(current.data().status || '');
    if (status !== 'failed' && STATUS_ORDER.indexOf(status) <= STATUS_ORDER.indexOf(previous)) return;
    tx.update(ref, { status, ...(error ? { error: String(error).slice(0, 300) } : {}) });
  });
}

/** Last messages, oldest first. */
export async function recentMessages(db, orgId, waId, limit = 20) {
  const snap = await conversationRef(db, orgId, waId).collection(MESSAGES)
    .orderBy('at', 'desc').limit(limit).get();
  return snap.docs.map((doc) => ({ id: doc.id, ...doc.data() })).reverse();
}

export function windowOpen(conversation, now = new Date()) {
  const last = toDate(conversation?.lastInboundAt);
  return Boolean(last && now.getTime() - last.getTime() < SERVICE_WINDOW_MS);
}

export function aiPaused(conversation, now = new Date()) {
  const until = toDate(conversation?.aiPausedUntil);
  return Boolean(until && until.getTime() > now.getTime());
}
