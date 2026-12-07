import test from 'node:test';
import assert from 'node:assert/strict';
import { reservationConflicts, localBookingTime, fitsWorkingHours, staffCanWork, packageAllowsBooking, reservedPackageSessions, requestedPackageGroups, consumeUnreservedPackageSession, patchOperationMaterials } from '../server/booking_rules.js';

test('room and staff each prevent concurrent reservations', () => {
  const existing = { locationId: 'room-a', assignedUserId: 'staff-a', startMinutes: 600, endMinutes: 630 };
  const requested = { mekanId: 'room-b', staffId: 'staff-a', startMinutes: 615, endMinutes: 645 };
  assert.equal(reservationConflicts(existing, requested), true);
  assert.equal(reservationConflicts(existing, { ...requested, mekanId: 'room-a', staffId: 'staff-b' }), true);
  assert.equal(reservationConflicts(existing, { ...requested, staffId: 'staff-b' }), false);
  assert.equal(reservationConflicts(existing, { ...requested, startMinutes: 630 }), false);
  assert.equal(reservationConflicts({ ...existing, status: 'iptal' }, requested), false);
});

test('staff must belong to the institution and be active, scheduled and off leave', () => {
  const time = localBookingTime(new Date('2026-11-16T06:00:00Z'), new Date('2026-11-16T06:30:00Z'), 'Europe/Istanbul');
  const staff = { kurumkodu: 'a', durum: 'aktif', calismaGunleri: {
    '0': { aktif: true, baslangic: '09:00', bitis: '18:00' },
  } };
  assert.equal(staffCanWork(staff, 'a', time, [], 'Europe/Istanbul'), true);
  for (const durum of ['pasif', 'AYRILDI', 'PASİF']) {
    assert.equal(staffCanWork({ ...staff, durum }, 'a', time, [], 'Europe/Istanbul'), false);
  }
  assert.equal(staffCanWork(staff, 'b', time, [], 'Europe/Istanbul'), false);
  assert.equal(staffCanWork(staff, 'a', { ...time, startMinutes: 480 }, [], 'Europe/Istanbul'), false);
  assert.equal(staffCanWork(staff, 'a', time, [{ baslangic: '2026-11-16T00:00:00+03:00', bitis: '2026-11-16T00:00:00+03:00' }], 'Europe/Istanbul'), false);
});

test('package must contain a remaining service within its validity dates', () => {
  const data = { durum: 'aktif', baslamaTarihi: '2026-11-01', bitisTarihi: '2026-11-16',
    islemler: [{ operationId: 'service', seansSayisi: 3, yapilanSeans: 2 }] };
  const check = (value, date = '2026-11-16', op = 'service') => packageAllowsBooking(value, op, date, 'Europe/Istanbul');
  assert.equal(check(data), true);
  assert.equal(check(data, '2026-11-17'), false);
  assert.equal(check(data, '2026-10-31'), false);
  assert.equal(check(data, '2026-11-16', 'other'), false);
  assert.equal(check({ ...data, durum: 'gecmis' }), false);
  assert.equal(check({ ...data, islemler: [{ operationId: 'service', kalanSeans: 0 }] }), false);
  assert.equal(check({ ...data, suresiz: true, islemler: [{ operationId: 'service', sinirsiz: true }] }, '2027-01-01'), true);
});

test('pending bookings reserve remaining package sessions until cancelled or completed', () => {
  const reservation = { id: 'r1', customerId: 'c', paketId: 'p', operationId: 's', status: 'online' };
  const count = (rows, done = []) => reservedPackageSessions(rows, done, 'c', 'p', 's');
  assert.equal(count([reservation]), 1);
  assert.equal(count([{ ...reservation, status: 'iptal' }]), 0);
  assert.equal(count([]), 0);
  assert.equal(count([reservation], [{ reservationId: 'r1', paketId: 'p', operationId: 's' }]), 0);
  assert.equal(count([{ ...reservation, customerId: 'other' }]), 0);
  assert.equal(count([{ ...reservation, operations: [{ paketId: 'p', operationId: 's' }] }]), 1);
  const pkg = { durum: 'aktif', suresiz: true, islemler: [{ operationId: 's', kalanSeans: 1 }] };
  assert.equal(packageAllowsBooking(pkg, 's', '2026-11-16', 'Europe/Istanbul', 1), false);
  assert.equal(packageAllowsBooking(pkg, 's', '2026-11-16', 'Europe/Istanbul', 0), true);
});

test('admin requests count multiple package services and exclude already completed ones', () => {
  const operations = [{ paketId: 'p', operationId: 's' }, { paketId: 'p', operationId: 's' },
    { paketId: 'p2', operationId: 's' }, { operationId: 'paid' }];
  const groups = [...requestedPackageGroups(operations, [], 'r').values()];
  assert.deepEqual(groups, [{ packageId: 'p', operationId: 's', count: 2 }, { packageId: 'p2', operationId: 's', count: 1 }]);
  const done = [{ reservationId: 'r', paketId: 'p', operationId: 's' }];
  assert.equal([...requestedPackageGroups(operations, done, 'r').values()][0].count, 0);
  // Editing a reservation must exclude its previous contents, then count its new contents.
  const previous = { id: 'r', customerId: 'c', operations: [{ paketId: 'p', operationId: 's' }] };
  assert.equal(reservedPackageSessions([previous].filter((r) => r.id !== 'r'), [], 'c', 'p', 's'), 0);
});

test('direct package usage cannot consume rights held by pending reservations', () => {
  const pkg = { durum: 'aktif', suresiz: true,
    islemler: [{ operationId: 's', seansSayisi: 3, yapilanSeans: 1, kalanSeans: 2 }] };
  const use = (reserved) => consumeUnreservedPackageSession(pkg, 's', '2026-11-16', 'Europe/Istanbul', reserved);
  assert.throws(() => use(2), { code: 'package_unavailable' });
  const update = use(1);
  assert.equal(update.islemler[0].kalanSeans, 1);
  assert.equal(update.islemler[0].yapilanSeans, 2);
  assert.equal(pkg.islemler[0].kalanSeans, 2);
  const depleted = consumeUnreservedPackageSession({ ...pkg, islemler: update.islemler }, 's', '2026-11-16', 'Europe/Istanbul', 0);
  assert.equal(depleted.durum, 'gecmis');
});

test('material patch preserves unrelated services and cannot change package rights', () => {
  const first = { operationId: 's1', paketId: 'p', operationPrice: 0, assignedUserId: 'staff', malzemeler: [] };
  const second = { operationId: 's2', operationPrice: 200, malzemeler: [{ urunId: 'other', miktar: 2 }] };
  const materials = [{ urunId: 'cream', miktar: 5 }];
  const result = patchOperationMaterials([first, second], 0, 's1', 'p', materials);
  assert.deepEqual(result[0], { ...first, malzemeler: materials });
  assert.deepEqual(result[1], second);
  assert.deepEqual(first.malzemeler, []);
  assert.throws(() => patchOperationMaterials([second, first], 0, 's1', 'p', materials), { code: 'reservation_conflict' });
  assert.throws(() => patchOperationMaterials([first], 0, 's1', 'other-package', materials), { code: 'reservation_conflict' });
});

test('working hours use institution time zone and respect breaks and closures', () => {
  const time = localBookingTime(new Date('2026-11-16T06:00:00Z'), new Date('2026-11-16T06:30:00Z'), 'Europe/Istanbul');
  assert.equal(time.startMinutes, 540);
  assert.equal(time.weekday, 1);
  const hours = { '1': { windows: [{ start: '09:00', end: '12:00' }, { start: '13:00', end: '18:00' }] } };
  assert.equal(fitsWorkingHours(time, hours), true);
  assert.equal(fitsWorkingHours({ ...time, startMinutes: 710, endMinutes: 750 }, hours), false);
  assert.equal(fitsWorkingHours(time, { ...hours, closedDates: ['2026-11-16'] }), false);
  assert.equal(fitsWorkingHours({ ...time, sameDay: false }, hours), false);
});

test('booking times without an offset are read in the institution time zone', async () => {
  const { parseBookingTime } = await import('../server/booking_rules.js');
  const zone = 'Europe/Istanbul';
  assert.equal(parseBookingTime('2026-12-08T12:00:00.000', zone).toISOString(), '2026-12-08T09:00:00.000Z');
  assert.equal(parseBookingTime('2026-12-08T12:00', zone).toISOString(), '2026-12-08T09:00:00.000Z');
  assert.equal(parseBookingTime('2026-12-08T09:00:00.000Z', zone).toISOString(), '2026-12-08T09:00:00.000Z');
  assert.equal(parseBookingTime('2026-12-08T12:00:00+03:00', zone).toISOString(), '2026-12-08T09:00:00.000Z');
  assert.equal(parseBookingTime('nonsense', zone), null);
  assert.equal(parseBookingTime('', zone), null);
});
