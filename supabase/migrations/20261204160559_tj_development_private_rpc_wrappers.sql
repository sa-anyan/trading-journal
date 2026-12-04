-- Keep the deliberately privileged development bodies in their non-exposed schema.
-- Public API entrypoints are SECURITY INVOKER wrappers; private bodies still enforce
-- Auth identity, unchanged bridge membership, owner predicates and rate limits.
alter function public.tj_slice_start() set schema tj_development;
alter function public.tj_slice_list() set schema tj_development;
alter function public.tj_slice_consume_code(uuid,timestamptz) set schema tj_development;
alter function public.tj_slice_send(uuid,jsonb,boolean) set schema tj_development;
alter function public.tj_slice_can_upload(uuid) set schema tj_development;
alter function public.tj_slice_attach(uuid,text,text,text,text,bigint,text) set schema tj_development;
create function public.tj_slice_start() returns jsonb language sql security invoker set search_path='' as $$select tj_development.tj_slice_start()$$;
create function public.tj_slice_list() returns jsonb language sql security invoker set search_path='' as $$select tj_development.tj_slice_list()$$;
create function public.tj_slice_consume_code(p_jti uuid,p_expires_at timestamptz) returns boolean language sql security invoker set search_path='' as $$select tj_development.tj_slice_consume_code(p_jti,p_expires_at)$$;
create function public.tj_slice_send(p_request_id uuid,p_card jsonb,p_confirmed boolean default false) returns jsonb language sql security invoker set search_path='' as $$select tj_development.tj_slice_send(p_request_id,p_card,p_confirmed)$$;
create function public.tj_slice_can_upload(p_entry_id uuid) returns boolean language sql security invoker set search_path='' as $$select tj_development.tj_slice_can_upload(p_entry_id)$$;
create function public.tj_slice_attach(p_entry_id uuid,p_object_path text,p_sha256 text,p_filename text,p_mime_type text,p_byte_size bigint,p_file_id text default null) returns jsonb language sql security invoker set search_path='' as $$select tj_development.tj_slice_attach(p_entry_id,p_object_path,p_sha256,p_filename,p_mime_type,p_byte_size,p_file_id)$$;
revoke all on function public.tj_slice_start(),public.tj_slice_list(),public.tj_slice_consume_code(uuid,timestamptz),public.tj_slice_send(uuid,jsonb,boolean),public.tj_slice_can_upload(uuid),public.tj_slice_attach(uuid,text,text,text,text,bigint,text) from public,anon;
grant execute on function public.tj_slice_start(),public.tj_slice_list(),public.tj_slice_consume_code(uuid,timestamptz),public.tj_slice_send(uuid,jsonb,boolean),public.tj_slice_can_upload(uuid),public.tj_slice_attach(uuid,text,text,text,text,bigint,text) to authenticated;
