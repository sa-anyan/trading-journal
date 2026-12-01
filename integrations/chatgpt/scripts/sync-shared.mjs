// Copy the gateway's shared modules and core.js into the Sites source so both
// deployments run the same schemas and validators. Run after editing either.
import { copyFile, mkdir, readdir } from 'node:fs/promises';
const src = new URL('../../../supabase/functions/journal-gateway/', import.meta.url);
const dst = new URL('../', import.meta.url);
await mkdir(new URL('shared/', dst), { recursive: true });
await copyFile(new URL('core.js', src), new URL('core.js', dst));
for (const f of await readdir(new URL('shared/', src))) await copyFile(new URL(`shared/${f}`, src), new URL(`shared/${f}`, dst));
console.log('shared gateway modules synchronised');
