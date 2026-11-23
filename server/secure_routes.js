import crypto from 'node:crypto';

export const normalizeRole = (value) => String(value || '').trim().normalize('NFD').replace(/\p{M}/gu, '').replaceAll('ı', 'i').toUpperCase();
export const activeAccount = (data) => data && !['PASIF', 'AYRILDI'].includes(normalizeRole(data.durum));
export const selectFields = (data, fields) => Object.fromEntries(fields.filter((key) => data[key] !== undefined).map((key) => [key, data[key]]));
export const jsonSafe = (value) => value?.toDate instanceof Function ? value.toDate().toISOString()
  : Array.isArray(value) ? value.map(jsonSafe) : value && typeof value === 'object'
    ? Object.fromEntries(Object.entries(value).map(([key, item]) => [key, jsonSafe(item)])) : value;

export const isPlatformAdmin = (staff, uid, env = process.env) =>
  normalizeRole(staff?.ustyonetici) === 'ADMIN' ||
  String(env.PLATFORM_ADMIN_UIDS || '').split(',').map((id) => id.trim()).filter(Boolean).includes(uid);

export async function publicServices(db, orgId) {
  const categories = await db.collection('kurumlar').doc(orgId).collection('islemKategorileri').get();
  const services = [];
  for (const category of categories.docs) {
    const operations = await category.ref.collection('islemler').where('onlineAktif', '==', true).get();
    for (const doc of operations.docs) {
      const data = doc.data();
      services.push({ id: doc.id, orgId, name: data.adi || '', active: true,
        durationMinutes: data.sureDakika ?? 30, price: data.fiyat ?? null, category: category.id,
        categoryName: category.data().adi || '', description: data.aciklama || '',
        mekanIds: data.mekanIds || [], personelIds: data.personelIds || [], personelBilgi: data.personelBilgi || [] });
    }
  }
  if (!services.length) {
    for (const collection of ['orgs', 'kurumlar']) {
      const snapshot = await db.collection(collection).doc(orgId).collection('services').where('active', '==', true).get();
      for (const doc of snapshot.docs) services.push({ id: doc.id, orgId, ...selectFields(doc.data(),
        ['name', 'active', 'durationMinutes', 'price', 'category', 'description', 'mekanIds', 'personelIds', 'personelBilgi']) });
      if (services.length) break;
    }
  }
  return services;
}

export function installSecureRoutes(app, { db: getDb, auth: getAuth, resolveOrgData, authorizedStaff,
  verifiedBookingSession, sessionTokenHash }) {
  const verify = async (req) => {
    const token = /^Bearer (\S+)$/i.exec(String(req.headers.authorization || ''))?.[1];
    if (!token) throw new Error('unauthorized');
    return getAuth().verifyIdToken(token);
  };
  const fail = (res, err) => res.status(['unauthorized', 'forbidden'].includes(err.message) ? 403 : 400)
    .json({ ok: false, error: ['unauthorized', 'forbidden'].includes(err.message) ? err.message : 'request_failed' });

  app.post('/auth/session', async (req, res) => {
    try {
      const identity = await verify(req);
      const users = await getDb().collection('kullanicilar').where('uid', '==', identity.uid).limit(2).get();
      if (users.size !== 1 || !activeAccount(users.docs[0].data())) throw new Error('forbidden');
      const user = await getAuth().getUser(identity.uid);
      // Platform admins are marked on their staff record (`ustyonetici: admin`, a field
      // clients cannot set or change under the Firestore rules); the env list is optional.
      const platformAdmin = isPlatformAdmin(users.docs[0].data(), identity.uid);
      await getAuth().setCustomUserClaims(identity.uid, { ...user.customClaims, staffDocId: users.docs[0].id, platformAdmin });
      return res.json({ ok: true, userDocId: users.docs[0].id, orgId: users.docs[0].data().kurumkodu });
    } catch (err) { return fail(res, err); }
  });

  app.post('/registration/provision', async (req, res) => {
    try {
      const identity = await verify(req), input = req.body || {}, db = getDb();
      const phoneToken = String(input.sessionToken || '');
      if (!/^[a-f0-9]{64}$/.test(phoneToken) || !String(input.kurumAdi || '').trim() || !String(input.yetkiliAdi || '').trim()) throw new Error('invalid_request');
      const userRef = db.collection('kullanicilar').doc(identity.uid);
      const orgId = `ORG-${identity.uid}`, orgRef = db.collection('kurumlar').doc(orgId);
      const slug = `${String(input.kurumAdi).normalize('NFD').replace(/\p{M}/gu, '').toLowerCase().replaceAll('ı', 'i').replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '').slice(0, 60)}-${identity.uid.slice(0, 8).toLowerCase()}`;
      const sessionRef = db.collection('verifiedPhoneSessions').doc(sessionTokenHash(phoneToken));
      await db.runTransaction(async (tx) => {
        const existing = await tx.get(userRef);
        if (existing.exists) {
          if (existing.data().kurumkodu !== orgId) throw new Error('forbidden');
          return;
        }
        const session = await tx.get(sessionRef);
        const data = session.data();
        if (!data || data.scope !== 'registration' || data.expiresAt.toDate() <= new Date() || data.usedBy) throw new Error('forbidden');
        const now = new Date(), end = new Date(now); end.setMonth(end.getMonth() + 1);
        const fmt = (date) => new Intl.DateTimeFormat('tr-TR', { timeZone: 'Europe/Istanbul' }).format(date);
        const org = { kurumadi: String(input.kurumAdi).trim().slice(0, 200), kisaad: String(input.kisaad || '').slice(0, 40), kurumkodu: orgId, slug,
          il: String(input.il || ''), ilce: String(input.ilce || ''), mahalle: String(input.mahalle || ''), adres: String(input.adres || ''),
          ilgiliKisiAdi: `${input.yetkiliAdi} ${input.yetkiliSoyadi || ''}`.trim(), ilgiliKisiTelefon: `+90${data.phone}`,
          baslangicTarihi: fmt(now), bitisTarihi: fmt(end), kurumturu: '', bookingEnabled: false, kayitTipi: 'online_kayit', olusturulmaZamani: now };
        tx.create(orgRef, org);
        tx.create(userRef, { uid: identity.uid, email: identity.email, telefon: `+90${data.phone}`, adi: String(input.yetkiliAdi), soyadi: String(input.yetkiliSoyadi || ''),
          kisaad: `${String(input.yetkiliAdi)[0]}. ${input.yetkiliSoyadi || ''}`, kurumkodu: orgId, rol: 'YÖNETİCİ', durum: 'aktif', yetkiler: [], olusturulmaZamani: now });
        tx.create(db.collection('orgSlugs').doc(slug), { orgId, active: true });
        tx.update(sessionRef, { usedBy: identity.uid });
      });
      const user = await getAuth().getUser(identity.uid);
      await getAuth().setCustomUserClaims(identity.uid, { ...user.customClaims, staffDocId: userRef.id });
      return res.json({ ok: true, userDocId: userRef.id, kurumkodu: orgId });
    } catch (err) { return fail(res, err); }
  });

  app.post('/public/bootstrap', async (req, res) => {
    try {
      const db = getDb();
      let orgId = String(req.body?.orgId || '').trim();
      if (!orgId) {
        const slug = String(req.body?.slug || '').trim().toLowerCase();
        if (!/^[a-z0-9-]{1,100}$/.test(slug)) throw new Error('invalid_slug');
        const mapping = await db.collection('orgSlugs').doc(slug).get();
        if (mapping.exists && mapping.data().active === false) return res.status(404).json({ ok: false });
        if (mapping.exists && mapping.data().active !== false) orgId = mapping.data().orgId;
        else {
          const legacy = await db.collection('kurumlar').where('slug', '==', slug).limit(1).get();
          if (!legacy.empty) orgId = legacy.docs[0].id;
        }
      }
      if (!orgId || orgId.includes('/')) return res.status(404).json({ ok: false });
      const org = await resolveOrgData(db, orgId);
      if (!org) return res.status(404).json({ ok: false });
      const raw = org.snap.data();
      const settings = selectFields(org.settings, ['enabled', 'maxDaysAhead', 'minHoursBefore', 'slotMinutes',
        'allowSameDay', 'weekendOpen', 'showServicePrices', 'showAccountStatement', 'publicInfoText', 'successText',
        'aiAssistantEnabled', 'aiExtraContext', 'bannerImages', 'allowStaffSelection']);
      settings.authMode = 'otp';
      const profile = { id: orgId, ...selectFields(raw, ['slug', 'il', 'mapsLink', 'latitude', 'longitude']),
        name: raw.name || raw.kurumadi || '', district: raw.district || raw.ilce || '',
        phone: raw.phone || raw.ilgiliKisiTelefon || '', address: raw.address || raw.adres || '',
        logoUrl: raw.logoUrl || raw.logo || '', bookingEnabled: org.bookingEnabled,
        bookingSettings: settings, workingHours: org.workingHours };
      const services = await publicServices(db, orgId);
      if (settings.showServicePrices !== true) for (const service of services) delete service.price;
      // Never send personnel documents or their contact/identity fields to public callers.
      for (const service of services) {
        const people = [];
        for (const id of service.personelIds || []) {
          if (typeof id !== 'string' || id.includes('/')) continue;
          const person = await db.collection('kullanicilar').doc(id).get();
          if (person.exists && person.data().kurumkodu === orgId && activeAccount(person.data())) {
            people.push({ id, ad: [person.data().adi, person.data().soyadi].filter(Boolean).join(' ') });
          }
        }
        service.personelBilgi = people;
      }
      const rooms = await db.collection('kurumlar').doc(orgId).collection('mekanlar').get();
      return res.json(jsonSafe({ ok: true, profile, services,
        rooms: rooms.docs.map((doc) => ({ id: doc.id, adi: doc.data().adi || doc.id })) }));
    } catch (err) { return fail(res, err); }
  });

  app.post('/booking/cancel', async (req, res) => {
    try {
      const { orgId, reservationId } = req.body || {};
      if (![orgId, reservationId].every((id) => typeof id === 'string' && id && !id.includes('/'))) throw new Error('invalid_request');
      const session = await verifiedBookingSession(req, orgId);
      if (!session) throw new Error('unauthorized');
      const db = getDb(), ref = db.collection('kurumlar').doc(orgId).collection('rezervasyonlar').doc(reservationId);
      await db.runTransaction(async (tx) => {
        const booking = await tx.get(ref);
        if (!booking.exists) throw new Error('forbidden');
        const customer = await tx.get(db.collection('kurumlar').doc(orgId).collection('danisanlar').doc(booking.data().customerId));
        const phone = String(customer.data()?.telefon || '').replace(/\D/g, '').replace(/^90(?=\d{10}$)/, '').replace(/^0(?=\d{10}$)/, '');
        if (!customer.exists || phone !== session.phone) throw new Error('forbidden');
        const completed = await tx.get(customer.ref.collection('islemler').where('reservationId', '==', reservationId));
        if (!completed.empty || booking.data().date.toDate() <= new Date()) throw new Error('cancellation_closed');
        tx.update(ref, { status: 'iptal', cancelledAt: new Date(), cancelledBy: 'customer' });
      });
      return res.json({ ok: true });
    } catch (err) { return fail(res, err); }
  });

  app.post('/ai/generate', async (req, res) => {
    try {
      const orgId = String(req.body?.orgId || '');
      const org = await resolveOrgData(getDb(), orgId);
      if (!org?.bookingEnabled || !org.settings.aiAssistantEnabled) throw new Error('forbidden');
      const aiSecrets = await getDb().collection('serverSecrets').doc('ai').get();
      const key = process.env.GEMINI_API_KEY || aiSecrets.data()?.geminiApiKey;
      if (!key) return res.status(503).json({ error: { message: 'AI servisi yapılandırılmamış.' } });
      const input = req.body?.request;
      if (!input || JSON.stringify(input).length > 100000) throw new Error('invalid_request');
      const rateId = sessionTokenHash(`ai:${orgId}:${req.ip}:${new Date().toISOString().slice(0, 10)}`);
      const ref = getDb().collection('apiRateLimits').doc(rateId);
      const allowed = await getDb().runTransaction(async (tx) => {
        const doc = await tx.get(ref), count = doc.data()?.count || 0;
        if (count >= 100) return false;
        tx.set(ref, { count: count + 1, expiresAt: new Date(Date.now() + 86400000) }); return true;
      });
      if (!allowed) return res.status(429).json({ error: { message: 'Günlük AI kullanım sınırına ulaşıldı.' } });
      const tts = req.body?.tts === true;
      const aiConfig = (await getDb().doc('sistem/ai_ayarlari').get()).data() || {};
      const model = tts ? process.env.GEMINI_TTS_MODEL || aiConfig.geminiTtsModel || 'gemini-2.5-flash-preview-tts'
        : process.env.GEMINI_TEXT_MODEL || aiConfig.geminiTextModel || 'gemini-2.5-flash';
      if (!tts && aiConfig.globalSystemPrompt) input.system_instruction = { parts: [
        { text: String(aiConfig.globalSystemPrompt) }, ...(input.system_instruction?.parts || []),
      ] };
      if (!/^[a-zA-Z0-9.-]+$/.test(model)) throw new Error('invalid_model');
      const response = await fetch(`https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent`, {
        method: 'POST', headers: { 'Content-Type': 'application/json', 'x-goog-api-key': key },
        body: JSON.stringify({ ...input, generation_config: { ...input.generation_config, max_output_tokens: tts ? 4096 : 1024 } }),
        signal: AbortSignal.timeout(60000),
      });
      return res.status(response.status).json(await response.json());
    } catch (err) { return res.status(400).json({ error: { message: 'AI isteği tamamlanamadı.' } }); }
  });

  app.post('/admin/reservations/action', async (req, res) => {
    try {
      const { orgId, reservationId, action } = req.body || {}, raw = req.body?.payload || {};
      if (![orgId, reservationId].every((id) => typeof id === 'string' && id && !id.includes('/')) || !['block', 'remove'].includes(action)) throw new Error('invalid_request');
      const actor = await authorizedStaff(req, orgId);
      if (!actor) throw new Error('forbidden');
      const manager = normalizeRole(actor.data().rol) === 'YONETICI', permissions = actor.data().yetkiler || [];
      if (!manager && !(permissions.includes(action === 'block' ? 'can_create_reservation' : 'can_update_reservation') ||
          action === 'remove' && permissions.includes('can_create_reservation'))) throw new Error('forbidden');
      const org = getDb().collection('kurumlar').doc(orgId), ref = org.collection('rezervasyonlar').doc(reservationId);
      await getDb().runTransaction(async (tx) => {
        const existing = await tx.get(ref);
        if (action === 'remove') {
          if (!existing.exists) return;
          if (existing.data().status === 'blocked') { tx.delete(ref); return; }
          if (!manager && !permissions.includes('can_update_reservation')) throw new Error('forbidden');
          const completed = await tx.get(org.collection('danisanlar').doc(existing.data().customerId).collection('islemler').where('reservationId', '==', reservationId));
          if (!completed.empty) throw new Error('operation_completed');
          tx.update(ref, { status: 'iptal', cancelledAt: new Date(), cancelledBy: actor.id });
        } else {
          const date = new Date(raw.date);
          if (!Number.isFinite(date.getTime()) || !Number.isInteger(raw.startMinutes) || !Number.isInteger(raw.endMinutes) ||
              raw.startMinutes < 0 || raw.endMinutes > 1440 || raw.endMinutes <= raw.startMinutes) throw new Error('invalid_request');
          tx.set(ref, { date, startMinutes: raw.startMinutes, endMinutes: raw.endMinutes,
            locationId: String(raw.locationId || ''), locationName: String(raw.locationName || ''),
            status: 'blocked', customerId: '__blocked__', customerName: 'Kapalı', createdAt: new Date(), createdById: actor.id });
        }
      });
      return res.json({ ok: true });
    } catch (err) { return fail(res, err); }
  });

  app.post('/admin/secrets', async (req, res) => {
    try {
      const identity = await verify(req);
      if (identity.platformAdmin !== true) throw new Error('forbidden');
      const type = req.body?.type;
      if (type === 'ai') {
        const key = String(req.body?.key || '').trim();
        if (key) await getDb().collection('serverSecrets').doc('ai').set({ geminiApiKey: key }, { merge: true });
      } else if (type === 'sms') {
        const orgId = String(req.body?.orgId || '');
        if (!orgId || orgId.includes('/')) throw new Error('invalid_request');
        const password = String(req.body?.password || '').trim();
        if (password) await getDb().collection('serverSecrets').doc(`sms_${orgId}`).set({ smsApiPassword: password }, { merge: true });
      } else throw new Error('invalid_request');
      return res.json({ ok: true });
    } catch (err) { return fail(res, err); }
  });
}
