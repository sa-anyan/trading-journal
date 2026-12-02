import { build } from 'esbuild';
import { mkdir } from 'node:fs/promises';
await mkdir('.test-artifacts',{recursive:true});
await build({entryPoints:['edge.ts'],bundle:true,format:'esm',platform:'node',target:'es2022',outfile:'.test-artifacts/edge.mjs'});
