-- Legacy v1 entries are carried into the trade lifecycle without inventing
-- values, without double counting, and without touching the v1 rows.
begin;
insert into auth.users (id, email, email_confirmed_at) values
 ('00000000-0000-4000-8000-0000000000c3', 'tj-legacy@example.invalid', now());

insert into public.journal_entries (id, owner_id, title, entry_kind, status, symbol, direction, occurred_at,
  entry_price, exit_price, quantity, planned_stop_price, net_pnl, pnl_currency, notes) values
 ('00000000-0000-4000-8000-00000000c001', '00000000-0000-4000-8000-0000000000c3', 'Closed v1 trade', 'trade', 'confirmed',
  'EURUSD', 'long', '2026-11-20 09:00+00', 1.1, 1.104, 1, 1.098, 400, 'USD', 'v1 note'),
 ('00000000-0000-4000-8000-00000000c002', '00000000-0000-4000-8000-0000000000c3', 'Open v1 trade', 'trade', 'confirmed',
  'GBPUSD', 'short', '2026-11-21 09:00+00', null, null, null, null, null, null, ''),
 ('00000000-0000-4000-8000-00000000c003', '00000000-0000-4000-8000-0000000000c3', 'Chart only', 'chart', 'draft',
  'XAUUSD', null, null, null, null, null, null, null, null, '');

do $$
declare n int; t public.journal_trades; s jsonb; before_rows text;
begin
  select string_agg(to_jsonb(e)::text, '|' order by id) into before_rows from public.journal_entries e
   where owner_id = '00000000-0000-4000-8000-0000000000c3';
  n := journal_private.backfill_legacy_trades();
  if n <> 2 then raise exception 'FAILED: expected 2 migrated trades, got %', n; end if;
  if journal_private.backfill_legacy_trades() <> 0 then raise exception 'FAILED: backfill is not idempotent'; end if;

  select * into t from public.journal_trades where legacy_entry_id = '00000000-0000-4000-8000-00000000c001';
  if t.execution_status <> 'closed' or t.realised_net_pnl <> 400 or t.avg_entry_price <> 1.1 or t.initial_stop <> 1.098 then
    raise exception 'FAILED: closed legacy trade state %', to_jsonb(t);
  end if;
  if t.realised_pnl_source <> 'user_reported' or journal_private.verified_eligible(t) then
    raise exception 'FAILED: legacy P&L must be user_reported and unverified';
  end if;

  select * into t from public.journal_trades where legacy_entry_id = '00000000-0000-4000-8000-00000000c002';
  if t.execution_status <> 'open' or t.avg_entry_price is not null or t.initial_stop is not null then
    raise exception 'FAILED: missing v1 values must stay missing %', to_jsonb(t);
  end if;
  if exists (select 1 from public.journal_trades where legacy_entry_id = '00000000-0000-4000-8000-00000000c003') then
    raise exception 'FAILED: chart drafts are not trades';
  end if;

  s := public.journal_gateway_summary('00000000-0000-4000-8000-0000000000c3');
  if (s -> 'confirmed_trade_pnl_by_currency' -> 0 ->> 'trades')::int <> 1
     or (s -> 'confirmed_trade_pnl_by_currency' -> 0 ->> 'net_pnl')::numeric <> 400
     or (s ->> 'open_positions')::int <> 1 then
    raise exception 'FAILED: summary %', s;
  end if;

  -- v1 trade facts are untouched (only lifecycle columns may change).
  if (select count(*) from public.journal_entries where owner_id = '00000000-0000-4000-8000-0000000000c3'
        and entry_price is not distinct from case id when '00000000-0000-4000-8000-00000000c001' then 1.1 end
        and net_pnl is not distinct from case id when '00000000-0000-4000-8000-00000000c001' then 400 end) <> 3 then
    raise exception 'FAILED: v1 rows were modified';
  end if;
end $$;

-- Retrievable through the tools.
set local role service_role;
do $$
declare r jsonb;
begin
  r := public.journal_tool('00000000-0000-4000-8000-0000000000c3', 'list_open_positions', '{}', null);
  if jsonb_array_length(r -> 'data' -> 'items') is distinct from 1 then raise exception 'FAILED: open positions %', r; end if;
end $$;

select 'passed' as tjournal_legacy_backfill;
rollback;
