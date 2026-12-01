// Regenerates docs/tool-reference.md from the tool schemas, so the reference
// cannot drift from what the gateway actually accepts. `npm run docs`.
import { writeFile } from 'node:fs/promises';
import { tools } from '../core.js';
import { v2Tools, LOCAL_TOOLS } from '../shared/schemas.js';

const v2 = new Set(v2Tools.map(t => t.name));
const mutating = new Set(v2Tools.filter(t => t.mutating).map(t => t.name));
const local = new Set(LOCAL_TOOLS || []);
const esc = s => String(s ?? '').replace(/\|/g, '\\|').replace(/\n/g, ' ');

function fields(schema) {
  const req = new Set(schema.required || []);
  return Object.keys(schema.properties || {}).filter(k => k !== 'request_id')
    .map(k => req.has(k) ? `**${k}**` : k).join(', ');
}

let out = `# Tool reference

Generated from \`shared/schemas.js\` by \`npm run docs\` in \`integrations/chatgpt\`. Do not edit by hand.

Every mutating tool requires \`request_id\` (a fresh UUID per intended write; reuse it only to retry the identical call).
Schemas are closed: unknown fields are rejected, and no tool accepts an owner. **Bold** fields are required.

Responses from journal tools share one envelope: \`ok, tool, duplicate, record_type, record_id, revision, case_id,
lifecycle_state, warnings, missing_fields, next_question, next_suggested_action, data\`. Errors carry a typed \`code\`
(for example \`HINDSIGHT_PROTECTED\`, \`POSSIBLE_DUPLICATE\`, \`CONFLICT\`, \`IDEMPOTENCY_CONFLICT\`, \`CURRENCY_MISMATCH\`),
a message, and \`details\` where useful.

## Journal tools (v2)

| Tool | Writes | Runs in | Arguments | Purpose |
| --- | --- | --- | --- | --- |
`;
for (const t of v2Tools) {
  out += `| \`${t.name}\` | ${mutating.has(t.name) ? 'yes' : ''} | ${local.has(t.name) ? 'gateway' : 'database'} | ${esc(fields(t.inputSchema))} | ${esc(t.description)} |\n`;
}
out += `\n## Connection and legacy tools (v1)\n\nKept for compatibility. Legacy create/update calls that carry trade facts are refused with \`USE_TRADE_TOOLS\`.\n\n| Tool | Arguments | Purpose |\n| --- | --- | --- |\n`;
for (const t of tools.filter(t => !v2.has(t.name))) {
  out += `| \`${t.name}\` | ${esc(fields(t.inputSchema || {}))} | ${esc(t.description)} |\n`;
}
await writeFile(new URL('../../../docs/tool-reference.md', import.meta.url), out);
console.log(`docs/tool-reference.md: ${tools.length} tools`);
