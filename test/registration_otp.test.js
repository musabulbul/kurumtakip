import test from 'node:test';
import assert from 'node:assert/strict';
import { platformWhatsAppFromEnv, sendRegistrationCode } from '../server/registration_otp.js';

const WA = { phoneNumberId: '123456', accessToken: 't', template: 'giris_kodu', language: 'tr' };

function senders({ whatsappFails = false, smsFails = false } = {}) {
  const sent = [];
  return {
    sent,
    sendWhatsApp: async ({ credentials, phone, code }) => {
      if (whatsappFails) throw Object.assign(new Error('whatsapp_send_failed'), { detail: 'template missing' });
      sent.push(['whatsapp', credentials.phoneNumberId, phone, code]);
    },
    sendSms: async (phone, code) => {
      if (smsFails) throw Object.assign(new Error('sms_provider_failed'), { status: 502 });
      sent.push(['sms', phone, code]);
    },
  };
}

test('platform WhatsApp is configured only with a phone number id and a token', () => {
  assert.equal(platformWhatsAppFromEnv({}), null);
  assert.equal(platformWhatsAppFromEnv({ PLATFORM_WHATSAPP_PHONE_NUMBER_ID: '123456' }), null);
  assert.deepEqual(platformWhatsAppFromEnv({ PLATFORM_WHATSAPP_PHONE_NUMBER_ID: '123456', WHATSAPP_ACCESS_TOKEN: 't' }), WA);
  assert.equal(platformWhatsAppFromEnv({ PLATFORM_WHATSAPP_PHONE_NUMBER_ID: '1234567', PLATFORM_WHATSAPP_ACCESS_TOKEN: 'own',
    WHATSAPP_ACCESS_TOKEN: 't', PLATFORM_WHATSAPP_OTP_TEMPLATE: 'kayit_kodu' }).template, 'kayit_kodu');
});

test('the code goes over WhatsApp when configured, otherwise by SMS', async () => {
  const s = senders();
  assert.equal(await sendRegistrationCode({ phone: '5321112233', code: '123456', whatsapp: WA, ...s }), 'whatsapp');
  assert.equal(await sendRegistrationCode({ phone: '5321112233', code: '654321', whatsapp: null, ...s }), 'sms');
  assert.deepEqual(s.sent, [['whatsapp', '123456', '5321112233', '123456'], ['sms', '5321112233', '654321']]);
});

test('the user can ask for SMS, and a WhatsApp failure falls back to SMS', async () => {
  const asked = senders();
  assert.equal(await sendRegistrationCode({ phone: '5321112233', code: '1', whatsapp: WA, preferSms: true, ...asked }), 'sms');
  const failing = senders({ whatsappFails: true });
  const warnings = [];
  assert.equal(await sendRegistrationCode({ phone: '5321112233', code: '2', whatsapp: WA, ...failing,
    logger: { warn: (o) => warnings.push(o.detail) } }), 'sms');
  assert.deepEqual(warnings, ['template missing']);
  const landline = senders();
  assert.equal(await sendRegistrationCode({ phone: '2120000000', code: '3', whatsapp: WA, ...landline }), 'sms');
  const nothing = senders({ whatsappFails: true, smsFails: true });
  await assert.rejects(sendRegistrationCode({ phone: '5321112233', code: '4', whatsapp: WA, ...nothing }), /sms_provider_failed/);
});
