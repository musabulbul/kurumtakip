// A staff member and a room are independent resources.
export function reservationConflicts(item, requested) {
  if (['cancelled', 'iptal'].includes(String(item.status || ''))) return false;
  const left = Number(item.startMinutes);
  const right = Number(item.endMinutes);
  if (!(right > left) || !(requested.startMinutes < right && requested.endMinutes > left)) return false;
  const location = String(item.locationId || '').trim();
  const staff = String(item.assignedUserId || '').trim();
  const sameStaff = Boolean(requested.staffId && staff === requested.staffId);
  const sameRoom = !location || !requested.mekanId || location === requested.mekanId;
  return sameStaff || sameRoom;
}

export function localBookingTime(start, end, timeZone) {
  const parts = (date) => Object.fromEntries(new Intl.DateTimeFormat('en-GB', {
    timeZone, year: 'numeric', month: '2-digit', day: '2-digit',
    hour: '2-digit', minute: '2-digit', hourCycle: 'h23',
  }).formatToParts(date).map((part) => [part.type, part.value]));
  const a = parts(start), b = parts(end);
  const key = (p) => `${p.year}-${p.month}-${p.day}`;
  return { dayKey: key(a), sameDay: key(a) === key(b),
    weekday: new Date(`${key(a)}T12:00:00Z`).getUTCDay() || 7,
    startMinutes: Number(a.hour) * 60 + Number(a.minute),
    endMinutes: Number(b.hour) * 60 + Number(b.minute) };
}

export function dayStartInZone(dayKey, timeZone) {
  const target = Date.parse(`${dayKey}T00:00:00Z`);
  let guess = target;
  for (let i = 0; i < 3; i++) {
    const local = localBookingTime(new Date(guess), new Date(guess), timeZone);
    const represented = Date.parse(`${local.dayKey}T00:00:00Z`) + local.startMinutes * 60000;
    guess += target - represented;
  }
  return new Date(guess);
}

// Parses an ISO time; one without an offset ("2026-12-08T12:00:00") is a wall-clock
// time in timeZone, not in the server's own zone (Cloud Run runs in UTC).
export function parseBookingTime(value, timeZone) {
  if (!value) return null;
  const text = String(value).trim();
  const m = /^(\d{4}-\d{2}-\d{2})T(\d{2}):(\d{2})(?::(\d{2})(?:\.\d+)?)?$/.exec(text);
  if (m) {
    const minutes = Number(m[2]) * 60 + Number(m[3]);
    return new Date(dayStartInZone(m[1], timeZone).getTime() + minutes * 60000 + Number(m[4] || 0) * 1000);
  }
  const parsed = new Date(text);
  return Number.isNaN(parsed.getTime()) ? null : parsed;
}

export function fitsWorkingHours(time, workingHours) {
  if (!time.sameDay || (workingHours.closedDates || []).includes(time.dayKey)) return false;
  const day = workingHours[String(time.weekday)] || {};
  if (day.isOpen === false) return false;
  const minutes = (raw) => {
    if (!/^\d{2}:\d{2}$/.test(String(raw))) return NaN;
    const [h, m] = raw.split(':').map(Number);
    return h <= 24 && m < 60 && (h < 24 || m === 0) ? h * 60 + m : NaN;
  };
  return (day.windows || []).some((window) =>
    time.startMinutes >= minutes(window.start) && time.endMinutes <= minutes(window.end));
}

export function staffCanWork(staff, orgId, time, leaves, timeZone) {
  if (!staff || String(staff.kurumkodu || '') !== orgId) return false;
  const status = String(staff.durum || 'aktif').trim().toLowerCase()
    .replaceAll('i̇', 'i').replaceAll('ı', 'i');
  if (['pasif', 'ayrildi'].includes(status)) return false;
  if (staff.calismaGunleri && Object.keys(staff.calismaGunleri).length) {
    const day = staff.calismaGunleri[String(time.weekday - 1)];
    if (!day || day.aktif !== true || !fitsWorkingHours(time, {
      [String(time.weekday)]: { windows: [{ start: day.baslangic, end: day.bitis }] },
    })) return false;
  }
  const dayKey = (raw) => {
    const date = raw?.toDate?.() || (raw ? new Date(raw) : null);
    return date && Number.isFinite(date.getTime()) ? localBookingTime(date, date, timeZone).dayKey : null;
  };
  return !leaves.some((leave) => {
    const start = dayKey(leave.baslangic), end = dayKey(leave.bitis);
    return start && end && start <= time.dayKey && time.dayKey <= end;
  });
}

export function packageAllowsBooking(data, operationId, dayKey, timeZone, reservedSessions = 0) {
  if (!data || data.durum !== 'aktif') return false;
  const dateKey = (raw) => {
    const date = raw?.toDate?.() || (raw ? new Date(raw) : null);
    return date && Number.isFinite(date.getTime()) ? localBookingTime(date, date, timeZone).dayKey : null;
  };
  const start = dateKey(data.baslamaTarihi), end = dateKey(data.bitisTarihi);
  if (start && dayKey < start) return false;
  if (!data.suresiz && end && dayKey > end) return false;
  const operation = (Array.isArray(data.islemler) ? data.islemler : [])
    .find((item) => item.operationId === operationId);
  if (!operation) return false;
  if (operation.sinirsiz === true) return true;
  const remaining = Number(operation.kalanSeans ??
    (Number(operation.seansSayisi || 0) - Number(operation.yapilanSeans || 0)));
  return Number.isFinite(remaining) && remaining > reservedSessions;
}

export function reservedPackageSessions(reservations, completed, customerId, packageId, operationId) {
  const done = new Set(completed.filter((item) => item.operationId === operationId && item.paketId === packageId)
    .map((item) => item.reservationId).filter(Boolean));
  return reservations.reduce((count, item) => {
    if (item.customerId !== customerId || ['cancelled', 'iptal'].includes(item.status) || done.has(item.id)) return count;
    const operations = Array.isArray(item.operations) && item.operations.length ? item.operations : [item];
    return count + operations.filter((op) => op.paketId === packageId &&
      (op.operationId || op.paketOperationId) === operationId).length;
  }, 0);
}

export function requestedPackageGroups(operations, completed, reservationId) {
  const groups = new Map();
  for (const operation of operations) {
    if (!operation.paketId) continue;
    const key = JSON.stringify([operation.paketId, operation.operationId]);
    const group = groups.get(key) || { packageId: operation.paketId, operationId: operation.operationId, count: 0 };
    const alreadyCompleted = completed.some((item) => item.reservationId === reservationId &&
      item.paketId === group.packageId && item.operationId === group.operationId);
    if (!alreadyCompleted) group.count++;
    groups.set(key, group);
  }
  return groups;
}

export function consumeUnreservedPackageSession(data, operationId, dayKey, timeZone, reserved) {
  if (!packageAllowsBooking(data, operationId, dayKey, timeZone, reserved)) {
    const error = new Error('package_unavailable'); error.code = 'package_unavailable'; throw error;
  }
  const operations = data.islemler.map((item) => {
    if (item.operationId !== operationId) return { ...item };
    const updated = { ...item, yapilanSeans: Number(item.yapilanSeans || 0) + 1 };
    if (!item.sinirsiz) updated.kalanSeans = Number(item.kalanSeans ??
      (Number(item.seansSayisi || 0) - Number(item.yapilanSeans || 0))) - 1;
    return updated;
  });
  const depleted = !operations.some((op) => op.sinirsiz === true || Number(op.kalanSeans ??
    (Number(op.seansSayisi || 0) - Number(op.yapilanSeans || 0))) > 0);
  return { islemler: operations, ...(depleted ? { durum: 'gecmis', kapanmaNedeni: 'seans' } : {}) };
}

export function patchOperationMaterials(operations, index, operationId, packageId, materials) {
  const operation = operations[index];
  if (!operation || String(operation.operationId || '') !== operationId ||
      String(operation.paketId || '') !== packageId) {
    const error = new Error('reservation_conflict'); error.code = 'reservation_conflict'; throw error;
  }
  return operations.map((item, i) => i === index ? { ...item, malzemeler: materials } : item);
}
