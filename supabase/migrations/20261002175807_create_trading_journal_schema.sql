create table if not exists public.strategies (
  id bigserial primary key,
  name text not null,
  description text default '',
  created_at timestamptz not null default now()
);

create unique index if not exists uq_strategies_name_lower
  on public.strategies (lower(name));

create table if not exists public.strategy_versions (
  id bigserial primary key,
  strategy_id bigint not null references public.strategies(id) on delete cascade,
  version text not null,
  market_scope text default 'Any',
  timeframe_scope text default 'Any',
  direction_scope text default 'Long + Short',
  setup text default '',
  long_entry text default '',
  short_entry text default '',
  stop_rule text default '',
  target_rule text default '',
  exit_rule text default '',
  risk_rule text default '',
  trading_window text default '',
  max_trades text default '',
  exclusions text default '',
  checklist text default '',
  change_note text default '',
  locked integer default 1,
  created_at timestamptz not null default now(),
  constraint uq_strategy_version unique(strategy_id, version)
);

create table if not exists public.sessions (
  id bigserial primary key,
  created_at timestamptz not null default now(),
  strategy text not null,
  version text not null,
  timeframe text,
  test_name text,
  notes text,
  source_file text,
  strategy_version_id bigint references public.strategy_versions(id),
  asset_class text default '',
  group_name text default '',
  instrument_name text default '',
  source_type text default 'Replay'
);

create table if not exists public.trades (
  trade_uid text primary key,
  session_id bigint references public.sessions(id) on delete cascade,
  trade_number integer,
  symbol text,
  direction text,
  entry_time text,
  exit_time text,
  entry_signal text,
  exit_signal text,
  entry_price double precision,
  exit_price double precision,
  quantity double precision,
  position_value double precision,
  net_pnl double precision,
  return_pct double precision,
  commission double precision,
  favorable_excursion double precision,
  favorable_excursion_pct double precision,
  adverse_excursion double precision,
  adverse_excursion_pct double precision,
  duration_bars integer,
  duration_seconds integer,
  followed_rules integer default 1,
  trade_notes text default '',
  planned_stop_price double precision,
  risk_input_note text default '',
  initial_take_profit_price double precision,
  final_stop_price double precision,
  final_take_profit_price double precision,
  entry_order_id text default '',
  exit_order_id text default '',
  stop_source text default '',
  pnl_source text default '',
  modification_count integer default 0
);

create index if not exists idx_sessions_strategy_version
  on public.sessions(strategy_version_id);

create index if not exists idx_trades_session
  on public.trades(session_id);

create index if not exists idx_trades_symbol
  on public.trades(symbol);

create index if not exists idx_trades_entry_time
  on public.trades(entry_time);
