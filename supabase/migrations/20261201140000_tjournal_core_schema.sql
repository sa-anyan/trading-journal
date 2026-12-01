-- T-Journal intelligence core: schema.
--
-- Additive only. Builds on the live screenshot-journal foundation
-- (journal_strategies, journal_entries, journal_attachments, journal_analyses)
-- instead of creating a parallel data model:
--   * journal_entries      becomes the journal *case* (parent record)
--   * journal_strategies   remains the strategy *version* table, grouped by
--                          the new journal_strategy_families
--   * journal_attachments  becomes the visual-asset table (role, checksum)
--   * journal_analyses     stays append-only, gains phase/linkage
-- No existing row or column is dropped. Legacy Streamlit tables (strategies,
-- strategy_versions, sessions, trades) are untouched.
--
-- Writes from ChatGPT go through public.journal_tool() (next migration), which
-- runs as service_role and scopes every statement to the resolved owner.
-- Authenticated Data API clients get owner-scoped, read-only access to new
-- tables via RLS.

create schema if not exists journal_private;
revoke all on schema journal_private from public;
grant usage on schema journal_private to service_role;

---------------------------------------------------------------------------
-- 1. Vocabulary helpers
---------------------------------------------------------------------------

create function journal_private.provenance_values()
returns text[] language sql immutable set search_path = '' as $$
  select array['user_confirmed','user_reported','screenshot_visible','ai_inferred',
               'broker_imported','market_data_derived','strategy_default',
               'calculated','estimated','unknown']
$$;

-- A provenance map is {"field": "<source>"}; every value must be a known source.
create function journal_private.valid_provenance(p jsonb)
returns boolean language sql immutable set search_path = '' as $$
  select jsonb_typeof(p) = 'object' and not exists (
    select 1 from jsonb_each(p) e
    where jsonb_typeof(e.value) <> 'string'
       or not (e.value #>> '{}') = any (journal_private.provenance_values())
  )
$$;

create function journal_private.normalise_symbol(raw text)
returns text language sql immutable set search_path = '' as $$
  -- "OANDA:GBP/USD" -> "GBPUSD", " us oil " -> "USOIL". Exchange prefixes are
  -- dropped here; broker identity is stored separately, never guessed.
  select nullif(upper(regexp_replace(regexp_replace(coalesce(raw, ''), '^[A-Za-z0-9_]+:', ''),
                '[^A-Za-z0-9.!]', '', 'g')), '')
$$;

---------------------------------------------------------------------------
-- 2. Users, accounts, instruments
---------------------------------------------------------------------------

create table public.journal_user_profiles (
  owner_id uuid primary key references auth.users(id),
  timezone text not null default 'UTC',
  default_currency text check (default_currency ~ '^[A-Z]{3}$'),
  trading_profile jsonb not null default '{}'::jsonb check (jsonb_typeof(trading_profile) = 'object'),
  preferences jsonb not null default '{}'::jsonb check (jsonb_typeof(preferences) = 'object'),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.journal_prop_rule_sets (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id),
  provider text not null check (length(trim(provider)) between 1 and 100),
  program text not null default '',
  phase text not null default '',
  account_size numeric check (account_size > 0),
  currency text not null check (currency ~ '^[A-Z]{3}$'),
  effective_from date,
  -- {profit_target, max_daily_loss, max_loss, max_loss_type: static|trailing,
  --  daily_loss_basis: balance|equity|higher_of, min_trading_days,
  --  best_day_max_share_of_profit, reset_timezone, reset_time, notes}
  rules jsonb not null check (jsonb_typeof(rules) = 'object'),
  source_note text not null default '',
  verified_by_user boolean not null default false,
  created_at timestamptz not null default now(),
  unique (id, owner_id)
);

create table public.journal_accounts (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id),
  name text not null check (length(trim(name)) between 1 and 200),
  broker text not null default '',
  account_type text not null check (account_type in
    ('live','demo','prop_challenge','prop_verification','prop_funded','paper','replay','backtest')),
  currency text not null check (currency ~ '^[A-Z]{3}$'),
  initial_capital numeric check (initial_capital > 0),
  status text not null default 'active' check (status in ('active','passed','failed','closed','archived')),
  prop_rule_set_id uuid,
  timezone text not null default 'UTC',
  -- A label only. Never store full broker account numbers or logins.
  external_label text not null default '' check (length(external_label) <= 60),
  revision integer not null default 1,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (id, owner_id),
  unique (owner_id, name),
  foreign key (prop_rule_set_id, owner_id) references public.journal_prop_rule_sets(id, owner_id)
);

create table public.journal_instruments (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id),
  canonical_symbol text not null check (canonical_symbol = upper(canonical_symbol) and length(canonical_symbol) between 1 and 40),
  broker text not null default '',  -- '' = broker-agnostic reference
  display_name text not null default '',
  asset_class text not null default 'unknown' check (asset_class in
    ('forex','index','commodity','crypto','equity','bond','future','option','unknown')),
  market text not null default '',
  base_currency text check (base_currency ~ '^[A-Z]{3}$'),
  quote_currency text check (quote_currency ~ '^[A-Z]{3}$'),
  tick_size numeric check (tick_size > 0),
  pip_size numeric check (pip_size > 0),
  contract_size numeric check (contract_size > 0),   -- units per 1.0 lot / contract
  point_value numeric check (point_value > 0),       -- quote-currency value of a 1.0 price move per 1 lot
  spec_source text not null default 'unknown',
  spec_provenance text not null default 'unknown',
  effective_from date,
  created_at timestamptz not null default now(),
  unique (id, owner_id),
  unique (owner_id, canonical_symbol, broker),
  check (spec_provenance = any (journal_private.provenance_values()))
);

create table public.journal_instrument_aliases (
  owner_id uuid not null references auth.users(id),
  alias text not null check (alias = upper(alias)),
  broker text not null default '',
  instrument_id uuid not null,
  primary key (owner_id, alias, broker),
  foreign key (instrument_id, owner_id) references public.journal_instruments(id, owner_id) on delete cascade
);

create table public.journal_account_snapshots (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id),
  account_id uuid not null,
  observed_at timestamptz,               -- time shown on the platform, if visible
  captured_at timestamptz not null default now(),
  currency text not null check (currency ~ '^[A-Z]{3}$'),
  balance numeric,
  equity numeric,
  unrealised_pnl numeric,
  realised_pnl numeric,
  -- Visible aggregate statistics exactly as displayed (win_rate, avg_winner,
  -- profit_factor, trade_count, consistency, ...). Never expanded into trades.
  visible_stats jsonb not null default '{}'::jsonb check (jsonb_typeof(visible_stats) = 'object'),
  source_attachment_id uuid,
  provenance jsonb not null default '{}'::jsonb check (journal_private.valid_provenance(provenance)),
  notes text not null default '',
  created_at timestamptz not null default now(),
  unique (id, owner_id),
  foreign key (account_id, owner_id) references public.journal_accounts(id, owner_id)
);

---------------------------------------------------------------------------
-- 3. Strategies: families + versions (journal_strategies rows are versions)
---------------------------------------------------------------------------

create table public.journal_strategy_families (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id),
  name text not null check (length(trim(name)) between 1 and 200),
  description text not null default '',
  asset_scope text not null default '',
  status text not null default 'active' check (status in ('active','paused','retired')),
  created_at timestamptz not null default now(),
  unique (id, owner_id)
);
create unique index journal_strategy_families_name_uq
  on public.journal_strategy_families(owner_id, lower(trim(name)));

alter table public.journal_strategies
  add column family_id uuid,
  add column status text not null default 'locked'
    check (status in ('draft','locked','retired')),
  add column original_explanation text not null default '',
  add column clarifications jsonb not null default '[]'::jsonb
    check (jsonb_typeof(clarifications) = 'array'),
  add column parent_version_id uuid,
  add column change_note text not null default '',
  add column locked_at timestamptz,
  add column effective_from timestamptz;

-- Backfill: one family per distinct (owner, name). Existing versions were
-- created as fixed definitions ("changed rules require a new version"), so
-- they are treated as locked.
insert into public.journal_strategy_families (owner_id, name, description)
select distinct on (owner_id, lower(trim(name))) owner_id, trim(name), description
from public.journal_strategies
order by owner_id, lower(trim(name)), created_at;

update public.journal_strategies s
   set family_id = f.id, locked_at = coalesce(s.locked_at, s.created_at)
  from public.journal_strategy_families f
 where f.owner_id = s.owner_id and lower(trim(f.name)) = lower(trim(s.name));

alter table public.journal_strategies
  alter column family_id set not null,
  add constraint journal_strategies_family_fk foreign key (family_id, owner_id)
    references public.journal_strategy_families(id, owner_id),
  add constraint journal_strategies_parent_fk foreign key (parent_version_id, owner_id)
    references public.journal_strategies(id, owner_id);

-- Locked definitions are immutable. Only status may move locked -> retired.
create function journal_private.guard_strategy_version()
returns trigger language plpgsql set search_path = '' as $$
begin
  if old.status in ('locked','retired') then
    if new.rules is distinct from old.rules
       or new.description is distinct from old.description
       or new.original_explanation is distinct from old.original_explanation
       or new.clarifications is distinct from old.clarifications
       or new.name is distinct from old.name
       or new.version is distinct from old.version
       or new.family_id is distinct from old.family_id
       or new.parent_version_id is distinct from old.parent_version_id then
      raise exception 'Locked strategy versions are immutable; create a new version'
        using errcode = 'P0001', hint = 'STRATEGY_LOCKED';
    end if;
    if new.status = 'draft' then
      raise exception 'A locked strategy version cannot return to draft'
        using errcode = 'P0001', hint = 'STRATEGY_LOCKED';
    end if;
  end if;
  if new.status = 'locked' and old.status = 'draft' then
    new.locked_at := now();
  end if;
  return new;
end $$;
create trigger journal_strategies_guard before update on public.journal_strategies
for each row execute function journal_private.guard_strategy_version();

---------------------------------------------------------------------------
-- 4. Cases (journal_entries) and lifecycle
---------------------------------------------------------------------------

create table journal_private.lifecycle_transitions (
  from_state text not null,
  to_state text not null,
  primary key (from_state, to_state)
);
insert into journal_private.lifecycle_transitions values
  ('observation','watching'),('observation','planned'),('observation','invalidated'),
  ('observation','cancelled'),('observation','reviewed'),('observation','archived'),
  ('observation','executed'),
  ('watching','planned'),('watching','invalidated'),('watching','cancelled'),
  ('watching','reviewed'),('watching','archived'),('watching','executed'),
  ('planned','watching'),('planned','pending_execution'),('planned','executed'),
  ('planned','cancelled'),('planned','invalidated'),('planned','reviewed'),
  ('pending_execution','executed'),('pending_execution','cancelled'),('pending_execution','invalidated'),
  ('executed','managing'),('executed','partially_closed'),('executed','closed'),
  ('managing','partially_closed'),('managing','closed'),('managing','executed'),
  ('partially_closed','managing'),('partially_closed','closed'),('partially_closed','executed'),
  ('closed','reviewed'),('closed','archived'),('closed','executed'),
  ('cancelled','reviewed'),('cancelled','archived'),
  ('invalidated','reviewed'),('invalidated','archived'),
  ('reviewed','archived');
-- Note: closed -> executed exists only for a *new* separately executed
-- position in the same case (one observation, several trades). Trades
-- themselves can never be reopened; see guard_trade_status.

alter table public.journal_entries
  add column lifecycle_state text not null default 'observation' check (lifecycle_state in
    ('observation','watching','planned','pending_execution','executed','partially_closed',
     'managing','closed','cancelled','invalidated','reviewed','archived')),
  add column instrument_id uuid,
  add column account_id uuid,
  add column last_activity_at timestamptz not null default now(),
  add column data_quality jsonb not null default '{}'::jsonb check (jsonb_typeof(data_quality) = 'object'),
  add constraint journal_entries_instrument_fk foreign key (instrument_id, owner_id)
    references public.journal_instruments(id, owner_id),
  add constraint journal_entries_account_fk foreign key (account_id, owner_id)
    references public.journal_accounts(id, owner_id);

-- Backfill lifecycle from the legacy flat status.
update public.journal_entries
   set lifecycle_state = case when entry_kind = 'trade' and status = 'confirmed' then 'closed'
                              when entry_kind = 'review' then 'reviewed'
                              else 'observation' end,
       last_activity_at = updated_at;

create function journal_private.guard_case_lifecycle()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.lifecycle_state is distinct from old.lifecycle_state
     and coalesce(current_setting('journal.lifecycle_override', true), '') <> 'on'
     and not exists (select 1 from journal_private.lifecycle_transitions t
                     where t.from_state = old.lifecycle_state and t.to_state = new.lifecycle_state) then
    raise exception 'Invalid lifecycle transition % -> %', old.lifecycle_state, new.lifecycle_state
      using errcode = 'P0001', hint = 'INVALID_TRANSITION';
  end if;
  return new;
end $$;
create trigger journal_entries_lifecycle before update on public.journal_entries
for each row execute function journal_private.guard_case_lifecycle();

---------------------------------------------------------------------------
-- 5. Evidence: attachments, evidence requests, reconstructions
---------------------------------------------------------------------------

alter table public.journal_attachments
  add column sha256 text check (sha256 ~ '^[a-f0-9]{64}$'),
  add column role text not null default 'original_chart' check (role in
    ('original_chart','original_position_screenshot','original_account_screenshot',
     'ai_schematic','ai_annotation','outcome_screenshot','supporting_evidence')),
  add column related_kind text check (related_kind in
    ('observation','trade','trade_event','account_snapshot','forward_evaluation','analysis')),
  add column related_id uuid,
  add column captured_at timestamptz,
  add column upload_source text not null default 'unknown' check (upload_source in
    ('chatgpt_attachment','private_upload_page','streamlit_upload','generated','unknown'));

-- Content-addressed paths already end in "<sha256>.<ext>".
update public.journal_attachments
   set sha256 = substring(object_path from '/([a-f0-9]{64})\.[a-z]+$')
 where sha256 is null and object_path ~ '/[a-f0-9]{64}\.[a-z]+$';

-- Generated visuals (schematics, annotations) may be SVG; originals may not.
alter table public.journal_attachments drop constraint journal_attachments_mime_type_check;
alter table public.journal_attachments add constraint journal_attachments_mime_type_check check (
  mime_type in ('image/png','image/jpeg','image/webp')
  or (mime_type = 'image/svg+xml' and role in ('ai_schematic','ai_annotation')));

create table public.journal_evidence_requests (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id),
  entry_id uuid not null,
  role text not null,
  reason text not null default '',
  status text not null default 'pending' check (status in ('pending','fulfilled','abandoned')),
  fulfilled_attachment_id uuid,
  created_at timestamptz not null default now(),
  resolved_at timestamptz,
  unique (id, owner_id),
  foreign key (entry_id, owner_id) references public.journal_entries(id, owner_id) on delete cascade
);

create table public.journal_reconstructions (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id),
  entry_id uuid not null,
  source_attachment_id uuid,
  observation_id uuid,
  accuracy_class text not null check (accuracy_class in
    ('conceptual_schematic','approximate_from_image','calibrated','verified_market_data')),
  method text not null default 'ai_vision_schematic',
  spec jsonb not null check (jsonb_typeof(spec) = 'object'),
  spec_version integer not null default 1,
  model text,
  client_request_id text,
  created_at timestamptz not null default now(),
  unique (id, owner_id),
  foreign key (entry_id, owner_id) references public.journal_entries(id, owner_id) on delete cascade
);

---------------------------------------------------------------------------
-- 6. Observations, plans, analyses (pre-trade record is immutable)
---------------------------------------------------------------------------

create table public.journal_observations (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id),
  entry_id uuid not null,
  observed_at timestamptz,                 -- when the chart was viewed / the decision time
  visible_timeframe text,
  directional_bias text not null default 'unclear' check (directional_bias in
    ('bullish','bearish','neutral','unclear')),
  user_bias text check (user_bias in ('bullish','bearish','neutral','unclear')),
  ai_bias text check (ai_bias in ('bullish','bearish','neutral','unclear')),
  market_structure text not null default '',
  context text not null default '',
  -- [{timeframe, role: context|setup|confirmation|execution|visible,
  --   trend, structure, swing_points, momentum, key_levels, uncertainty}]
  timeframe_analysis jsonb not null default '[]'::jsonb check (jsonb_typeof(timeframe_analysis) = 'array'),
  -- [{id, direction, label, trigger, invalidation, target, setup_class}]
  scenarios jsonb not null default '[]'::jsonb check (jsonb_typeof(scenarios) = 'array'),
  levels jsonb not null default '[]'::jsonb check (jsonb_typeof(levels) = 'array'),
  -- [{id, origin_timeframe (or 'unknown'), origin_source, direction, anchors, touches, validity}]
  trendlines jsonb not null default '[]'::jsonb check (jsonb_typeof(trendlines) = 'array'),
  indicators jsonb not null default '[]'::jsonb check (jsonb_typeof(indicators) = 'array'),
  user_reasoning text not null default '',       -- verbatim
  ai_interpretation text not null default '',
  uncertainties jsonb not null default '[]'::jsonb check (jsonb_typeof(uncertainties) = 'array'),
  setup_class text,
  decision_horizon text,
  source_attachment_id uuid,
  supersedes_id uuid,                            -- corrections are new rows
  model text,
  client_request_id text,
  sealed_at timestamptz not null default now(),
  unique (id, owner_id),
  foreign key (entry_id, owner_id) references public.journal_entries(id, owner_id) on delete cascade
);

create table public.journal_trade_plans (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id),
  entry_id uuid not null,
  observation_id uuid,
  scenario_id text,
  strategy_version_id uuid,
  direction text not null check (direction in ('long','short')),
  planned_entry numeric check (planned_entry > 0),
  planned_stop numeric check (planned_stop > 0),
  planned_target numeric check (planned_target > 0),
  planned_risk_amount numeric check (planned_risk_amount > 0),
  planned_risk_currency text check (planned_risk_currency ~ '^[A-Z]{3}$'),
  planned_quantity numeric check (planned_quantity > 0),
  entry_trigger text not null default '',
  invalidation text not null default '',
  setup_class text,
  execution_timeframe text,
  setup_timeframe text,
  trendline_timeframe text,
  stop_method text,
  target_method text,
  provenance jsonb not null default '{}'::jsonb check (journal_private.valid_provenance(provenance)),
  status text not null default 'active' check (status in ('active','superseded','cancelled','executed','invalidated')),
  supersedes_id uuid,
  client_request_id text,
  created_at timestamptz not null default now(),
  unique (id, owner_id),
  foreign key (entry_id, owner_id) references public.journal_entries(id, owner_id) on delete cascade,
  foreign key (strategy_version_id, owner_id) references public.journal_strategies(id, owner_id),
  check (planned_risk_amount is null or planned_risk_currency is not null)
);

alter table public.journal_analyses
  add column phase text not null default 'pre_trade' check (phase in
    ('pre_trade','in_trade','post_trade','retrospective')),
  add column observation_id uuid,
  add column trade_id uuid,
  add column confidence text check (confidence in ('low','medium','high')),
  add column supersedes_id uuid,
  add column user_text text not null default '';
alter table public.journal_analyses drop constraint journal_analyses_kind_check;
alter table public.journal_analyses add constraint journal_analyses_kind_check check (kind in
  ('chart_observation','trade_review','strategy_review','user_note','setup_explanation',
   'outcome_review','behaviour_review','account_review','lesson_note'));

---------------------------------------------------------------------------
-- 7. Executed trades and append-only trade events
---------------------------------------------------------------------------

create table public.journal_trades (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id),
  entry_id uuid not null,
  plan_id uuid,
  account_id uuid,
  strategy_version_id uuid,
  instrument_id uuid,
  symbol text not null,
  direction text not null check (direction in ('long','short')),
  trading_mode text not null default 'live' check (trading_mode in ('live','paper','replay','backtest')),
  execution_status text not null default 'open' check (execution_status in
    ('open','partially_closed','closed','cancelled')),
  confirmation_source text not null check (confirmation_source in ('user_confirmed','broker_imported')),
  confirmation_statement text not null default '',
  broker_reference text check (length(broker_reference) <= 120),
  -- Research classification (provenance in provenance map)
  setup_class text,
  execution_timeframe text,
  setup_timeframe text,
  trendline_timeframe text,
  stop_method text,
  atr_buffer text,
  target_r_planned numeric check (target_r_planned > 0),
  research_tags jsonb not null default '{}'::jsonb check (jsonb_typeof(research_tags) = 'object'),
  -- Initial facts (set once; changes only through correction events)
  initial_stop numeric check (initial_stop > 0),
  initial_target numeric check (initial_target > 0),
  initial_risk_amount numeric check (initial_risk_amount > 0),
  risk_currency text check (risk_currency ~ '^[A-Z]{3}$'),
  pnl_currency text check (pnl_currency ~ '^[A-Z]{3}$'),
  -- Cached state derived from events by journal_private.recompute_trade().
  opened_at timestamptz,
  closed_at timestamptz,
  entry_quantity numeric,
  avg_entry_price numeric,
  exit_quantity numeric,
  avg_exit_price numeric,
  open_quantity numeric,
  current_stop numeric,
  current_target numeric,
  realised_net_pnl numeric,
  realised_pnl_source text,
  realised_pnl_complete boolean not null default false,
  fees_total numeric,
  user_reported_r numeric,
  -- Post-trade review
  adherence text not null default 'unknown' check (adherence in ('followed','partially_followed','deviated','unknown')),
  review_notes text not null default '',
  provenance jsonb not null default '{}'::jsonb check (journal_private.valid_provenance(provenance)),
  legacy_entry_id uuid,
  revision integer not null default 1,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (id, owner_id),
  foreign key (entry_id, owner_id) references public.journal_entries(id, owner_id),
  foreign key (plan_id, owner_id) references public.journal_trade_plans(id, owner_id),
  foreign key (account_id, owner_id) references public.journal_accounts(id, owner_id),
  foreign key (strategy_version_id, owner_id) references public.journal_strategies(id, owner_id),
  foreign key (instrument_id, owner_id) references public.journal_instruments(id, owner_id),
  check (initial_risk_amount is null or risk_currency is not null),
  check (realised_net_pnl is null or pnl_currency is not null)
);

create function journal_private.guard_trade()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.owner_id is distinct from old.owner_id or new.entry_id is distinct from old.entry_id then
    raise exception 'Trade ownership and case cannot change' using errcode = 'P0001', hint = 'IMMUTABLE';
  end if;
  if old.execution_status in ('closed','cancelled') and new.execution_status in ('open','partially_closed')
     and coalesce(current_setting('journal.trade_reopen_correction', true), '') <> 'on' then
    raise exception 'A closed trade cannot be reopened; record a correction'
      using errcode = 'P0001', hint = 'INVALID_TRANSITION';
  end if;
  new.created_at := old.created_at;
  new.updated_at := now();
  new.revision := old.revision + 1;
  return new;
end $$;
create trigger journal_trades_guard before update on public.journal_trades
for each row execute function journal_private.guard_trade();

create table public.journal_trade_events (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id),
  trade_id uuid not null,
  seq integer not null,
  event_type text not null check (event_type in
    ('entry_fill','add_fill','stop_modified','target_modified','partial_close','close',
     'cancel','set_initial_facts','correction','review')),
  occurred_at timestamptz,
  occurred_at_source text not null default 'unknown',
  price numeric check (price > 0),
  quantity numeric check (quantity > 0),
  previous_value numeric,
  new_value numeric,
  -- 'price' | 'entry_price' (price breakeven) | 'cost_adjusted_entry'
  value_reference text check (value_reference in ('price','entry_price','cost_adjusted_entry')),
  net_pnl numeric,
  pnl_currency text check (pnl_currency ~ '^[A-Z]{3}$'),
  fees numeric check (fees >= 0),
  financing numeric,
  reported_r numeric,
  facts jsonb not null default '{}'::jsonb check (jsonb_typeof(facts) = 'object'),
  corrects_event_id uuid,
  user_statement text not null default '',
  reason text not null default '',
  evidence_attachment_id uuid,
  provenance jsonb not null default '{}'::jsonb check (journal_private.valid_provenance(provenance)),
  client_request_id text,
  recorded_at timestamptz not null default now(),
  unique (id, owner_id),
  unique (trade_id, seq),
  foreign key (trade_id, owner_id) references public.journal_trades(id, owner_id),
  check (net_pnl is null or pnl_currency is not null)
);

create function journal_private.append_only()
returns trigger language plpgsql set search_path = '' as $$
begin
  raise exception '% is append-only; record a correction instead', tg_table_name
    using errcode = 'P0001', hint = 'APPEND_ONLY';
end $$;
create trigger journal_trade_events_append_only before update or delete on public.journal_trade_events
for each row execute function journal_private.append_only();
create trigger journal_observations_append_only before update or delete on public.journal_observations
for each row execute function journal_private.append_only();
create trigger journal_reconstructions_append_only before update on public.journal_reconstructions
for each row execute function journal_private.append_only();

---------------------------------------------------------------------------
-- 8. Rule adherence, behaviour, forward testing, research, lessons
---------------------------------------------------------------------------

create table public.journal_rule_assessments (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id),
  entry_id uuid not null,
  trade_id uuid,
  strategy_version_id uuid not null,
  phase text not null check (phase in ('pre_trade','post_trade')),
  -- [{rule_id, status: satisfied|violated|not_applicable|unknown|not_assessable, evidence, assessed_by}]
  items jsonb not null check (jsonb_typeof(items) = 'array'),
  summary jsonb not null default '{}'::jsonb,
  client_request_id text,
  created_at timestamptz not null default now(),
  unique (id, owner_id),
  foreign key (entry_id, owner_id) references public.journal_entries(id, owner_id) on delete cascade,
  foreign key (strategy_version_id, owner_id) references public.journal_strategies(id, owner_id)
);

create table public.journal_behaviour_events (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id),
  entry_id uuid,
  trade_id uuid,
  category text not null check (category in
    ('oversizing','revenge_trading','overtrading','distraction','fomo','impulsive_entry',
     'premature_exit','stop_moved_away_from_invalidation','ignored_strategy_rules',
     'external_signal_dependency','outside_planned_hours','missed_valid_setup',
     'good_discipline','effective_trade_management','other')),
  user_statement text not null default '',
  ai_interpretation text not null default '',
  status text not null check (status in ('user_confirmed','ai_inferred')),
  financial_impact numeric,
  impact_currency text check (impact_currency ~ '^[A-Z]{3}$'),
  impact_provenance text not null default 'unknown',
  preventative_action text not null default '',
  occurred_at timestamptz,
  client_request_id text,
  created_at timestamptz not null default now(),
  unique (id, owner_id),
  check (financial_impact is null or impact_currency is not null),
  check (impact_provenance = any (journal_private.provenance_values()))
);

create table public.journal_forward_evaluations (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id),
  entry_id uuid not null,
  observation_id uuid not null,
  outcome_attachment_id uuid,
  outcome_observed_at timestamptz,
  observed_outcome text not null default '',
  -- [{scenario_id, status: triggered|failed|untriggered|cannot_verify, target_reached, invalidated, notes}]
  scenario_results jsonb not null check (jsonb_typeof(scenario_results) = 'array'),
  directional_result text not null default 'indeterminate' check (directional_result in ('correct','incorrect','indeterminate')),
  setup_identification text not null default 'indeterminate' check (setup_identification in ('correct','incorrect','indeterminate')),
  trigger_result text not null default 'indeterminate' check (trigger_result in ('correct','incorrect','indeterminate')),
  invalidation_result text not null default 'indeterminate' check (invalidation_result in ('correct','incorrect','indeterminate')),
  hypothetical_outcome text not null default 'unknown' check (hypothetical_outcome in
    ('target_hit','stopped_out','untriggered','open','ambiguous','unknown')),
  execution_uncertainty text not null default '',
  lessons text not null default '',
  client_request_id text,
  created_at timestamptz not null default now(),
  unique (id, owner_id),
  foreign key (entry_id, owner_id) references public.journal_entries(id, owner_id) on delete cascade,
  foreign key (observation_id, owner_id) references public.journal_observations(id, owner_id)
);
create trigger journal_forward_evaluations_append_only before update on public.journal_forward_evaluations
for each row execute function journal_private.append_only();

create table public.journal_experiments (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id),
  strategy_version_id uuid,
  title text not null check (length(trim(title)) between 1 and 300),
  hypothesis text not null,
  user_statement text not null default '',
  method text not null check (method in
    ('hypothetical_expectancy','target_ladder','stop_buffer_ladder','group_comparison','forward_test')),
  variables jsonb not null default '{}'::jsonb check (jsonb_typeof(variables) = 'object'),
  control jsonb not null default '{}'::jsonb check (jsonb_typeof(control) = 'object'),
  -- Assumed inputs (e.g. "70% win rate") — never mixed with measured results.
  assumptions jsonb not null default '{}'::jsonb check (jsonb_typeof(assumptions) = 'object'),
  sample_definition jsonb not null default '{}'::jsonb check (jsonb_typeof(sample_definition) = 'object'),
  methodology text not null default '',
  sample_split text not null default 'unspecified' check (sample_split in ('in_sample','out_of_sample','mixed','unspecified')),
  status text not null default 'draft' check (status in ('draft','running','completed','abandoned')),
  result_kind text check (result_kind in ('hypothetical','empirical','mixed')),
  results jsonb,
  last_run_at timestamptz,
  revision integer not null default 1,
  client_request_id text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (id, owner_id),
  foreign key (strategy_version_id, owner_id) references public.journal_strategies(id, owner_id)
);

create table public.journal_lessons (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id),
  source_entry_ids uuid[] not null default '{}',
  strategy_family_id uuid,
  description text not null check (length(trim(description)) > 0),
  evidence text not null default '',
  confidence text not null default 'low' check (confidence in ('low','medium','high')),
  proposed_rule text not null default '',
  validation_status text not null default 'proposed' check (validation_status in
    ('proposed','testing','validated','rejected')),
  client_request_id text,
  created_at timestamptz not null default now(),
  unique (id, owner_id),
  foreign key (strategy_family_id, owner_id) references public.journal_strategy_families(id, owner_id)
);

---------------------------------------------------------------------------
-- 9. Market data cache (pluggable providers; nothing fabricated)
---------------------------------------------------------------------------

create table public.journal_market_candles (
  owner_id uuid not null references auth.users(id),
  provider text not null,            -- e.g. 'tradingview_export:OANDA', 'broker_csv:FTMO'
  symbol text not null,
  timeframe text not null,           -- '1m','3m','15m','1h','4h','1d'
  ts timestamptz not null,           -- candle open time, stored in UTC
  open numeric not null, high numeric not null, low numeric not null, close numeric not null,
  volume numeric,
  source_timezone text not null default 'UTC',
  imported_at timestamptz not null default now(),
  primary key (owner_id, provider, symbol, timeframe, ts),
  check (high >= greatest(open, close) and low <= least(open, close) and low > 0)
);

---------------------------------------------------------------------------
-- 10. Idempotency and audit
---------------------------------------------------------------------------

create table public.journal_idempotency (
  owner_id uuid not null references auth.users(id),
  request_key text not null check (length(request_key) between 1 and 200),
  tool text not null,
  request_hash text not null,
  response jsonb not null,
  created_at timestamptz not null default now(),
  primary key (owner_id, request_key)
);

create table public.journal_audit_log (
  id bigint generated always as identity primary key,
  owner_id uuid not null references auth.users(id),
  actor text not null check (actor in ('chatgpt','streamlit','private_upload_page','import','system')),
  action text not null,
  entity text,
  entity_id uuid,
  request_key text,
  details jsonb not null default '{}'::jsonb,
  at timestamptz not null default now()
);
create trigger journal_audit_append_only before update or delete on public.journal_audit_log
for each row execute function journal_private.append_only();

---------------------------------------------------------------------------
-- 11. Indexes
---------------------------------------------------------------------------

create index on public.journal_accounts(owner_id);
create index on public.journal_account_snapshots(account_id, owner_id, captured_at desc);
create index on public.journal_observations(entry_id, owner_id, sealed_at);
create index on public.journal_trade_plans(entry_id, owner_id);
create index on public.journal_trades(owner_id, execution_status);
create index on public.journal_trades(entry_id, owner_id);
create index on public.journal_trades(owner_id, symbol, opened_at);
create index on public.journal_trades(strategy_version_id, owner_id);
create index on public.journal_trade_events(trade_id, owner_id, seq);
create index on public.journal_behaviour_events(owner_id, category);
create index on public.journal_forward_evaluations(observation_id, owner_id);
create index on public.journal_reconstructions(entry_id, owner_id);
create index on public.journal_evidence_requests(owner_id, status);
create index on public.journal_rule_assessments(entry_id, owner_id);
create index on public.journal_audit_log(owner_id, at desc);
create index on public.journal_entries(owner_id, lifecycle_state, last_activity_at desc);
create unique index journal_observations_request_uq on public.journal_observations(owner_id, client_request_id);
create unique index journal_trade_events_request_uq on public.journal_trade_events(owner_id, client_request_id);

---------------------------------------------------------------------------
-- 12. Row-level security: owner-scoped, read-only for Data API clients
---------------------------------------------------------------------------

do $$
declare t text;
begin
  foreach t in array array[
    'journal_user_profiles','journal_prop_rule_sets','journal_accounts','journal_instruments',
    'journal_instrument_aliases','journal_account_snapshots','journal_strategy_families',
    'journal_evidence_requests','journal_reconstructions','journal_observations',
    'journal_trade_plans','journal_trades','journal_trade_events','journal_rule_assessments',
    'journal_behaviour_events','journal_forward_evaluations','journal_experiments',
    'journal_lessons','journal_market_candles','journal_idempotency','journal_audit_log']
  loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from public, anon, authenticated', t);
    execute format('grant select on public.%I to authenticated', t);
    execute format('grant select, insert, update, delete on public.%I to service_role', t);
    execute format('create policy %I on public.%I for select to authenticated using ((select auth.uid()) = owner_id)',
                   t || '_owner_read', t);
  end loop;
end $$;
-- Idempotency responses and audit rows are server bookkeeping; not user-readable.
revoke select on public.journal_idempotency from authenticated;
grant usage, select on all sequences in schema public to service_role;

-- Backward compatibility: the published v1 create_strategy tool (and native
-- clients) insert versions without a family. Attach or create one by name.
create function journal_private.strategy_family_default()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.family_id is null then
    select id into new.family_id from public.journal_strategy_families
     where owner_id = new.owner_id and lower(trim(name)) = lower(trim(new.name));
    if new.family_id is null then
      insert into public.journal_strategy_families(owner_id, name, description)
      values (new.owner_id, trim(new.name), coalesce(new.description, ''))
      returning id into new.family_id;
    end if;
  end if;
  if new.status = 'locked' and new.locked_at is null then new.locked_at := now(); end if;
  return new;
end $$;
create trigger journal_strategies_family before insert on public.journal_strategies
for each row execute function journal_private.strategy_family_default();
