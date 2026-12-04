-- Explicitly approved isolated development slice. No production journal tables,
-- rows, Auth settings or existing MCP handlers are altered.
create schema tj_development;
revoke all on schema tj_development from public,anon;
grant usage on schema tj_development to authenticated;
create table tj_development.journal_strategies (
 id uuid primary key default gen_random_uuid(),owner_id uuid not null references auth.users(id),
 name text not null,version text not null default 'v1',original_explanation text not null,
 rules jsonb not null default '{}',version_status text not null default 'draft' check(version_status='draft'),
 created_at timestamptz not null default now(),unique(id,owner_id),unique(owner_id,name,version)
);
create table tj_development.journal_entries (
 id uuid primary key default gen_random_uuid(),owner_id uuid not null references auth.users(id),
 strategy_id uuid,title text not null,symbol text,entry_kind text not null,
 case_state jsonb not null,product_fields jsonb not null,client_request_id uuid not null,
 revision integer not null default 1,created_at timestamptz not null default now(),updated_at timestamptz not null default now(),
 unique(id,owner_id),unique(owner_id,client_request_id),
 check(jsonb_typeof(product_fields)='object'),check(jsonb_typeof(case_state)='object'),
 check(product_fields->>'status' in ('Idea','Active','Closed','Cancelled','Missed')),
 check(product_fields->>'asset_class' in ('FX','Indices','Commodities','Crypto','Stocks','Futures','Unknown')),
 check(product_fields->>'direction' in ('Long','Short','Unknown')),
 check(product_fields->>'setup_type' in ('Breakout','Pullback/Retest','Reversal','Range','Trend continuation','News/Event','Other','Unknown')),
 check(jsonb_typeof(product_fields->'user_note_simple')='array'),
 check(jsonb_array_length(product_fields->'user_note_simple')<=3),
 check(jsonb_typeof(product_fields->'ai_note_simple')='array'),
 check(jsonb_array_length(product_fields->'ai_note_simple')<=3)
);
create table tj_development.journal_case_events (
 id uuid primary key default gen_random_uuid(),owner_id uuid not null references auth.users(id),
 entry_id uuid not null,action text not null,payload jsonb not null,resulting_revision integer not null,
 client_request_id text not null,created_at timestamptz not null default now(),
 foreign key(entry_id,owner_id) references tj_development.journal_entries(id,owner_id),unique(owner_id,client_request_id)
);
create table tj_development.journal_gateway_config (
 id integer primary key check(id=1),used_oauth_codes jsonb not null default '{}'
);
insert into tj_development.journal_gateway_config(id) values(1);
create table tj_development.journal_gateway_rate_limits (
 owner_id uuid primary key references auth.users(id),window_start timestamptz not null,requests integer not null
);
create index tj_dev_entries_owner_created on tj_development.journal_entries(owner_id,created_at desc,id);
create index tj_dev_events_owner_entry on tj_development.journal_case_events(owner_id,entry_id,created_at);
create index tj_dev_strategies_owner on tj_development.journal_strategies(owner_id);
create trigger tj_dev_events_immutable before update or delete on tj_development.journal_case_events
 for each row execute function public.journal_immutable();
do $$ declare t text;begin
 foreach t in array array['journal_entries','journal_strategies','journal_case_events','journal_gateway_config','journal_gateway_rate_limits'] loop
  execute format('alter table tj_development.%I enable row level security',t);
  execute format('revoke all on tj_development.%I from public,anon,authenticated',t);
 end loop;
 foreach t in array array['journal_entries','journal_strategies','journal_case_events'] loop
  execute format('grant select on tj_development.%I to authenticated',t);
  execute format('create policy %I on tj_development.%I for select to authenticated using ((select auth.uid())=owner_id)',t||'_owner',t);
 end loop;
end $$;
-- Internal guard: native Auth membership is checked against the unchanged
-- existing bridge links, not editable user metadata or a caller-supplied owner.
create function tj_development.require_owner() returns uuid
language plpgsql security definer set search_path='' as $$
declare owner uuid:=auth.uid();n integer;begin
 if owner is null or not exists(select 1 from public.journal_chatgpt_links where owner_id=owner) then
  raise exception 'Linked journal account required' using errcode='42501';
 end if;
 insert into tj_development.journal_gateway_rate_limits(owner_id,window_start,requests)
 values(owner,date_trunc('minute',now()),1) on conflict(owner_id) do update set
  requests=case when tj_development.journal_gateway_rate_limits.window_start=date_trunc('minute',now())
   then tj_development.journal_gateway_rate_limits.requests+1 else 1 end,
  window_start=date_trunc('minute',now()) returning requests into n;
 if n>120 then raise exception 'Development request limit reached' using errcode='54000';end if;
 return owner;
end $$;
revoke all on function tj_development.require_owner() from public,anon,authenticated;

create view tj_development.tj_trades with(security_invoker=true) as
 select e.id::text||':'||coalesce(p->>'id','idea') as id,e.id as case_id,(p->>'id')::uuid as position_id,
 e.owner_id,e.revision,e.created_at,e.updated_at,
 case when p is null then coalesce(e.product_fields->>'status','Idea')
      when p->>'status' in ('closed','reviewed') then 'Closed' else 'Active' end as status,
 coalesce(p->>'symbol',e.symbol) as instrument,e.product_fields->>'asset_class' as asset_class,
 e.product_fields->>'direction' as direction,e.strategy_id,e.product_fields->'strategy'->>'name' as strategy_name,
 e.product_fields->>'setup_type' as setup_type,e.product_fields->>'analysis_timeframe' as analysis_timeframe,
 e.product_fields->>'entry_timeframe' as entry_timeframe,e.product_fields->>'session' as session,
 e.product_fields->>'entry' as entry,e.product_fields->>'stop' as stop,e.product_fields->'targets' as targets,
 e.product_fields->>'exit' as exit,e.product_fields->>'planned_rr' as planned_rr,
 e.product_fields->>'opened_at' as opened_at,e.product_fields->>'closed_at' as closed_at,
 e.product_fields->>'user_note_raw' as user_note_raw,e.product_fields->'user_note_simple' as user_note_simple,
 e.product_fields->'ai_note_simple' as ai_note_simple,e.product_fields->'drawing' as drawing,
 e.product_fields->'tags' as tags,e.product_fields->'confidence' as confidence,
 e.product_fields->'image_refs' as image_refs
 from tj_development.journal_entries e
 left join lateral jsonb_array_elements(e.case_state->'positions') p on true;
revoke all on tj_development.tj_trades from public,anon;
grant select on tj_development.tj_trades to authenticated;

-- Explicit narrowly-scoped SECURITY DEFINER entrypoints are required to read the
-- private development schema via the existing public Data API. Each resolves Auth
-- identity internally and filters every record; there is no arbitrary SQL/owner.
create function public.tj_slice_start() returns jsonb
language plpgsql security definer set search_path='' as $$
declare owner uuid:=tj_development.require_owner();begin
 return jsonb_build_object('owner_id',owner,'connected',true,'environment','development',
 'open_count',(select count(*) from tj_development.tj_trades where owner_id=owner and status='Active'),
 'strategies',coalesce((select jsonb_agg(s) from (
  select id,name,version from public.journal_strategies where owner_id=owner and not archived
  union all select id,name,version from tj_development.journal_strategies where owner_id=owner
 )s),'[]'::jsonb),
 'instruments',coalesce((select jsonb_agg(jsonb_build_object('symbol',symbol,'asset_class',asset_class,'aliases',aliases))
 from public.journal_instruments where owner_id=owner),'[]'::jsonb));
end $$;
create function public.tj_slice_list() returns jsonb
language plpgsql security definer set search_path='' as $$
declare owner uuid:=tj_development.require_owner();begin
 return jsonb_build_object('environment','development','items',coalesce((select jsonb_agg(to_jsonb(t)-'owner_id') from
 (select * from tj_development.tj_trades where owner_id=owner order by created_at desc,id limit 100)t),'[]'::jsonb));
end $$;
create function public.tj_slice_consume_code(p_jti uuid,p_expires_at timestamptz) returns boolean
language plpgsql security definer set search_path='' as $$
declare owner uuid:=tj_development.require_owner();codes jsonb;k text:=owner::text||':'||p_jti::text;begin
 if p_expires_at<now() or p_expires_at>now()+interval '2 minutes' then raise exception 'Expired code' using errcode='22023';end if;
 select coalesce(jsonb_object_agg(key,value),'{}'::jsonb) into codes from
 jsonb_each((select used_oauth_codes from tj_development.journal_gateway_config where id=1 for update))
 where (value#>>'{}')::timestamptz>now();
 if codes?k then raise exception 'Code already used' using errcode='23505';end if;
 update tj_development.journal_gateway_config set used_oauth_codes=codes||jsonb_build_object(k,p_expires_at) where id=1;
 return true;
end $$;
create function public.tj_slice_send(p_request_id uuid,p_card jsonb,p_confirmed boolean default false) returns jsonb
language plpgsql security definer set search_path='' as $$
declare owner uuid:=tj_development.require_owner();existing tj_development.journal_entries;
 strategy uuid;entry_id uuid;position_id uuid;state jsonb;position jsonb;status text;begin
 if p_confirmed is distinct from true then raise exception 'Send confirmation required' using errcode='23514';end if;
 if jsonb_typeof(p_card) is distinct from 'object' or p_card->>'request_id' is distinct from p_request_id::text
  or coalesce(length(trim(p_card->>'title')),0)=0 or length(p_card->>'title')>300
  or coalesce(length(p_card->>'user_note_raw'),0)>30000 then raise exception 'Invalid card' using errcode='23514';end if;
 status=p_card->>'status';
 if status not in ('Idea','Active','Closed','Cancelled','Missed') then raise exception 'Invalid status' using errcode='23514';end if;
 if status in ('Active','Closed') and coalesce((p_card->>'trade_taken')::boolean,false) is not true then
  raise exception 'Actual execution confirmation required' using errcode='23514';end if;
 perform pg_advisory_xact_lock(hashtextextended(owner::text||':'||p_request_id::text,0));
 select * into existing from tj_development.journal_entries where owner_id=owner and client_request_id=p_request_id;
 if found then
  if existing.case_state->'original_capture'<>p_card then raise exception 'Changed retry payload' using errcode='23505';end if;
  return jsonb_build_object('entry_id',existing.id,'trade_id',existing.id::text||':'||coalesce(existing.case_state->'positions'->0->>'id','idea'),
   'revision',existing.revision,'duplicate',true,'environment','development');
 end if;
 strategy=(p_card->'strategy'->>'id')::uuid;
 if strategy is not null and not exists(select 1 from public.journal_strategies where id=strategy and owner_id=owner)
  and not exists(select 1 from tj_development.journal_strategies where id=strategy and owner_id=owner) then
  raise exception 'Strategy unavailable for this account' using errcode='42501';end if;
 if strategy is null and p_card->'strategy'->>'proposed'='true' then
  select id into strategy from tj_development.journal_strategies where owner_id=owner
   and lower(regexp_replace(name,'[^[:alnum:]]','','g'))=lower(regexp_replace(p_card->'strategy'->>'name','[^[:alnum:]]','','g')) limit 1;
  if strategy is null then
   insert into tj_development.journal_strategies(owner_id,name,original_explanation)
   values(owner,p_card->'strategy'->>'name',coalesce(p_card->'strategy'->>'original_explanation',p_card->'strategy'->>'name')) returning id into strategy;
  end if;
 end if;
 state=jsonb_build_object('lifecycle',case status when 'Active' then 'executed' when 'Closed' then 'closed' when 'Cancelled' then 'cancelled' when 'Missed' then 'invalidated' else 'observation' end,
  'positions','[]'::jsonb,'original_capture',p_card,'observations','[]'::jsonb,'reviews','[]'::jsonb,'behaviours','[]'::jsonb,'lessons','[]'::jsonb,'plan',jsonb_build_object('entry',p_card->'entry','stop',p_card->'stop','targets',p_card->'targets'));
 if status in ('Active','Closed') then
  position_id=gen_random_uuid();position=jsonb_build_object('id',position_id,'mode','actual_executed','status',case when status='Closed' then 'closed' else 'executed' end,
   'execution_confirmed',true,'close_confirmed',status='Closed','direction',lower(p_card->>'direction'),
   'actual_entry_price',p_card->'entry','actual_entry_time',p_card->'opened_at','actual_exit_time',p_card->'closed_at',
   'initial_stop',p_card->'stop','initial_target',p_card->'targets'->0,'current_stop',p_card->'stop',
   'symbol',p_card->'instrument','strategy_version_id',strategy,'fills','[]'::jsonb,'original_execution',p_card);
  state=jsonb_set(state,'{positions}',jsonb_build_array(position));
 end if;
 insert into tj_development.journal_entries(owner_id,strategy_id,title,symbol,entry_kind,case_state,product_fields,client_request_id)
 values(owner,strategy,p_card->>'title',p_card->>'instrument',case when status in ('Active','Closed') then 'trade' else 'chart' end,state,p_card,p_request_id)
 returning id into entry_id;
 insert into tj_development.journal_case_events(owner_id,entry_id,action,payload,resulting_revision,client_request_id)
 values(owner,entry_id,'capture_confirmed',jsonb_build_object('card',p_card,'user_statement',p_card->'user_note_raw','confirmation','explicit_send'),1,'send:'||p_request_id::text);
 return jsonb_build_object('entry_id',entry_id,'trade_id',entry_id::text||':'||coalesce(position_id::text,'idea'),'revision',1,'duplicate',false,'environment','development');
end $$;
revoke all on function public.tj_slice_start(),public.tj_slice_list(),public.tj_slice_consume_code(uuid,timestamptz),public.tj_slice_send(uuid,jsonb,boolean) from public,anon;
grant execute on function public.tj_slice_start(),public.tj_slice_list(),public.tj_slice_consume_code(uuid,timestamptz),public.tj_slice_send(uuid,jsonb,boolean) to authenticated;

create table tj_development.journal_attachments (
 id uuid primary key default gen_random_uuid(),owner_id uuid not null references auth.users(id),entry_id uuid not null,
 bucket_id text not null default 'journal-slice-dev' check(bucket_id='journal-slice-dev'),object_path text not null,
 filename text not null,mime_type text not null check(mime_type in ('image/png','image/jpeg','image/webp')),
 byte_size bigint not null check(byte_size between 1 and 20971520),sha256 text not null check(sha256~'^[a-f0-9]{64}$'),
 created_at timestamptz not null default now(),foreign key(entry_id,owner_id) references tj_development.journal_entries(id,owner_id),
 unique(object_path)
);
create index tj_dev_attachments_entry on tj_development.journal_attachments(owner_id,entry_id);
alter table tj_development.journal_attachments enable row level security;
revoke all on tj_development.journal_attachments from public,anon,authenticated;
grant select on tj_development.journal_attachments to authenticated;
create policy tj_dev_attachments_owner on tj_development.journal_attachments for select to authenticated using((select auth.uid())=owner_id);
create trigger tj_dev_attachments_immutable before update or delete on tj_development.journal_attachments
 for each row execute function public.journal_immutable();
create function public.tj_slice_can_upload(p_entry_id uuid) returns boolean
language plpgsql security definer set search_path='' as $$
declare owner uuid:=tj_development.require_owner();begin
 return exists(select 1 from tj_development.journal_entries where owner_id=owner and id=p_entry_id);
end $$;
revoke all on function public.tj_slice_can_upload(uuid) from public,anon;
grant execute on function public.tj_slice_can_upload(uuid) to authenticated;
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
 values('journal-slice-dev','journal-slice-dev',false,20971520,array['image/png','image/jpeg','image/webp']);
create policy tj_dev_image_read on storage.objects for select to authenticated using(
 bucket_id='journal-slice-dev' and (storage.foldername(name))[1]=(select auth.uid())::text
);
create policy tj_dev_image_insert on storage.objects for insert to authenticated with check(
 bucket_id='journal-slice-dev' and (storage.foldername(name))[1]=(select auth.uid())::text
 and public.tj_slice_can_upload(((storage.foldername(name))[2])::uuid)
);
-- No overwrite or delete policies: original test evidence is retained privately.
create function public.tj_slice_attach(p_entry_id uuid,p_object_path text,p_sha256 text,p_filename text,p_mime_type text,p_byte_size bigint,p_file_id text default null)
 returns jsonb language plpgsql security definer set search_path='' as $$
declare owner uuid:=tj_development.require_owner();r tj_development.journal_entries;a tj_development.journal_attachments;refs jsonb;begin
 select * into r from tj_development.journal_entries where owner_id=owner and id=p_entry_id for update;
 if not found then raise exception 'Development case unavailable' using errcode='42501';end if;
 if p_sha256!~'^[a-f0-9]{64}$' or p_object_path!~('^'||owner::text||'/'||p_entry_id::text||'/'||p_sha256||'\.(png|jpg|webp)$')
 or length(p_filename)>200 or p_byte_size not between 1 and 20971520
 or p_mime_type not in ('image/png','image/jpeg','image/webp') then raise exception 'Invalid original image metadata' using errcode='23514';end if;
 if not exists(select 1 from storage.objects where bucket_id='journal-slice-dev' and name=p_object_path
  and (metadata->>'size')::bigint=p_byte_size and metadata->>'mimetype'=p_mime_type) then
  raise exception 'Private original object not present with matching metadata' using errcode='23514';end if;
 select * into a from tj_development.journal_attachments where owner_id=owner and object_path=p_object_path;
 if found then return jsonb_build_object('stored',true,'duplicate',true,'attachment_id',a.id,'entry_id',p_entry_id);end if;
 insert into tj_development.journal_attachments(owner_id,entry_id,object_path,filename,mime_type,byte_size,sha256)
 values(owner,p_entry_id,p_object_path,p_filename,p_mime_type,p_byte_size,p_sha256) returning * into a;
 select coalesce(jsonb_agg(v),'[]'::jsonb) into refs from jsonb_array_elements(coalesce(r.product_fields->'image_refs','[]'::jsonb))v
 where p_file_id is null or v->>'file_id' is distinct from p_file_id;
 refs=refs||jsonb_build_array(jsonb_build_object('id',a.id,'file_id',p_file_id,'file_name',p_filename,'mime_type',p_mime_type,'byte_size',p_byte_size,
  'sha256',p_sha256,'object_path',p_object_path,'status','stored','checksum_source','uploading_client'));
 update tj_development.journal_entries set product_fields=jsonb_set(product_fields,'{image_refs}',refs),revision=revision+1,updated_at=now()
 where id=p_entry_id and owner_id=owner returning * into r;
 insert into tj_development.journal_case_events(owner_id,entry_id,action,payload,resulting_revision,client_request_id)
 values(owner,p_entry_id,'original_image_attached',jsonb_build_object('attachment_id',a.id,'sha256',p_sha256,'original_capture_preserved',true),r.revision,'image:'||a.id::text);
 return jsonb_build_object('stored',true,'duplicate',false,'attachment_id',a.id,'entry_id',p_entry_id,'revision',r.revision);
end $$;
revoke all on function public.tj_slice_attach(uuid,text,text,text,text,bigint,text) from public,anon;
grant execute on function public.tj_slice_attach(uuid,text,text,text,text,bigint,text) to authenticated;
