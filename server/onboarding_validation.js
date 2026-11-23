import { createHash } from 'node:crypto';

export const setupSteps = ['profile', 'hours', 'services', 'team'];
export const validId = (value) => typeof value === 'string' && /^[\w-]{1,128}$/.test(value);
export const fingerprint = (value) => createHash('sha256').update(JSON.stringify(value)).digest('hex');
const reject = () => { throw new Error('invalid_request'); };
const text = (value, max, required = false) => {
  if (typeof value !== 'string' || value.length > max || (required && !value.trim())) reject();
  return value.trim();
};

export function validateSetup(input) {
  if (!input || !validId(input.orgId) || !/^[a-f0-9-]{36}$/i.test(input.requestId || '') ||
      !Number.isSafeInteger(input.expectedRevision) || input.expectedRevision < 0 ||
      ![...setupSteps, 'complete'].includes(input.step)) reject();
  const p = input.payload;
  if (!p || typeof p !== 'object' || Array.isArray(p)) reject();
  let payload;
  if (input.step === 'profile') {
    payload = { kurumadi: text(p.kurumadi, 200, true), kurumturu: text(p.kurumturu, 80, true),
      il: text(p.il, 80, true), ilce: text(p.ilce ?? '', 80) };
  } else if (input.step === 'hours') {
    if (!p.days || typeof p.days !== 'object' || Array.isArray(p.days) || Object.keys(p.days).length > 7) reject();
    const days = {};
    for (const [day, value] of Object.entries(p.days)) {
      if (!/^[1-7]$/.test(day) || !value || typeof value.isOpen !== 'boolean' || !Array.isArray(value.windows) ||
          value.windows.length > 4 || (value.isOpen && !value.windows.length)) reject();
      let previous = -1;
      const windows = value.windows.map((w) => {
        const minutes = (s) => {
          if (typeof s !== 'string' || !/^([01]\d|2[0-3]):[0-5]\d$/.test(s)) reject();
          return Number(s.slice(0, 2)) * 60 + Number(s.slice(3));
        };
        const start = minutes(w.start), end = minutes(w.end);
        if (start >= end || start < previous) reject();
        previous = end;
        return { start: w.start, end: w.end };
      });
      days[day] = { isOpen: value.isOpen, windows };
    }
    payload = { days };
  } else if (input.step === 'services') {
    if (!Array.isArray(p.items) || p.items.length > 10) reject();
    payload = { items: p.items.map((s) => {
      if (!Number.isFinite(s.price) || s.price < 0 || s.price > 1000000 ||
          !Number.isInteger(s.durationMinutes) || s.durationMinutes < 5 || s.durationMinutes > 720) reject();
      return { name: text(s.name, 120, true), room: text(s.room, 80, true),
        price: s.price, durationMinutes: s.durationMinutes };
    }) };
  } else {
    if (p.confirmed !== true) reject();
    payload = { confirmed: true };
  }
  return { orgId: input.orgId, requestId: input.requestId, expectedRevision: input.expectedRevision,
    step: input.step, payload };
}

export function normalizedProgress(data) {
  const value = data?.onboarding || {};
  return { version: 1, revision: Number.isSafeInteger(value.revision) ? value.revision : 0,
    completed: value.completed === true,
    completedSteps: setupSteps.filter((s) => Array.isArray(value.completedSteps) && value.completedSteps.includes(s)) };
}
