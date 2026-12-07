import crypto from 'node:crypto';

// Minimal Stripe client for hosted Checkout Sessions (REST, form-encoded),
// so the service does not need the stripe npm package.
const API = 'https://api.stripe.com/v1';
export const WEBHOOK_TOLERANCE_SECONDS = 300;

export function stripeConfigFromEnv(env = process.env) {
  const secretKey = String(env.STRIPE_SECRET_KEY || '').trim();
  const webhookSecret = String(env.STRIPE_WEBHOOK_SECRET || '').trim();
  if (!/^(sk|rk)_(test|live)_\w+$/.test(secretKey) || !/^whsec_\w+$/.test(webhookSecret)) return null;
  return { secretKey, webhookSecret, live: /_live_/.test(secretKey) };
}

/** Flattens nested objects into Stripe's bracket form encoding. */
export function formEncode(value, prefix = '', out = new URLSearchParams()) {
  if (value === undefined || value === null) return out;
  if (typeof value === 'object') {
    const entries = Array.isArray(value) ? value.map((v, i) => [String(i), v]) : Object.entries(value);
    for (const [key, v] of entries) formEncode(v, prefix ? `${prefix}[${key}]` : key, out);
  } else {
    out.append(prefix, String(value));
  }
  return out;
}

/**
 * Verifies a Stripe-Signature header against the raw request body and returns
 * the parsed event. Throws 'invalid_signature' otherwise.
 */
export function verifyWebhook(rawBody, header, secret, nowSeconds = Math.floor(Date.now() / 1000)) {
  const parts = String(header || '').split(',').map((p) => p.trim().split('='));
  const timestamp = Number(parts.find(([k]) => k === 't')?.[1]);
  const signatures = parts.filter(([k, v]) => k === 'v1' && /^[a-f0-9]{64}$/.test(v || '')).map(([, v]) => v);
  if (!Buffer.isBuffer(rawBody) || !secret || !Number.isFinite(timestamp) || !signatures.length) {
    throw new Error('invalid_signature');
  }
  if (Math.abs(nowSeconds - timestamp) > WEBHOOK_TOLERANCE_SECONDS) throw new Error('invalid_signature');
  const expected = crypto.createHmac('sha256', secret).update(`${timestamp}.`).update(rawBody).digest();
  if (!signatures.some((s) => crypto.timingSafeEqual(expected, Buffer.from(s, 'hex')))) throw new Error('invalid_signature');
  return JSON.parse(rawBody.toString('utf8'));
}

/** The fields billing relies on, from a Checkout Session object. */
export function describeSession(session) {
  return {
    id: String(session?.id || ''),
    status: String(session?.status || ''),
    paid: session?.payment_status === 'paid' || session?.payment_status === 'no_payment_required',
    currency: String(session?.currency || '').toUpperCase(),
    amountTotal: Number(session?.amount_total),
    orderId: String(session?.client_reference_id || ''),
    orgId: String(session?.metadata?.orgId || ''),
    paymentId: String(typeof session?.payment_intent === 'string' ? session.payment_intent : session?.payment_intent?.id || ''),
  };
}

export function createStripeClient(config, fetchImpl = globalThis.fetch) {
  async function call(method, path, params, idempotencyKey) {
    const headers = { Authorization: `Bearer ${config.secretKey}`, Accept: 'application/json' };
    if (params) headers['Content-Type'] = 'application/x-www-form-urlencoded';
    if (idempotencyKey) headers['Idempotency-Key'] = idempotencyKey;
    const response = await fetchImpl(API + path, {
      method, headers, body: params ? formEncode(params).toString() : undefined, signal: AbortSignal.timeout(20000),
    });
    let data;
    try { data = await response.json(); } catch { throw new Error('payment_provider_error'); }
    if (!response.ok || data?.error) {
      const error = new Error('payment_provider_error');
      error.detail = data?.error?.message;
      throw error;
    }
    return data;
  }

  return {
    async createCheckout({ orderId, orgId, item, email, successUrl, cancelUrl, expiresAt }) {
      const metadata = { orgId, orderId, itemCode: item.code };
      const session = await call('POST', '/checkout/sessions', {
        mode: 'payment',
        locale: 'tr',
        client_reference_id: orderId,
        customer_email: email || undefined,
        success_url: successUrl,
        cancel_url: cancelUrl,
        expires_at: Math.floor(expiresAt.getTime() / 1000),
        metadata,
        payment_intent_data: { metadata, description: `${item.name} · ${orgId}` },
        line_items: [{ quantity: 1, price_data: { currency: 'try', unit_amount: Math.round(item.price * 100),
          product_data: { name: item.name, metadata: { itemCode: item.code } } } }],
      }, `checkout-${orderId}`);
      if (typeof session?.id !== 'string' || !/^https:\/\//.test(String(session.url || ''))) {
        throw new Error('payment_provider_error');
      }
      return { sessionId: session.id, paymentPageUrl: session.url };
    },

    async retrieveCheckout(sessionId) {
      if (!/^cs_(test|live)_\w+$/.test(String(sessionId || ''))) throw new Error('invalid_request');
      return describeSession(await call('GET', `/checkout/sessions/${sessionId}`));
    },
  };
}
