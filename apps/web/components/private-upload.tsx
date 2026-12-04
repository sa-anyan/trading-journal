'use client';
import {useState} from 'react';
import type {SupabaseClient} from '@supabase/supabase-js';
import {prepareImage} from '@/lib/evidence';
export function PrivateUpload({supabase,userId,caseId,onStored}:{supabase:SupabaseClient;userId:string;caseId:string;onStored:()=>void}){
 const [file,setFile]=useState<File|null>(null),[busy,setBusy]=useState(false),[message,setMessage]=useState(''),[error,setError]=useState('');
 async function upload(event:React.FormEvent<HTMLFormElement>){event.preventDefault();if(!file)return;setBusy(true);setError('');setMessage('');try{
  const image=await prepareImage(file);const path=`${userId}/${caseId}/${image.sha256}.${image.extension}`;
  const stored=await supabase.storage.from('journal-slice-dev').upload(path,file,{upsert:false,contentType:image.mime});
  if(stored.error&&String(stored.error.statusCode)!=='409')throw new Error('Image upload failed. Your saved trade remains intact; retry the same file here.');
  if(stored.error){const existing=await supabase.storage.from('journal-slice-dev').download(path);if(existing.error||!existing.data)throw new Error('The stored image could not be verified. Retry this same file.');const prior=new Uint8Array(await existing.data.arrayBuffer());const priorHash=Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',prior)),byte=>byte.toString(16).padStart(2,'0')).join('');if(priorHash!==image.sha256)throw new Error('The stored original has a different checksum. It was not overwritten.');}
  const recorded=await supabase.rpc('tj_slice_attach',{p_entry_id:caseId,p_object_path:path,p_sha256:image.sha256,p_filename:file.name.slice(0,200),p_mime_type:image.mime,p_byte_size:file.size});
  if(recorded.error)throw new Error('The file uploaded but its receipt could not be recorded. Retry the same file; do not create another trade.');
  setMessage('Original image stored privately. SHA-256: '+image.sha256);setFile(null);onStored();
 }catch(reason){setError(reason instanceof Error?reason.message:'The image could not be stored. Your trade is preserved.');}finally{setBusy(false);}}
 return <section className="upload panel" aria-labelledby={'upload-'+caseId}><h3 id={'upload-'+caseId}>Attach an original image</h3><p className="muted">Use this private fallback only if ChatGPT could not transfer the original. The image stays with this saved development record.</p><form onSubmit={upload}><label>Original PNG, JPEG or WebP · up to 20 MiB<input type="file" accept="image/png,image/jpeg,image/webp" onChange={event=>setFile(event.target.files?.[0]||null)} disabled={busy}/></label><button className="primary-button" disabled={!file||busy}>{busy?'Storing original…':'Store original privately'}</button></form>{error?<p className="notice error" role="alert">{error}</p>:null}<p className="muted" role="status">{message}</p></section>;
}
