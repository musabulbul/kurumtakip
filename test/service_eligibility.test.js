import test from 'node:test';
import assert from 'node:assert/strict';
import { serviceRule, hasRule, ruleNote, customerHistory, checkEligibility } from '../server/service_eligibility.js';

const catalog = {
  categories: new Map([['lazer', 'Lazer'], ['cilt', 'Cilt Bakımı']]),
  operations: new Map([
    ['deneme', { name: 'Deneme Atışı', categoryId: 'lazer' }],
    ['tum-vucut', { name: 'Tüm Vücut Lazer', categoryId: 'lazer' }],
    ['koltuk', { name: 'Koltuk Altı Lazer', categoryId: 'lazer' }],
    ['hydra', { name: 'Hydrafacial', categoryId: 'cilt' }],
  ]),
};
const now = new Date('2026-12-06T10:00:00Z');
const history = (input) => customerHistory({ catalog, now, ...input });

test('rules default to everyone and read prerequisites safely', () => {
  assert.deepEqual(serviceRule({}), { who: 'herkes', islemIds: [], kategoriIds: [] });
  assert.equal(hasRule(serviceRule({ onlineKimler: 'bogus' })), false);
  const rule = serviceRule({ onlineKimler: 'mevcut', onlineOnKosul: { kategoriIds: ['lazer', 5], islemIds: ['hydra'] } });
  assert.deepEqual(rule, { who: 'mevcut', islemIds: ['hydra'], kategoriIds: ['lazer'] });
  assert.equal(ruleNote(rule, catalog), 'Daha önce herhangi bir Lazer işlemi veya Hydrafacial yapılmış olmalıdır.');
});

test('a trial shot is for new customers only, once', () => {
  const rule = serviceRule({ onlineKimler: 'yeni' });
  assert.equal(checkEligibility(rule, history({}), 'deneme').ok, true);
  const booked = history({ pending: [{ operationId: 'deneme', status: 'online', date: new Date('2026-12-08T10:00:00Z') }] });
  assert.equal(checkEligibility(rule, booked, 'deneme').reason, 'already_booked');
  // A cancelled or past booking does not block.
  const cancelled = history({ pending: [{ operationId: 'deneme', status: 'iptal', date: new Date('2026-12-08T10:00:00Z') }] });
  assert.equal(checkEligibility(rule, cancelled, 'deneme').ok, true);
  const existing = history({ completed: [{ operationId: 'hydra' }] });
  assert.equal(checkEligibility(rule, existing, 'deneme').reason, 'new_customers_only');
});

test('any laser operation opens laser services; a product sale does not count', () => {
  const rule = serviceRule({ onlineKimler: 'mevcut', onlineOnKosul: { kategoriIds: ['lazer'] } });
  assert.equal(checkEligibility(rule, history({}), 'tum-vucut').reason, 'prerequisite_missing');
  assert.equal(checkEligibility(rule, history({ completed: [{ operationId: 'hydra' }] }), 'tum-vucut').reason, 'prerequisite_missing');
  assert.equal(checkEligibility(rule, history({ completed: [{ operationId: 'koltuk', entryType: 'sale' }] }), 'tum-vucut').ok, false);
  // Older records without a category id are matched through the catalog.
  assert.equal(checkEligibility(rule, history({ completed: [{ operationId: 'deneme' }] }), 'tum-vucut').ok, true);
  assert.equal(checkEligibility(rule, history({ completed: [{ operationId: 'x', operationCategoryId: 'lazer' }] }), 'tum-vucut').ok, true);
});

test('an active package with the service opens it; an expired or passive one does not', () => {
  const rule = serviceRule({ onlineOnKosul: { islemIds: ['deneme'] } });
  const active = history({ packages: [{ durum: 'aktif', suresiz: true, islemler: [{ operationId: 'tum-vucut' }] }] });
  assert.equal(checkEligibility(rule, active, 'tum-vucut').ok, true);
  const expired = history({ packages: [{ durum: 'aktif', bitisTarihi: new Date('2026-01-01'), islemler: [{ operationId: 'tum-vucut' }] }] });
  assert.equal(checkEligibility(rule, expired, 'tum-vucut').ok, false);
  const passive = history({ packages: [{ durum: 'pasif', suresiz: true, islemler: [{ operationId: 'tum-vucut' }] }] });
  assert.equal(checkEligibility(rule, passive, 'tum-vucut').ok, false);
});

test('existing-customer services need at least one completed service', () => {
  const rule = serviceRule({ onlineKimler: 'mevcut' });
  assert.equal(checkEligibility(rule, history({}), 'hydra').reason, 'existing_customers_only');
  assert.equal(checkEligibility(rule, history({ completed: [{ operationId: 'deneme' }] }), 'hydra').ok, true);
});
