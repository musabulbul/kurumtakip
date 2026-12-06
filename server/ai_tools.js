import { normalizeRole } from './secure_routes.js';
import { resolveStaff } from './staff_actor.js';
import { membership } from './membership.js';
import { dayStartInZone, localBookingTime } from './booking_rules.js';

/**
 * Read-only tools for the Mebs AI support assistant (phase 1).
 *
 * The AI platform forwards the signed-in user's Firebase ID token; every tool
 * resolves that user again and applies the same permissions as the app. Tools
 * never write. Results are kept small and leave out data the model does not
 * need (full phone numbers, notes, health information).
 */
const TIME_ZONE = process.env.DEFAULT_TIME_ZONE || 'Europe/Istanbul';
const DAY_MS = 86400000;
const CLOSED = new Set(['iptal', 'cancelled', 'blocked']);

const fold = (s) => String(s ?? '').toLocaleLowerCase('tr-TR').normalize('NFD').replace(/\p{M}/gu, '')
  .replaceAll('ı', 'i').trim();
const toDate = (v) => (v?.toDate instanceof Function ? v.toDate() : v instanceof Date ? v : v ? new Date(v) : null);
const hhmm = (m) => Number.isInteger(m) ? `${String(Math.floor(m / 60)).padStart(2, '0')}:${String(m % 60).padStart(2, '0')}` : null;
const last4 = (phone) => { const d = String(phone ?? '').replace(/\D/g, ''); return d.length >= 4 ? `••${d.slice(-4)}` : null; };
const fullName = (d) => [d?.adi, d?.soyadi].filter(Boolean).join(' ').trim();
const validId = (v) => typeof v === 'string' && /^[\w-]{1,128}$/.test(v);
const fail = (code) => { throw new Error(code); };

function access(data) {
  const manager = normalizeRole(data.rol) === 'YONETICI';
  const perms = new Set(Array.isArray(data.yetkiler) ? data.yetkiler : []);
  const can = (p) => manager || perms.has(p);
  return { manager, can };
}

function packageSummary(doc) {
  const d = doc.data();
  const end = toDate(d.bitisTarihi);
  const ops = (Array.isArray(d.islemler) ? d.islemler : []).slice(0, 10).map((op) => {
    const total = Number(op?.seansSayisi) || 0, done = Number(op?.yapilanSeans) || 0;
    const left = op?.kalanSeans != null ? Number(op.kalanSeans) : total - done;
    return { islem: String(op?.operationName || 'İşlem'), sinirsiz: op?.sinirsiz === true,
      toplam: total, yapilan: done, kalan: Math.max(0, left) };
  });
  const expired = d.suresiz !== true && end && end.getTime() < Date.now();
  const depleted = ops.length > 0 && ops.every((o) => !o.sinirsiz && o.kalan <= 0);
  const finished = ['tamamlandi', 'tamamlandı', 'kapali', 'kapandi'].includes(fold(d.durum));
  return { ad: String(d.paketAdi || 'Paket'), aktif: !expired && !depleted && !finished,
    bitis: d.suresiz === true ? 'süresiz' : end ? end.toISOString().slice(0, 10) : null, islemler: ops };
}

function reservationSummary(doc) {
  const d = doc.data();
  const date = toDate(d.date);
  const day = date ? localBookingTime(date, date, TIME_ZONE).dayKey : null;
  const services = Array.isArray(d.operations) && d.operations.length
    ? d.operations.map((o) => o?.operationName).filter(Boolean)
    : [d.operationName].filter(Boolean);
  return { id: doc.id, tarih: day, baslangic: hhmm(d.startMinutes), bitis: hhmm(d.endMinutes),
    danisan: d.status === 'blocked' ? null : String(d.customerName || ''), danisanId: d.status === 'blocked' ? null : d.customerId || null,
    hizmetler: services.slice(0, 10), personel: d.assignedUserName || null, mekan: d.locationName || null,
    durum: d.status === 'blocked' ? 'kapalı saat' : CLOSED.has(d.status) ? 'iptal' : 'aktif' };
}

export function createAiToolService({ db, auth }) {
  const tools = {
    async danisan_ara({ org, can }, args) {
      if (!can('can_search_students')) fail('forbidden');
      const query = fold(args?.sorgu);
      if (query.length < 2 || query.length > 80) fail('invalid_arguments');
      let q = org.collection('danisanlar');
      if (typeof q.select === 'function') q = q.select('adi', 'soyadi', 'telefon', 'arsivlendi');
      const snap = await q.limit(5000).get();
      const digits = query.replace(/\D/g, '');
      const hits = snap.docs.filter((doc) => {
        const d = doc.data();
        if (d.arsivlendi === true) return false;
        if (digits.length >= 4) return String(d.telefon || '').replace(/\D/g, '').includes(digits);
        return fold(fullName(d)).includes(query);
      }).slice(0, 8);
      return { sonuclar: hits.map((doc) => ({ id: doc.id, ad: fullName(doc.data()), telefon: last4(doc.data().telefon) })),
        toplam: hits.length };
    },

    async danisan_ozeti({ org, can }, args) {
      if (!validId(args?.danisanId)) fail('invalid_arguments');
      const ref = org.collection('danisanlar').doc(args.danisanId);
      const doc = await ref.get();
      if (!doc.exists) fail('not_found');
      const d = doc.data();
      const packages = (await ref.collection('paketler').limit(30).get()).docs.map(packageSummary);
      const now = Date.now();
      const upcoming = (await org.collection('rezervasyonlar').where('customerId', '==', doc.id).limit(200).get()).docs
        .filter((r) => !CLOSED.has(r.data().status) && (toDate(r.data().date)?.getTime() ?? 0) >= now - DAY_MS)
        .sort((a, b) => toDate(a.data().date) - toDate(b.data().date)).slice(0, 5).map(reservationSummary);
      return { id: doc.id, ad: fullName(d), telefon: last4(d.telefon), arsivde: d.arsivlendi === true,
        ...(can('can_view_price') ? { bakiyeTL: Number(d.bakiye) || 0 } : {}),
        aktifPaketler: packages.filter((p) => p.aktif).slice(0, 10),
        gecmisPaketSayisi: packages.filter((p) => !p.aktif).length, yaklasanRandevular: upcoming };
    },

    async randevulari_listele({ org, can, staffId }, args) {
      const day = String(args?.tarih || '');
      if (!/^\d{4}-\d{2}-\d{2}$/.test(day) || Number.isNaN(Date.parse(`${day}T00:00:00Z`))) fail('invalid_arguments');
      const start = dayStartInZone(day, TIME_ZONE), end = new Date(start.getTime() + DAY_MS);
      const all = can('can_view_all_reservations');
      const snap = await org.collection('rezervasyonlar').where('date', '>=', start).where('date', '<', end).limit(300).get();
      const rows = snap.docs.filter((r) => all || r.data().assignedUserId === staffId)
        .sort((a, b) => (a.data().startMinutes ?? 0) - (b.data().startMinutes ?? 0)).map(reservationSummary);
      const active = rows.filter((r) => r.durum === 'aktif');
      return { tarih: day, kapsam: all ? 'tüm randevular' : 'yalnız size atanan randevular',
        aktifRandevuSayisi: active.length, iptalSayisi: rows.filter((r) => r.durum === 'iptal').length,
        randevular: rows.slice(0, 60), eksikListe: rows.length > 60 };
    },

    async hizmetleri_listele({ org, can }) {
      const categories = await org.collection('islemKategorileri').limit(50).get();
      const prices = can('can_view_price'), list = [];
      for (const category of categories.docs) {
        const items = await category.ref.collection('islemler').limit(100).get();
        for (const s of items.docs) {
          const d = s.data();
          list.push({ ad: String(d.adi || ''), kategori: String(category.data().adi || ''),
            sureDakika: Number(d.sureDakika) || null, onlineRandevuda: d.onlineAktif === true,
            ...(prices ? { fiyatTL: d.fiyat ?? null } : {}) });
          if (list.length >= 150) break;
        }
      }
      return { hizmetler: list, toplam: list.length };
    },

    async kurum_durumu({ org, manager }) {
      if (!manager) fail('forbidden');
      const doc = await org.get();
      if (!doc.exists) fail('not_found');
      const d = doc.data(), bs = d.bookingSettings && typeof d.bookingSettings === 'object' ? d.bookingSettings : {};
      const days = ['', 'Pazartesi', 'Salı', 'Çarşamba', 'Perşembe', 'Cuma', 'Cumartesi', 'Pazar'];
      const wh = d.workingHours && typeof d.workingHours === 'object' ? d.workingHours : {};
      const hours = days.slice(1).map((name, i) => {
        const row = wh[String(i + 1)];
        if (!row?.isOpen) return `${name}: kapalı`;
        return `${name}: ${(row.windows || []).map((w) => `${w.start}-${w.end}`).join(', ') || 'açık'}`;
      });
      const rooms = await org.collection('mekanlar').limit(100).get();
      const services = await tools.hizmetleri_listele({ org, can: () => false });
      return { kurumAdi: d.kurumadi || '', onlineRandevuAcik: d.bookingEnabled === true, randevuAdresi: d.slug || null,
        aiAsistanAcik: bs.aiAssistantEnabled === true, kurulumTamamlandi: d.onboarding?.completed === true,
        hizmetGrubu: d.hizmetGrubu || null, danisanTerimi: d.danisanTerimi || null,
        mekanSayisi: rooms.size ?? rooms.docs.length, hizmetSayisi: services.toplam,
        onlineHizmetSayisi: services.hizmetler.filter((s) => s.onlineRandevuda).length,
        calismaSaatleri: hours, kapaliTarihSayisi: Array.isArray(wh.closedDates) ? wh.closedDates.length : 0 };
    },
  };

  async function run(req, body) {
    const tenantId = body?.tenantId, name = body?.tool;
    if (typeof name !== 'string' || !Object.hasOwn(tools, name)) fail('unknown_tool');
    const args = body?.args && typeof body.args === 'object' && !Array.isArray(body.args) ? body.args : {};
    if (JSON.stringify(args).length > 2000) fail('invalid_arguments');
    const { staff, data } = await resolveStaff({ db, auth }, req, tenantId);
    const { manager, can } = access(data);
    const org = db().collection('kurumlar').doc(tenantId);
    // The support assistant closes when the membership has ended.
    const [orgDoc, account] = await Promise.all([org.get(), db().collection('kurumHesaplari').doc(tenantId).get()]);
    if (!membership(orgDoc.data() || {}, account.data() || {}).support) fail('membership_expired');
    return { ok: true, tool: name, result: await tools[name]({ org, can, manager, staffId: staff.id }, args) };
  }
  return { run, names: Object.keys(tools) };
}

export function installAiToolRoutes(app, dependencies) {
  const service = createAiToolService(dependencies);
  app.post('/integration/ai/tools', async (req, res) => {
    res.set?.('Cache-Control', 'no-store');
    try { return res.json(await service.run(req, req.body)); } catch (e) {
      const known = ['unauthorized', 'forbidden', 'invalid_request', 'unknown_tool', 'invalid_arguments', 'not_found', 'membership_expired'];
      const code = known.includes(e.message) ? e.message : 'temporarily_unavailable';
      const status = { unauthorized: 401, forbidden: 403, membership_expired: 402, not_found: 404, temporarily_unavailable: 503 }[code] ?? 400;
      return res.status(status).json({ ok: false, error: code });
    }
  });
}
