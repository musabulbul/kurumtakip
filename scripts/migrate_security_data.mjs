import { Firestore, FieldValue } from '@google-cloud/firestore';
import { initializeApp } from 'firebase-admin/app';
import { getAuth } from 'firebase-admin/auth';
import { normalizeRole, isPlatformAdmin } from '../server/secure_routes.js';
const projectId = process.argv.find((arg) => arg.startsWith('--project='))?.split('=')[1];
if (!projectId) throw new Error('Explicit --project=PROJECT_ID is required. Default is dry run; --apply writes changes.');
const apply = process.argv.includes('--apply');
const db = new Firestore({ projectId });
initializeApp({ projectId });
let planned = 0, linked = 0;
async function update(ref, fields) { planned++; if (apply) await ref.set(fields, { merge: true }); }
for (const collection of ['islemler', 'odemeler', 'paketler']) {
  const docs = await db.collectionGroup(collection).get();
  for (const doc of docs.docs) {
    const parts = doc.ref.path.split('/');
    if (parts[0] !== 'kurumlar') continue;
    const fields = { kurumId: parts[1] };
    if (collection === 'islemler' && doc.data().reservationId && !doc.data().reservationDate) {
      const reservation = await db.collection('kurumlar').doc(parts[1]).collection('rezervasyonlar').doc(doc.data().reservationId).get();
      if (reservation.exists) fields.reservationDate = reservation.data().date;
    }
    await update(doc.ref, fields);
  }
}
const organizations = await db.collection('kurumlar').get();
for (const org of organizations.docs) {
  const data = org.data(), secrets = {}, remove = {};
  for (const field of ['smsApiPassword', 'smsPassword', 'smsApiKey']) {
    if (data[field]) { secrets[field] = data[field]; remove[field] = FieldValue.delete(); }
  }
  if (Object.keys(secrets).length) {
    await update(db.collection('serverSecrets').doc(`sms_${org.id}`), secrets);
    if (apply) await org.ref.update(remove);
  }
}
const ai = await db.doc('sistem/ai_ayarlari').get();
if (ai.exists) {
  const data = ai.data(), remove = {};
  const key = data.geminiApiKey || data.GEMINI_API_KEY || data.googleApiKey || data.GOOGLE_API_KEY;
  if (key) await update(db.doc('serverSecrets/ai'), { geminiApiKey: key });
  for (const field of ['geminiApiKey', 'GEMINI_API_KEY', 'googleApiKey', 'GOOGLE_API_KEY']) remove[field] = FieldValue.delete();
  if (apply) await ai.ref.update(remove);
}
const users = await db.collection('kullanicilar').get();
// Salaries move to a private sub-record that only managers and the person read.
for (const doc of users.docs) {
  const salary = doc.data().aylikMaas;
  if (typeof salary !== 'number') continue;
  await update(doc.ref.collection('ozel').doc('maas'), { aylikMaas: salary });
  if (apply) await doc.ref.update({ aylikMaas: FieldValue.delete() });
}
const seen = new Set();
for (const doc of users.docs) {
  const data = doc.data();
  let uid = data.uid;
  if (!uid && data.email) {
    try { uid = (await getAuth().getUserByEmail(data.email.trim())).uid; } catch (_) { continue; }
  }
  if (!uid) continue;
  if (seen.has(uid)) throw new Error('Duplicate UID: resolve duplicate staff records before deploying rules.');
  seen.add(uid); linked++;
  if (apply) {
    await doc.ref.update({ uid, kurumkodu: data.kurumkodu || data.orgId, durum: ['PASIF', 'AYRILDI'].includes(normalizeRole(data.durum)) ? (normalizeRole(data.durum) === 'PASIF' ? 'pasif' : 'ayrildi') : 'aktif',
      ...(normalizeRole(data.rol) === 'YONETICI' ? {rol: 'YÖNETİCİ'} : {}) });
    const user = await getAuth().getUser(uid);
    await getAuth().setCustomUserClaims(uid, { ...user.customClaims, staffDocId: doc.id,
      platformAdmin: isPlatformAdmin(data, uid) });
  }
}
console.log(JSON.stringify({ mode: apply ? 'applied' : 'dry-run', documents: planned, linkedStaff: linked }));
