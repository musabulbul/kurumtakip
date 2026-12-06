import { activeAccount, isPlatformAdmin, normalizeRole } from './secure_routes.js';
import { assertLiveManager, resolveStaff } from './staff_actor.js';
import { fingerprint, normalizedProgress, setupSteps, validateSetup } from './onboarding_validation.js';
import { membership } from './membership.js';

export function createOnboardingService({ db, auth }) {
  const actor = (req, orgId, manager = false) => resolveStaff({ db, auth }, req, orgId, { manager });

  async function inventory(database, orgId, tx) {
    const read = (q) => tx ? tx.get(q) : q.get();
    const root = database.collection('kurumlar').doc(orgId);
    const rooms = await read(root.collection('mekanlar').limit(50));
    const categories = await read(root.collection('islemKategorileri').limit(50));
    const services = [];
    for (const category of categories.docs) {
      const items = await read(category.ref.collection('islemler').limit(50));
      services.push(...items.docs.map((s) => ({ id: s.id, categoryId: category.id,
        name: String(s.data().adi || ''), durationMinutes: s.data().sureDakika, price: s.data().fiyat })));
    }
    const staff = await read(database.collection('kullanicilar').where('kurumkodu', '==', orgId).limit(100));
    return { rooms: rooms.docs.map((r) => ({ id: r.id, name: String(r.data().adi || '') })),
      categories: categories.docs.map((c) => ({ id: c.id, name: String(c.data().adi || '') })),
      services, staffCount: staff.docs.filter((s) => activeAccount(s.data())).length };
  }

  async function state(req, orgId) {
    await actor(req, orgId, true);
    const database = db(), doc = await database.collection('kurumlar').doc(orgId).get();
    if (!doc.exists) throw new Error('not_found');
    const d = doc.data();
    return { ok: true, orgId, progress: normalizedProgress(d),
      profile: Object.fromEntries(['kurumadi', 'kurumturu', 'il', 'ilce', 'hizmetGrubu', 'danisanTerimi']
        .map((k) => [k, String(d[k] || '')])),
      workingHours: d.workingHours || {}, bookingEnabled: d.bookingEnabled === true,
      ...await inventory(database, orgId) };
  }

  async function apply(req, raw) {
    const input = validateSetup(raw), { staff, identity } = await actor(req, input.orgId, true);
    const database = db(), org = database.collection('kurumlar').doc(input.orgId);
    const receipt = org.collection('onboardingRequests').doc(input.requestId);
    const digest = fingerprint({ step: input.step, payload: input.payload });
    await database.runTransaction(async (tx) => {
      const liveStaff = await tx.get(staff.ref), doc = await tx.get(org), prior = await tx.get(receipt);
      assertLiveManager(liveStaff, identity, input.orgId);
      if (!doc.exists) throw new Error('not_found');
      if (prior.exists) {
        if (prior.data().fingerprint !== digest) throw new Error('idempotency_conflict');
        return;
      }
      const data = doc.data(), progress = normalizedProgress(data);
      if (progress.revision !== input.expectedRevision) throw new Error('revision_conflict');
      const changed = { ...progress, revision: progress.revision + 1, updatedAt: new Date() };
      const completed = new Set(progress.completedSteps);
      const patch = {};
      let existing;
      if (['services', 'complete'].includes(input.step)) existing = await inventory(database, input.orgId, tx);
      if (input.step === 'profile') Object.assign(patch, input.payload);
      if (input.step === 'hours') {
        const merged = { ...(data.workingHours || {}), ...input.payload.days };
        // Preserve closed dates and untouched split shifts. A full valid week is required.
        for (let day = 1; day <= 7; day++) {
          const row = merged[String(day)];
          if (!row || typeof row.isOpen !== 'boolean') throw new Error('hours_incomplete');
        }
        if (!Object.values(merged).some((v) => v?.isOpen === true)) throw new Error('hours_incomplete');
        patch.workingHours = merged;
      }
      if (input.step === 'services') {
        const items = input.payload.items;
        if (!items.length && !existing.services.length) throw new Error('services_required');
        const roomIds = new Map(existing.rooms.map((r) => [r.name.toLocaleLowerCase('tr-TR'), r.id]));
        const categoryIds = new Map(existing.categories.map((c) => [c.name.toLocaleLowerCase('tr-TR'), c.id]));
        const categoryFor = (name) => {
          const label = name || 'Hizmetler', key = label.toLocaleLowerCase('tr-TR');
          if (!categoryIds.has(key)) {
            // Deterministic id: a repeated import reuses the category it created.
            const id = name ? `setup-cat-${fingerprint(key).slice(0, 20)}` : 'setup-services';
            tx.set(org.collection('islemKategorileri').doc(id), { adi: label, setupManaged: true }, { merge: true });
            categoryIds.set(key, id);
          }
          return org.collection('islemKategorileri').doc(categoryIds.get(key));
        };
        let created = 0;
        items.forEach((s, i) => {
          const mekanIds = s.rooms.map((room) => {
            const key = room.toLocaleLowerCase('tr-TR');
            if (!roomIds.has(key)) {
              const id = `setup-${input.requestId}-${i}-${created}`;
              tx.create(org.collection('mekanlar').doc(id), {
                adi: room, siraNo: existing.rooms.length + ++created, createdAt: new Date() });
              roomIds.set(key, id);
            }
            return roomIds.get(key);
          });
          tx.create(categoryFor(s.category).collection('islemler').doc(`${input.requestId}-${i}`), {
            adi: s.name, fiyat: s.price, sureDakika: s.durationMinutes, seansSayisi: 1,
            onlineAktif: false, mekanIds: [...new Set(mekanIds)], personelIds: [], createdAt: new Date() });
        });
      }
      if (input.step === 'complete') {
        if (!setupSteps.every((s) => completed.has(s)) || !existing.services.length || !existing.rooms.length ||
            !existing.staffCount || !data.kurumadi || !data.kurumturu || !data.il) throw new Error('setup_incomplete');
        changed.completed = true;
        changed.completedAt = new Date();
      } else completed.add(input.step);
      changed.completedSteps = [...completed];
      tx.update(org, { ...patch, onboarding: changed });
      tx.create(receipt, { fingerprint: digest, step: input.step, revision: changed.revision,
        actorUid: identity.uid, createdAt: new Date(), expiresAt: new Date(Date.now() + 30 * 86400000) });
    });
    return state(req, input.orgId);
  }

  async function orgAccess(orgId, orgData) {
    const account = await db().collection('kurumHesaplari').doc(orgId).get();
    const m = membership(orgData, account.data() || {});
    return { planActive: m.planActive, aiActive: m.aiActive, support: m.support, locked: m.locked };
  }

  async function identity(req, orgId) {
    const a = await actor(req, orgId);
    const org = await db().collection('kurumlar').doc(orgId).get();
    if (!org.exists) throw new Error('forbidden');
    return { userId: a.identity.uid, tenantId: orgId, active: true,
      role: normalizeRole(a.data.rol), permissions: Array.isArray(a.data.yetkiler)
        ? a.data.yetkiler.filter((p) => typeof p === 'string') : [],
      // Lets the AI platform offer model choice to Mebs staff when testing.
      platformAdmin: isPlatformAdmin(a.data, a.identity.uid),
      // Support and AI features close when the membership or the AI add-on ends.
      membership: await orgAccess(orgId, org.data()) };
  }
  return { state, apply, identity };
}

export function installOnboardingRoutes(app, dependencies) {
  const service = createOnboardingService(dependencies);
  const route = (path, fn) => app.post(path, async (req, res) => {
    res.set?.('Cache-Control', 'no-store');
    try { return res.json(await fn(req)); } catch (e) {
      const known = ['unauthorized', 'forbidden', 'not_found', 'invalid_request', 'revision_conflict',
        'idempotency_conflict', 'setup_incomplete', 'hours_incomplete', 'services_required'];
      const code = known.includes(e.message) ? e.message : 'temporarily_unavailable';
      return res.status(code === 'unauthorized' ? 401 : code === 'forbidden' ? 403 :
        code === 'not_found' ? 404 : code.endsWith('conflict') ? 409 : code === 'temporarily_unavailable' ? 503 : 400)
        .json({ ok: false, error: code });
    }
  });
  route('/onboarding/state', (req) => service.state(req, req.body?.orgId));
  route('/onboarding/apply', (req) => service.apply(req, req.body));
  route('/integration/ai/identity', (req) => service.identity(req, req.body?.tenantId));
}
