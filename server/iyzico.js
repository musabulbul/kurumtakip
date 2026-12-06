import crypto from 'node:crypto';

// Minimal iyzico client for the hosted Checkout Form, following the IYZWSv2
// scheme of the official iyzipay-node client (2.0.71).
const INIT_PATH = '/payment/iyzipos/checkoutform/initialize/auth/ecom';
const DETAIL_PATH = '/payment/iyzipos/checkoutform/auth/ecom/detail';

export function formatPrice(value) {
  const text = parseFloat(value).toString();
  return text.includes('.') ? text : `${text}.0`;
}

export function authorizationHeader({ apiKey, secretKey }, path, body, randomKey) {
  const signature = crypto.createHmac('sha256', secretKey)
    .update(randomKey + path + JSON.stringify(body)).digest('hex');
  const params = `apiKey:${apiKey}&randomKey:${randomKey}&signature:${signature}`;
  return `IYZWSv2 ${Buffer.from(params).toString('base64')}`;
}

export function signatureMatches(values, secretKey, signature) {
  if (typeof signature !== 'string' || !/^[a-f0-9]{64}$/i.test(signature)) return false;
  const expected = crypto.createHmac('sha256', secretKey).update(values.join(':')).digest('hex');
  return crypto.timingSafeEqual(Buffer.from(expected), Buffer.from(signature.toLowerCase()));
}

export function iyzicoConfigFromEnv(env = process.env) {
  const apiKey = String(env.IYZICO_API_KEY || '').trim();
  const secretKey = String(env.IYZICO_SECRET_KEY || '').trim();
  // No default: a missing base URL must never silently fall back to sandbox or production.
  const baseUrl = String(env.IYZICO_BASE_URL || '').trim().replace(/\/+$/, '');
  if (!apiKey || !secretKey || !/^https:\/\//.test(baseUrl)) return null;
  return { apiKey, secretKey, baseUrl };
}

export function createIyzicoClient(config, fetchImpl = globalThis.fetch) {
  async function post(path, body) {
    const randomKey = `${Date.now()}${crypto.randomBytes(8).toString('hex')}`;
    const response = await fetchImpl(config.baseUrl + path, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Accept: 'application/json', 'x-iyzi-rnd': randomKey,
        Authorization: authorizationHeader(config, path, body, randomKey) },
      body: JSON.stringify(body),
      signal: AbortSignal.timeout(20000),
    });
    let data;
    try { data = await response.json(); } catch { throw new Error('payment_provider_error'); }
    return data;
  }

  return {
    async initializeCheckout({ orderId, price, buyer, address, items, callbackUrl }) {
      const body = {
        locale: 'tr', conversationId: orderId, price: formatPrice(price), paidPrice: formatPrice(price),
        currency: 'TRY', basketId: orderId, paymentGroup: 'SUBSCRIPTION', callbackUrl,
        enabledInstallments: [1],
        buyer, shippingAddress: address, billingAddress: address,
        basketItems: items.map((item) => ({ id: item.code, name: item.name, category1: 'Yazılım',
          itemType: 'VIRTUAL', price: formatPrice(item.price) })),
      };
      const result = await post(INIT_PATH, body);
      if (result?.status !== 'success' || typeof result.token !== 'string' ||
          !/^https:\/\//.test(String(result.paymentPageUrl || '')) ||
          !signatureMatches([result.conversationId, result.token], config.secretKey, result.signature) ||
          result.conversationId !== orderId) {
        throw new Error('payment_provider_error');
      }
      return { token: result.token, paymentPageUrl: result.paymentPageUrl };
    },

    /** Returns the verified payment detail, or throws if the response is not authentic. */
    async retrieveCheckout({ orderId, token }) {
      const result = await post(DETAIL_PATH, { locale: 'tr', conversationId: orderId, token });
      if (result?.status !== 'success') return { paid: false, reason: String(result?.errorCode || 'failed') };
      const { paymentStatus, paymentId, currency, basketId, conversationId, paidPrice, price, signature } = result;
      if (!signatureMatches([paymentStatus, paymentId, currency, basketId, conversationId, paidPrice, price, result.token],
        config.secretKey, signature)) throw new Error('invalid_signature');
      return { paid: paymentStatus === 'SUCCESS', paymentId: String(paymentId || ''), currency, basketId,
        conversationId, paidPrice: Number(paidPrice), token: result.token, reason: paymentStatus };
    },
  };
}
