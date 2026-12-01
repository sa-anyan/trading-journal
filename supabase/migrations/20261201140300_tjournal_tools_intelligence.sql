-- T-Journal tools, part 2: accounts and prop-firm rules, instruments,
-- behaviour, forward testing, analytics, research, lessons, reconstructions,
-- market data — and the single public dispatcher public.journal_tool().

---------------------------------------------------------------------------
-- Accounts, snapshots, prop-firm rule sets
---------------------------------------------------------------------------

create function journal_private.tool_create_trading_account(p_owner uuid, a jsonb)
returns jsonb language plpgsql set search_path = '' as $$
declare x public.journal_accounts;
begin
  if a ? 'prop_rule_set_id' and not exists (select 1 from public.journal_prop_rule_sets where id = journal_private.u(a, 'prop_rule_set_id') and owner_id = p_owner) then
    perform journal_private.err('NOT_FOUND', 'Prop rule set not found.');
  end if;
  select * into x from public.journal_accounts where owner_id = p_owner and name = a ->> 'name';
  if found then
    perform journal_private.err('ALREADY_EXISTS', 'An account with this name exists.', jsonb_build_object('account_id', x.id));
  end if;
  insert into public.journal_accounts(owner_id, name, broker, account_type, currency, initial_capital, timezone, prop_rule_set_id, external_label)
  values (p_owner, a ->> 'name', coalesce(a ->> 'broker', ''), a ->> 'account_type', a ->> 'currency', journal_private.n(a, 'initial_capital'),
          coalesce(a ->> 'timezone', 'UTC'), journal_private.u(a, 'prop_rule_set_id'), coalesce(a ->> 'external_label', ''))
  returning * into x;
  return journal_private.result('account', x.id, to_jsonb(x));
end $$;

create function journal_private.tool_create_prop_rule_set(p_owner uuid, a jsonb)
returns jsonb language plpgsql set search_path = '' as $$
declare r public.journal_prop_rule_sets; warnings jsonb := '[]';
begin
  insert into public.journal_prop_rule_sets(owner_id, provider, program, phase, account_size, currency, effective_from, rules, source_note, verified_by_user)
  values (p_owner, a ->> 'provider', coalesce(a ->> 'program', ''), coalesce(a ->> 'phase', ''), journal_private.n(a, 'account_size'),
          a ->> 'currency', (a ->> 'effective_from')::date, a -> 'rules', coalesce(a ->> 'source_note', ''),
          coalesce((a ->> 'verified_by_user')::boolean, false))
  returning * into r;
  if not r.verified_by_user then
    warnings := warnings || '["Rules are not marked as verified against the provider''s current terms for this account type; progress is shown as an internal estimate."]';
  end if;
  if a ? 'account_id' then
    update public.journal_accounts set prop_rule_set_id = r.id where id = journal_private.u(a, 'account_id') and owner_id = p_owner;
    if not found then perform journal_private.err('NOT_FOUND', 'Account not found.'); end if;
  end if;
  return journal_private.result('prop_rule_set', r.id, to_jsonb(r), null, warnings);
end $$;

create function journal_private.tool_add_account_snapshot(p_owner uuid, a jsonb)
returns jsonb language plpgsql set search_path = '' as $$
declare acc public.journal_accounts; s public.journal_account_snapshots;
begin
  select * into acc from public.journal_accounts where id = journal_private.u(a, 'account_id') and owner_id = p_owner;
  if not found then perform journal_private.err('NOT_FOUND', 'Account not found.'); end if;
  if a ->> 'currency' <> acc.currency then
    perform journal_private.err('CURRENCY_MISMATCH', format('Account %s is in %s; the snapshot shows %s.', acc.name, acc.currency, a ->> 'currency'));
  end if;
  if a ? 'source_attachment_id' and not exists (select 1 from public.journal_attachments where id = journal_private.u(a, 'source_attachment_id') and owner_id = p_owner) then
    perform journal_private.err('NOT_FOUND', 'source_attachment_id not found.');
  end if;
  insert into public.journal_account_snapshots(owner_id, account_id, observed_at, currency, balance, equity, unrealised_pnl, realised_pnl,
      visible_stats, source_attachment_id, provenance, notes)
  values (p_owner, acc.id, journal_private.ts(a, 'observed_at'), acc.currency, journal_private.n(a, 'balance'), journal_private.n(a, 'equity'),
      journal_private.n(a, 'unrealised_pnl'), journal_private.n(a, 'realised_pnl'), coalesce(a -> 'visible_stats', '{}'),
      journal_private.u(a, 'source_attachment_id'), coalesce(a -> 'provenance', '{}'), coalesce(a ->> 'notes', ''))
  returning * into s;
  return journal_private.result('account_snapshot', s.id, to_jsonb(s), null,
    '["Snapshot statistics are stored as account aggregates. They are not converted into trades and are never added to trade-level P&L."]');
end $$;

create function journal_private.prop_progress(p_owner uuid, acc public.journal_accounts)
returns jsonb language plpgsql stable set search_path = '' as $$
declare
  r public.journal_prop_rule_sets; s public.journal_account_snapshots; rules jsonb; out jsonb := '[]'; base numeric;
  bal numeric; eq numeric; target numeric; maxloss numeric; daily numeric; day_start numeric; peak numeric; floor_ numeric;
  open_risk numeric; open_unknown int; days int; mind int; best numeric; total numeric; share numeric; tz text;
begin
  select * into r from public.journal_prop_rule_sets where id = acc.prop_rule_set_id and owner_id = p_owner;
  if r.id is null then return jsonb_build_object('configured', false); end if;
  rules := r.rules; base := coalesce(r.account_size, acc.initial_capital);
  tz := coalesce(rules ->> 'reset_timezone', acc.timezone, 'UTC');
  select * into s from public.journal_account_snapshots where account_id = acc.id and owner_id = p_owner
   order by coalesce(observed_at, captured_at) desc limit 1;
  bal := s.balance; eq := coalesce(s.equity, s.balance);
  target := journal_private.n(rules, 'profit_target');
  if target is not null then
    out := out || jsonb_build_object('rule', 'profit_target', 'limit', target,
      'progress', case when bal is not null then bal - base end,
      'remaining', case when bal is not null then greatest(target - (bal - base), 0) end,
      'status', case when bal is null then 'unknown' when bal - base >= target then 'target_reached_unverified' else 'in_progress' end,
      'basis', 'latest snapshot balance (closed profit)', 'source', case when s.id is null then 'none' else 'account_snapshot' end);
  end if;
  maxloss := journal_private.n(rules, 'max_loss');
  if maxloss is not null then
    if rules ->> 'max_loss_type' = 'trailing' then
      select max(greatest(coalesce(balance, 0), coalesce(equity, 0))) into peak from public.journal_account_snapshots
       where account_id = acc.id and owner_id = p_owner;
      floor_ := greatest(coalesce(peak, base), base) - maxloss;
    else floor_ := base - maxloss; end if;
    out := out || jsonb_build_object('rule', 'max_loss', 'limit', maxloss, 'floor', floor_, 'type', coalesce(rules ->> 'max_loss_type', 'static'),
      'remaining', case when eq is not null then eq - floor_ end,
      'status', case when eq is null then 'unknown' when eq <= floor_ then 'breached_per_snapshot' when eq - floor_ < maxloss * 0.25 then 'warning' else 'ok' end,
      'basis', case when rules ->> 'max_loss_type' = 'trailing' then 'internal estimate from recorded snapshot peaks; intraday peaks between snapshots are unknown' else 'latest snapshot equity' end);
  end if;
  daily := journal_private.n(rules, 'max_daily_loss');
  if daily is not null then
    select coalesce(balance, equity) into day_start from public.journal_account_snapshots
     where account_id = acc.id and owner_id = p_owner
       and (coalesce(observed_at, captured_at) at time zone tz)::date = (coalesce(s.observed_at, s.captured_at) at time zone tz)::date
     order by coalesce(observed_at, captured_at) limit 1;
    out := out || jsonb_build_object('rule', 'max_daily_loss', 'limit', daily, 'reset_timezone', tz,
      'day_start_reference', day_start, 'remaining', case when eq is not null and day_start is not null then daily - greatest(day_start - eq, 0) end,
      'status', case when eq is null or day_start is null then 'unknown' when day_start - eq >= daily then 'breached_per_snapshot'
                     when day_start - eq >= daily * 0.75 then 'warning' else 'ok' end,
      'basis', 'internal estimate: first snapshot of the reset day is used as the day-start balance; providers may use a different reference');
  end if;
  mind := (rules ->> 'min_trading_days')::int;
  if mind is not null then
    select count(distinct (opened_at at time zone tz)::date) into days from public.journal_trades
     where account_id = acc.id and owner_id = p_owner and execution_status <> 'cancelled' and opened_at is not null;
    out := out || jsonb_build_object('rule', 'min_trading_days', 'limit', mind, 'recorded_days', days,
      'status', case when days >= mind then 'met_per_journal' else 'in_progress' end, 'basis', 'days with a journalled execution (internal estimate)');
  end if;
  share := journal_private.n(rules, 'best_day_max_share_of_profit');
  if share is not null then
    select max(d), sum(d) into best, total from (select sum(realised_net_pnl) d from public.journal_trades
      where account_id = acc.id and owner_id = p_owner and journal_private.verified_eligible(journal_trades)
      group by (closed_at at time zone tz)::date) z;
    out := out || jsonb_build_object('rule', 'best_day_share', 'limit', share, 'best_day', best, 'total_profit', total,
      'share', case when total > 0 then round(best / total, 4) end,
      'status', case when total is null or total <= 0 then 'unknown' when best / total > share then 'warning' else 'ok' end,
      'basis', 'verified journal trades only');
  end if;
  select sum(abs(t.avg_entry_price - t.current_stop) * t.open_quantity * i.point_value), count(*) filter (where t.current_stop is null or t.open_quantity is null or i.point_value is null)
    into open_risk, open_unknown
    from public.journal_trades t left join public.journal_instruments i on i.id = t.instrument_id and i.owner_id = t.owner_id
   where t.account_id = acc.id and t.owner_id = p_owner and t.execution_status in ('open','partially_closed')
     and (i.quote_currency is null or i.quote_currency = acc.currency);
  return jsonb_build_object('configured', true, 'rule_set', to_jsonb(r), 'latest_snapshot', to_jsonb(s), 'rules', out,
    'open_positions_risk_to_stop', open_risk, 'open_positions_with_unknown_risk', open_unknown,
    'objectives_verified', false,
    'disclaimer', 'Progress combines official snapshot figures with internal estimates. Only the provider can confirm that an objective is passed.');
end $$;

create function journal_private.tool_get_account_status(p_owner uuid, a jsonb)
returns jsonb language plpgsql set search_path = '' as $$
declare acc public.journal_accounts;
begin
  select * into acc from public.journal_accounts where id = journal_private.u(a, 'account_id') and owner_id = p_owner;
  if not found then perform journal_private.err('NOT_FOUND', 'Account not found.'); end if;
  return journal_private.result('account', acc.id, jsonb_build_object(
    'account', to_jsonb(acc),
    'snapshots', coalesce((select jsonb_agg(to_jsonb(s) order by coalesce(s.observed_at, s.captured_at)) from
        (select * from public.journal_account_snapshots where account_id = acc.id and owner_id = p_owner
          order by coalesce(observed_at, captured_at) desc limit 50) s), '[]'),
    'journal_trades', (select jsonb_build_object('verified_closed', count(*) filter (where journal_private.verified_eligible(t)),
        'verified_net_pnl', sum(realised_net_pnl) filter (where journal_private.verified_eligible(t)),
        'open', count(*) filter (where execution_status in ('open','partially_closed')),
        'currency', acc.currency) from public.journal_trades t where t.account_id = acc.id and t.owner_id = p_owner),
    'prop_progress', journal_private.prop_progress(p_owner, acc),
    'note', 'Snapshot aggregates and journalled trades are reported separately and never summed together.'));
end $$;

---------------------------------------------------------------------------
-- Instruments
---------------------------------------------------------------------------

create function journal_private.tool_upsert_instrument(p_owner uuid, a jsonb)
returns jsonb language plpgsql set search_path = '' as $$
declare i public.journal_instruments; sym text := journal_private.normalise_symbol(a ->> 'symbol'); b text := coalesce(a ->> 'broker', '');
  f text; changed jsonb := '[]'; al text;
begin
  if sym is null then perform journal_private.err('INVALID_ARGUMENTS', 'symbol is required.'); end if;
  select * into i from public.journal_instruments where owner_id = p_owner and canonical_symbol = sym and broker = b for update;
  if not found then
    insert into public.journal_instruments(owner_id, canonical_symbol, broker) values (p_owner, sym, b) returning * into i;
  end if;
  foreach f in array array['tick_size','pip_size','contract_size','point_value','base_currency','quote_currency','asset_class','market','display_name'] loop
    if a ? f and (to_jsonb(i) ->> f) is not null and (to_jsonb(i) -> f) <> (a -> f) and (to_jsonb(i) ->> f) not in ('', 'unknown')
       and coalesce((a ->> 'replace_specs')::boolean, false) is not true then
      changed := changed || to_jsonb(f);
    end if;
  end loop;
  if jsonb_array_length(changed) > 0 then
    perform journal_private.err('ALREADY_SET', 'Specifications already recorded differ. Retry with replace_specs=true and a spec_source if the broker changed them.',
      jsonb_build_object('fields', changed, 'current', to_jsonb(i)));
  end if;
  update public.journal_instruments set
    display_name = coalesce(a ->> 'display_name', display_name), asset_class = coalesce(a ->> 'asset_class', asset_class),
    market = coalesce(a ->> 'market', market), base_currency = coalesce(a ->> 'base_currency', base_currency),
    quote_currency = coalesce(a ->> 'quote_currency', quote_currency), tick_size = coalesce(journal_private.n(a, 'tick_size'), tick_size),
    pip_size = coalesce(journal_private.n(a, 'pip_size'), pip_size), contract_size = coalesce(journal_private.n(a, 'contract_size'), contract_size),
    point_value = coalesce(journal_private.n(a, 'point_value'), point_value),
    spec_source = coalesce(a ->> 'spec_source', spec_source), spec_provenance = coalesce(a ->> 'spec_provenance', spec_provenance),
    effective_from = coalesce((a ->> 'effective_from')::date, effective_from)
  where id = i.id returning * into i;
  for al in select journal_private.normalise_symbol(x) from jsonb_array_elements_text(coalesce(a -> 'aliases', '[]')) x loop
    insert into public.journal_instrument_aliases(owner_id, alias, broker, instrument_id) values (p_owner, al, b, i.id)
    on conflict (owner_id, alias, broker) do update set instrument_id = excluded.instrument_id;
  end loop;
  return journal_private.result('instrument', i.id, to_jsonb(i));
end $$;

create function journal_private.tool_resolve_instrument(p_owner uuid, a jsonb)
returns jsonb language plpgsql set search_path = '' as $$
declare i public.journal_instruments; missing jsonb := '[]'; f text;
begin
  i := journal_private.resolve_instrument(p_owner, a ->> 'symbol', coalesce(a ->> 'broker', ''));
  if i.id is null then perform journal_private.err('INVALID_ARGUMENTS', 'symbol is required.'); end if;
  foreach f in array array['quote_currency','tick_size','contract_size','point_value'] loop
    if (to_jsonb(i) -> f) = 'null'::jsonb then missing := missing || to_jsonb(f); end if;
  end loop;
  return journal_private.result('instrument', i.id, to_jsonb(i) || jsonb_build_object('missing_specifications', missing,
    'note', 'Specifications are never assumed: brokers use different contract sizes.'));
end $$;

---------------------------------------------------------------------------
-- Behaviour and forward testing
---------------------------------------------------------------------------

create function journal_private.tool_record_behaviour(p_owner uuid, a jsonb)
returns jsonb language plpgsql set search_path = '' as $$
declare b public.journal_behaviour_events; entry uuid := journal_private.u(a, 'entry_id'); t public.journal_trades; related jsonb;
begin
  if a ? 'trade_id' then
    select * into t from public.journal_trades where id = journal_private.u(a, 'trade_id') and owner_id = p_owner;
    if not found then perform journal_private.err('NOT_FOUND', 'Trade not found.'); end if;
    if entry is not null and entry <> t.entry_id then perform journal_private.err('INVALID_ARGUMENTS', 'trade_id belongs to a different case.'); end if;
    entry := t.entry_id;
  end if;
  if entry is null then perform journal_private.err('MISSING_FIELD', 'entry_id or trade_id is required.'); end if;
  perform journal_private.load_case(p_owner, entry);
  if a ->> 'status' = 'user_confirmed' and coalesce(trim(a ->> 'user_statement'), '') = '' then
    perform journal_private.err('MISSING_FIELD', 'A user-confirmed behaviour needs the user''s own statement.');
  end if;
  insert into public.journal_behaviour_events(owner_id, entry_id, trade_id, category, user_statement, ai_interpretation, status,
      financial_impact, impact_currency, impact_provenance, preventative_action, occurred_at)
  values (p_owner, entry, t.id, a ->> 'category', coalesce(a ->> 'user_statement', ''), coalesce(a ->> 'ai_interpretation', ''),
      a ->> 'status', journal_private.n(a, 'financial_impact'), a ->> 'impact_currency', coalesce(a ->> 'impact_provenance', 'unknown'),
      coalesce(a ->> 'preventative_action', ''), journal_private.ts(a, 'occurred_at'))
  returning * into b;
  select jsonb_build_object('previous_occurrences', count(*) - 1, 'first_seen', min(created_at), 'cases', jsonb_agg(distinct entry_id))
    into related from public.journal_behaviour_events where owner_id = p_owner and category = b.category;
  update public.journal_entries set last_activity_at = now() where id = entry and owner_id = p_owner;
  return journal_private.result('behaviour_event', b.id, to_jsonb(b) || jsonb_build_object('pattern', related), entry);
end $$;

create function journal_private.tool_record_outcome_review(p_owner uuid, a jsonb)
returns jsonb language plpgsql set search_path = '' as $$
declare o public.journal_observations; f public.journal_forward_evaluations; c public.journal_entries; results jsonb; bad jsonb;
begin
  select * into o from public.journal_observations where id = journal_private.u(a, 'observation_id') and owner_id = p_owner;
  if not found then perform journal_private.err('NOT_FOUND', 'Observation not found.'); end if;
  c := journal_private.load_case(p_owner, o.entry_id, true);
  select coalesce(jsonb_agg(r ->> 'scenario_id'), '[]') into bad from jsonb_array_elements(coalesce(a -> 'scenario_results', '[]')) r
   where not exists (select 1 from jsonb_array_elements(o.scenarios) s where s ->> 'id' = r ->> 'scenario_id');
  if jsonb_array_length(bad) > 0 then
    perform journal_private.err('UNKNOWN_SCENARIO', 'Results reference scenarios that were not in the original observation.', jsonb_build_object('scenario_ids', bad));
  end if;
  -- Every original scenario gets a result; unmentioned ones cannot be verified.
  results := coalesce(a -> 'scenario_results', '[]') || coalesce((select jsonb_agg(jsonb_build_object('scenario_id', s ->> 'id', 'status', 'cannot_verify',
      'notes', 'not assessed in this review')) from jsonb_array_elements(o.scenarios) s
      where not exists (select 1 from jsonb_array_elements(coalesce(a -> 'scenario_results', '[]')) r where r ->> 'scenario_id' = s ->> 'id')), '[]');
  if a ? 'outcome_attachment_id' and not exists (select 1 from public.journal_attachments where id = journal_private.u(a, 'outcome_attachment_id')
      and owner_id = p_owner and entry_id = c.id) then
    perform journal_private.err('NOT_FOUND', 'outcome_attachment_id is not an attachment of this case.');
  end if;
  insert into public.journal_forward_evaluations(owner_id, entry_id, observation_id, outcome_attachment_id, outcome_observed_at, observed_outcome,
      scenario_results, directional_result, setup_identification, trigger_result, invalidation_result, hypothetical_outcome,
      execution_uncertainty, lessons)
  values (p_owner, c.id, o.id, journal_private.u(a, 'outcome_attachment_id'), journal_private.ts(a, 'outcome_observed_at'),
      coalesce(a ->> 'observed_outcome', ''), results, coalesce(a ->> 'directional_result', 'indeterminate'),
      coalesce(a ->> 'setup_identification', 'indeterminate'), coalesce(a ->> 'trigger_result', 'indeterminate'),
      coalesce(a ->> 'invalidation_result', 'indeterminate'), coalesce(a ->> 'hypothetical_outcome', 'unknown'),
      coalesce(a ->> 'execution_uncertainty', ''), coalesce(a ->> 'lessons', ''))
  returning * into f;
  if c.lifecycle_state in ('observation','watching','planned','closed','cancelled','invalidated') then
    update public.journal_entries set lifecycle_state = 'reviewed' where id = c.id and owner_id = p_owner;
  end if;
  return journal_private.result('forward_evaluation', f.id, jsonb_build_object('evaluation', to_jsonb(f),
    'original_prediction_unchanged', jsonb_build_object('observation_id', o.id, 'sealed_at', o.sealed_at,
      'directional_bias', o.directional_bias, 'user_bias', o.user_bias, 'ai_bias', o.ai_bias, 'scenarios', o.scenarios),
    'actual_trades', coalesce((select jsonb_agg(jsonb_build_object('trade_id', t.id, 'status', t.execution_status,
        'net_pnl', t.realised_net_pnl, 'currency', t.pnl_currency)) from public.journal_trades t where t.entry_id = c.id and t.owner_id = p_owner), '[]'),
    'note', 'Directional accuracy, setup quality and the executed trade outcome are assessed separately.'), c.id);
end $$;

---------------------------------------------------------------------------
-- Analytics
---------------------------------------------------------------------------

-- Session buckets in UTC, matching the legacy analytics engine. They ignore
-- daylight saving and are a research convenience, not exchange sessions.
create function journal_private.session_bucket(p timestamptz)
returns text language sql immutable set search_path = '' as $$
  select case when p is null then 'unknown'
    when extract(hour from p at time zone 'UTC') < 7 then 'asia'
    when extract(hour from p at time zone 'UTC') < 12 then 'london'
    when extract(hour from p at time zone 'UTC') < 17 then 'new_york'
    else 'late' end
$$;

-- Ordered series statistics: streaks and closed-trade drawdown from a zero baseline.
create function journal_private.series_stats(v numeric[])
returns jsonb language plpgsql immutable set search_path = '' as $$
declare x numeric; eq numeric := 0; peak numeric := 0; mdd numeric := 0; w int := 0; l int := 0; mw int := 0; ml int := 0;
begin
  foreach x in array coalesce(v, '{}') loop
    eq := eq + x; peak := greatest(peak, eq); mdd := least(mdd, eq - peak);
    if x > 0 then w := w + 1; l := 0; elsif x < 0 then l := l + 1; w := 0; else w := 0; l := 0; end if;
    mw := greatest(mw, w); ml := greatest(ml, l);
  end loop;
  return jsonb_build_object('max_consecutive_wins', mw, 'max_consecutive_losses', ml, 'max_drawdown', mdd, 'final', eq, 'peak', peak);
end $$;

create function journal_private.wilson(p_success int, p_n int)
returns jsonb language plpgsql immutable set search_path = '' as $$
declare z numeric := 1.96; n numeric := p_n; ph numeric; centre numeric; half numeric; den numeric;
begin
  if p_n is null or p_n = 0 then return null; end if;
  ph := p_success::numeric / n;
  den := 1 + z * z / n;
  centre := ph + z * z / (2 * n);
  half := z * sqrt(ph * (1 - ph) / n + z * z / (4 * n * n));
  return jsonb_build_object('low', round((centre - half) / den, 4), 'high', round((centre + half) / den, 4),
    'method', 'Wilson score interval, 95%');
end $$;

-- Eligible trade sample with every research dimension resolved.
create function journal_private.trade_sample(p_owner uuid, a jsonb)
returns table (t public.journal_trades, dims jsonb, realised_r numeric, verified boolean)
language sql stable set search_path = '' as $$
  select t, jsonb_build_object(
      'strategy_version', coalesce(v.name || ' ' || v.version, 'unclassified'),
      'strategy_family', coalesce(v.name, 'unclassified'),
      'symbol', t.symbol, 'asset_class', coalesce(i.asset_class, 'unknown'),
      'account', coalesce(ac.name, 'unassigned'), 'direction', t.direction,
      'session', journal_private.session_bucket(t.opened_at),
      'weekday', coalesce(trim(to_char(t.opened_at at time zone 'UTC', 'Day')), 'unknown'),
      'month', coalesce(to_char(t.opened_at at time zone 'UTC', 'YYYY-MM'), 'unknown'),
      'year', coalesce(to_char(t.opened_at at time zone 'UTC', 'YYYY'), 'unknown'),
      'setup_class', coalesce(t.setup_class, 'unknown'), 'execution_timeframe', coalesce(t.execution_timeframe, 'unknown'),
      'setup_timeframe', coalesce(t.setup_timeframe, 'unknown'), 'trendline_timeframe', coalesce(t.trendline_timeframe, 'unknown'),
      'stop_method', coalesce(t.stop_method, 'unknown'), 'atr_buffer', coalesce(t.atr_buffer, 'unknown'),
      'target_r_planned', coalesce(t.target_r_planned::text, 'unknown'), 'trading_mode', t.trading_mode,
      'adherence', t.adherence, 'pnl_source', coalesce(t.realised_pnl_source, 'unknown')),
    case when t.realised_net_pnl is not null and t.initial_risk_amount is not null and t.risk_currency = t.pnl_currency
         then t.realised_net_pnl / t.initial_risk_amount end,
    journal_private.verified_eligible(t)
  from public.journal_trades t
  left join public.journal_strategies v on v.id = t.strategy_version_id and v.owner_id = t.owner_id
  left join public.journal_instruments i on i.id = t.instrument_id and i.owner_id = t.owner_id
  left join public.journal_accounts ac on ac.id = t.account_id and ac.owner_id = t.owner_id
  where t.owner_id = p_owner and t.execution_status = 'closed'
    and t.trading_mode = coalesce(a ->> 'trading_mode', 'live')
    and (not a ? 'strategy_version_id' or t.strategy_version_id = journal_private.u(a, 'strategy_version_id'))
    and (not a ? 'strategy_family_id' or v.family_id = journal_private.u(a, 'strategy_family_id'))
    and (not a ? 'symbol' or t.symbol = journal_private.normalise_symbol(a ->> 'symbol'))
    and (not a ? 'account_id' or t.account_id = journal_private.u(a, 'account_id'))
    and (not a ? 'direction' or t.direction = a ->> 'direction')
    and (not a ? 'setup_class' or t.setup_class = a ->> 'setup_class')
    and (not a ? 'execution_timeframe' or t.execution_timeframe = a ->> 'execution_timeframe')
    and (not a ? 'trendline_timeframe' or t.trendline_timeframe = a ->> 'trendline_timeframe')
    and (not a ? 'stop_method' or t.stop_method = a ->> 'stop_method')
    and (not a ? 'target_r_planned' or t.target_r_planned = journal_private.n(a, 'target_r_planned'))
    and (not a ? 'session' or journal_private.session_bucket(t.opened_at) = a ->> 'session')
    and (not a ? 'adherence' or t.adherence = a ->> 'adherence')
    and (not a ? 'from' or t.closed_at >= journal_private.ts(a, 'from'))
    and (not a ? 'to' or t.closed_at < journal_private.ts(a, 'to'))
    and (not a ? 'behaviour_category' or exists (select 1 from public.journal_behaviour_events b where b.owner_id = t.owner_id
         and (b.trade_id = t.id or (b.trade_id is null and b.entry_id = t.entry_id)) and b.category = a ->> 'behaviour_category'))
$$;

create function journal_private.tool_get_performance(p_owner uuid, a jsonb)
returns jsonb language plpgsql set search_path = '' as $$
declare
  verified_only boolean := coalesce((a ->> 'verified_only')::boolean, true);
  v_dims text[] := coalesce((select array_agg(x) from jsonb_array_elements_text(a -> 'group_by') x), '{}');
  allowed text[] := array['strategy_version','strategy_family','symbol','asset_class','account','direction','session','weekday','month','year',
    'setup_class','execution_timeframe','setup_timeframe','trendline_timeframe','stop_method','atr_buffer','target_r_planned','trading_mode','adherence','pnl_source'];
  groups jsonb; excluded jsonb; d text;
begin
  foreach d in array v_dims loop
    if not d = any (allowed) then perform journal_private.err('INVALID_ARGUMENTS', format('Unknown group_by dimension %s.', d)); end if;
  end loop;
  with s as (select * from journal_private.trade_sample(p_owner, a)),
  used as (select * from s where (not verified_only or verified) and (s.t).realised_net_pnl is not null),
  keyed as (select u.*, (select coalesce(jsonb_object_agg(k, u.dims -> k), '{}') from unnest(v_dims) k) gkey, (u.t).pnl_currency ccy from used u),
  agg as (
    select gkey, ccy, count(*) n,
      count(*) filter (where (t).realised_net_pnl > 0) wins,
      count(*) filter (where (t).realised_net_pnl < 0) losses,
      count(*) filter (where (t).realised_net_pnl = 0) be,
      sum((t).realised_net_pnl) net,
      sum((t).realised_net_pnl) filter (where (t).realised_net_pnl > 0) gp,
      -sum((t).realised_net_pnl) filter (where (t).realised_net_pnl < 0) gl,
      avg((t).realised_net_pnl) filter (where (t).realised_net_pnl > 0) avg_win,
      avg((t).realised_net_pnl) filter (where (t).realised_net_pnl < 0) avg_loss,
      count(realised_r) r_n, avg(realised_r) r_avg, sum(realised_r) r_sum, stddev_samp(realised_r) r_sd,
      percentile_cont(0.5) within group (order by realised_r) r_med,
      avg(extract(epoch from ((t).closed_at - (t).opened_at)) / 60) filter (where (t).opened_at is not null) hold_avg,
      percentile_cont(0.5) within group (order by extract(epoch from ((t).closed_at - (t).opened_at)) / 60) hold_med,
      array_agg((t).realised_net_pnl order by (t).closed_at, (t).id) seq,
      array_agg(realised_r order by (t).closed_at, (t).id) filter (where realised_r is not null) rseq
    from keyed group by gkey, ccy)
  select coalesce(jsonb_agg(jsonb_build_object(
      'group', gkey, 'currency', ccy, 'trades', n, 'wins', wins, 'losses', losses, 'breakeven', be,
      'win_rate', round(wins::numeric / n, 6), 'win_rate_ci95', journal_private.wilson(wins::int, n::int),
      'net_pnl', net, 'expectancy_per_trade', round(net / n, 8),
      'average_win', avg_win, 'average_loss', avg_loss,
      'payoff_ratio', case when avg_loss is not null and avg_win is not null then round(avg_win / abs(avg_loss), 6) end,
      'profit_factor', case when gl > 0 then round(coalesce(gp, 0) / gl, 6) end,
      'profit_factor_note', case when coalesce(gl, 0) = 0 and n > 0 then 'No losing trades in sample: profit factor is undefined, not infinite.' end,
      'r_coverage', r_n, 'average_r', round(r_avg, 6), 'median_r', round(r_med::numeric, 6), 'total_r', round(r_sum, 6),
      'r_standard_error', case when r_n > 1 then round(r_sd / sqrt(r_n::numeric), 6) end,
      'holding_minutes_avg', round(hold_avg, 2), 'holding_minutes_median', round(hold_med::numeric, 2),
      'series', journal_private.series_stats(seq),
      'r_series', case when rseq is not null then journal_private.series_stats(rseq) end,
      'sample_warning', case when n < 30 then format('Only %s trades: treat as anecdotal, not evidence of an edge.', n)
                             when n < 100 then 'Moderate sample: estimates are still uncertain; see confidence intervals.' end)
      order by gkey::text, ccy), '[]')
    into groups from agg;
  with s as (select * from journal_private.trade_sample(p_owner, a))
  select jsonb_build_object(
      'closed_trades_matching_filters', count(*),
      'excluded_unverified', count(*) filter (where verified_only and not verified),
      'excluded_missing_pnl', count(*) filter (where (s.t).realised_net_pnl is null),
      'missing_realised_r', count(*) filter (where realised_r is null),
      'open_positions_not_included', (select count(*) from public.journal_trades where owner_id = p_owner and execution_status in ('open','partially_closed')))
    into excluded from s;
  return journal_private.result('performance', null, jsonb_build_object(
    'filters', a, 'verified_only', verified_only, 'trading_mode', coalesce(a ->> 'trading_mode', 'live'),
    'groups', groups, 'data_coverage', excluded,
    'definitions', jsonb_build_object(
      'win', 'net realised P&L > 0', 'loss', 'net realised P&L < 0', 'breakeven', 'net realised P&L = 0',
      'expectancy_per_trade', 'mean net realised P&L per trade, in the group currency',
      'profit_factor', 'gross profit / |gross loss|; undefined when there are no losses',
      'realised_r', 'net realised P&L / initial monetary risk (same currency only)',
      'max_drawdown', 'largest peak-to-trough fall of cumulative closed-trade P&L from a zero baseline (realised, not equity)',
      'currencies', 'groups are always split by currency; amounts in different currencies are never added')));
end $$;

create function journal_private.tool_get_behaviour_stats(p_owner uuid, a jsonb)
returns jsonb language plpgsql set search_path = '' as $$
declare out jsonb;
begin
  select jsonb_build_object(
    'categories', coalesce((select jsonb_agg(x order by (x ->> 'occurrences')::int desc) from (
        select jsonb_build_object('category', category, 'occurrences', count(*),
          'user_confirmed', count(*) filter (where status = 'user_confirmed'), 'ai_inferred', count(*) filter (where status = 'ai_inferred'),
          'first_seen', min(coalesce(occurred_at, created_at)), 'last_seen', max(coalesce(occurred_at, created_at)),
          'verified_financial_impact', (select jsonb_object_agg(cc, s) from (select impact_currency cc, sum(financial_impact) s
              from public.journal_behaviour_events b2 where b2.owner_id = p_owner and b2.category = b.category
              and impact_provenance in ('user_confirmed','broker_imported','calculated') and financial_impact is not null group by impact_currency) z),
          'preventative_actions', (select jsonb_agg(distinct preventative_action) from public.journal_behaviour_events b3
              where b3.owner_id = p_owner and b3.category = b.category and preventative_action <> '')) x
        from public.journal_behaviour_events b where b.owner_id = p_owner
          and (not a ? 'from' or coalesce(occurred_at, created_at) >= journal_private.ts(a, 'from'))
        group by category) q), '[]'),
    'loss_classification', coalesce((select jsonb_agg(jsonb_build_object('classification', cls, 'currency', ccy, 'trades', n, 'net_pnl', s))
        from (select case adherence when 'followed' then 'system_loss' when 'unknown' then 'unknown' else 'execution_loss' end cls,
                     pnl_currency ccy, count(*) n, sum(realised_net_pnl) s
                from public.journal_trades t where owner_id = p_owner and journal_private.verified_eligible(t) and realised_net_pnl < 0
               group by 1, 2) z), '[]'),
    'adherence_by_month', coalesce((select jsonb_agg(jsonb_build_object('month', m, 'followed', f, 'deviated', d, 'unknown', u) order by m)
        from (select to_char(closed_at, 'YYYY-MM') m, count(*) filter (where adherence = 'followed') f,
                     count(*) filter (where adherence in ('deviated','partially_followed')) d, count(*) filter (where adherence = 'unknown') u
                from public.journal_trades where owner_id = p_owner and execution_status = 'closed' group by 1) z), '[]'),
    'note', 'Losses with followed rules are system losses, not mistakes. Wins are not evidence of good execution on their own. Categories describe recorded behaviour only; they are not psychological diagnoses.')
  into out;
  return journal_private.result('behaviour_stats', null, out);
end $$;

create function journal_private.tool_get_forward_test_stats(p_owner uuid, a jsonb)
returns jsonb language plpgsql set search_path = '' as $$
declare out jsonb;
begin
  select jsonb_build_object(
    'evaluations', count(*),
    'directional', jsonb_build_object('correct', count(*) filter (where directional_result = 'correct'),
        'incorrect', count(*) filter (where directional_result = 'incorrect'), 'indeterminate', count(*) filter (where directional_result = 'indeterminate'),
        'accuracy', round(count(*) filter (where directional_result = 'correct')::numeric / nullif(count(*) filter (where directional_result in ('correct','incorrect')), 0), 4),
        'ci95', journal_private.wilson((count(*) filter (where directional_result = 'correct'))::int, (count(*) filter (where directional_result in ('correct','incorrect')))::int)),
    'setup_identification', jsonb_build_object('correct', count(*) filter (where setup_identification = 'correct'), 'incorrect', count(*) filter (where setup_identification = 'incorrect')),
    'trigger', jsonb_build_object('correct', count(*) filter (where trigger_result = 'correct'), 'incorrect', count(*) filter (where trigger_result = 'incorrect')),
    'invalidation', jsonb_build_object('correct', count(*) filter (where invalidation_result = 'correct'), 'incorrect', count(*) filter (where invalidation_result = 'incorrect')),
    'hypothetical_outcomes', (select jsonb_object_agg(hypothetical_outcome, n) from (select hypothetical_outcome, count(*) n
        from public.journal_forward_evaluations where owner_id = p_owner group by 1) z),
    'scenario_statuses', (select jsonb_object_agg(st, n) from (select r ->> 'status' st, count(*) n from public.journal_forward_evaluations f,
        jsonb_array_elements(f.scenario_results) r where f.owner_id = p_owner group by 1) z),
    'note', 'A correct directional call is not a profitable trade; executed outcomes are reported in performance statistics separately.')
  into out from public.journal_forward_evaluations where owner_id = p_owner;
  return journal_private.result('forward_test_stats', null, out);
end $$;

create function journal_private.tool_get_data_quality_report(p_owner uuid, a jsonb)
returns jsonb language plpgsql set search_path = '' as $$
declare out jsonb;
begin
  select jsonb_build_object(
    'trades_missing_entry_price', coalesce((select jsonb_agg(jsonb_build_object('trade_id', id, 'case_id', entry_id, 'symbol', symbol))
        from public.journal_trades where owner_id = p_owner and execution_status <> 'cancelled' and avg_entry_price is null), '[]'),
    'trades_missing_initial_stop', coalesce((select jsonb_agg(jsonb_build_object('trade_id', id, 'case_id', entry_id, 'symbol', symbol))
        from public.journal_trades where owner_id = p_owner and execution_status <> 'cancelled' and initial_stop is null), '[]'),
    'trades_missing_initial_risk', coalesce((select jsonb_agg(jsonb_build_object('trade_id', id, 'case_id', entry_id, 'symbol', symbol))
        from public.journal_trades where owner_id = p_owner and execution_status = 'closed' and initial_risk_amount is null), '[]'),
    'unconfirmed_outcomes', coalesce((select jsonb_agg(jsonb_build_object('trade_id', id, 'case_id', entry_id, 'symbol', symbol,
          'reported_r', user_reported_r, 'pnl_source', realised_pnl_source))
        from public.journal_trades t where owner_id = p_owner and execution_status = 'closed' and not journal_private.verified_eligible(t)), '[]'),
    'cases_without_original_image', coalesce((select jsonb_agg(jsonb_build_object('case_id', c.id, 'title', c.title))
        from public.journal_entries c where c.owner_id = p_owner and c.lifecycle_state <> 'archived'
         and not exists (select 1 from public.journal_attachments x where x.entry_id = c.id and x.owner_id = p_owner
                          and x.role in ('original_chart','original_position_screenshot'))), '[]'),
    'pending_evidence', coalesce((select jsonb_agg(jsonb_build_object('request_id', id, 'case_id', entry_id, 'role', role, 'since', created_at))
        from public.journal_evidence_requests where owner_id = p_owner and status = 'pending'), '[]'),
    'cases_with_conflicts', coalesce((select jsonb_agg(jsonb_build_object('case_id', id, 'title', title, 'question', data_quality -> 'next_question'))
        from public.journal_entries where owner_id = p_owner and coalesce((data_quality ->> 'conflicts')::int, 0) > 0), '[]'),
    'cases_with_open_questions', coalesce((select jsonb_agg(jsonb_build_object('case_id', id, 'title', title, 'question', data_quality -> 'next_question'))
        from public.journal_entries where owner_id = p_owner and coalesce((data_quality ->> 'missing_required')::int, 0) > 0), '[]'),
    'duplicate_candidates', coalesce((select jsonb_agg(jsonb_build_object('trade_a', x.id, 'trade_b', y.id, 'symbol', x.symbol, 'direction', x.direction))
        from public.journal_trades x join public.journal_trades y on y.owner_id = x.owner_id and y.id > x.id and y.symbol = x.symbol
         and y.direction = x.direction and y.entry_id <> x.entry_id and y.account_id is not distinct from x.account_id
         and abs(extract(epoch from (y.opened_at - x.opened_at))) <= 600
         where x.owner_id = p_owner and x.execution_status <> 'cancelled' and y.execution_status <> 'cancelled'), '[]'),
    'closed_trades_without_market_data', (select count(*) from public.journal_trades t where t.owner_id = p_owner and t.execution_status = 'closed'
        and not exists (select 1 from public.journal_market_candles m where m.owner_id = p_owner and m.symbol = t.symbol
                         and m.ts between t.opened_at and t.closed_at)),
    'note', 'Each item can be resolved conversationally: ask ChatGPT to fix the case and it will use assess_completeness for the exact question.')
  into out;
  return journal_private.result('data_quality', null, out);
end $$;

---------------------------------------------------------------------------
-- Market data, excursions and research
---------------------------------------------------------------------------

-- Streamlit-only (not exposed to ChatGPT): bulk candle import with metadata.
create function journal_private.tool_import_market_candles(p_owner uuid, a jsonb)
returns jsonb language plpgsql set search_path = '' as $$
declare n int;
begin
  insert into public.journal_market_candles(owner_id, provider, symbol, timeframe, ts, open, high, low, close, volume, source_timezone)
  select p_owner, a ->> 'provider', journal_private.normalise_symbol(a ->> 'symbol'), a ->> 'timeframe', (c ->> 'ts')::timestamptz,
         (c ->> 'open')::numeric, (c ->> 'high')::numeric, (c ->> 'low')::numeric, (c ->> 'close')::numeric, (c ->> 'volume')::numeric,
         coalesce(a ->> 'source_timezone', 'UTC')
    from jsonb_array_elements(a -> 'candles') c
  on conflict (owner_id, provider, symbol, timeframe, ts) do nothing;
  get diagnostics n = row_count;
  return journal_private.result('market_data_import', null, jsonb_build_object('inserted', n,
    'skipped_existing', jsonb_array_length(a -> 'candles') - n, 'provider', a ->> 'provider', 'symbol', journal_private.normalise_symbol(a ->> 'symbol'),
    'timeframe', a ->> 'timeframe'));
end $$;

create function journal_private.tf_minutes(tf text)
returns integer language sql immutable set search_path = '' as $$
  select case when tf ~ '^[0-9]+m$' then left(tf, -1)::int when tf ~ '^[0-9]+h$' then left(tf, -1)::int * 60
              when tf ~ '^[0-9]+d$' then left(tf, -1)::int * 1440 when tf ~ '^[0-9]+w$' then left(tf, -1)::int * 10080 end
$$;

-- Walk candles after entry until stop or target. Same-candle stop+target is
-- 'ambiguous' (intrabar order unknown) and is never resolved favourably.
create function journal_private.walk_path(p_owner uuid, p_provider text, p_symbol text, p_tf text, p_from timestamptz,
  p_dir text, p_stop numeric, p_target numeric, p_max_bars int)
returns jsonb language plpgsql stable set search_path = '' as $$
declare c record; sgn int := journal_private.dir_sign(p_dir); bars int := 0; prev timestamptz; gap interval;
  hit_stop boolean; hit_target boolean;
begin
  gap := make_interval(mins => 3 * journal_private.tf_minutes(p_tf));
  for c in select * from public.journal_market_candles where owner_id = p_owner and provider = p_provider and symbol = p_symbol
            and timeframe = p_tf and ts >= p_from order by ts limit p_max_bars loop
    if bars = 0 and c.ts - p_from > gap then return jsonb_build_object('outcome', 'no_data', 'reason', 'first candle after entry is too late'); end if;
    if prev is not null and c.ts - prev > gap then return jsonb_build_object('outcome', 'data_gap', 'bars', bars, 'at', prev); end if;
    bars := bars + 1; prev := c.ts;
    hit_stop := case when sgn = 1 then c.low <= p_stop else c.high >= p_stop end;
    hit_target := p_target is not null and case when sgn = 1 then c.high >= p_target else c.low <= p_target end;
    if hit_stop and hit_target then return jsonb_build_object('outcome', 'ambiguous', 'bars', bars, 'at', c.ts); end if;
    if hit_stop then return jsonb_build_object('outcome', 'stopped', 'bars', bars, 'at', c.ts); end if;
    if hit_target then return jsonb_build_object('outcome', 'target', 'bars', bars, 'at', c.ts); end if;
  end loop;
  if bars = 0 then return jsonb_build_object('outcome', 'no_data'); end if;
  return jsonb_build_object('outcome', 'unresolved', 'bars', bars, 'at', prev);
end $$;

create function journal_private.atr_before(p_owner uuid, p_provider text, p_symbol text, p_tf text, p_at timestamptz, p_period int)
returns numeric language sql stable set search_path = '' as $$
  -- Simple average of true range over the last p_period *completed* candles
  -- before the decision time: only information available at entry.
  with c as (select ts, high, low, close, lag(close) over (order by ts) pc from public.journal_market_candles
              where owner_id = p_owner and provider = p_provider and symbol = p_symbol and timeframe = p_tf
                and ts + make_interval(mins => journal_private.tf_minutes(p_tf)) <= p_at
              order by ts desc limit p_period + 1)
  select case when count(pc) >= p_period then avg(greatest(high - low, abs(high - pc), abs(low - pc))) end
    from (select * from c where pc is not null order by ts desc limit p_period) z
$$;

create function journal_private.ladder_summary(p_outcomes jsonb, p_cost_r numeric)
returns jsonb language plpgsql immutable set search_path = '' as $$
declare n int; tgt int; stp int; amb int; unres int; rvals numeric[] := '{}'; o jsonb; r numeric;
begin
  select count(*) filter (where x ->> 'outcome' in ('target','stopped','ambiguous')),
         count(*) filter (where x ->> 'outcome' = 'target'), count(*) filter (where x ->> 'outcome' = 'stopped'),
         count(*) filter (where x ->> 'outcome' = 'ambiguous'), count(*) filter (where x ->> 'outcome' = 'unresolved')
    into n, tgt, stp, amb, unres from jsonb_array_elements(p_outcomes) x;
  for o in select x from jsonb_array_elements(p_outcomes) x where x ->> 'outcome' in ('target','stopped','ambiguous') order by x ->> 'at' loop
    r := case o ->> 'outcome' when 'target' then (o ->> 'reward_r')::numeric else -1 end - coalesce(p_cost_r, 0);
    rvals := rvals || r;
  end loop;
  return jsonb_build_object('resolved', n, 'target_hits', tgt, 'stopped', stp, 'ambiguous_counted_as_loss', amb, 'unresolved', unres,
    'target_attainment_rate', case when n > 0 then round(tgt::numeric / n, 4) end,
    'attainment_ci95', journal_private.wilson(tgt, n),
    'expectancy_r', case when n > 0 then round((select avg(x) from unnest(rvals) x), 4) end,
    'total_r', (select round(sum(x), 4) from unnest(rvals) x),
    'profit_factor_r', (select case when sum(-x) filter (where x < 0) > 0 then round(sum(x) filter (where x > 0) / sum(-x) filter (where x < 0), 4) end from unnest(rvals) x),
    'avg_bars_to_resolution', (select round(avg((x ->> 'bars')::numeric), 2) from jsonb_array_elements(p_outcomes) x where x ->> 'outcome' in ('target','stopped','ambiguous')),
    'series', journal_private.series_stats(rvals));
end $$;

create function journal_private.run_ladder(p_owner uuid, e public.journal_experiments)
returns jsonb language plpgsql set search_path = '' as $$
declare
  v jsonb := e.variables; v_provider text := v ->> 'provider'; v_tf text := v ->> 'timeframe'; maxbars int := coalesce((v ->> 'max_bars')::int, 500);
  cost numeric := journal_private.n(v, 'cost_r'); s record; variants jsonb := '[]'; variant jsonb; per jsonb; outcomes jsonb;
  dist numeric; stop numeric; target numeric; atr numeric; trades_used int := 0; skipped jsonb := '[]'; buf numeric; tr numeric;
  sample jsonb := coalesce(e.sample_definition, '{}');
begin
  if v_provider is null or v_tf is null then
    perform journal_private.err('MISSING_FIELD', 'variables.provider and variables.timeframe name the candle data to replay.');
  end if;
  if e.method = 'target_ladder' then
    for variant in select jsonb_build_object('label', x::text || 'R', 'target_r', x) from jsonb_array_elements(coalesce(v -> 'targets_r', '[1,2,3,4,5]')) x loop
      variants := variants || variant;
    end loop;
  else
    for variant in select jsonb_build_object('label', x::text || ' ATR', 'atr_buffer', x) from jsonb_array_elements(coalesce(v -> 'atr_buffers', '[0,0.25,0.5,0.75,1,1.5]')) x loop
      variants := variants || variant;
    end loop;
  end if;
  per := '{}';
  for s in select * from journal_private.trade_sample(p_owner, sample || jsonb_build_object('trading_mode', coalesce(sample ->> 'trading_mode', 'live'))) loop
    if (s.t).avg_entry_price is null or (s.t).initial_stop is null or (s.t).opened_at is null then
      skipped := skipped || jsonb_build_object('trade_id', (s.t).id, 'reason', 'needs actual entry, initial stop and entry time'); continue;
    end if;
    dist := journal_private.dir_sign((s.t).direction) * ((s.t).avg_entry_price - (s.t).initial_stop);
    if dist <= 0 then skipped := skipped || jsonb_build_object('trade_id', (s.t).id, 'reason', 'stop not on loss side'); continue; end if;
    if e.method = 'stop_buffer_ladder' then
      atr := journal_private.atr_before(p_owner, v_provider, (s.t).symbol, coalesce(v ->> 'atr_timeframe', v_tf), (s.t).opened_at, coalesce((v ->> 'atr_period')::int, 14));
      if atr is null then skipped := skipped || jsonb_build_object('trade_id', (s.t).id, 'reason', 'not enough candles before entry for ATR'); continue; end if;
    end if;
    trades_used := trades_used + 1;
    for variant in select x from jsonb_array_elements(variants) x loop
      if e.method = 'target_ladder' then
        stop := (s.t).initial_stop; tr := (variant ->> 'target_r')::numeric;
        target := (s.t).avg_entry_price + journal_private.dir_sign((s.t).direction) * tr * dist;
      else
        buf := (variant ->> 'atr_buffer')::numeric;
        stop := (s.t).initial_stop - journal_private.dir_sign((s.t).direction) * buf * atr;
        tr := coalesce(journal_private.n(v, 'target_r'), 2);
        target := (s.t).avg_entry_price + journal_private.dir_sign((s.t).direction) * tr * (dist + buf * atr);
      end if;
      outcomes := coalesce(per -> (variant ->> 'label'), '[]') || (journal_private.walk_path(p_owner, v_provider, (s.t).symbol, v_tf, (s.t).opened_at,
        (s.t).direction, stop, target, maxbars) || jsonb_build_object('trade_id', (s.t).id, 'reward_r', tr));
      per := per || jsonb_build_object(variant ->> 'label', outcomes);
    end loop;
  end loop;
  return jsonb_build_object('result_kind', 'empirical', 'method', e.method, 'trades_replayed', trades_used, 'skipped', skipped,
    'variants', coalesce((select jsonb_agg(jsonb_build_object('variant', x ->> 'label', 'summary', journal_private.ladder_summary(per -> (x ->> 'label'), cost),
        'outcomes', per -> (x ->> 'label'))) from jsonb_array_elements(variants) x), '[]'),
    'assumptions', jsonb_build_object('candles', jsonb_build_object('provider', v_provider, 'timeframe', v_tf),
      'replay_starts', 'first candle opening at or after the recorded entry time; the remainder of the entry candle is not replayed',
      'same_candle_stop_and_target', 'ambiguous; counted as a full loss (conservative); favourable intrabar ordering is never assumed',
      'costs_r', coalesce(cost, 0), 'atr', case when e.method = 'stop_buffer_ladder' then 'simple mean true range over the last N completed candles before entry' end,
      'max_bars', maxbars),
    'sample_warning', case when trades_used < 30 then format('Only %s trades replayed: results are anecdotal.', trades_used) end);
end $$;

create function journal_private.run_hypothetical(e public.journal_experiments)
returns jsonb language plpgsql immutable set search_path = '' as $$
declare v jsonb; out jsonb := '[]'; p numeric; rr numeric; lr numeric; n numeric; cost numeric; ex numeric;
begin
  for v in select x from jsonb_array_elements(coalesce(e.assumptions -> 'variants', '[]')) x loop
    p := (v ->> 'win_rate')::numeric; rr := (v ->> 'reward_r')::numeric; lr := coalesce((v ->> 'loss_r')::numeric, 1);
    n := (v ->> 'trades_per_period')::numeric; cost := coalesce((v ->> 'cost_r')::numeric, 0);
    if p is null or rr is null or p < 0 or p > 1 or rr <= 0 or lr <= 0 then
      perform journal_private.err('INVALID_ARGUMENTS', 'Each variant needs win_rate in [0,1] and positive reward_r (and optional loss_r).');
    end if;
    ex := p * rr - (1 - p) * lr - cost;
    out := out || jsonb_build_object('label', coalesce(v ->> 'label', rr || 'R @ ' || round(p * 100) || '%'),
      'assumed_inputs', v, 'expectancy_r_per_trade', round(ex, 6),
      'breakeven_win_rate', round((lr + cost) / (rr + lr), 6),
      'stddev_r_per_trade', round(sqrt(p * (rr - cost - ex)^2 + (1 - p) * (-lr - cost - ex)^2), 6),
      'expected_r_per_period', case when n is not null then round(ex * n, 6) end,
      'expected_longest_losing_streak_per_period', case when n is not null and p < 1 and p > 0 then round(ln(n * p) / ln(1 / (1 - p)), 2) end);
  end loop;
  return jsonb_build_object('result_kind', 'hypothetical', 'variants', out,
    'label', 'HYPOTHETICAL: computed from assumed win rates and payoffs, not from your trades. Measured results must come from an empirical method.');
end $$;

create function journal_private.tool_create_experiment(p_owner uuid, a jsonb)
returns jsonb language plpgsql set search_path = '' as $$
declare x public.journal_experiments;
begin
  if a ? 'strategy_version_id' then perform journal_private.load_version(p_owner, journal_private.u(a, 'strategy_version_id')); end if;
  insert into public.journal_experiments(owner_id, strategy_version_id, title, hypothesis, user_statement, method, variables, control,
      assumptions, sample_definition, methodology, sample_split)
  values (p_owner, journal_private.u(a, 'strategy_version_id'), a ->> 'title', a ->> 'hypothesis', coalesce(a ->> 'user_statement', ''),
      a ->> 'method', coalesce(a -> 'variables', '{}'), coalesce(a -> 'control', '{}'), coalesce(a -> 'assumptions', '{}'),
      coalesce(a -> 'sample_definition', '{}'), coalesce(a ->> 'methodology', ''), coalesce(a ->> 'sample_split', 'unspecified'))
  returning * into x;
  return journal_private.result('experiment', x.id, to_jsonb(x));
end $$;

create function journal_private.tool_update_experiment(p_owner uuid, a jsonb)
returns jsonb language plpgsql set search_path = '' as $$
declare x public.journal_experiments; ch jsonb := a -> 'changes';
begin
  select * into x from public.journal_experiments where id = journal_private.u(a, 'experiment_id') and owner_id = p_owner for update;
  if not found then perform journal_private.err('NOT_FOUND', 'Experiment not found.'); end if;
  if x.revision <> (a ->> 'expected_revision')::int then perform journal_private.err('CONFLICT', 'Experiment changed; read it again.'); end if;
  update public.journal_experiments set
    hypothesis = coalesce(ch ->> 'hypothesis', hypothesis), variables = coalesce(ch -> 'variables', variables),
    control = coalesce(ch -> 'control', control), assumptions = coalesce(ch -> 'assumptions', assumptions),
    sample_definition = coalesce(ch -> 'sample_definition', sample_definition), methodology = coalesce(ch ->> 'methodology', methodology),
    sample_split = coalesce(ch ->> 'sample_split', sample_split), status = coalesce(ch ->> 'status', status),
    revision = revision + 1, updated_at = now()
  where id = x.id returning * into x;
  return journal_private.result('experiment', x.id, to_jsonb(x));
end $$;

create function journal_private.tool_run_experiment(p_owner uuid, a jsonb)
returns jsonb language plpgsql set search_path = '' as $$
declare x public.journal_experiments; r jsonb;
begin
  select * into x from public.journal_experiments where id = journal_private.u(a, 'experiment_id') and owner_id = p_owner for update;
  if not found then perform journal_private.err('NOT_FOUND', 'Experiment not found.'); end if;
  if x.method = 'hypothetical_expectancy' then r := journal_private.run_hypothetical(x);
  elsif x.method in ('target_ladder','stop_buffer_ladder') then r := journal_private.run_ladder(p_owner, x);
  elsif x.method = 'group_comparison' then
    r := (journal_private.tool_get_performance(p_owner, x.sample_definition || jsonb_build_object('group_by', coalesce(x.variables -> 'group_by', '[]'))) -> 'data')
         || '{"result_kind":"empirical"}';
  elsif x.method = 'forward_test' then
    r := (journal_private.tool_get_forward_test_stats(p_owner, '{}') -> 'data') || '{"result_kind":"empirical"}';
  end if;
  r := r || jsonb_build_object('run_at', now(), 'sample_split', x.sample_split);
  update public.journal_experiments set results = r, result_kind = r ->> 'result_kind', status = 'completed', last_run_at = now(),
    revision = revision + 1, updated_at = now() where id = x.id returning * into x;
  return journal_private.result('experiment', x.id, to_jsonb(x));
end $$;

create function journal_private.tool_get_excursion_analysis(p_owner uuid, a jsonb)
returns jsonb language plpgsql set search_path = '' as $$
declare s record; v_provider text := a ->> 'provider'; v_tf text := a ->> 'timeframe'; rows jsonb := '[]'; skipped jsonb := '[]';
  lo numeric; hi numeric; n int; dist numeric; sgn int; mae numeric; mfe numeric; pv numeric;
begin
  if v_provider is null or v_tf is null then perform journal_private.err('MISSING_FIELD', 'provider and timeframe name the candle data.'); end if;
  for s in select * from journal_private.trade_sample(p_owner, a - 'provider' - 'timeframe') loop
    if (s.t).avg_entry_price is null or (s.t).opened_at is null or (s.t).closed_at is null then
      skipped := skipped || jsonb_build_object('trade_id', (s.t).id, 'reason', 'needs actual entry price, entry time and exit time'); continue;
    end if;
    select min(low), max(high), count(*) into lo, hi, n from public.journal_market_candles
     where owner_id = p_owner and provider = a ->> 'provider' and symbol = (s.t).symbol and timeframe = v_tf
       and ts + make_interval(mins => journal_private.tf_minutes(v_tf)) > (s.t).opened_at and ts < (s.t).closed_at;
    if n = 0 or n < extract(epoch from ((s.t).closed_at - (s.t).opened_at)) / 60 / journal_private.tf_minutes(v_tf) * 0.9 then
      skipped := skipped || jsonb_build_object('trade_id', (s.t).id, 'reason', 'candle coverage of the holding period is incomplete'); continue;
    end if;
    sgn := journal_private.dir_sign((s.t).direction);
    mae := greatest(0, case when sgn = 1 then (s.t).avg_entry_price - lo else hi - (s.t).avg_entry_price end);
    mfe := greatest(0, case when sgn = 1 then hi - (s.t).avg_entry_price else (s.t).avg_entry_price - lo end);
    dist := case when (s.t).initial_stop is not null then sgn * ((s.t).avg_entry_price - (s.t).initial_stop) end;
    select point_value into pv from public.journal_instruments where id = (s.t).instrument_id and owner_id = p_owner;
    rows := rows || jsonb_build_object('trade_id', (s.t).id, 'symbol', (s.t).symbol, 'setup_class', (s.t).setup_class,
      'strategy', s.dims ->> 'strategy_version', 'mae_price', mae, 'mfe_price', mfe,
      'mae_r', case when dist > 0 then round(mae / dist, 4) end, 'mfe_r', case when dist > 0 then round(mfe / dist, 4) end,
      'mae_money', case when pv is not null and (s.t).entry_quantity is not null then mae * pv * (s.t).entry_quantity end,
      'mfe_money', case when pv is not null and (s.t).entry_quantity is not null then mfe * pv * (s.t).entry_quantity end,
      'realised_r', s.realised_r, 'result', case when (s.t).realised_net_pnl > 0 then 'win' when (s.t).realised_net_pnl < 0 then 'loss' else 'breakeven' end);
  end loop;
  return journal_private.result('excursion_analysis', null, jsonb_build_object('trades', rows, 'skipped', skipped,
    'method', 'Highest high / lowest low of candles overlapping the holding period. Entry and exit candles are included whole, so excursions are an upper bound at this resolution. Screenshots are never used for MAE/MFE.',
    'provider', v_provider, 'timeframe', v_tf));
end $$;

---------------------------------------------------------------------------
-- Chart reconstructions (spec validated by the gateway's schema first)
---------------------------------------------------------------------------

create function journal_private.tool_save_chart_reconstruction(p_owner uuid, a jsonb)
returns jsonb language plpgsql set search_path = '' as $$
declare c public.journal_entries; r public.journal_reconstructions; cls text := a ->> 'accuracy_class'; spec jsonb := a -> 'spec'; ds jsonb;
begin
  c := journal_private.load_case(p_owner, journal_private.u(a, 'entry_id'));
  if a ? 'source_attachment_id' and not exists (select 1 from public.journal_attachments where id = journal_private.u(a, 'source_attachment_id') and owner_id = p_owner and entry_id = c.id) then
    perform journal_private.err('NOT_FOUND', 'source_attachment_id is not an attachment of this case.');
  end if;
  if (spec ->> 'accuracy_class') is distinct from cls then
    perform journal_private.err('INVALID_ARGUMENTS', 'spec.accuracy_class must match accuracy_class.');
  end if;
  if cls = 'verified_market_data' then
    ds := spec -> 'data_source';
    if ds is null or not exists (select 1 from public.journal_market_candles where owner_id = p_owner and provider = ds ->> 'provider'
         and symbol = journal_private.normalise_symbol(ds ->> 'symbol') and timeframe = ds ->> 'timeframe'
         and ts between (ds ->> 'from')::timestamptz and (ds ->> 'to')::timestamptz) then
      perform journal_private.err('NOT_VERIFIED', 'verified_market_data requires stored candles for spec.data_source (provider, symbol, timeframe, from, to).');
    end if;
  end if;
  if cls = 'calibrated' and coalesce(jsonb_array_length(spec -> 'calibration' -> 'price_points'), 0) < 2 then
    perform journal_private.err('NOT_CALIBRATED', 'A calibrated reconstruction needs at least two price-axis calibration points read from the chart.');
  end if;
  insert into public.journal_reconstructions(owner_id, entry_id, source_attachment_id, observation_id, accuracy_class, method, spec, model)
  values (p_owner, c.id, journal_private.u(a, 'source_attachment_id'), journal_private.u(a, 'observation_id'), cls,
          coalesce(a ->> 'method', 'ai_vision_schematic'), spec, a ->> 'model')
  returning * into r;
  update public.journal_entries set last_activity_at = now() where id = c.id and owner_id = p_owner;
  return journal_private.result('chart_reconstruction', r.id, to_jsonb(r), c.id);
end $$;

---------------------------------------------------------------------------
-- Lessons and playbook
---------------------------------------------------------------------------

create function journal_private.tool_create_lesson(p_owner uuid, a jsonb)
returns jsonb language plpgsql set search_path = '' as $$
declare l public.journal_lessons; ids uuid[];
begin
  select coalesce(array_agg(x::uuid), '{}') into ids from jsonb_array_elements_text(coalesce(a -> 'source_entry_ids', '[]')) x;
  if exists (select 1 from unnest(ids) i where not exists (select 1 from public.journal_entries where id = i and owner_id = p_owner)) then
    perform journal_private.err('NOT_FOUND', 'A source case was not found.');
  end if;
  insert into public.journal_lessons(owner_id, source_entry_ids, strategy_family_id, description, evidence, confidence, proposed_rule, validation_status)
  values (p_owner, ids, journal_private.u(a, 'strategy_family_id'), a ->> 'description', coalesce(a ->> 'evidence', ''),
          coalesce(a ->> 'confidence', 'low'), coalesce(a ->> 'proposed_rule', ''), coalesce(a ->> 'validation_status', 'proposed'))
  returning * into l;
  return journal_private.result('lesson', l.id, to_jsonb(l));
end $$;

create function journal_private.tool_get_playbook(p_owner uuid, a jsonb)
returns jsonb language plpgsql set search_path = '' as $$
declare q text := nullif(trim(a ->> 'query'), '');
begin
  return journal_private.result('playbook', null, jsonb_build_object(
    'strategies', coalesce((select jsonb_agg(jsonb_build_object('family', f.name, 'version_id', v.id, 'version', v.version,
        'rules', v.rules, 'locked_at', v.locked_at) order by f.name)
      from public.journal_strategy_families f join lateral (select * from public.journal_strategies s where s.family_id = f.id and s.owner_id = p_owner
        and s.status = 'locked' order by s.locked_at desc nulls last limit 1) v on true where f.owner_id = p_owner and f.status = 'active'), '[]'),
    'lessons', coalesce((select jsonb_agg(to_jsonb(l) order by l.validation_status = 'validated' desc, l.created_at desc)
      from public.journal_lessons l where l.owner_id = p_owner and l.validation_status <> 'rejected'
       and (q is null or l.description ilike '%' || q || '%' or l.proposed_rule ilike '%' || q || '%' or l.evidence ilike '%' || q || '%')), '[]'),
    'preventative_rules', coalesce((select jsonb_agg(distinct jsonb_build_object('category', category, 'action', preventative_action))
      from public.journal_behaviour_events where owner_id = p_owner and preventative_action <> '' and status = 'user_confirmed'), '[]'),
    'related_mistakes', case when q is not null then coalesce((select jsonb_agg(jsonb_build_object('behaviour_id', id, 'case_id', entry_id,
        'category', category, 'user_statement', user_statement, 'at', coalesce(occurred_at, created_at)))
      from public.journal_behaviour_events where owner_id = p_owner and (user_statement ilike '%' || q || '%' or category ilike '%' || q || '%')), '[]') end));
end $$;

create function journal_private.tool_propose_strategy_improvement(p_owner uuid, a jsonb)
returns jsonb language plpgsql set search_path = '' as $$
declare v public.journal_strategies; r jsonb;
begin
  v := journal_private.load_version(p_owner, journal_private.u(a, 'based_on_version_id'));
  r := journal_private.tool_create_strategy_draft(p_owner, jsonb_build_object('name', v.name, 'based_on_version_id', v.id,
    'rules', v.rules || coalesce(a -> 'rules_merge', '{}'),
    'original_explanation', v.original_explanation,
    'change_note', coalesce(a ->> 'rationale', '') || coalesce(' Lessons: ' || (a -> 'lesson_ids')::text, '')));
  return r || jsonb_build_object('warnings', '["Draft only. The locked version is unchanged; the change should be tested before it is locked."]'::jsonb);
end $$;

---------------------------------------------------------------------------
-- Dispatcher
---------------------------------------------------------------------------

create table journal_private.tool_registry (
  name text primary key,
  mutating boolean not null,
  chatgpt boolean not null default true
);
insert into journal_private.tool_registry(name, mutating, chatgpt) values
  ('get_journal_profile', false, true), ('update_journal_preferences', true, true),
  ('create_strategy_draft', true, true), ('update_strategy_draft', true, true), ('lock_strategy_version', true, true),
  ('get_strategy', false, true), ('compare_strategy_versions', false, true), ('assess_strategy_rules', true, true),
  ('propose_strategy_improvement', true, true),
  ('create_journal_case', true, true), ('update_journal_case', true, true), ('get_journal_case', false, true),
  ('search_journal_cases', false, true), ('add_market_observation', true, true), ('add_journal_note', true, true),
  ('request_evidence', true, true), ('save_chart_reconstruction', true, true),
  ('create_trade_plan', true, true), ('confirm_execution', true, true), ('append_fill', true, true),
  ('modify_stop', true, true), ('modify_target', true, true), ('record_partial_close', true, true),
  ('close_trade', true, true), ('set_trade_facts', true, true), ('correct_trade_fact', true, true),
  ('review_trade', true, true), ('get_trade', false, true), ('list_trades', false, true), ('list_open_positions', false, true),
  ('assess_completeness', false, true), ('calculate_trade_math', false, true),
  ('get_performance', false, true), ('get_behaviour_stats', false, true), ('get_forward_test_stats', false, true),
  ('get_data_quality_report', false, true),
  ('create_trading_account', true, true), ('create_prop_rule_set', true, true), ('add_account_snapshot', true, true),
  ('get_account_status', false, true), ('upsert_instrument', true, true), ('resolve_instrument', true, true),
  ('record_behaviour', true, true), ('record_outcome_review', true, true),
  ('create_experiment', true, true), ('update_experiment', true, true), ('run_experiment', true, true),
  ('get_excursion_analysis', false, true),
  ('create_lesson', true, true), ('get_playbook', false, true),
  ('import_market_candles', true, false);

-- auth.users is not readable by API roles; check existence with definer rights.
create function journal_private.owner_exists(p_owner uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from auth.users where id = p_owner and deleted_at is null)
$$;

create function public.journal_tool(p_owner uuid, p_tool text, p_args jsonb default '{}'::jsonb,
  p_request_key text default null, p_actor text default 'chatgpt')
returns jsonb language plpgsql security invoker set search_path = '' as $$
declare
  reg journal_private.tool_registry; prior public.journal_idempotency; h text; r jsonb; env jsonb; assess jsonb;
  c uuid; args jsonb := coalesce(p_args, '{}'::jsonb); state text; nxt text; rev jsonb;
begin
  if p_owner is null or not journal_private.owner_exists(p_owner) then
    perform journal_private.err('UNAUTHORISED', 'Unknown journal owner.');
  end if;
  select * into reg from journal_private.tool_registry where name = p_tool;
  if not found or (p_actor = 'chatgpt' and not reg.chatgpt) then
    perform journal_private.err('UNKNOWN_TOOL', 'Unknown journal tool.');
  end if;
  if jsonb_typeof(args) <> 'object' or args ? 'owner_id' then
    perform journal_private.err('INVALID_ARGUMENTS', 'Arguments must be an object and cannot select an owner.');
  end if;
  if reg.mutating then
    if coalesce(length(p_request_key), 0) not between 1 and 200 then
      perform journal_private.err('REQUEST_KEY_REQUIRED', 'Mutations need a request_id; reuse it only when retrying the identical call.');
    end if;
    perform pg_advisory_xact_lock(hashtextextended(p_owner::text || ':' || p_request_key, 0));
    h := encode(sha256(convert_to(p_tool || ':' || args::text, 'UTF8')), 'hex');
    select * into prior from public.journal_idempotency where owner_id = p_owner and request_key = p_request_key;
    if found then
      if prior.request_hash = h then
        return prior.response || '{"duplicate": true}'::jsonb;
      end if;
      perform journal_private.err('IDEMPOTENCY_CONFLICT', 'This request_id was already used for a different call. Use a new request_id for a new action.');
    end if;
  end if;

  execute format('select journal_private.%I($1, $2)', 'tool_' || p_tool) into r using p_owner, args;

  c := (r ->> 'case_id')::uuid;
  if c is not null and reg.mutating then
    assess := journal_private.assess_case(p_owner, c);
  end if;
  if c is not null then
    select lifecycle_state into state from public.journal_entries where id = c and owner_id = p_owner;
  end if;
  rev := coalesce(r -> 'data' -> 'revision', r -> 'data' -> 'case' -> 'revision');
  nxt := case
    when assess -> 'next_question' is not null and assess -> 'next_question' <> 'null'::jsonb then 'ask_user'
    when assess is not null and exists (select 1 from jsonb_array_elements(assess -> 'missing_optional') x where x ->> 'field' = 'original_chart')
      then 'attach_original_image'
    else null end;
  env := jsonb_build_object(
    'ok', true, 'tool', p_tool, 'duplicate', false,
    'record_type', r -> 'record_type', 'record_id', r -> 'record_id', 'revision', rev,
    'case_id', c, 'lifecycle_state', state,
    'warnings', coalesce(r -> 'warnings', '[]'::jsonb),
    'missing_fields', coalesce(assess -> 'missing_required', '[]'::jsonb),
    'next_question', assess -> 'next_question',
    'next_suggested_action', nxt,
    'data', r -> 'data');
  if reg.mutating then
    insert into public.journal_idempotency(owner_id, request_key, tool, request_hash, response)
    values (p_owner, p_request_key, p_tool, h, env);
    perform journal_private.audit(p_owner, p_actor, p_tool, r ->> 'record_type',
      case when (r ->> 'record_id') ~ '^[0-9a-f-]{36}$' then (r ->> 'record_id')::uuid end, p_request_key,
      jsonb_build_object('case_id', c));
  end if;
  return env;
end $$;
revoke execute on function public.journal_tool(uuid, text, jsonb, text, text) from public, anon, authenticated;
grant execute on function public.journal_tool(uuid, text, jsonb, text, text) to service_role;

grant execute on all functions in schema journal_private to service_role;
revoke execute on all functions in schema journal_private from public, anon, authenticated;
grant select on all tables in schema journal_private to service_role;
