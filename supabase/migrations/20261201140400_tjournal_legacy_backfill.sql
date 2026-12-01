-- T-Journal: carry confirmed v1 trade entries into the trade lifecycle.
--
-- v1 (PR #4) stored trade facts directly on journal_entries. Those rows are
-- kept untouched. Each confirmed v1 trade entry gets one journal_trades row
-- (legacy_entry_id = the entry) with an entry_fill event and, when the v1 row
-- had an exit or P&L, a close event. The values were stated by the user but
-- never confirmed field by field, so they are marked user_reported: they appear
-- in the journal and in unverified statistics, and the user can promote them
-- with correct_trade_fact. Nothing is invented: missing values stay null.
--
-- Idempotent: rows that already have a migrated trade are skipped, so the
-- function can be re-run after new v1 writes.

create function journal_private.backfill_legacy_trades()
returns integer language plpgsql set search_path = '' as $$
declare
  e public.journal_entries; t public.journal_trades; ins public.journal_instruments;
  prov jsonb; n int := 0; has_exit boolean;
begin
  for e in
    select * from public.journal_entries je
     where je.entry_kind = 'trade' and je.status = 'confirmed'
       and je.direction in ('long','short') and je.symbol is not null
       and not exists (select 1 from public.journal_trades jt where jt.legacy_entry_id = je.id and jt.owner_id = je.owner_id)
     order by je.created_at
  loop
    ins := journal_private.resolve_instrument(e.owner_id, e.symbol);
    has_exit := e.exit_price is not null or e.net_pnl is not null;
    prov := jsonb_strip_nulls(jsonb_build_object(
      'execution', 'user_confirmed',
      'initial_stop', case when e.planned_stop_price is not null then 'user_reported' end,
      'initial_target', case when e.target_price is not null then 'user_reported' end));

    insert into public.journal_trades(owner_id, entry_id, strategy_version_id, instrument_id, symbol, direction,
        confirmation_source, confirmation_statement, initial_stop, initial_target, pnl_currency, provenance,
        review_notes, legacy_entry_id)
    values (e.owner_id, e.id, e.strategy_id, ins.id, ins.canonical_symbol, e.direction,
        'user_confirmed', 'Migrated from a confirmed v1 journal entry.', e.planned_stop_price, e.target_price,
        e.pnl_currency, prov, e.notes, e.id)
    returning * into t;

    insert into public.journal_trade_events(owner_id, trade_id, seq, event_type, occurred_at, occurred_at_source,
        price, quantity, user_statement, reason, provenance)
    values (e.owner_id, t.id, 1, 'entry_fill', e.occurred_at, case when e.occurred_at is null then 'unknown' else 'user_reported' end,
        e.entry_price, e.quantity, '', 'legacy_v1_backfill',
        jsonb_strip_nulls(jsonb_build_object(
          'price', case when e.entry_price is not null then 'user_reported' end,
          'quantity', case when e.quantity is not null then 'user_reported' end)));

    if has_exit then
      insert into public.journal_trade_events(owner_id, trade_id, seq, event_type, occurred_at_source,
          price, quantity, net_pnl, pnl_currency, user_statement, reason, provenance)
      values (e.owner_id, t.id, 2, 'close', 'unknown', e.exit_price, e.quantity, e.net_pnl, e.pnl_currency,
          '', 'legacy_v1_backfill',
          jsonb_strip_nulls(jsonb_build_object(
            'price', case when e.exit_price is not null then 'user_reported' end,
            'quantity', case when e.quantity is not null then 'user_reported' end,
            'net_pnl', case when e.net_pnl is not null then 'user_reported' end)));
    end if;

    t := journal_private.recompute_trade(e.owner_id, t.id);
    perform journal_private.refresh_case(e.owner_id, e.id);
    perform journal_private.audit(e.owner_id, 'system', 'legacy_backfill', 'trade', t.id, null,
      jsonb_build_object('legacy_entry_id', e.id));
    n := n + 1;
  end loop;
  return n;
end $$;

revoke all on function journal_private.backfill_legacy_trades() from public;

select journal_private.backfill_legacy_trades();

-- The v1 summary now reads trades from the lifecycle tables. Legacy rows are
-- counted through their migrated trades, so nothing is double counted.
create or replace function public.journal_gateway_summary(p_owner_id uuid)
returns jsonb language sql stable security invoker set search_path = '' as $$
select jsonb_build_object(
  'entries', (select count(*) from public.journal_entries where owner_id = p_owner_id),
  'drafts', (select count(*) from public.journal_entries where owner_id = p_owner_id and status = 'draft'),
  'strategies', (select count(*) from public.journal_strategies where owner_id = p_owner_id and not archived),
  'screenshots', (select count(*) from public.journal_attachments where owner_id = p_owner_id),
  'analyses', (select count(*) from public.journal_analyses where owner_id = p_owner_id),
  'open_positions', (select count(*) from public.journal_trades where owner_id = p_owner_id and execution_status in ('open','partially_closed')),
  'confirmed_trade_pnl_by_currency', coalesce((select jsonb_agg(x) from (
    select pnl_currency as currency, count(*) as trades, sum(realised_net_pnl) as net_pnl,
      count(*) filter (where realised_net_pnl > 0)::numeric / count(*) * 100 as win_rate,
      count(*) filter (where journal_private.verified_eligible(t)) as verified_trades
    from public.journal_trades t where owner_id = p_owner_id
      and execution_status = 'closed' and realised_pnl_complete and pnl_currency is not null
    group by pnl_currency order by pnl_currency
  ) x), '[]'::jsonb),
  'note', 'Statistics come from get_performance; this summary is a connection check.'
);
$$;
revoke execute on function public.journal_gateway_summary(uuid) from public, anon, authenticated;
grant execute on function public.journal_gateway_summary(uuid) to service_role;
