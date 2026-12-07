/**
 * Registration verification codes: sent from the platform's own WhatsApp
 * number when configured, otherwise (or when WhatsApp fails, or the user asks
 * for it) by SMS from the platform's SMS account.
 */

/** Platform WhatsApp sender, or null when not configured. */
export function platformWhatsAppFromEnv(env = process.env) {
  const phoneNumberId = String(env.PLATFORM_WHATSAPP_PHONE_NUMBER_ID || '').trim();
  const accessToken = String(env.PLATFORM_WHATSAPP_ACCESS_TOKEN || env.WHATSAPP_ACCESS_TOKEN || '').trim();
  if (!/^\d{5,30}$/.test(phoneNumberId) || !accessToken) return null;
  return {
    phoneNumberId,
    accessToken,
    template: String(env.PLATFORM_WHATSAPP_OTP_TEMPLATE || 'giris_kodu').trim(),
    language: String(env.PLATFORM_WHATSAPP_OTP_LANGUAGE || 'tr').trim(),
  };
}

/**
 * Sends [code] to a 10-digit Turkish mobile number and returns the channel
 * used ('whatsapp' or 'sms'). Throws the SMS error when nothing could be sent.
 */
export async function sendRegistrationCode({ phone, code, preferSms = false, whatsapp, sendWhatsApp, sendSms, logger }) {
  if (whatsapp && !preferSms && /^5\d{9}$/.test(phone)) {
    try {
      await sendWhatsApp({ credentials: whatsapp, phone, code });
      return 'whatsapp';
    } catch (err) {
      logger?.warn?.({ err, detail: err.detail }, '[registration] whatsapp code failed, falling back to sms');
    }
  }
  await sendSms(phone, code);
  return 'sms';
}
