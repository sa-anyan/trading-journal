-- Screenshot journal foundation. Existing CSV-backed tables remain available
-- to the Streamlit app. The one-time, owner-authorised data reset is separate.

create table public.journal_strategies (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid() references auth.users(id),
  name text not null check (length(trim(name)) between 1 and 200),
  version text not null default 'v1',
  description text not null default '',
  rules jsonb not null default '{}'::jsonb check (jsonb_typeof(rules) = 'object'),
  archived boolean not null default false,
  revision integer not null default 1,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (id, owner_id),
  unique (owner_id, name, version)
);

create table public.journal_entries (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid() references auth.users(id),
  strategy_id uuid,
  title text not null check (length(trim(title)) between 1 and 300),
  entry_kind text not null default 'chart' check (entry_kind in ('chart','trade','review')),
  status text not null default 'draft' check (status in ('draft','confirmed')),
  symbol text,
  timeframe text,
  direction text check (direction in ('long','short','neutral')),
  occurred_at timestamptz,
  entry_price numeric check (entry_price > 0),
  exit_price numeric check (exit_price > 0),
  quantity numeric check (quantity > 0),
  planned_stop_price numeric check (planned_stop_price > 0),
  target_price numeric check (target_price > 0),
  net_pnl numeric,
  pnl_currency text check (pnl_currency ~ '^[A-Z]{3}$'),
  notes text not null default '',
  tags text[] not null default '{}',
  source text not null default 'manual' check (source in ('manual','chatgpt','csv')),
  client_request_id text,
  revision integer not null default 1,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (id, owner_id),
  unique (owner_id, client_request_id),
  foreign key (strategy_id, owner_id)
    references public.journal_strategies(id, owner_id),
  check (net_pnl is null or pnl_currency is not null),
  check (status <> 'confirmed' or entry_kind <> 'trade' or
    (symbol is not null and direction is not null and direction in ('long','short') and occurred_at is not null))
);

create table public.journal_attachments (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid() references auth.users(id),
  entry_id uuid not null,
  bucket_id text not null default 'journal-charts' check (bucket_id = 'journal-charts'),
  object_path text not null,
  filename text not null,
  mime_type text not null check (mime_type in ('image/png','image/jpeg','image/webp')),
  byte_size bigint not null check (byte_size between 1 and 20971520),
  caption text not null default '',
  created_at timestamptz not null default now(),
  foreign key (entry_id, owner_id)
    references public.journal_entries(id, owner_id) on delete cascade,
  unique (bucket_id, object_path),
  check (split_part(object_path, '/', 1) = owner_id::text),
  check (split_part(object_path, '/', 2) = entry_id::text),
  check (length(split_part(object_path, '/', 3)) > 0)
);

-- Model interpretations belong here, not in confirmed execution/P&L fields.
-- Multiple analyses retain history instead of overwriting earlier reasoning.
create table public.journal_analyses (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid() references auth.users(id),
  entry_id uuid not null,
  kind text not null default 'chart_observation'
    check (kind in ('chart_observation','trade_review','strategy_review')),
  summary text not null check (length(trim(summary)) > 0),
  observations jsonb not null default '{}'::jsonb
    check (jsonb_typeof(observations) = 'object'),
  uncertainties text[] not null default '{}',
  model text,
  source text not null default 'chatgpt' check (source in ('chatgpt','manual')),
  client_request_id text,
  created_at timestamptz not null default now(),
  foreign key (entry_id, owner_id)
    references public.journal_entries(id, owner_id) on delete cascade,
  unique (owner_id, client_request_id)
);

create index journal_entries_owner_created_idx on public.journal_entries(owner_id, created_at desc, id);
create index journal_entries_strategy_owner_idx on public.journal_entries(strategy_id, owner_id);
create index journal_attachments_entry_owner_idx on public.journal_attachments(entry_id, owner_id);
create index journal_attachments_owner_idx on public.journal_attachments(owner_id);
create index journal_analyses_entry_owner_idx on public.journal_analyses(entry_id, owner_id);
create index journal_analyses_owner_idx on public.journal_analyses(owner_id);

create function public.journal_bump_revision()
returns trigger language plpgsql security invoker set search_path = '' as $$
begin
  if new.owner_id is distinct from old.owner_id then
    raise exception 'Entry ownership cannot be changed';
  end if;
  new.created_at := old.created_at;
  new.updated_at := now();
  new.revision := old.revision + 1;
  return new;
end;
$$;
revoke execute on function public.journal_bump_revision() from public, anon, authenticated;

create trigger journal_entries_revision before update on public.journal_entries
for each row execute function public.journal_bump_revision();
create trigger journal_strategies_revision before update on public.journal_strategies
for each row execute function public.journal_bump_revision();

alter table public.journal_strategies enable row level security;
alter table public.journal_entries enable row level security;
alter table public.journal_attachments enable row level security;
alter table public.journal_analyses enable row level security;

revoke all on public.journal_strategies, public.journal_entries,
  public.journal_attachments, public.journal_analyses from public, anon, authenticated;
grant select, insert, update, delete on public.journal_strategies,
  public.journal_entries, public.journal_attachments to authenticated;
grant select, insert, delete on public.journal_analyses to authenticated;
revoke update on public.journal_analyses from authenticated;

create policy journal_strategies_owner on public.journal_strategies
for all to authenticated using ((select auth.uid()) = owner_id)
with check ((select auth.uid()) = owner_id);
create policy journal_entries_owner on public.journal_entries
for all to authenticated using ((select auth.uid()) = owner_id)
with check ((select auth.uid()) = owner_id);
create policy journal_attachments_owner on public.journal_attachments
for all to authenticated using ((select auth.uid()) = owner_id)
with check ((select auth.uid()) = owner_id);
create policy journal_analyses_owner on public.journal_analyses
for all to authenticated using ((select auth.uid()) = owner_id)
with check ((select auth.uid()) = owner_id);

-- Private originals. Files are addressed by owner/entry/random-filename.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('journal-charts', 'journal-charts', false, 20971520,
  array['image/png','image/jpeg','image/webp']);

create policy journal_chart_read on storage.objects
for select to authenticated using (
  bucket_id = 'journal-charts' and
  (storage.foldername(name))[1] = (select auth.uid())::text
);
create policy journal_chart_insert on storage.objects
for insert to authenticated with check (
  bucket_id = 'journal-charts' and
  (storage.foldername(name))[1] = (select auth.uid())::text and
  exists (select 1 from public.journal_entries e where
    e.id::text = (storage.foldername(name))[2] and e.owner_id = (select auth.uid()))
);
create policy journal_chart_delete on storage.objects
for delete to authenticated using (
  bucket_id = 'journal-charts' and
  (storage.foldername(name))[1] = (select auth.uid())::text
);
-- No UPDATE policy: new screenshots receive new paths to preserve originals.

-- A small read model for future dashboard/MCP clients. RLS applies as caller.
-- Currencies are deliberately kept separate; no implicit FX conversion.
create function public.journal_dashboard()
returns jsonb language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object(
    'entries', (select count(*) from public.journal_entries),
    'drafts', (select count(*) from public.journal_entries where status = 'draft'),
    'strategies', (select count(*) from public.journal_strategies where not archived),
    'screenshots', (select count(*) from public.journal_attachments),
    'analyses', (select count(*) from public.journal_analyses),
    'confirmed_trade_pnl_by_currency', coalesce((
      select jsonb_agg(t) from (
        select pnl_currency as currency, count(*) as trades,
          sum(net_pnl) as net_pnl,
          count(*) filter (where net_pnl > 0)::numeric / count(*) * 100 as win_rate
        from public.journal_entries
        where entry_kind = 'trade' and status = 'confirmed' and net_pnl is not null
        group by pnl_currency order by pnl_currency
      ) t
    ), '[]'::jsonb)
  );
$$;
revoke execute on function public.journal_dashboard() from public, anon;
grant execute on function public.journal_dashboard() to authenticated;
