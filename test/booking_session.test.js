import test from 'node:test';
import assert from 'node:assert/strict';
import { newSessionToken, sessionMatches, sessionTokenHash, sessionOwnsCustomer } from '../server/booking_session.js';

test('session is scoped to the verified organization and expires', () => {
  const session = {
    scope: 'booking:org-a', phone: '5551234567',
    expiresAt: { toDate: () => new Date(2000) },
  };
  assert.equal(sessionMatches(session, 'org-a', 1000), true);
  assert.equal(sessionMatches(session, 'org-b', 1000), false);
  assert.equal(sessionMatches(session, 'org-a', 2000), false);
  assert.equal(sessionMatches(undefined, 'org-a', 1000), false);
  assert.equal(sessionMatches({ ...session, scope: 'registration' }, 'org-a', 1000), false);
});

test('session tokens are random and only their hash identifies stored sessions', () => {
  const token = newSessionToken();
  assert.match(token, /^[a-f0-9]{64}$/);
  assert.notEqual(token, newSessionToken());
  assert.notEqual(sessionTokenHash(token), token);
  assert.equal(sessionTokenHash(token), sessionTokenHash(token));
});

test('customer records require both matching organization and phone', () => {
  const session = { scope: 'booking:org-a', phone: '5551234567',
    expiresAt: { toDate: () => new Date(2000) } };
  for (const phone of ['5551234567', '05551234567', '+905551234567']) {
    assert.equal(sessionOwnsCustomer(session, 'org-a', phone, 1000), true);
  }
  assert.equal(sessionOwnsCustomer(session, 'org-b', '5551234567', 1000), false);
  assert.equal(sessionOwnsCustomer(session, 'org-a', '5559999999', 1000), false);
  assert.equal(sessionOwnsCustomer(session, 'org-a', '5551234567', 2000), false);
});
