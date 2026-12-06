import { parseLegacyEnd, toDate } from './billing_catalog.js';

/** After the plan ends, manual features keep working this long; then the app locks. */
export const GRACE_DAYS = 7;
const DAY_MS = 24 * 60 * 60 * 1000;

/**
 * Plan defaults. Mini is a single-user plan without personnel management;
 * platform admins can override both per organization (`kurumlar.limitler`).
 * Organizations without a `paket` field keep full access (legacy / trial).
 */
export const PLAN_FEATURES = Object.freeze({
  mini: { maxUsers: 1, staffManagement: false },
  standart: { maxUsers: null, staffManagement: true },
  kurumsal: { maxUsers: null, staffManagement: true },
});

/**
 * Membership state of an organization, computed from its `kurumlar` document
 * (`bitisTarihi`, `paket`, `aiBitisTarihi`, `limitler`) and, when available,
 * its billing account (`kurumHesaplari`, for AI add-ons bought online).
 *
 * - active: plan running; everything open.
 * - expired: plan ended less than GRACE_DAYS ago; online booking, support and
 *   AI are closed, manual features still work.
 * - locked: grace period over; the app is unusable until renewal.
 * An organization without a readable end date is never restricted.
 */
export function membership(org, account, now = new Date()) {
  const data = org || {};
  const planEnd = parseLegacyEnd(data.bitisTarihi);
  const graceEnd = planEnd ? new Date(planEnd.getTime() + GRACE_DAYS * DAY_MS) : null;
  const planActive = !planEnd || planEnd > now;
  const locked = !!graceEnd && graceEnd <= now;
  const aiEnds = [toDate(account?.aiAddon?.endsAt), parseLegacyEnd(data.aiBitisTarihi)].filter(Boolean);
  const aiEnd = aiEnds.sort((a, b) => b - a)[0] || null;
  const aiActive = planActive && !!aiEnd && aiEnd > now;
  const plan = PLAN_FEATURES[data.paket] ? data.paket : null;
  const defaults = PLAN_FEATURES[plan] || PLAN_FEATURES.standart;
  const limits = data.limitler && typeof data.limitler === 'object' ? data.limitler : {};
  const maxUsers = Number.isInteger(limits.maxKullanici) && limits.maxKullanici > 0
    ? limits.maxKullanici : defaults.maxUsers;
  const staffManagement = typeof limits.personelYonetimi === 'boolean'
    ? limits.personelYonetimi : defaults.staffManagement;
  return {
    plan, planActive, expired: !planActive && !locked, locked,
    planEndsAt: planEnd?.toISOString() || null, graceEndsAt: graceEnd?.toISOString() || null,
    aiActive, aiEndsAt: aiEnd?.toISOString() || null,
    onlineBooking: planActive, support: planActive, maxUsers, staffManagement,
  };
}
