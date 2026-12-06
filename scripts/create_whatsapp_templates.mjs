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
import { templateDefinitions } from '../server/whatsapp_messages.js';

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

let failed = 0;
for (const definition of definitions) {
  const response = await fetch(`https://graph.facebook.com/v21.0/${wabaId}/message_templates`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` },
    body: JSON.stringify(definition),
  });
  const body = await response.json().catch(() => ({}));
  if (response.ok) {
    console.log(`✔ ${definition.name}: gönderildi (durum: ${body.status || 'PENDING'})`);
  } else if (/already exists|name.*taken/i.test(body?.error?.error_user_msg || body?.error?.message || '')) {
    console.log(`• ${definition.name}: zaten var, atlandı`);
  } else {
    failed += 1;
    console.error(`✖ ${definition.name}: ${body?.error?.error_user_msg || body?.error?.message || response.status}`);
  }
}
process.exit(failed ? 1 : 0);
