import crypto from 'node:crypto';

export function newSessionToken() {
  return crypto.randomBytes(32).toString('hex');
}

export function sessionTokenHash(token) {
  return crypto.createHash('sha256').update(token).digest('hex');
}

export function sessionMatches(session, orgId, now = Date.now()) {
  return Boolean(session && session.scope === `booking:${orgId}` &&
    session.expiresAt?.toDate?.().getTime() > now && session.phone);
}

export function sessionOwnsCustomer(session, orgId, customerPhone, now = Date.now()) {
  let phone = String(customerPhone || '').replace(/\D/g, '');
  if (phone.startsWith('90') && phone.length === 12) phone = phone.slice(2);
  if (phone.startsWith('0') && phone.length === 11) phone = phone.slice(1);
  return sessionMatches(session, orgId, now) && phone === session.phone;
}
