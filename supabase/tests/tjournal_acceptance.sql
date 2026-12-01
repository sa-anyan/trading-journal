-- T-Journal acceptance tests (database level). Runs the primary workflow from
-- the brief — strategy -> chart -> setup -> execution -> clarification -> stop
-- move -> close -> outcome review — plus behaviour, account snapshot,
-- research, financial-correctness, idempotency and security checks.
-- Everything runs in one transaction and rolls back, including Auth users.
begin;
insert into auth.users (id, email, email_confirmed_at) values
 ('00000000-0000-4000-8000-0000000000a1', 'tj-test-a@example.invalid', now()),
 ('00000000-0000-4000-8000-0000000000b2', 'tj-test-b@example.invalid', now());

create function pg_temp.call(p_tool text, p_args jsonb, p_key text default null, p_owner uuid default '00000000-0000-4000-8000-0000000000a1')
returns jsonb language sql as $$ select public.journal_tool(p_owner, p_tool, p_args, p_key) $$;

create function pg_temp.expect_error(p_tool text, p_args jsonb, p_code text, p_key text default null,
  p_owner uuid default '00000000-0000-4000-8000-0000000000a1')
returns void language plpgsql as $$
declare h text;
begin
  begin
    perform public.journal_tool(p_owner, p_tool, p_args, p_key);
  exception when others then
    get stacked diagnostics h = pg_exception_hint;
    if h is distinct from p_code then raise exception 'Expected % from %, got % (%)', p_code, p_tool, h, sqlerrm; end if;
    return;
  end;
  raise exception 'Expected % from %, but the call succeeded', p_code, p_tool;
end $$;

create function pg_temp.check(p_ok boolean, p_what text) returns void language plpgsql as $$
begin if p_ok is not true then raise exception 'FAILED: %', p_what; end if; end $$;

create temp table ids (k text primary key, v uuid);
grant all on ids to service_role, authenticated;
create function pg_temp.id(p_k text) returns uuid language sql as $$ select v from ids where k = p_k $$;
create function pg_temp.put(p_k text, p_v jsonb) returns jsonb language sql as $$
  insert into ids values (p_k, (p_v ->> 'record_id')::uuid) on conflict (k) do update set v = excluded.v returning p_v $$;

set local role service_role;

------------------------------------------------------------------------
-- Scenario A: strategy registration, clarification, locking
------------------------------------------------------------------------
do $$
declare r jsonb;
begin
  r := pg_temp.put('sv1', pg_temp.call('create_strategy_draft', jsonb_build_object(
    'name', 'MTF Trendlines',
    'original_explanation', 'I trade the 15-minute and one-hour trendlines, use the daily and four-hour charts for context, execute on the three-minute chart, use structural stops with an ATR buffer and target 2R.',
    'rules', jsonb_build_object(
      'timeframes', jsonb_build_object('context', '["1d","4h"]'::jsonb, 'setup', '["1h","15m"]'::jsonb, 'execution', '["3m"]'::jsonb),
      'defaults', jsonb_build_object('target_r', 2, 'stop_method', 'structural_plus_atr'),
      'rules', jsonb_build_array(
        jsonb_build_object('id', 'context_alignment', 'category', 'filter', 'text', 'Trade with daily/4H structure', 'required', true, 'kind', 'discretionary', 'definition_status', 'agreed'),
        jsonb_build_object('id', 'stop_atr_buffer', 'category', 'stop', 'text', 'Structural stop plus ATR buffer', 'required', true, 'kind', 'quantitative', 'definition_status', 'ambiguous'),
        jsonb_build_object('id', 'target_2r', 'category', 'target', 'text', 'Fixed 2R target', 'required', true, 'kind', 'quantitative', 'definition_status', 'agreed'))),
    'change_note', 'initial'), 'req-a1'));
  perform pg_temp.check(r -> 'data' ->> 'status' = 'draft', 'new strategy starts as draft');
  perform pg_temp.check((r -> 'data' ->> 'original_explanation') like 'I trade the 15-minute%', 'original explanation preserved verbatim');

  perform pg_temp.expect_error('create_strategy_draft', '{"name":"mtf trendlines","original_explanation":"dup"}', 'STRATEGY_EXISTS', 'req-a2');
  perform pg_temp.expect_error('lock_strategy_version', jsonb_build_object('version_id', pg_temp.id('sv1'), 'expected_revision', 1), 'AMBIGUOUS_RULES', 'req-a3');

  r := pg_temp.call('update_strategy_draft', jsonb_build_object('version_id', pg_temp.id('sv1'), 'expected_revision', 1, 'changes', jsonb_build_object(
    'add_clarification', jsonb_build_object('question', 'When you say ATR buffer, do you mean the current 15-minute ATR or the highest reading over a lookback?',
                                            'answer', 'Current 15M ATR(14), half an ATR beyond the structure.'),
    'rules_merge', jsonb_build_object('rules', jsonb_build_array(
        jsonb_build_object('id', 'context_alignment', 'category', 'filter', 'text', 'Trade with daily/4H structure', 'required', true, 'kind', 'discretionary', 'definition_status', 'agreed'),
        jsonb_build_object('id', 'stop_atr_buffer', 'category', 'stop', 'text', 'Structural stop plus 0.5 x current 15M ATR(14)', 'required', true, 'kind', 'quantitative',
                           'definition_status', 'agreed', 'parameters', jsonb_build_object('atr_timeframe', '15m', 'atr_period', 14, 'multiplier', 0.5, 'mode', 'current')),
        jsonb_build_object('id', 'target_2r', 'category', 'target', 'text', 'Fixed 2R target', 'required', true, 'kind', 'quantitative', 'definition_status', 'agreed'))))),
    'req-a4');
  perform pg_temp.check(jsonb_array_length(r -> 'data' -> 'clarifications') = 1, 'clarification appended');
  r := pg_temp.call('lock_strategy_version', jsonb_build_object('version_id', pg_temp.id('sv1'), 'expected_revision', 2), 'req-a5');
  perform pg_temp.check(r -> 'data' ->> 'status' = 'locked' and r -> 'data' ->> 'locked_at' is not null, 'strategy locked');
  perform pg_temp.expect_error('update_strategy_draft', jsonb_build_object('version_id', pg_temp.id('sv1'), 'expected_revision', 3,
    'changes', '{"description":"sneaky edit"}'::jsonb), 'STRATEGY_LOCKED', 'req-a6');
  begin
    update public.journal_strategies set rules = '{}' where id = pg_temp.id('sv1');
    raise exception 'locked strategy was modified directly';
  exception when raise_exception then
    if sqlerrm not like 'Locked strategy%' then raise; end if;
  end;
  r := pg_temp.call('get_strategy', '{"name":"MTF TRENDLINES"}');
  perform pg_temp.check((r -> 'data' ->> 'found')::boolean and jsonb_array_length(r -> 'data' -> 'versions') = 1, 'strategy retrieved later by name');
end $$;

------------------------------------------------------------------------
-- Accounts, instruments, prop rules
------------------------------------------------------------------------
do $$
declare r jsonb;
begin
  perform pg_temp.put('acc', pg_temp.call('create_trading_account', '{"name":"FTMO 10k","broker":"FTMO","account_type":"prop_challenge","currency":"GBP","initial_capital":10000,"timezone":"Europe/Prague"}', 'req-acc1'));
  r := pg_temp.call('create_prop_rule_set', jsonb_build_object('provider', 'FTMO', 'program', 'Challenge', 'phase', '1', 'account_size', 10000, 'currency', 'GBP',
     'rules', '{"profit_target":1000,"max_daily_loss":500,"max_loss":1000,"max_loss_type":"static","min_trading_days":4,"reset_timezone":"Europe/Prague"}'::jsonb,
     'account_id', pg_temp.id('acc')), 'req-acc2');
  perform pg_temp.check(jsonb_array_length(r -> 'warnings') = 1, 'unverified prop rules flagged');
  perform pg_temp.call('upsert_instrument', '{"symbol":"GBP/USD","asset_class":"forex","base_currency":"GBP","quote_currency":"USD","pip_size":0.0001,"tick_size":0.00001,"contract_size":100000,"point_value":100000,"spec_source":"test fixture","spec_provenance":"user_confirmed","aliases":["OANDA:GBPUSD","GBPUSD.r"]}', 'req-ins1');
  r := pg_temp.call('resolve_instrument', '{"symbol":"gbpusd.r"}', 'req-ins2');
  perform pg_temp.check(r -> 'data' ->> 'canonical_symbol' = 'GBPUSD', 'alias resolves to canonical instrument');
  perform pg_temp.expect_error('upsert_instrument', '{"symbol":"GBPUSD","point_value":1}', 'ALREADY_SET', 'req-ins3');
end $$;

------------------------------------------------------------------------
-- Scenarios B and C: chart upload, observation, setup explanation, plan
------------------------------------------------------------------------
do $$
declare r jsonb; a jsonb;
begin
  r := pg_temp.put('case', pg_temp.call('create_journal_case', jsonb_build_object('title', 'GBPUSD 15M trendline break', 'symbol', 'OANDA:GBPUSD',
        'timeframe', '3m', 'strategy_version_id', pg_temp.id('sv1')), 'req-b1'));
  perform pg_temp.check(r ->> 'lifecycle_state' = 'observation', 'case starts as observation');
  perform pg_temp.check(r ->> 'next_suggested_action' = 'attach_original_image', 'missing original image suggested');
  -- The gateway stores bytes in private storage, then inserts metadata like this:
  insert into public.journal_attachments(owner_id, entry_id, object_path, filename, mime_type, byte_size, sha256, role, upload_source)
  values ('00000000-0000-4000-8000-0000000000a1', pg_temp.id('case'),
    '00000000-0000-4000-8000-0000000000a1/' || pg_temp.id('case') || '/' || repeat('ab', 32) || '.png',
    'chart.png', 'image/png', 1234, repeat('ab', 32), 'original_chart', 'chatgpt_attachment');
  insert into ids select 'img', id from public.journal_attachments where entry_id = pg_temp.id('case');

  r := pg_temp.put('obs', pg_temp.call('add_market_observation', jsonb_build_object('entry_id', pg_temp.id('case'),
    'observed_at', '2026-11-30T08:00:00Z', 'visible_timeframe', '3m', 'directional_bias', 'bullish', 'user_bias', 'bullish', 'ai_bias', 'bullish',
    'market_structure', 'Higher highs on 1H; 15M descending trendline broken', 'source_attachment_id', pg_temp.id('img'),
    'scenarios', '[{"id":"s1","direction":"long","label":"3M retest of broken 15M trendline","trigger":"bullish 3M close after retest","invalidation":"close back below trendline","target":"2R"},{"id":"s2","direction":"short","label":"failed breakout","trigger":"3M close below 1.3060","invalidation":"new high","target":"1H support"}]'::jsonb,
    'trendlines', '[{"id":"tl1","label":"descending","origin_timeframe":"15m","origin_source":"chart label"},{"id":"tl2","label":"rising support","origin_timeframe":"unknown"}]'::jsonb,
    'uncertainties', '["Price axis partially cropped"]'::jsonb, 'user_reasoning', 'I saw the 1H trending higher and the 15M descending trendline break. I was waiting for a 3M retest.',
    'ai_interpretation', 'Breakout-and-retest setup candidate.', 'setup_class', 'breakout_retest', 'watch', true), 'req-b2'));
  perform pg_temp.check(jsonb_array_length(r -> 'warnings') = 1, 'unknown trendline origin warned, not inferred');
  a := pg_temp.call('assess_completeness', jsonb_build_object('entry_id', pg_temp.id('case'))) -> 'data';
  perform pg_temp.check(exists (select 1 from jsonb_array_elements(a -> 'missing_optional') x where x ->> 'field' = 'trendline_origin_timeframe'), 'trendline origin question queued');
  perform pg_temp.check(not exists (select 1 from jsonb_array_elements(a -> 'missing_optional') x where x ->> 'field' = 'original_chart'), 'original chart recognised');
  perform pg_temp.check(a ->> 'lifecycle_state' = 'watching', 'case is being watched');

  perform pg_temp.call('add_journal_note', jsonb_build_object('entry_id', pg_temp.id('case'), 'kind', 'setup_explanation', 'phase', 'pre_trade',
    'summary', 'Setup matches breakout-retest; awaiting 3M confirmation', 'user_text', 'I was waiting for a 3M retest.'), 'req-c1');
  r := pg_temp.put('plan', pg_temp.call('create_trade_plan', jsonb_build_object('entry_id', pg_temp.id('case'), 'observation_id', pg_temp.id('obs'),
    'scenario_id', 's1', 'direction', 'long', 'planned_entry', 1.30846, 'planned_stop', 1.30646,
    'provenance', '{"planned_entry":"screenshot_visible","planned_stop":"screenshot_visible"}'::jsonb,
    'setup_class', 'breakout_retest', 'execution_timeframe', '3m', 'trendline_timeframe', '15m'), 'req-c2'));
  perform pg_temp.check(r ->> 'lifecycle_state' = 'planned', 'case planned');
  a := pg_temp.call('assess_completeness', jsonb_build_object('entry_id', pg_temp.id('case'))) -> 'data';
  perform pg_temp.check(exists (select 1 from jsonb_array_elements(a -> 'derived') x where x ->> 'field' = 'strategy_default_target'
     and x ->> 'provenance' = 'strategy_default' and (x ->> 'value')::numeric = 1.31246), 'strategy default 2R target derived, labelled, not stored as the order');
  perform pg_temp.check((select planned_target from public.journal_trade_plans where id = pg_temp.id('plan')) is null, 'default target not written into plan');
end $$;

------------------------------------------------------------------------
-- Scenario D: execution confirmation, idempotency, clarification
------------------------------------------------------------------------
do $$
begin
  perform pg_temp.expect_error('confirm_execution', jsonb_build_object('entry_id', pg_temp.id('case'), 'plan_id', pg_temp.id('plan'),
    'confirmation', '{"source":"screenshot_visible","statement":"long drawing on chart"}'::jsonb), 'EXECUTION_NOT_CONFIRMED', 'req-d0');
end $$;

do $$
declare r jsonb; r2 jsonb; args jsonb;
begin
  args := jsonb_build_object('entry_id', pg_temp.id('case'), 'plan_id', pg_temp.id('plan'),
    'confirmation', '{"source":"user_confirmed","statement":"I have executed."}'::jsonb);
  r := pg_temp.put('trade', pg_temp.call('confirm_execution', args, 'req-d1'));
  perform pg_temp.check(r ->> 'lifecycle_state' = 'executed', 'case executed');
  perform pg_temp.check(r -> 'data' ->> 'avg_entry_price' is null, 'hypothetical plan entry NOT copied into actual fill');
  perform pg_temp.check(r -> 'data' ->> 'account_id' = pg_temp.id('acc')::text, 'single active account assigned');
  perform pg_temp.check(r -> 'next_question' ->> 'field' = 'entry_price', 'first material question is the actual entry');
  perform pg_temp.check(r -> 'data' -> 'calculations' ->> 'verified_stats_eligible' = 'false', 'open trade not in verified stats');
  r2 := pg_temp.call('confirm_execution', args, 'req-d1');
  perform pg_temp.check((r2 ->> 'duplicate')::boolean and r2 ->> 'record_id' = r ->> 'record_id', 'retry returns the same trade');
  perform pg_temp.check((select count(*) from public.journal_trades where entry_id = pg_temp.id('case')) = 1, 'retry did not duplicate the trade');
  perform pg_temp.expect_error('confirm_execution', args || '{"direction":"short"}', 'IDEMPOTENCY_CONFLICT', 'req-d1');
  perform pg_temp.expect_error('confirm_execution', args, 'POSSIBLE_DUPLICATE', 'req-d2');
  perform pg_temp.expect_error('confirm_execution', args, 'REQUEST_KEY_REQUIRED', null);

  perform pg_temp.expect_error('set_trade_facts', jsonb_build_object('trade_id', pg_temp.id('trade'), 'entry_price', 1.3085,
    'provenance', '{"entry_price":"strategy_default"}'::jsonb), 'INVALID_PROVENANCE', 'req-d3');
  r := pg_temp.call('set_trade_facts', jsonb_build_object('trade_id', pg_temp.id('trade'), 'entry_price', 1.3085, 'entry_quantity', 0.1,
    'entry_time', '2026-11-30T08:30:00Z',
    'provenance', '{"entry_price":"user_confirmed","entry_quantity":"user_confirmed"}'::jsonb), 'req-d4');
  perform pg_temp.check((r -> 'data' ->> 'avg_entry_price')::numeric = 1.3085, 'entry price applied');
  perform pg_temp.check(r -> 'next_question' ->> 'field' = 'initial_stop', 'next question: actual initial stop');
  r := pg_temp.call('set_trade_facts', jsonb_build_object('trade_id', pg_temp.id('trade'), 'initial_stop', 1.3065,
    'provenance', '{"initial_stop":"user_confirmed"}'::jsonb, 'user_statement', 'Stop was 1.3065'), 'req-d5');
  perform pg_temp.check((r -> 'data' -> 'calculations' -> 'metrics' ->> 'initial_risk_distance')::numeric = 0.0020, 'risk distance calculated');
  perform pg_temp.check(not exists (select 1 from jsonb_array_elements(r -> 'missing_fields') x where x ->> 'field' = 'initial_risk_amount'),
    'open trade: initial risk is not a blocking question');
  perform pg_temp.expect_error('set_trade_facts', jsonb_build_object('trade_id', pg_temp.id('trade'), 'initial_stop', 1.3060,
    'provenance', '{"initial_stop":"user_confirmed"}'::jsonb), 'ALREADY_SET', 'req-d6');
end $$;

------------------------------------------------------------------------
-- Scenario E: stop to breakeven; original preserved
------------------------------------------------------------------------
do $$
declare r jsonb;
begin
  r := pg_temp.call('modify_stop', jsonb_build_object('trade_id', pg_temp.id('trade'), 'breakeven', 'price', 'occurred_at', '2026-11-30T08:40:00Z',
    'user_statement', 'Moved my stop to breakeven.'), 'req-e1');
  perform pg_temp.check((r -> 'data' ->> 'current_stop')::numeric = 1.3085, 'price breakeven uses the actual entry');
  perform pg_temp.check((r -> 'data' ->> 'initial_stop')::numeric = 1.3065, 'original stop preserved');
  perform pg_temp.check((r -> 'data' -> 'event' ->> 'previous_value')::numeric = 1.3065, 'stop event records the previous value');
  perform pg_temp.check(r ->> 'lifecycle_state' = 'managing', 'case is being managed');
  begin
    update public.journal_trade_events set new_value = 1 where trade_id = pg_temp.id('trade');
    raise exception 'event history was modified';
  exception when raise_exception then if sqlerrm not like '%append-only%' then raise; end if;
  end;
end $$;

------------------------------------------------------------------------
-- Scenario F: close at "2R"; reported R is not verified until P&L is known
------------------------------------------------------------------------
do $$
declare r jsonb; p jsonb;
begin
  r := pg_temp.call('close_trade', jsonb_build_object('trade_id', pg_temp.id('trade'), 'reported_r', 2, 'occurred_at', '2026-11-30T08:42:00Z',
    'user_statement', 'Closed at 2R.'), 'req-f1');
  perform pg_temp.check(r ->> 'lifecycle_state' = 'closed', 'case closed');
  perform pg_temp.check((r -> 'data' ->> 'user_reported_r')::numeric = 2, 'user-reported R stored');
  perform pg_temp.check(r -> 'data' -> 'calculations' -> 'metrics' -> 'realised_r' is null, 'reported R is not treated as realised R');
  perform pg_temp.check(r -> 'next_question' ->> 'field' = 'net_pnl', 'asks for net P&L (GBP account, USD-quoted pair: cannot be calculated)');
  p := pg_temp.call('get_performance', '{}') -> 'data';
  perform pg_temp.check(jsonb_array_length(p -> 'groups') = 0 and (p -> 'data_coverage' ->> 'excluded_unverified')::int = 1,
    'unconfirmed P&L excluded from verified performance');
  perform pg_temp.expect_error('append_fill', jsonb_build_object('trade_id', pg_temp.id('trade'), 'price', 1.31, 'quantity', 0.1,
    'provenance', '{"price":"user_reported","quantity":"user_reported"}'::jsonb), 'INVALID_TRANSITION', 'req-f2');

  r := pg_temp.call('correct_trade_fact', jsonb_build_object('trade_id', pg_temp.id('trade'),
    'expected_revision', (select revision from public.journal_trades where id = pg_temp.id('trade')),
    'field', 'net_pnl', 'new_value', 400, 'reason', 'User supplied actual net result', 'provenance', '{"new_value":"user_confirmed"}'::jsonb), 'req-f3');
  perform pg_temp.check(r -> 'next_question' ->> 'field' = 'initial_risk_amount', 'then asks for initial monetary risk: ' || coalesce((r -> 'next_question')::text, 'null') || (r -> 'data' -> 'calculations')::text);
  r := pg_temp.call('set_trade_facts', jsonb_build_object('trade_id', pg_temp.id('trade'), 'initial_risk_amount', 200,
    'provenance', '{"initial_risk_amount":"user_confirmed"}'::jsonb), 'req-f4');
  perform pg_temp.check((r -> 'data' -> 'calculations' -> 'metrics' ->> 'realised_r')::numeric = 2, 'realised R = 400 / 200');
  perform pg_temp.check((r -> 'data' -> 'calculations' ->> 'verified_stats_eligible')::boolean, 'now eligible for verified stats');
  perform pg_temp.check((select count(*) from public.journal_trade_events where trade_id = pg_temp.id('trade') and event_type = 'close' and net_pnl is null) = 1,
    'original close event preserved; correction overlaid');
  perform pg_temp.call('review_trade', jsonb_build_object('trade_id', pg_temp.id('trade'), 'adherence', 'deviated',
    'review_notes', 'Took it while distracted.'), 'req-f5');
end $$;

------------------------------------------------------------------------
-- Scenario G: outcome review; hindsight protection
------------------------------------------------------------------------
do $$
declare r jsonb;
begin
  r := pg_temp.call('record_outcome_review', jsonb_build_object('observation_id', pg_temp.id('obs'), 'observed_outcome', 'Retest held; price ran 2R.',
    'scenario_results', '[{"scenario_id":"s1","status":"triggered","target_reached":true}]'::jsonb,
    'directional_result', 'correct', 'trigger_result', 'correct', 'hypothetical_outcome', 'target_hit'), 'req-g1');
  perform pg_temp.check(jsonb_array_length(r -> 'data' -> 'evaluation' -> 'scenario_results') = 2, 'unassessed scenario recorded as cannot_verify');
  perform pg_temp.check(r -> 'data' -> 'original_prediction_unchanged' ->> 'directional_bias' = 'bullish', 'original prediction returned unchanged');
  perform pg_temp.check(r ->> 'lifecycle_state' = 'reviewed', 'case reviewed');
  perform pg_temp.expect_error('add_market_observation', jsonb_build_object('entry_id', pg_temp.id('case'), 'directional_bias', 'bearish'), 'HINDSIGHT_PROTECTED', 'req-g2');
  perform pg_temp.expect_error('add_journal_note', jsonb_build_object('entry_id', pg_temp.id('case'), 'summary', 'I knew it', 'phase', 'pre_trade'), 'HINDSIGHT_PROTECTED', 'req-g3');
  perform pg_temp.expect_error('record_outcome_review', jsonb_build_object('observation_id', pg_temp.id('obs'),
    'scenario_results', '[{"scenario_id":"s9","status":"triggered"}]'::jsonb), 'UNKNOWN_SCENARIO', 'req-g4');
  begin
    update public.journal_observations set directional_bias = 'bearish' where id = pg_temp.id('obs');
    raise exception 'observation was rewritten';
  exception when raise_exception then if sqlerrm not like '%append-only%' then raise; end if;
  end;
  perform pg_temp.expect_error('update_journal_case', jsonb_build_object('entry_id', pg_temp.id('case'), 'expected_revision',
     (select revision from public.journal_entries where id = pg_temp.id('case')), 'changes', '{"lifecycle_state":"executed"}'::jsonb), 'INVALID_TRANSITION', 'req-g5');
end $$;

------------------------------------------------------------------------
-- Scenario H: behaviour
------------------------------------------------------------------------
do $$
declare r jsonb; s jsonb;
begin
  perform pg_temp.call('record_behaviour', jsonb_build_object('trade_id', pg_temp.id('trade'), 'category', 'distraction', 'status', 'user_confirmed',
    'user_statement', 'I was playing GTA while trading', 'preventative_action', 'No games open during sessions'), 'req-h1');
  perform pg_temp.call('record_behaviour', jsonb_build_object('trade_id', pg_temp.id('trade'), 'category', 'external_signal_dependency', 'status', 'user_confirmed',
    'user_statement', 'followed my mentor''s signal'), 'req-h2');
  r := pg_temp.call('record_behaviour', jsonb_build_object('trade_id', pg_temp.id('trade'), 'category', 'oversizing', 'status', 'user_confirmed',
    'user_statement', 'oversized the position'), 'req-h3');
  perform pg_temp.expect_error('record_behaviour', jsonb_build_object('trade_id', pg_temp.id('trade'), 'category', 'fomo', 'status', 'user_confirmed'), 'MISSING_FIELD', 'req-h4');
  s := pg_temp.call('get_behaviour_stats', '{}') -> 'data';
  perform pg_temp.check(jsonb_array_length(s -> 'categories') = 3, 'three behaviour categories');
  perform pg_temp.check(jsonb_array_length(s -> 'loss_classification') = 0, 'a winning deviated trade is not a loss classification');
  r := pg_temp.call('search_journal_cases', '{"query":"GTA"}') -> 'data';
  perform pg_temp.check(jsonb_array_length(r -> 'items') = 1, 'find the trade where I was gaming');
end $$;

------------------------------------------------------------------------
-- Scenario I: account snapshot (no double counting)
------------------------------------------------------------------------
do $$
declare r jsonb; p jsonb;
begin
  perform pg_temp.expect_error('add_account_snapshot', jsonb_build_object('account_id', pg_temp.id('acc'), 'currency', 'USD', 'balance', 1), 'CURRENCY_MISMATCH', 'req-i1');
  perform pg_temp.call('add_account_snapshot', jsonb_build_object('account_id', pg_temp.id('acc'), 'currency', 'GBP', 'observed_at', '2026-11-30T09:00:00Z',
    'balance', 10400, 'equity', 10400, 'realised_pnl', 400, 'visible_stats', '{"win_rate":1,"trades":1,"profit_factor":null}'::jsonb,
    'provenance', '{"balance":"screenshot_visible","equity":"screenshot_visible"}'::jsonb), 'req-i2');
  r := pg_temp.call('get_account_status', jsonb_build_object('account_id', pg_temp.id('acc'))) -> 'data';
  perform pg_temp.check((select (x ->> 'remaining')::numeric from jsonb_array_elements(r -> 'prop_progress' -> 'rules') x where x ->> 'rule' = 'profit_target') = 600, 'profit target remaining 600');
  perform pg_temp.check((select (x ->> 'remaining')::numeric from jsonb_array_elements(r -> 'prop_progress' -> 'rules') x where x ->> 'rule' = 'max_loss') = 1400, 'max loss headroom');
  perform pg_temp.check((r -> 'prop_progress' ->> 'objectives_verified')::boolean = false, 'never claims a challenge is passed');
  p := pg_temp.call('get_performance', '{}') -> 'data';
  perform pg_temp.check(jsonb_array_length(p -> 'groups') = 1 and (p -> 'groups' -> 0 ->> 'net_pnl')::numeric = 400
    and (p -> 'groups' -> 0 ->> 'trades')::int = 1, 'snapshot did not add P&L or trades');
  perform pg_temp.check(p -> 'groups' -> 0 -> 'profit_factor' = 'null'::jsonb and p -> 'groups' -> 0 ->> 'profit_factor_note' is not null, 'zero-loss profit factor undefined, explained');
end $$;

------------------------------------------------------------------------
-- Financial correctness: multiple fills, partial exit, calculated P&L,
-- currency separation, wrong-side stops, position sizing
------------------------------------------------------------------------
do $$
declare r jsonb; p jsonb; m jsonb;
begin
  perform pg_temp.put('acc_usd', pg_temp.call('create_trading_account', '{"name":"Live USD","account_type":"live","currency":"USD","initial_capital":5000}', 'req-x1'));
  perform pg_temp.call('upsert_instrument', '{"symbol":"TESTIDX","asset_class":"index","quote_currency":"USD","point_value":1,"tick_size":0.1,"spec_source":"fixture","spec_provenance":"user_confirmed"}', 'req-x2');
  perform pg_temp.put('case2', pg_temp.call('create_journal_case', '{"title":"Index scalp","symbol":"TESTIDX"}', 'req-x3'));
  r := pg_temp.put('t2', pg_temp.call('confirm_execution', jsonb_build_object('entry_id', pg_temp.id('case2'), 'direction', 'long', 'account_id', pg_temp.id('acc_usd'),
    'confirmation', '{"source":"user_confirmed","statement":"bought 1 at 100"}'::jsonb, 'initial_stop', 98, 'initial_risk_amount', 4, 'risk_currency', 'USD',
    'provenance', '{"initial_stop":"user_confirmed","initial_risk_amount":"user_confirmed"}'::jsonb,
    'fill', '{"price":100,"quantity":1,"fees":0,"occurred_at":"2026-11-30T14:00:00Z","provenance":{"price":"user_confirmed","quantity":"user_confirmed"}}'::jsonb), 'req-x4'));
  perform pg_temp.call('append_fill', jsonb_build_object('trade_id', pg_temp.id('t2'), 'price', 102, 'quantity', 1, 'fees', 0,
    'provenance', '{"price":"user_confirmed","quantity":"user_confirmed"}'::jsonb), 'req-x5');
  r := pg_temp.call('record_partial_close', jsonb_build_object('trade_id', pg_temp.id('t2'), 'price', 105, 'fraction', 0.5, 'fees', 0,
    'provenance', '{"price":"user_confirmed"}'::jsonb), 'req-x6');
  perform pg_temp.check((r -> 'data' ->> 'avg_entry_price')::numeric = 101 and (r -> 'data' ->> 'open_quantity')::numeric = 1, 'weighted entry and open quantity');
  perform pg_temp.check(r ->> 'lifecycle_state' = 'partially_closed', 'partially closed');
  r := pg_temp.call('close_trade', jsonb_build_object('trade_id', pg_temp.id('t2'), 'price', 99, 'fees', 0, 'occurred_at', '2026-11-30T14:30:00Z',
    'provenance', '{"price":"user_confirmed"}'::jsonb), 'req-x7');
  m := r -> 'data' -> 'calculations';
  perform pg_temp.check((r -> 'data' ->> 'avg_exit_price')::numeric = 102 and (r -> 'data' ->> 'realised_net_pnl')::numeric = 2
    and r -> 'data' ->> 'realised_pnl_source' = 'calculated', 'P&L calculated from fills when every input is known: (102-101)*2*1');
  perform pg_temp.check((m -> 'metrics' ->> 'realised_r')::numeric = 0.5, 'realised R 2/4');
  perform pg_temp.check((m -> 'metrics' ->> 'price_based_r_estimate')::numeric = 0.333333, 'price-based R labelled separately (1/3)');
  p := pg_temp.call('get_performance', '{}') -> 'data';
  perform pg_temp.check(jsonb_array_length(p -> 'groups') = 2, 'GBP and USD results kept in separate groups');

  perform pg_temp.expect_error('calculate_trade_math', '{"direction":"long","entry":100,"stop":100}', 'ZERO_RISK');
  perform pg_temp.expect_error('calculate_trade_math', '{"direction":"short","entry":100,"stop":99}', 'INVALID_STOP');
  r := pg_temp.call('calculate_trade_math', '{"direction":"short","entry":100,"stop":102,"target":94,"risk_amount":50,"symbol":"TESTIDX"}') -> 'data';
  perform pg_temp.check((r ->> 'planned_rrr')::numeric = 3 and (r ->> 'position_size_units')::numeric = 25, 'short RRR 3 and size 50/(2*1)');
  r := pg_temp.call('calculate_trade_math', jsonb_build_object('direction', 'long', 'entry', 1.3, 'stop', 1.29, 'risk_amount', 100, 'symbol', 'GBPUSD', 'account_id', pg_temp.id('acc'))) -> 'data';
  perform pg_temp.check(r -> 'position_size_units' is null and jsonb_array_length(r -> 'warnings') = 1, 'no silent FX conversion in sizing');
end $$;

------------------------------------------------------------------------
-- Scenario J and research: hypothetical vs empirical
------------------------------------------------------------------------
do $$
declare r jsonb; v jsonb; i int; t0 timestamptz := '2026-11-30T08:30:00Z';
begin
  perform pg_temp.put('exp1', pg_temp.call('create_experiment', jsonb_build_object('title', '2R@70% vs 5R@50%', 'method', 'hypothetical_expectancy',
    'hypothesis', '2R at 70% may beat 5R at 50% through frequency',
    'user_statement', 'I think 2R at 70% win rate might be better than 5R at 50% because I can trade more frequently.',
    'assumptions', '{"variants":[{"label":"2R","win_rate":0.7,"reward_r":2,"trades_per_period":20},{"label":"5R","win_rate":0.5,"reward_r":5,"trades_per_period":8}]}'::jsonb), 'req-j1'));
  r := pg_temp.call('run_experiment', jsonb_build_object('experiment_id', pg_temp.id('exp1')), 'req-j2');
  v := r -> 'data' -> 'results';
  perform pg_temp.check(v ->> 'result_kind' = 'hypothetical' and r -> 'data' ->> 'result_kind' = 'hypothetical', 'assumed inputs labelled hypothetical');
  perform pg_temp.check((v -> 'variants' -> 0 ->> 'expectancy_r_per_trade')::numeric = 1.1 and (v -> 'variants' -> 1 ->> 'expectancy_r_per_trade')::numeric = 2.0, 'expectancy 1.1R vs 2.0R');
  perform pg_temp.check((v -> 'variants' -> 0 ->> 'expected_r_per_period')::numeric = 22 and (v -> 'variants' -> 1 ->> 'expected_r_per_period')::numeric = 16, 'per-period expectancy');

  -- Candle path after the GBPUSD entry (1.3085, stop 1.3065, 1R = 0.0020)
  perform public.journal_tool('00000000-0000-4000-8000-0000000000a1', 'import_market_candles', jsonb_build_object(
    'provider', 'test_fixture', 'symbol', 'GBPUSD', 'timeframe', '3m', 'candles', jsonb_build_array(
      jsonb_build_object('ts', t0, 'open', 1.3085, 'high', 1.3100, 'low', 1.3080, 'close', 1.3095),
      jsonb_build_object('ts', t0 + interval '3 min', 'open', 1.3095, 'high', 1.3110, 'low', 1.3090, 'close', 1.3105),
      jsonb_build_object('ts', t0 + interval '6 min', 'open', 1.3105, 'high', 1.3126, 'low', 1.3090, 'close', 1.3120),
      jsonb_build_object('ts', t0 + interval '9 min', 'open', 1.3120, 'high', 1.3140, 'low', 1.3060, 'close', 1.3070))), 'req-md1', 'streamlit');
  perform pg_temp.expect_error('import_market_candles', '{}', 'UNKNOWN_TOOL', 'req-md2');  -- not exposed to ChatGPT
  for i in 1..16 loop
    perform public.journal_tool('00000000-0000-4000-8000-0000000000a1', 'import_market_candles', jsonb_build_object(
      'provider', 'test_fixture', 'symbol', 'GBPUSD', 'timeframe', '15m', 'candles', jsonb_build_array(
        jsonb_build_object('ts', t0 - make_interval(mins => 15 * i), 'open', 1.3080, 'high', 1.3090, 'low', 1.3070, 'close', 1.3080))),
      'req-md-atr-' || i, 'streamlit');
  end loop;

  perform pg_temp.put('exp2', pg_temp.call('create_experiment', jsonb_build_object('title', 'Target ladder', 'method', 'target_ladder',
    'hypothesis', 'Compare 1R-5R on the same entries', 'variables', '{"provider":"test_fixture","timeframe":"3m","targets_r":[1,2,3,5]}'::jsonb,
    'sample_definition', '{"symbol":"GBPUSD"}'::jsonb), 'req-j3'));
  r := pg_temp.call('run_experiment', jsonb_build_object('experiment_id', pg_temp.id('exp2')), 'req-j4') -> 'data' -> 'results';
  perform pg_temp.check(r ->> 'result_kind' = 'empirical' and (r ->> 'trades_replayed')::int = 1, 'empirical replay of the recorded trade');
  perform pg_temp.check((select x -> 'summary' ->> 'target_hits' from jsonb_array_elements(r -> 'variants') x where x ->> 'variant' = '1R') = '1', '1R hit');
  perform pg_temp.check((select x -> 'summary' ->> 'target_hits' from jsonb_array_elements(r -> 'variants') x where x ->> 'variant' = '2R') = '1', '2R hit');
  perform pg_temp.check((select x -> 'summary' ->> 'stopped' from jsonb_array_elements(r -> 'variants') x where x ->> 'variant' = '3R') = '1', '3R stopped before target');
  perform pg_temp.check(r -> 'assumptions' ->> 'same_candle_stop_and_target' like 'ambiguous%', 'intrabar rule disclosed');

  -- ATR buffer ladder: ATR(14) on 15m = 0.0020 from the fixture (high-low = 0.0020, flat closes)
  perform pg_temp.put('exp3', pg_temp.call('create_experiment', jsonb_build_object('title', 'ATR buffers', 'method', 'stop_buffer_ladder',
    'hypothesis', 'Wider buffer avoids premature stop-outs', 'variables', '{"provider":"test_fixture","timeframe":"3m","atr_timeframe":"15m","atr_period":14,"atr_buffers":[0,0.5],"target_r":2}'::jsonb,
    'sample_definition', '{"symbol":"GBPUSD"}'::jsonb), 'req-j5'));
  r := pg_temp.call('run_experiment', jsonb_build_object('experiment_id', pg_temp.id('exp3')), 'req-j6') -> 'data' -> 'results';
  perform pg_temp.check((r ->> 'trades_replayed')::int = 1, 'ATR computed from pre-entry candles only');
  perform pg_temp.check((select x -> 'summary' ->> 'target_hits' from jsonb_array_elements(r -> 'variants') x where x ->> 'variant' = '0 ATR') = '1', '0 ATR: 2R reached');
  -- 0.5 ATR: stop 1.3065 - 0.0010 = 1.3055, risk 0.0030, 2R target 1.3145: the path reaches neither.
  perform pg_temp.check((select x -> 'summary' ->> 'unresolved' from jsonb_array_elements(r -> 'variants') x where x ->> 'variant' = '0.5 ATR') = '1',
    '0.5 ATR variant unresolved within available data');
end $$;

do $$
declare r jsonb;
begin
  r := pg_temp.call('get_excursion_analysis', '{"provider":"test_fixture","timeframe":"3m","symbol":"GBPUSD"}') -> 'data';
  perform pg_temp.check(jsonb_array_length(r -> 'trades') = 1, 'MAE/MFE computed when candles cover the holding period');
  perform pg_temp.check((r -> 'trades' -> 0 ->> 'mfe_r')::numeric = 2.75 and (r -> 'trades' -> 0 ->> 'mae_r')::numeric = 1.25,
    'MFE (1.3140-1.3085)/0.0020 and MAE (1.3085-1.3060)/0.0020 over the holding window (08:30-08:42)');
  r := pg_temp.call('get_data_quality_report', '{}') -> 'data';
  perform pg_temp.check(jsonb_array_length(r -> 'cases_without_original_image') = 1, 'case without original image listed');
end $$;

------------------------------------------------------------------------
-- Reconstruction accuracy classes, lessons, playbook, v1 compatibility
------------------------------------------------------------------------
do $$
declare r jsonb;
begin
  perform pg_temp.expect_error('save_chart_reconstruction', jsonb_build_object('entry_id', pg_temp.id('case'), 'accuracy_class', 'verified_market_data',
    'spec', '{"accuracy_class":"verified_market_data","data_source":{"provider":"nope","symbol":"GBPUSD","timeframe":"3m","from":"2026-11-30T08:00:00Z","to":"2026-11-30T09:00:00Z"}}'::jsonb), 'NOT_VERIFIED', 'req-r1');
  r := pg_temp.call('save_chart_reconstruction', jsonb_build_object('entry_id', pg_temp.id('case'), 'source_attachment_id', pg_temp.id('img'),
    'accuracy_class', 'approximate_from_image', 'spec', '{"accuracy_class":"approximate_from_image","price_path":[[0,0.2],[1,0.8]]}'::jsonb), 'req-r2');
  perform pg_temp.check(r ->> 'record_type' = 'chart_reconstruction', 'reconstruction stored');
  perform pg_temp.call('create_lesson', jsonb_build_object('description', 'Do not trade while gaming', 'source_entry_ids', jsonb_build_array(pg_temp.id('case')),
    'confidence', 'medium', 'proposed_rule', 'No other apps during sessions'), 'req-l1');
  r := pg_temp.call('get_playbook', '{"query":"gaming"}') -> 'data';
  perform pg_temp.check(jsonb_array_length(r -> 'lessons') = 1 and jsonb_array_length(r -> 'strategies') = 1, 'playbook lists locked strategy and lesson');
  r := pg_temp.call('propose_strategy_improvement', jsonb_build_object('based_on_version_id', pg_temp.id('sv1'), 'rationale', 'Add distraction filter',
    'rules_merge', '{"session_filter":"no distractions"}'::jsonb), 'req-l2');
  perform pg_temp.check(r -> 'data' ->> 'status' = 'draft' and r -> 'data' ->> 'version' = 'v2', 'improvement is a new draft version');
  perform pg_temp.check((select status from public.journal_strategies where id = pg_temp.id('sv1')) = 'locked', 'locked version untouched');
end $$;

------------------------------------------------------------------------
-- Security: cross-user isolation, roles, owner spoofing
------------------------------------------------------------------------
do $$
begin
  perform pg_temp.expect_error('get_journal_case', jsonb_build_object('entry_id', pg_temp.id('case')), 'NOT_FOUND', null, '00000000-0000-4000-8000-0000000000b2');
  perform pg_temp.expect_error('set_trade_facts', jsonb_build_object('trade_id', pg_temp.id('t2'), 'broker_reference', 'x'), 'NOT_FOUND', 'req-s1', '00000000-0000-4000-8000-0000000000b2');
  perform pg_temp.expect_error('get_account_status', jsonb_build_object('account_id', pg_temp.id('acc')), 'NOT_FOUND', null, '00000000-0000-4000-8000-0000000000b2');
  perform pg_temp.expect_error('get_journal_case', jsonb_build_object('entry_id', pg_temp.id('case'), 'owner_id', '00000000-0000-4000-8000-0000000000a1'), 'INVALID_ARGUMENTS', null, '00000000-0000-4000-8000-0000000000b2');
  perform pg_temp.expect_error('get_journal_profile', '{}', 'UNAUTHORISED', null, '00000000-0000-4000-8000-0000000000c3');
  perform pg_temp.check((pg_temp.call('get_performance', '{}', null, '00000000-0000-4000-8000-0000000000b2') -> 'data' -> 'groups') = '[]'::jsonb, 'B sees no performance');
  perform pg_temp.check((pg_temp.call('search_journal_cases', '{}', null, '00000000-0000-4000-8000-0000000000b2') -> 'data' -> 'items') = '[]'::jsonb, 'B finds no cases');
end $$;

reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-0000000000b2', true);
do $$ begin
  if exists (select 1 from public.journal_trades) or exists (select 1 from public.journal_trade_events)
     or exists (select 1 from public.journal_observations) or exists (select 1 from public.journal_accounts) then
    raise exception 'Cross-user read leaked';
  end if;
  begin
    perform public.journal_tool('00000000-0000-4000-8000-0000000000b2', 'get_journal_profile', '{}');
    raise exception 'authenticated role executed the service-only dispatcher';
  exception when insufficient_privilege then null;
  end;
  begin
    insert into public.journal_trades(owner_id, entry_id, symbol, direction, confirmation_source)
    values ('00000000-0000-4000-8000-0000000000b2', gen_random_uuid(), 'X', 'long', 'user_confirmed');
    raise exception 'authenticated role wrote a trade directly';
  exception when insufficient_privilege then null;
  end;
  if has_table_privilege('public.journal_idempotency', 'SELECT') then raise exception 'idempotency responses readable'; end if;
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-0000000000a1', true);
do $$ begin
  if (select count(*) from public.journal_trades) <> 2 then raise exception 'owner cannot read own trades via RLS'; end if;
end $$;
reset role;
set local role anon;
do $$ begin
  if has_table_privilege('public.journal_trades', 'SELECT') or has_function_privilege('public.journal_tool(uuid,text,jsonb,text,text)', 'EXECUTE') then
    raise exception 'anonymous access to journal data';
  end if;
end $$;
reset role;

-- Audit trail exists for mutations, keyed by request id.
do $$ begin
  if (select count(*) from public.journal_audit_log where request_key = 'req-d1') <> 1 then raise exception 'audit missing for execution'; end if;
end $$;

select 'passed' as tjournal_acceptance;
rollback;
