import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {authorisedFileUrl,downloadChatImage} from '../lib/server/chat-images';
const png=Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jWZ0AAAAASUVORK5CYII=','base64');
test('chat downloads reject unsafe destinations and do not follow redirects',async()=>{for(const url of ['http://127.0.0.1/private','https://openai.com.attacker.invalid/image','https://files.oaiusercontent.com:444/image','https://user:password@files.oaiusercontent.com/image'])assert.equal(authorisedFileUrl(url),null);let touched=false;await assert.rejects(downloadChatImage('http://127.0.0.1/private',async()=>{touched=true;throw Error('No');}));assert.equal(touched,false);});
test('authorised downloaded original bytes use canonical image validation and SHA256',async()=>{const original=await downloadChatImage('https://files.oaiusercontent.com/synthetic',async(_url,options)=>{assert.equal(options?.redirect,'error');assert.equal(options?.headers,undefined);return new Response(png);});assert.equal(original.sha256,createHash('sha256').update(png).digest('hex'));assert.equal(original.mime,'image/png');assert.equal(original.bytes.length,png.length);});
test('downloaded non-image text is rejected rather than stored as a screenshot',async()=>{await assert.rejects(downloadChatImage('https://files.oaiusercontent.com/synthetic',async()=>new Response('<script>not an image</script>')));});
