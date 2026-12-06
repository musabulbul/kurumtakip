import { activeAccount, isPlatformAdmin } from './secure_routes.js';

/**
 * Sector → category → service catalog offered in the setup wizard. Stored in
 * `sistem/hizmetKatalogu` so Mebs platform admins can change it without an
 * app release. Every active staff member may read it; only platform admins
 * may replace it. When the document is missing the app uses its built-in copy.
 */
const DOC = ['sistem', 'hizmetKatalogu'];
const reject = () => { throw new Error('invalid_request'); };
const text = (v, max) => {
  if (typeof v !== 'string' || !v.trim() || v.length > max) reject();
  return v.trim();
};
const list = (v, max) => {
  if (!Array.isArray(v) || v.length > max) reject();
  return v;
};
const unique = (items, key) => {
  const seen = new Set();
  for (const item of items) {
    const k = key(item).toLocaleLowerCase('tr-TR');
    if (seen.has(k)) reject();
    seen.add(k);
  }
  return items;
};

export function validateCatalog(input) {
  const sectors = list(input, 40).map((s) => {
    if (!s || typeof s !== 'object' || Array.isArray(s)) reject();
    if (typeof s.id !== 'string' || !/^[a-z0-9_-]{1,40}$/.test(s.id)) reject();
    const categories = list(s.categories, 40).map((c) => {
      if (!c || typeof c !== 'object') reject();
      const services = list(c.services, 80).map((x) => {
        if (!x || typeof x !== 'object' || !Number.isInteger(x.minutes) ||
            x.minutes < 5 || x.minutes > 720) reject();
        return { name: text(x.name, 120), minutes: x.minutes };
      });
      return { name: text(c.name, 80), services: unique(services, (x) => x.name) };
    });
    return {
      id: s.id,
      label: text(s.label, 60),
      keywords: unique(list(s.keywords, 30).map((k) => text(k, 40).toLocaleLowerCase('tr-TR')), (k) => k),
      categories: unique(categories, (c) => c.name),
    };
  });
  unique(sectors, (s) => s.id);
  if (sectors.reduce((n, s) => n + s.categories.reduce((m, c) => m + c.services.length, 0), 0) > 2000) reject();
  return sectors;
}

export function createServiceCatalog({ db, auth }) {
  /** Any active staff member, in any organization (no tenant needed to read). */
  async function caller(req) {
    const token = /^Bearer (\S+)$/i.exec(String(req.headers?.authorization || ''))?.[1];
    if (!token) throw new Error('unauthorized');
    let identity;
    try { identity = await auth().verifyIdToken(token, true); } catch { throw new Error('unauthorized'); }
    const users = await db().collection('kullanicilar').where('uid', '==', identity.uid).limit(2).get();
    if (users.docs.length !== 1 || !activeAccount(users.docs[0].data())) throw new Error('forbidden');
    return { identity, data: users.docs[0].data() };
  }

  async function read(req) {
    await caller(req);
    const doc = await db().collection(DOC[0]).doc(DOC[1]).get();
    const d = doc.exists ? doc.data() : null;
    return { ok: true, version: Number.isSafeInteger(d?.version) ? d.version : 0,
      sectors: Array.isArray(d?.sectors) ? d.sectors : null };
  }

  async function save(req) {
    const { identity, data } = await caller(req);
    if (!isPlatformAdmin(data, identity.uid)) throw new Error('forbidden');
    const body = req.body || {};
    if (!Number.isSafeInteger(body.expectedVersion) || body.expectedVersion < 0) reject();
    const sectors = validateCatalog(body.sectors);
    const ref = db().collection(DOC[0]).doc(DOC[1]);
    let version;
    await db().runTransaction(async (tx) => {
      const doc = await tx.get(ref);
      const current = doc.exists && Number.isSafeInteger(doc.data().version) ? doc.data().version : 0;
      if (current !== body.expectedVersion) throw new Error('revision_conflict');
      version = current + 1;
      tx.set(ref, { sectors, version, updatedAt: new Date(), updatedBy: identity.uid });
    });
    return { ok: true, version, sectors };
  }
  return { read, save };
}

export function installServiceCatalogRoutes(app, dependencies) {
  const catalog = createServiceCatalog(dependencies);
  const route = (path, fn) => app.post(path, async (req, res) => {
    res.set?.('Cache-Control', 'no-store');
    try { return res.json(await fn(req)); } catch (e) {
      const code = ['unauthorized', 'forbidden', 'invalid_request', 'revision_conflict'].includes(e.message)
        ? e.message : 'temporarily_unavailable';
      return res.status({ unauthorized: 401, forbidden: 403, invalid_request: 400, revision_conflict: 409 }[code] ?? 503)
        .json({ ok: false, error: code });
    }
  });
  route('/catalog/services', catalog.read);
  route('/catalog/services/save', catalog.save);
}
