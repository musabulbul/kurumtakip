import test from 'node:test';
import assert from 'node:assert/strict';
import { normalizeBirthDate, chooseLoginMethod, installBookingLoginRoutes, MAX_BIRTHDATE_FAILURES } from '../server/booking_login.js';

test('birth dates from every stored format compare as YYYY-MM-DD', () => {
  assert.equal(normalizeBirthDate('1990-03-07'), '1990-03-07');
  assert.equal(normalizeBirthDate('7.3.1990'), '1990-03-07');
  assert.equal(normalizeBirthDate('07/03/1990'), '1990-03-07');
  assert.equal(normalizeBirthDate('1990-03-07T00:00:00.000'), '1990-03-07');
  // Timestamp at Turkish midnight is still the same calendar day.
  assert.equal(normalizeBirthDate({ toDate: () => new Date('1990-03-06T22:00:00Z') }), '1990-03-07');
  assert.equal(normalizeBirthDate('1990-02-30'), null);
  assert.equal(normalizeBirthDate(''), null);
});

test('WhatsApp sign-in needs the AI add-on, a connected number and credentials', () => {
  const credentials = { phoneNumberId: '1', accessToken: 't' };
  assert.equal(chooseLoginMethod({ aiActive: true, channelStatus: 'connected', credentials }), 'whatsapp');
  assert.equal(chooseLoginMethod({ aiActive: false, channelStatus: 'connected', credentials }), 'birthdate');
  assert.equal(chooseLoginMethod({ aiActive: true, channelStatus: 'requested', credentials }), 'birthdate');
  assert.equal(chooseLoginMethod({ aiActive: true, channelStatus: 'connected', credentials: { phoneNumberId: '1' } }), 'birthdate');
});

function harness({ customers = [], aiActive = false, whatsapp = null } = {}) {
  const rows = new Map();
  customers.forEach((c, i) => rows.set(`kurumlar/o/danisanlar/c${i}`, c));
  if (whatsapp) {
    rows.set('kurumHesaplari/o', { channels: { whatsapp: { status: 'connected' } } });
    rows.set('serverSecrets/whatsapp_o', whatsapp);
  }
  const doc = (path) => ({
    async get() { return { exists: rows.has(path), data: () => rows.get(path) }; },
    async set(value) { rows.set(path, value); },
    async delete() { rows.delete(path); },
  });
  const collection = (path) => ({
    doc: (id) => ({ ...doc(`${path}/${id}`), collection: (name) => collection(`${path}/${id}/${name}`) }),
    where: (_field, _op, values) => ({ limit: () => ({ async get() {
      const docs = [...rows.entries()].filter(([key, value]) => key.startsWith(`${path}/`) &&
        values.includes(value.telefon)).map(([key, value]) => ({ id: key, ref: { path: key }, data: () => value }));
      return { docs, empty: !docs.length };
    } }) }),
  });
  const routes = new Map();
  const sent = [];
  installBookingLoginRoutes({ post: (path, handler) => routes.set(path, handler) }, {
    db: () => ({ collection, async runTransaction(fn) {
      return fn({
        async get(ref) { return { exists: rows.has(ref.path), data: () => rows.get(ref.path) }; },
        update(ref, patch) { rows.set(ref.path, { ...rows.get(ref.path), ...patch }); },
      });
    } }),
    normalizePhone: (v) => String(v).replace(/\D/g, '').replace(/^90(?=\d{10}$)/, '').replace(/^0(?=\d{10}$)/, ''),
    orgAccess: async () => ({ onlineBooking: true, aiActive }),
    reserveOtpSend: async () => true,
    saveOtpChallenge: async () => 'challenge-1',
    env: {},
    fetchImpl: async (url, init) => { sent.push({ url, body: JSON.parse(init.body) }); return { ok: true }; },
  });
  const call = async (path, body) => {
    let status = 200, payload;
    await routes.get(path)({ body }, { status(v) { status = v; return this; }, json(v) { payload = v; return this; } });
    return { status, body: payload };
  };
  return { call, rows, sent };
}

test('phone + birth date signs an existing customer in and locks after repeated mistakes', async () => {
  const { call, rows } = harness({ customers: [{ telefon: '+905551112233', dogumtarihi: '1990-03-07' }] });
  const ok = await call('/booking/login', { orgId: 'o', phone: '0555 111 22 33', birthDate: '1990-03-07' });
  assert.equal(ok.status, 200);
  assert.match(ok.body.sessionToken, /^[0-9a-f]{64}$/);
  assert.equal(ok.body.existingCustomer, true);
  const session = [...rows.entries()].find(([key]) => key.startsWith('verifiedPhoneSessions/'))[1];
  assert.equal(session.phone, '5551112233');
  assert.equal(session.scope, 'booking:o');

  for (let i = 0; i < MAX_BIRTHDATE_FAILURES; i++) {
    const wrong = await call('/booking/login', { orgId: 'o', phone: '05551112233', birthDate: '1991-01-01' });
    assert.equal(wrong.status, 400);
    assert.equal(wrong.body.error, 'birth_date_mismatch');
  }
  const locked = await call('/booking/login', { orgId: 'o', phone: '05551112233', birthDate: '1990-03-07' });
  assert.equal(locked.status, 429);
});

test('a record without a birth date takes it on first sign-in; a new phone gets a session carrying the birth date', async () => {
  const { call, rows } = harness({ customers: [{ telefon: '5551112233' }] });
  const first = await call('/booking/login', { orgId: 'o', phone: '05551112233', birthDate: '1990-03-07' });
  assert.equal(first.status, 200);
  assert.equal(first.body.existingCustomer, true);
  assert.equal(rows.get('kurumlar/o/danisanlar/c0').dogumtarihi, '1990-03-07');
  assert.equal(rows.get('kurumlar/o/danisanlar/c0').dogumtarihiOnlineGirildi, true);
  // From now on the recorded birth date must match.
  const other = await call('/booking/login', { orgId: 'o', phone: '05551112233', birthDate: '1985-01-01' });
  assert.equal(other.status, 400);
  for (const key of [...rows.keys()]) if (key.startsWith('verifiedPhoneSessions/')) rows.delete(key);

  const fresh = await call('/booking/login', { orgId: 'o', phone: '05559998877', birthDate: '1990-03-07' });
  assert.equal(fresh.status, 200);
  assert.equal(fresh.body.existingCustomer, false);
  const session = [...rows.entries()].find(([key]) => key.startsWith('verifiedPhoneSessions/'))[1];
  assert.equal(session.birthDate, '1990-03-07');
});

test('WhatsApp code is sent only for AI organizations with a connected number', async () => {
  const plain = harness();
  assert.equal((await plain.call('/booking/otp', { orgId: 'o', phone: '05551112233' })).status, 409);

  const ai = harness({ aiActive: true, whatsapp: { phoneNumberId: 'pn1', accessToken: 'tok' } });
  const sent = await ai.call('/booking/otp', { orgId: 'o', phone: '05551112233' });
  assert.equal(sent.status, 200);
  assert.equal(sent.body.challengeId, 'challenge-1');
  assert.match(ai.sent[0].url, /\/pn1\/messages$/);
  assert.equal(ai.sent[0].body.to, '905551112233');
  assert.equal(ai.sent[0].body.template.name, 'giris_kodu');
  // Birth-date sign-in is closed where WhatsApp codes are available.
  assert.equal((await ai.call('/booking/login', { orgId: 'o', phone: '05551112233', birthDate: '1990-03-07' })).status, 409);
});
