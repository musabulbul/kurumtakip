import test from 'node:test';
import assert from 'node:assert/strict';
import { moveConflict } from '../server/secure_routes.js';

const target = { startMinutes: 600, endMinutes: 660, locationId: 'oda1', locationName: 'Oda 1', staffId: 'p1' };

test('moving onto an overlapping reservation in the same room is refused', () => {
  assert.equal(moveConflict({ startMinutes: 630, endMinutes: 690, locationId: 'oda1' }, target), 'slot_taken');
  // Legacy records without a room id are matched by room name; closed slots count too.
  assert.equal(moveConflict({ startMinutes: 600, endMinutes: 630, locationName: 'Oda 1', status: 'blocked' }, target), 'slot_taken');
});

test('the same staff member cannot be in two rooms at once', () => {
  assert.equal(moveConflict({ startMinutes: 640, endMinutes: 700, locationId: 'oda2', assignedUserId: 'p1' }, target), 'staff_busy');
  assert.equal(moveConflict({ startMinutes: 640, endMinutes: 700, locationId: 'oda2', assignedUserId: 'p2' }, target), null);
});

test('touching, cancelled or other-room reservations do not block the move', () => {
  assert.equal(moveConflict({ startMinutes: 660, endMinutes: 720, locationId: 'oda1' }, target), null);
  assert.equal(moveConflict({ startMinutes: 540, endMinutes: 600, locationId: 'oda1' }, target), null);
  assert.equal(moveConflict({ startMinutes: 600, endMinutes: 660, locationId: 'oda1', status: 'iptal' }, target), null);
  assert.equal(moveConflict({ startMinutes: 600, endMinutes: 660, locationId: 'oda3' }, target), null);
});
