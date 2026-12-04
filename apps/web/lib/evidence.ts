// Reuse the gateway's image signature/dimension checks in browser and server.
// @ts-expect-error Canonical Worker/Deno module is JavaScript with no declaration file.
import {imageType} from '../../../supabase/functions/journal-gateway/core.js';
export const MAX_IMAGE_BYTES=20*1024*1024;
export function inspectImage(bytes:Uint8Array):{mime:string;extension:string}{if(!bytes.length||bytes.length>MAX_IMAGE_BYTES)throw new Error('Choose an original PNG, JPEG or WebP up to 20 MiB.');const [mime,extension]=imageType(bytes) as [string,string];return {mime,extension};}
export async function prepareImage(file:File){if(file.size>MAX_IMAGE_BYTES)throw new Error('Choose an image up to 20 MiB.');const bytes=new Uint8Array(await file.arrayBuffer());const type=inspectImage(bytes);const sha256=Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',bytes)),byte=>byte.toString(16).padStart(2,'0')).join('');return {...type,sha256,bytes};}
