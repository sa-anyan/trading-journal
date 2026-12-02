-- Additive reconciliation: journal_entries are the canonical journal cases.
-- Legacy imports, old entry facts and all original attachments remain intact.
alter table public.sessions add column if not exists pnl_currency varchar(3);
create table public.journal_preferences (
 owner_id uuid primary key references auth.users(id), timezone text not null default 'UTC',
 default_currency text check(default_currency ~ '^[A-Z]{3}$'), preferences jsonb not null default '{}'
);
create table public.journal_accounts (
 id uuid primary key default gen_random_uuid(), owner_id uuid not null default auth.uid() references auth.users(id),
 name text not null, broker text, account_type text not null default 'personal',
 currency text not null check(currency ~ '^[A-Z]{3}$'), initial_capital numeric check(initial_capital > 0),
 rule_definition jsonb not null default '{}', rule_version text, rule_effective_at timestamptz,
 status text not null default 'active' check(status in ('active','inactive','archived')),
 client_request_id text, created_at timestamptz not null default now(), unique(id,owner_id), unique(owner_id,name), unique(owner_id,client_request_id)
);
create table public.journal_instruments (
 id uuid primary key default gen_random_uuid(), owner_id uuid not null default auth.uid() references auth.users(id),
 symbol text not null, broker text not null, aliases text[] not null default '{}', asset_class text,
 quote_currency text check(quote_currency ~ '^[A-Z]{3}$'), contract_multiplier numeric check(contract_multiplier > 0),
 tick_size numeric check(tick_size > 0), pip_size numeric check(pip_size > 0),
 specification_source text not null, effective_at timestamptz not null,
 client_request_id text, created_at timestamptz not null default now(), unique(id,owner_id), unique(owner_id,symbol,broker,effective_at), unique(owner_id,client_request_id)
);
create table public.journal_account_snapshots (
 id uuid primary key default gen_random_uuid(), owner_id uuid not null default auth.uid() references auth.users(id),
 account_id uuid not null, observed_at timestamptz, captured_at timestamptz not null default now(),
 balance numeric, equity numeric, unrealised_pnl numeric, realised_pnl numeric,
 statistics jsonb not null default '{}', source text not null,
 source_asset_id uuid, client_request_id text not null,
 foreign key(account_id,owner_id) references public.journal_accounts(id,owner_id),
 unique(owner_id,client_request_id)
);
alter table public.journal_entries
 add column account_id uuid,
 add column instrument_id uuid,
 add column case_state jsonb not null default '{"lifecycle":"observation","positions":[],"observations":[],"reviews":[],"behaviours":[],"lessons":[],"hypotheses":[],"plan":null,"clarifications":{},"provenance":{}}',
 add constraint journal_entry_account foreign key(account_id,owner_id) references public.journal_accounts(id,owner_id),
 add constraint journal_entry_instrument foreign key(instrument_id,owner_id) references public.journal_instruments(id,owner_id),
 add constraint journal_case_state_object check(jsonb_typeof(case_state) = 'object');
alter table public.journal_entries add column search_document tsvector generated always as
 (to_tsvector('simple',coalesce(title,'') || ' ' || coalesce(notes,'') || ' ' || coalesce(symbol,'') || ' ' || case_state::text)) stored;

alter table public.journal_strategies add column original_explanation text,
 add column version_status text not null default 'locked' check(version_status in ('draft','locked','retired')),
 add column provenance jsonb not null default '{}';

create table public.journal_case_events (
 id uuid primary key default gen_random_uuid(), owner_id uuid not null references auth.users(id),
 entry_id uuid not null, action text not null, payload jsonb not null,
 resulting_revision integer not null, client_request_id text not null,
 observed_at timestamptz, created_at timestamptz not null default now(),
 foreign key(entry_id,owner_id) references public.journal_entries(id,owner_id),
 unique(owner_id,client_request_id), unique(id,entry_id,owner_id)
);
create index journal_case_events_entry_idx on public.journal_case_events(entry_id,owner_id,created_at,id);
create index journal_case_events_owner_idx on public.journal_case_events(owner_id,created_at);
create index journal_accounts_owner_idx on public.journal_accounts(owner_id);
create index journal_instruments_owner_idx on public.journal_instruments(owner_id,symbol);
create index journal_snapshots_account_idx on public.journal_account_snapshots(account_id,owner_id,observed_at desc);
create index journal_snapshots_owner_idx on public.journal_account_snapshots(owner_id);
create index journal_entries_account_idx on public.journal_entries(account_id,owner_id);
create index journal_entries_instrument_idx on public.journal_entries(instrument_id,owner_id);
create index journal_entries_search_idx on public.journal_entries using gin(search_document);

alter table public.journal_attachments add column asset_role text not null default 'original_chart'
 check(asset_role in ('original_chart','original_position','original_account','schematic','annotation','outcome','supporting_evidence')),
 add column sha256 text check(sha256 ~ '^[a-f0-9]{64}$'),
 add column capture_time timestamptz, add column related_event_id uuid,
 add constraint journal_attachment_event foreign key(related_event_id,entry_id,owner_id) references public.journal_case_events(id,entry_id,owner_id);
create index journal_attachment_event_idx on public.journal_attachments(related_event_id,entry_id,owner_id);
alter table public.journal_account_snapshots add constraint journal_snapshot_asset foreign key(source_asset_id) references public.journal_attachments(id);
alter table public.journal_attachments add constraint journal_attachment_owner_unique unique(id,owner_id);
alter table public.journal_account_snapshots drop constraint journal_snapshot_asset;
alter table public.journal_account_snapshots add constraint journal_snapshot_asset foreign key(source_asset_id,owner_id) references public.journal_attachments(id,owner_id);

-- Freeze a baseline without promoting any historical drawing or reported price
-- into a confirmed execution. Each existing source record remains retrievable.
insert into public.journal_case_events(owner_id,entry_id,action,payload,resulting_revision,client_request_id)
 select owner_id,id,'legacy_snapshot',jsonb_build_object('original_record',to_jsonb(e),'provenance','legacy_record_unclassified'),revision,'baseline:'||id::text
 from public.journal_entries e;

create function public.journal_immutable() returns trigger language plpgsql security invoker set search_path='' as $$
begin raise exception 'Append-only record: use a correction event' using errcode='23514'; end $$;
revoke execute on function public.journal_immutable() from public,anon,authenticated;
create trigger journal_events_immutable before update or delete on public.journal_case_events for each row execute function public.journal_immutable();
create trigger journal_analyses_immutable before update or delete on public.journal_analyses for each row execute function public.journal_immutable();
create trigger journal_snapshots_immutable before update or delete on public.journal_account_snapshots for each row execute function public.journal_immutable();

create function public.journal_guard_strategy() returns trigger language plpgsql security invoker set search_path='' as $$
begin
 if old.version_status <> 'draft' and
   (new.name,new.version,new.rules,new.description,new.original_explanation,new.provenance) is distinct from
   (old.name,old.version,old.rules,old.description,old.original_explanation,old.provenance)
 then raise exception 'Locked strategy definitions require a new version' using errcode='23514'; end if;
 if old.version_status <> 'draft' and new.version_status='draft' then
   raise exception 'Locked versions cannot return to draft' using errcode='23514'; end if;
 return new;
end $$;
revoke execute on function public.journal_guard_strategy() from public,anon,authenticated;
create trigger journal_strategy_lock before update on public.journal_strategies for each row execute function public.journal_guard_strategy();

create function public.journal_audit_entry() returns trigger language plpgsql security invoker set search_path='' as $$
begin
 if new.case_state is distinct from old.case_state and coalesce(current_setting('journal.domain_commit',true),'') <> '1' then
  raise exception 'Case lifecycle changes require an event transaction' using errcode='23514';
 end if;
 if coalesce(current_setting('journal.domain_commit',true),'') <> '1' then
  insert into public.journal_case_events(owner_id,entry_id,action,payload,resulting_revision,client_request_id)
  values(new.owner_id,new.id,'metadata_update',jsonb_build_object('before',to_jsonb(old),'after',to_jsonb(new)),new.revision,'metadata:'||gen_random_uuid()::text);
 end if;
 return new;
end $$;
revoke execute on function public.journal_audit_entry() from public,anon,authenticated;
create trigger journal_entry_audit after update on public.journal_entries for each row execute function public.journal_audit_entry();
create function public.journal_guard_case_insert() returns trigger language plpgsql security invoker set search_path='' as $$
begin
 if coalesce(new.case_state->>'lifecycle','') <> 'observation' or jsonb_typeof(new.case_state->'positions') is distinct from 'array' or new.case_state->'positions' <> '[]'::jsonb then
  raise exception 'Create an observation first; executions require confirmed events' using errcode='23514';
 end if; return new;
end $$;
revoke execute on function public.journal_guard_case_insert() from public,anon,authenticated;
create trigger journal_entry_insert_guard before insert on public.journal_entries for each row execute function public.journal_guard_case_insert();
-- Native updates to legacy metadata now need to go through the authenticated gateway.
revoke update,delete on public.journal_entries from authenticated;
-- Native clients read their records through RLS; writes use the membership-checked gateway.
-- This also prevents arbitrary public Auth signups from creating journal/storage resources.
revoke insert on public.journal_entries from authenticated;
revoke insert,update,delete on public.journal_strategies,public.journal_analyses,public.journal_attachments from authenticated;

create function public.journal_commit_case_event(p_owner_id uuid,p_entry_id uuid,p_expected_revision integer,
 p_request_id text,p_event jsonb,p_next_state jsonb) returns jsonb
language plpgsql security invoker set search_path='' as $$
declare current_record public.journal_entries; existing public.journal_case_events; event_id uuid;
begin
 select * into current_record from public.journal_entries where id=p_entry_id and owner_id=p_owner_id for update;
 if not found then raise exception 'Case not found' using errcode='P0002'; end if;
 select * into existing from public.journal_case_events where owner_id=p_owner_id and client_request_id=p_request_id;
 if found then
  if existing.entry_id<>p_entry_id or existing.payload<>p_event then raise exception 'Idempotency conflict' using errcode='23505'; end if;
  return jsonb_build_object('success',true,'duplicate',true,'event_id',existing.id,'entry_id',p_entry_id,'revision',current_record.revision,'lifecycle_status',current_record.case_state->>'lifecycle');
 end if;
 if current_record.revision<>p_expected_revision then raise exception 'Stale revision' using errcode='40001'; end if;
 if coalesce(p_next_state->>'lifecycle','') not in ('observation','watching','planned','pending_execution','executed','partially_closed','managing','closed','cancelled','invalidated','reviewed','archived')
   or jsonb_typeof(p_next_state->'positions') is distinct from 'array' then raise exception 'Invalid case projection' using errcode='23514'; end if;
 if p_event->>'action'='confirm_execution' and coalesce(p_event->'data'->>'user_confirmed','false')<>'true' then
   raise exception 'Execution confirmation required' using errcode='23514'; end if;
 if current_record.case_state->>'lifecycle' in ('closed','reviewed','archived') and p_next_state->>'lifecycle' in ('executed','planned','pending_execution') then
   raise exception 'Closed case cannot reopen' using errcode='23514'; end if;
 perform set_config('journal.domain_commit','1',true);
 update public.journal_entries set case_state=p_next_state where id=p_entry_id and owner_id=p_owner_id returning * into current_record;
 insert into public.journal_case_events(owner_id,entry_id,action,payload,resulting_revision,client_request_id,observed_at)
 values(p_owner_id,p_entry_id,p_event->>'action',p_event,current_record.revision,p_request_id,(p_event->>'observed_at')::timestamptz) returning id into event_id;
 perform set_config('journal.domain_commit','0',true);
 return jsonb_build_object('success',true,'duplicate',false,'event_id',event_id,'entry_id',p_entry_id,'revision',current_record.revision,'lifecycle_status',p_next_state->>'lifecycle');
end $$;
revoke execute on function public.journal_commit_case_event(uuid,uuid,integer,text,jsonb,jsonb) from public,anon,authenticated;
grant execute on function public.journal_commit_case_event(uuid,uuid,integer,text,jsonb,jsonb) to service_role;

create table public.journal_strategy_events (
 id uuid primary key default gen_random_uuid(),owner_id uuid not null references auth.users(id),strategy_id uuid not null,
 client_request_id text not null,payload jsonb not null,created_at timestamptz not null default now(),
 foreign key(strategy_id,owner_id) references public.journal_strategies(id,owner_id),unique(owner_id,client_request_id)
);
create index journal_strategy_events_owner_idx on public.journal_strategy_events(owner_id,strategy_id,created_at);
create trigger journal_strategy_events_immutable before update or delete on public.journal_strategy_events for each row execute function public.journal_immutable();
create function public.journal_strategy_command(p_owner_id uuid,p_request_id text,p_action text,p_strategy_id uuid,p_expected_revision integer,p_definition jsonb)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare existing public.journal_strategy_events;r public.journal_strategies;payload jsonb;
begin
 payload=jsonb_build_object('action',p_action,'strategy_id',p_strategy_id,'definition',p_definition);
 -- Serialise all commands for one owner, including concurrent creation retries.
 perform pg_advisory_xact_lock(hashtextextended(p_owner_id::text,0));
 select * into existing from public.journal_strategy_events where owner_id=p_owner_id and client_request_id=p_request_id;
 if found then
  if existing.payload<>payload then raise exception 'Idempotency conflict' using errcode='23505'; end if;
  select * into r from public.journal_strategies where id=existing.strategy_id and owner_id=p_owner_id;
  return jsonb_build_object('success',true,'duplicate',true,'record',to_jsonb(r));
 end if;
 if p_action='create_draft' then
  if nullif(trim(p_definition->>'name'),'') is null or nullif(trim(p_definition->>'version'),'') is null or nullif(trim(p_definition->>'original_explanation'),'') is null then
   raise exception 'Name, version and original user explanation required' using errcode='23514'; end if;
  insert into public.journal_strategies(owner_id,name,version,description,rules,original_explanation,provenance,version_status)
   values(p_owner_id,p_definition->>'name',p_definition->>'version',coalesce(p_definition->>'description',''),coalesce(p_definition->'rules','{}'::jsonb),p_definition->>'original_explanation',coalesce(p_definition->'provenance','{}'::jsonb),'draft') returning * into r;
 elsif p_action in ('update_draft','lock') then
  select * into r from public.journal_strategies where id=p_strategy_id and owner_id=p_owner_id for update;
  if not found then raise exception 'Strategy not found' using errcode='P0002'; end if;
  if r.revision<>p_expected_revision then raise exception 'Stale revision' using errcode='40001'; end if;
  if r.version_status<>'draft' then raise exception 'Only drafts can be edited or locked' using errcode='23514'; end if;
  update public.journal_strategies set
   description=coalesce(p_definition->>'description',description),rules=coalesce(p_definition->'rules',rules),
   original_explanation=coalesce(p_definition->>'original_explanation',original_explanation),provenance=coalesce(p_definition->'provenance',provenance),
   version_status=case when p_action='lock' then 'locked' else 'draft' end
   where id=p_strategy_id and owner_id=p_owner_id returning * into r;
 else raise exception 'Unknown strategy command' using errcode='23514'; end if;
 insert into public.journal_strategy_events(owner_id,strategy_id,client_request_id,payload) values(p_owner_id,r.id,p_request_id,payload);
 return jsonb_build_object('success',true,'duplicate',false,'record',to_jsonb(r));
end $$;
revoke execute on function public.journal_strategy_command(uuid,text,text,uuid,integer,jsonb) from public,anon,authenticated;
grant execute on function public.journal_strategy_command(uuid,text,text,uuid,integer,jsonb) to service_role;

-- RLS reads for the same signed-in user in Streamlit; service-role writes remain
-- strictly owner-scoped in the gateway. No second identity or financial store.
do $$ declare t text; begin
 foreach t in array array['journal_preferences','journal_accounts','journal_instruments','journal_account_snapshots','journal_case_events','journal_strategy_events'] loop
  execute format('alter table public.%I enable row level security',t);
  execute format('revoke all on public.%I from public,anon,authenticated',t);
  execute format('grant select on public.%I to authenticated',t);
  execute format('grant select,insert,update,delete on public.%I to service_role',t);
  execute format('create policy %I on public.%I for select to authenticated using ((select auth.uid())=owner_id)',t||'_owner',t);
 end loop;
end $$;

create view public.journal_verified_positions with (security_invoker=true) as
 select e.owner_id,e.id as entry_id,e.strategy_id,e.symbol,p as position
 from public.journal_entries e cross join lateral jsonb_array_elements(e.case_state->'positions') p
 where p->>'mode'='actual_executed' and p->'metrics'->>'verified_performance_eligible'='true';
revoke all on public.journal_verified_positions from public,anon;
grant select on public.journal_verified_positions to authenticated,service_role;

create or replace function public.journal_gateway_summary(p_owner_id uuid)
returns jsonb language sql stable security invoker set search_path='' as $$
select jsonb_build_object(
 'entries',(select count(*) from public.journal_entries where owner_id=p_owner_id),
 'drafts',(select count(*) from public.journal_entries where owner_id=p_owner_id and status='draft'),
 'strategies',(select count(*) from public.journal_strategies where owner_id=p_owner_id and not archived),
 'screenshots',(select count(*) from public.journal_attachments where owner_id=p_owner_id),
 'analyses',(select count(*) from public.journal_analyses where owner_id=p_owner_id),
 'open_positions',(select count(*) from public.journal_entries e cross join lateral jsonb_array_elements(e.case_state->'positions') p where e.owner_id=p_owner_id and p->>'status' in ('executed','managing','partially_closed')),
 'confirmed_trade_pnl_by_currency',coalesce((select jsonb_agg(t) from (
  select position->'metrics'->>'currency' as currency,count(*) as trades,
   sum((position->'metrics'->>'net_realised_pnl')::numeric) as net_pnl,
   count(*) filter(where (position->'metrics'->>'net_realised_pnl')::numeric>0)::numeric/count(*)*100 as win_rate
  from public.journal_verified_positions where owner_id=p_owner_id
  group by position->'metrics'->>'currency'
 ) t),'[]'::jsonb)
); $$;

create or replace function public.journal_dashboard()
returns jsonb language sql stable security invoker set search_path='' as $$
select jsonb_build_object(
 'entries',(select count(*) from public.journal_entries),
 'drafts',(select count(*) from public.journal_entries where status='draft'),
 'strategies',(select count(*) from public.journal_strategies where not archived),
 'screenshots',(select count(*) from public.journal_attachments),
 'analyses',(select count(*) from public.journal_analyses),
 'confirmed_trade_pnl_by_currency',coalesce((select jsonb_agg(t) from (
  select position->'metrics'->>'currency' as currency,count(*) as trades,sum((position->'metrics'->>'net_realised_pnl')::numeric) as net_pnl
  from public.journal_verified_positions group by position->'metrics'->>'currency'
 ) t),'[]'::jsonb)
); $$;

create table public.journal_gateway_rate_limits (
 owner_id uuid primary key references auth.users(id),window_start timestamptz not null,requests integer not null
);
alter table public.journal_gateway_rate_limits enable row level security;
revoke all on public.journal_gateway_rate_limits from public,anon,authenticated;
grant select,insert,update on public.journal_gateway_rate_limits to service_role;
create function public.journal_take_rate_limit(p_owner_id uuid) returns boolean
language plpgsql security invoker set search_path='' as $$
declare n integer; begin
 insert into public.journal_gateway_rate_limits(owner_id,window_start,requests) values(p_owner_id,date_trunc('minute',now()),1)
 on conflict(owner_id) do update set
  requests=case when public.journal_gateway_rate_limits.window_start=date_trunc('minute',now()) then public.journal_gateway_rate_limits.requests+1 else 1 end,
  window_start=date_trunc('minute',now()) returning requests into n;
 return n<=120;
end $$;
revoke execute on function public.journal_take_rate_limit(uuid) from public,anon,authenticated;
grant execute on function public.journal_take_rate_limit(uuid) to service_role;

create table public.journal_attachment_attempts (
 id uuid primary key default gen_random_uuid(),attempt_id uuid not null,owner_id uuid not null references auth.users(id),
 entry_id uuid not null,sha256 text not null check(sha256 ~ '^[a-f0-9]{64}$'),
 status text not null check(status in ('pending','stored','failed')),error_code text,
 metadata jsonb not null default '{}',created_at timestamptz not null default now(),
 foreign key(entry_id,owner_id) references public.journal_entries(id,owner_id),unique(attempt_id,status)
);
create index journal_attachment_attempts_entry_idx on public.journal_attachment_attempts(owner_id,entry_id,created_at desc);
alter table public.journal_attachment_attempts enable row level security;
revoke all on public.journal_attachment_attempts from public,anon,authenticated;
grant select on public.journal_attachment_attempts to authenticated;
grant select,insert on public.journal_attachment_attempts to service_role;
create policy journal_attachment_attempts_owner on public.journal_attachment_attempts for select to authenticated using((select auth.uid())=owner_id);
create trigger journal_attachment_attempts_immutable before update or delete on public.journal_attachment_attempts for each row execute function public.journal_immutable();

create index journal_analyses_search_idx on public.journal_analyses using gin(to_tsvector('simple',summary || ' ' || observations::text));
create function public.journal_search_cases(p_owner_id uuid,p_query text,p_filters jsonb,p_limit integer,p_offset integer)
returns setof public.journal_entries language sql stable security invoker set search_path='' as $$
 select e.* from public.journal_entries e where e.owner_id=p_owner_id
 and (nullif(p_filters->>'symbol','') is null or e.symbol=p_filters->>'symbol')
 and (nullif(p_filters->>'strategy_id','') is null or e.strategy_id=(p_filters->>'strategy_id')::uuid)
 and (nullif(p_filters->>'account_id','') is null or e.account_id=(p_filters->>'account_id')::uuid)
 and (nullif(p_filters->>'lifecycle','') is null or e.case_state->>'lifecycle'=p_filters->>'lifecycle')
 and (nullif(p_filters->>'from','') is null or e.occurred_at>=(p_filters->>'from')::timestamptz)
 and (nullif(p_filters->>'to','') is null or e.occurred_at<=(p_filters->>'to')::timestamptz)
 and (nullif(trim(p_query),'') is null or e.search_document @@ websearch_to_tsquery('simple',p_query)
   or exists(select 1 from public.journal_analyses a where a.entry_id=e.id and a.owner_id=p_owner_id
    and to_tsvector('simple',a.summary || ' ' || a.observations::text) @@ websearch_to_tsquery('simple',p_query)))
 order by e.updated_at desc,e.id limit least(greatest(p_limit,1),100) offset least(greatest(p_offset,0),10000)
$$;
revoke execute on function public.journal_search_cases(uuid,text,jsonb,integer,integer) from public,anon,authenticated;
grant execute on function public.journal_search_cases(uuid,text,jsonb,integer,integer) to service_role;
