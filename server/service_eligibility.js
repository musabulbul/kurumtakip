/**
 * Which online services a customer may book.
 *
 * Each online service (islemKategorileri/{c}/islemler/{id}) may carry:
 *   onlineKimler: 'herkes' (default) | 'yeni' | 'mevcut'
 *   onlineOnKosul: { islemIds: [...], kategoriIds: [...] }
 *     Open when ANY listed service, or ANY service of a listed category, was done.
 *
 * "Done" means a completed operation record (danisanlar/{id}/islemler) other than
 * a product sale. A customer is "mevcut" (existing) after one such record.
 * An active package that includes the service always opens it (except for
 * new-customer-only services). Rules apply to online booking only; staff book
 * anything from the calendar.
 */

export const WHO_ALL = 'herkes';
export const WHO_NEW = 'yeni';
export const WHO_EXISTING = 'mevcut';

const asArray = (value) => (Array.isArray(value) ? value.filter((v) => typeof v === 'string' && v) : []);

export function serviceRule(operation) {
  const who = [WHO_NEW, WHO_EXISTING].includes(operation?.onlineKimler) ? operation.onlineKimler : WHO_ALL;
  const prerequisite = operation?.onlineOnKosul || {};
  return { who, islemIds: asArray(prerequisite.islemIds), kategoriIds: asArray(prerequisite.kategoriIds) };
}

export const hasRule = (rule) => rule.who !== WHO_ALL || rule.islemIds.length > 0 || rule.kategoriIds.length > 0;

/** Turkish hint shown before sign-in, e.g. "Daha önce Lazer işlemi yapılmış olmalı". */
export function ruleNote(rule, catalog) {
  if (rule.who === WHO_NEW) return 'Yalnızca ilk kez gelecek müşteriler içindir.';
  const names = [
    ...rule.kategoriIds.map((id) => catalog.categories.get(id)).filter(Boolean).map((name) => `herhangi bir ${name} işlemi`),
    ...rule.islemIds.map((id) => catalog.operations.get(id)?.name).filter(Boolean),
  ];
  if (names.length) return `Daha önce ${names.join(' veya ')} yapılmış olmalıdır.`;
  if (rule.who === WHO_EXISTING) return 'Daha önce hizmet almış müşteriler içindir.';
  return '';
}

/**
 * catalog: { categories: Map<id, name>, operations: Map<id, { name, categoryId }> }
 * completed: operation records; packages: package documents; pending: reservations.
 */
export function customerHistory({ completed = [], packages = [], pending = [], catalog, now = new Date() }) {
  const doneIds = new Set(), doneCategories = new Set();
  for (const record of completed) {
    if (String(record.entryType || '') === 'sale') continue;
    const id = String(record.operationId || '');
    if (!id) continue;
    doneIds.add(id);
    const category = record.operationCategoryId || catalog?.operations.get(id)?.categoryId;
    if (category) doneCategories.add(String(category));
  }
  const packageIds = new Set();
  for (const pack of packages) {
    if (pack.durum !== 'aktif') continue;
    const end = pack.bitisTarihi?.toDate?.() || (pack.bitisTarihi ? new Date(pack.bitisTarihi) : null);
    if (pack.suresiz !== true && end && Number.isFinite(end.getTime()) && end < now) continue;
    for (const item of Array.isArray(pack.islemler) ? pack.islemler : []) {
      const id = String(item?.operationId || item?.islemId || item?.id || '');
      if (id) packageIds.add(id);
    }
  }
  const upcoming = new Set();
  for (const reservation of pending) {
    const status = String(reservation.status || '').toLowerCase();
    if (['iptal', 'cancelled', 'blocked', 'tamamlandi', 'completed'].includes(status)) continue;
    const date = reservation.date?.toDate?.() || (reservation.date ? new Date(reservation.date) : null);
    if (!date || date < now) continue;
    if (reservation.operationId) upcoming.add(String(reservation.operationId));
    for (const op of Array.isArray(reservation.operations) ? reservation.operations : []) {
      if (op?.operationId) upcoming.add(String(op.operationId));
    }
  }
  return { existing: doneIds.size > 0, doneIds, doneCategories, packageIds, upcoming };
}

/** { ok: true } or { ok: false, reason, message }. */
export function checkEligibility(rule, history, serviceId, note = '') {
  if (rule.who === WHO_NEW) {
    if (history.existing) {
      return { ok: false, reason: 'new_customers_only', message: 'Bu hizmet yalnızca ilk kez gelecek müşteriler içindir.' };
    }
    if (history.upcoming.has(serviceId)) {
      return { ok: false, reason: 'already_booked', message: 'Bu hizmet için zaten bekleyen bir randevunuz var.' };
    }
    return { ok: true };
  }
  if (history.packageIds.has(serviceId)) return { ok: true };
  const needsHistory = rule.islemIds.length > 0 || rule.kategoriIds.length > 0;
  if (needsHistory) {
    const met = rule.islemIds.some((id) => history.doneIds.has(id)) ||
      rule.kategoriIds.some((id) => history.doneCategories.has(id));
    return met ? { ok: true } : { ok: false, reason: 'prerequisite_missing',
      message: note || 'Bu hizmet için önce başka bir hizmet almış olmanız gerekir.' };
  }
  if (rule.who === WHO_EXISTING && !history.existing) {
    return { ok: false, reason: 'existing_customers_only', message: 'Bu hizmet daha önce hizmet almış müşteriler içindir.' };
  }
  return { ok: true };
}

/** Loads the catalog (category and operation names) of an organization. */
export async function loadCatalog(db, orgId) {
  const categories = new Map(), operations = new Map();
  const snapshot = await db.collection('kurumlar').doc(orgId).collection('islemKategorileri').get();
  for (const category of snapshot.docs) {
    categories.set(category.id, String(category.data().adi || ''));
    const ops = await category.ref.collection('islemler').get();
    for (const op of ops.docs) {
      operations.set(op.id, { name: String(op.data().adi || ''), categoryId: category.id, data: op.data() });
    }
  }
  return { categories, operations };
}

/** Everything needed to judge one customer's online services. */
export async function loadCustomerHistory(db, orgId, customerId, catalog, now = new Date()) {
  const customerRef = db.collection('kurumlar').doc(orgId).collection('danisanlar').doc(customerId);
  const [completed, packages, pending] = await Promise.all([
    customerRef.collection('islemler').get(),
    customerRef.collection('paketler').get(),
    db.collection('kurumlar').doc(orgId).collection('rezervasyonlar').where('customerId', '==', customerId).get(),
  ]);
  return customerHistory({ completed: completed.docs.map((d) => d.data()), packages: packages.docs.map((d) => d.data()),
    pending: pending.docs.map((d) => d.data()), catalog, now });
}
