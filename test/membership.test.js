import test from 'node:test';
import assert from 'node:assert/strict';
import { membership, GRACE_DAYS } from '../server/membership.js';
import { purchasePatch, describeAccount, CATALOG } from '../server/billing_catalog.js';

const at = (iso) => new Date(iso);

test('plan end opens a one-week grace period, then locks', () => {
  const org = { bitisTarihi: '10.12.2026' };
  const active = membership(org, {}, at('2026-12-10T12:00:00Z'));
  assert.equal(active.planActive, true);
  assert.equal(active.onlineBooking, true);
  const grace = membership(org, {}, at('2026-12-11T09:00:00Z'));
  assert.equal(grace.expired, true);
  assert.equal(grace.locked, false);
  assert.equal(grace.onlineBooking, false);
  assert.equal(grace.support, false);
  assert.equal(grace.graceEndsAt, '2026-12-17T20:59:59.000Z');
  assert.equal(GRACE_DAYS, 7);
  const locked = membership(org, {}, at('2026-12-18T09:00:00Z'));
  assert.equal(locked.locked, true);
  assert.equal(locked.expired, false);
});

test('organizations without an end date are never restricted', () => {
  const m = membership({}, {}, at('2030-01-01T00:00:00Z'));
  assert.equal(m.planActive, true);
  assert.equal(m.locked, false);
});

test('AI is active only with a running add-on and plan', () => {
  const now = at('2026-12-06T10:00:00Z');
  assert.equal(membership({ bitisTarihi: '01.01.2027' }, {}, now).aiActive, false);
  assert.equal(membership({ bitisTarihi: '01.01.2027', aiBitisTarihi: '05.12.2026' }, {}, now).aiActive, false);
  assert.equal(membership({ bitisTarihi: '01.01.2027', aiBitisTarihi: '20.12.2026' }, {}, now).aiActive, true);
  assert.equal(membership({ bitisTarihi: '01.01.2027' }, { aiAddon: { endsAt: at('2026-12-20T00:00:00Z') } }, now).aiActive, true);
  // AI closes with the main plan even if the add-on runs longer.
  assert.equal(membership({ bitisTarihi: '01.12.2026', aiBitisTarihi: '20.12.2026' }, {}, now).aiActive, false);
});

test('mini is single user without personnel management; overrides win', () => {
  assert.deepEqual(
    (({ maxUsers, staffManagement }) => ({ maxUsers, staffManagement }))(membership({ paket: 'mini' })),
    { maxUsers: 1, staffManagement: false });
  const custom = membership({ paket: 'mini', limitler: { maxKullanici: 2, personelYonetimi: true } });
  assert.equal(custom.maxUsers, 2);
  assert.equal(custom.staffManagement, true);
  const standart = membership({ paket: 'standart' });
  assert.equal(standart.maxUsers, null);
  assert.equal(standart.staffManagement, true);
  assert.equal(membership({}).staffManagement, true);
});

test('purchases mirror plan and AI end on the organization', () => {
  const now = at('2026-12-06T10:00:00Z');
  const plan = purchasePatch({}, { bitisTarihi: '01.01.2027' }, CATALOG.mini_yearly, now);
  assert.equal(plan.org.paket, 'mini');
  assert.equal(plan.org.bitisTarihi, '01.01.2028');
  const ai = purchasePatch({ plan: { code: 'mini', endsAt: at('2027-06-01T00:00:00Z') } },
    { aiBitisTarihi: '20.12.2026' }, CATALOG.ai_monthly, now);
  assert.equal(ai.org.aiBitisTarihi, '20.01.2027');
  const described = describeAccount({}, { aiBitisTarihi: '20.12.2026' }, now);
  assert.equal(described.aiAddon.active, true);
});
