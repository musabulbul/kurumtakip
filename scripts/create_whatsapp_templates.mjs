#!/usr/bin/env node
/**
 * Creates the Mebs WhatsApp message templates on a WhatsApp Business Account
 * (WABA) so Meta can review them. Run once per organization's WABA.
 *
 *   WHATSAPP_ACCESS_TOKEN=... node scripts/create_whatsapp_templates.mjs --waba <WABA_ID>
 *   node scripts/create_whatsapp_templates.mjs --dry-run      # print the requests only
 *
 * The token needs the whatsapp_business_management permission. Templates that
 * already exist are reported and skipped. Review takes from minutes to a day;
 * check the status in WhatsApp Manager → Message templates.
 */
import { templateDefinitions, uploadTemplates } from '../server/whatsapp_messages.js';

const args = process.argv.slice(2);
const dryRun = args.includes('--dry-run');
const wabaIndex = args.indexOf('--waba');
const wabaId = wabaIndex >= 0 ? String(args[wabaIndex + 1] || '').trim() : '';
const token = String(process.env.WHATSAPP_ACCESS_TOKEN || '').trim();
const definitions = templateDefinitions();

if (dryRun) {
  console.log(JSON.stringify(definitions, null, 2));
  process.exit(0);
}
if (!/^\d+$/.test(wabaId) || !token) {
  console.error('Kullanım: WHATSAPP_ACCESS_TOKEN=... node scripts/create_whatsapp_templates.mjs --waba <WABA_ID> [--dry-run]');
  process.exit(1);
}

const results = await uploadTemplates({ wabaId, token });
let failed = 0;
for (const item of results) {
  if (item.result === 'submitted') console.log(`✔ ${item.name}: gönderildi (durum: ${item.status})`);
  else if (item.result === 'exists') console.log(`• ${item.name}: zaten var, atlandı`);
  else { failed += 1; console.error(`✖ ${item.name}: ${item.message}`); }
}
process.exit(failed ? 1 : 0);
