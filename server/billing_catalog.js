// Single source of truth for purchasable items. Prices follow the approved sales
// content (mebs_ai_platform sales-prompt): the discount is for yearly purchase.
// Monthly: Mini 349, Standart 699, Mebs AI 499 TL. Yearly (per month): Mini 199,
// Standart 499, Mebs AI 399 TL. Kurumsal is quoted, not sold here.
export const CATALOG = Object.freeze({
  mini_monthly: { code: 'mini_monthly', kind: 'plan', plan: 'mini', name: 'Mini paket (1 ay)', price: 349, months: 1 },
  mini_yearly: { code: 'mini_yearly', kind: 'plan', plan: 'mini', name: 'Mini paket (1 yıl)', price: 2388, months: 12 },
  standart_monthly: { code: 'standart_monthly', kind: 'plan', plan: 'standart', name: 'Standart paket (1 ay)', price: 699, months: 1 },
  standart_yearly: { code: 'standart_yearly', kind: 'plan', plan: 'standart', name: 'Standart paket (1 yıl)', price: 5988, months: 12 },
  ai_monthly: { code: 'ai_monthly', kind: 'ai', name: 'Mebs AI eklentisi (1 ay)', price: 499, months: 1 },
  ai_yearly: { code: 'ai_yearly', kind: 'ai', name: 'Mebs AI eklentisi (1 yıl)', price: 4788, months: 12 },
});
export const PLAN_NAMES = Object.freeze({ mini: 'Mini', standart: 'Standart', kurumsal: 'Kurumsal' });
export const AI_MONTHLY_WHATSAPP_REPLIES = 1000;
export const TIME_ZONE = 'Europe/Istanbul';

export function publicCatalog() {
  return Object.values(CATALOG).map(({ code, kind, plan, name, price, months }) =>
    ({ code, kind, plan: plan || null, name, price, currency: 'TRY', months }));
}

export const toDate = (value) => {
  if (!value) return null;
  const date = value?.toDate instanceof Function ? value.toDate() : new Date(value);
  return Number.isNaN(date.getTime()) ? null : date;
};

/** Parses the legacy `kurumlar.bitisTarihi` (DD.MM.YYYY) as the end of that Istanbul day. */
export function parseLegacyEnd(text) {
  const m = /^(\d{1,2})\.(\d{1,2})\.(\d{4})$/.exec(String(text || '').trim());
  if (!m) return null;
  const date = new Date(Date.UTC(Number(m[3]), Number(m[2]) - 1, Number(m[1]), 20, 59, 59));
  return date.getUTCDate() === Number(m[1]) ? date : null;
}

export const formatLegacyDate = (date) =>
  new Intl.DateTimeFormat('tr-TR', { timeZone: TIME_ZONE, day: '2-digit', month: '2-digit', year: 'numeric' }).format(date);

export function addMonths(date, months) {
  const result = new Date(date.getTime());
  const day = result.getUTCDate();
  result.setUTCDate(1);
  result.setUTCMonth(result.getUTCMonth() + months);
  const last = new Date(Date.UTC(result.getUTCFullYear(), result.getUTCMonth() + 1, 0)).getUTCDate();
  result.setUTCDate(Math.min(day, last));
  return result;
}

export function usagePeriod(now) {
  const parts = new Intl.DateTimeFormat('en-CA', { timeZone: TIME_ZONE, year: 'numeric', month: '2-digit' })
    .formatToParts(now);
  return `${parts.find((p) => p.type === 'year').value}-${parts.find((p) => p.type === 'month').value}`;
}

const CHANNEL_STATES = ['none', 'requested', 'connected'];

/** Messaging channel connection state; only the backend or support staff write it. */
export function describeChannels(stored) {
  const pick = (value) => (CHANNEL_STATES.includes(value?.status) ? value.status : 'none');
  return {
    whatsapp: { status: pick(stored?.whatsapp), phone: String(stored?.whatsapp?.phone || '') },
    instagram: { status: pick(stored?.instagram), username: String(stored?.instagram?.username || '') },
  };
}

const latest = (...dates) => dates.filter(Boolean).sort((a, b) => b - a)[0] || null;

/** Normalizes the stored account (may be missing) into the shape the client shows. */
export function describeAccount(stored, org, now) {
  const data = stored || {};
  const planEnd = toDate(data.plan?.endsAt), legacyEnd = parseLegacyEnd(org?.bitisTarihi);
  const plan = data.plan?.code
    ? { code: data.plan.code, name: PLAN_NAMES[data.plan.code] || data.plan.code, endsAt: planEnd?.toISOString() || null,
      active: !!planEnd && planEnd > now, source: 'subscription' }
    : { code: null, name: 'Mevcut kullanım', endsAt: legacyEnd?.toISOString() || null,
      active: !!legacyEnd && legacyEnd > now, source: 'legacy' };
  const aiEnd = latest(toDate(data.aiAddon?.endsAt), parseLegacyEnd(org?.aiBitisTarihi));
  const aiActive = !!aiEnd && aiEnd > now;
  const period = usagePeriod(now);
  const used = data.usage?.period === period ? Number(data.usage.whatsappUsed || 0) : 0;
  return {
    plan,
    aiAddon: { active: aiActive, endsAt: aiEnd?.toISOString() || null },
    usage: { period, whatsappIncluded: aiActive ? AI_MONTHLY_WHATSAPP_REPLIES : 0, whatsappUsed: used },
    credits: { balance: Number(data.credits?.balance || 0) },
    billingProfile: data.billingProfile || null,
    channels: describeChannels(data.channels),
  };
}

/**
 * Returns the account patch that a paid order grants. Throws when the purchase
 * is not allowed (checked both before checkout and when the payment settles).
 */
export function purchasePatch(stored, org, item, now) {
  const data = stored || {};
  if (item.kind === 'plan') {
    const currentEnd = toDate(data.plan?.endsAt);
    const activeOther = data.plan?.code && data.plan.code !== item.plan && currentEnd && currentEnd > now;
    if (activeOther) throw new Error('plan_change_requires_support');
    const legacyEnd = data.plan?.code ? null : parseLegacyEnd(org?.bitisTarihi);
    const base = [currentEnd, legacyEnd, now].filter((d) => d && d >= now).sort((a, b) => b - a)[0];
    const endsAt = addMonths(base, item.months);
    // The organization document mirrors the plan so every staff client and the
    // platform admin's institution form see the same state.
    return { account: { plan: { code: item.plan, endsAt, updatedAt: now } },
      org: { bitisTarihi: formatLegacyDate(endsAt), paket: item.plan } };
  }
  if (item.kind === 'ai') {
    const description = describeAccount(data, org, now);
    if (!description.plan.active) throw new Error('plan_required');
    const currentEnd = latest(toDate(data.aiAddon?.endsAt), parseLegacyEnd(org?.aiBitisTarihi));
    const base = currentEnd && currentEnd > now ? currentEnd : now;
    const endsAt = addMonths(base, item.months);
    return { account: { aiAddon: { endsAt, updatedAt: now } }, org: { aiBitisTarihi: formatLegacyDate(endsAt) } };
  }
  throw new Error('invalid_request');
}
