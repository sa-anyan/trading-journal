-- T-Journal intelligence core: deterministic domain services.
--
-- Everything here is server-side, transactional and owner-scoped. Functions in
-- journal_private are not reachable through the Data API; the single public
-- entry point is public.journal_tool() (see the dispatcher migration), which is
-- executable by service_role only.
--
-- Error convention: journal_private.err(code, message) raises SQLSTATE P0001
-- with HINT = machine-readable code. The gateway maps the hint to a tool error.

alter default privileges in schema journal_private revoke execute on functions from public;

---------------------------------------------------------------------------
-- 0. Small helpers
---------------------------------------------------------------------------

create function journal_private.err(p_code text, p_message text, p_detail jsonb default null)
returns void language plpgsql set search_path = '' as $$
begin
  raise exception using errcode = 'P0001', message = p_message, hint = p_code,
    detail = coalesce(p_detail::text, '');
end $$;

create function journal_private.n(a jsonb, k text)
returns numeric language sql immutable set search_path = '' as $$
  select case when a ? k and jsonb_typeof(a -> k) = 'number' then (a ->> k)::numeric end
$$;

create function journal_private.u(a jsonb, k text)
returns uuid language sql immutable set search_path = '' as $$
  select case when a ? k and jsonb_typeof(a -> k) = 'string' then (a ->> k)::uuid end
$$;

create function journal_private.ts(a jsonb, k text)
returns timestamptz language sql immutable set search_path = '' as $$
  select case when a ? k and jsonb_typeof(a -> k) = 'string' then (a ->> k)::timestamptz end
$$;

create function journal_private.t(a jsonb, k text)
returns text language sql immutable set search_path = '' as $$
  select case when a ? k and jsonb_typeof(a -> k) = 'string' then a ->> k end
$$;

create function journal_private.has_null(a numeric[])
returns boolean language sql immutable set search_path = '' as $$
  select array_position(a, null) is not null
$$;

create function journal_private.dir_sign(p_direction text)
returns integer language sql immutable set search_path = '' as $$
  select case p_direction when 'long' then 1 when 'short' then -1 end
$$;

-- Provenance a field may carry when it claims to be an *actual* execution fact.
-- Strategy defaults, AI inference and estimates can never become fills/stops/P&L.
create function journal_private.require_actual_provenance(p_field text, p_source text, p_evidence uuid)
returns void language plpgsql set search_path = '' as $$
begin
  if p_source is null then
    perform journal_private.err('PROVENANCE_REQUIRED',
      format('Provide provenance for %s (user_confirmed, user_reported, broker_imported or screenshot_visible).', p_field));
  end if;
  if p_source not in ('user_confirmed','user_reported','broker_imported','screenshot_visible','calculated') then
    perform journal_private.err('INVALID_PROVENANCE',
      format('%s is an actual execution fact; %s is not acceptable evidence. Ask the user instead.', p_field, p_source));
  end if;
  if p_source = 'screenshot_visible' and p_evidence is null then
    perform journal_private.err('EVIDENCE_REQUIRED',
      format('%s from a screenshot needs evidence_attachment_id of a broker/position screenshot. A chart drawing is not execution evidence.', p_field));
  end if;
end $$;

-- Weakest-link ranking for combined provenance (lower = stronger).
create function journal_private.provenance_rank(p text)
returns integer language sql immutable set search_path = '' as $$
  select case p when 'broker_imported' then 1 when 'user_confirmed' then 1 when 'calculated' then 2
    when 'user_reported' then 3 when 'screenshot_visible' then 3 when 'market_data_derived' then 3
    when 'estimated' then 5 when 'ai_inferred' then 6 when 'strategy_default' then 6 else 9 end
$$;

create function journal_private.audit(p_owner uuid, p_actor text, p_action text, p_entity text,
  p_entity_id uuid, p_request_key text, p_details jsonb default '{}'::jsonb)
returns void language sql set search_path = '' as $$
  insert into public.journal_audit_log(owner_id, actor, action, entity, entity_id, request_key, details)
  values (p_owner, coalesce(p_actor, 'system'), p_action, p_entity, p_entity_id, p_request_key, coalesce(p_details, '{}'::jsonb));
$$;

---------------------------------------------------------------------------
-- 1. Case revision: only user-meaningful edits bump the revision, so system
--    bookkeeping (activity time, derived lifecycle, data quality) never makes
--    a caller's expected_revision stale.
---------------------------------------------------------------------------

create function journal_private.entries_bump_revision()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  sys text[] := array['updated_at','revision','last_activity_at','data_quality','lifecycle_state'];
begin
  if new.owner_id is distinct from old.owner_id then
    raise exception 'Entry ownership cannot be changed';
  end if;
  new.created_at := old.created_at;
  new.updated_at := now();
  if (to_jsonb(new) - sys) is distinct from (to_jsonb(old) - sys) then
    new.revision := old.revision + 1;
  else
    new.revision := old.revision;
  end if;
  return new;
end $$;
drop trigger journal_entries_revision on public.journal_entries;
create trigger journal_entries_revision before update on public.journal_entries
for each row execute function journal_private.entries_bump_revision();

-- The lifecycle guard reads a private table; run it with definer rights so a
-- native authenticated update is checked rather than rejected for privileges.
alter function journal_private.guard_case_lifecycle() security definer;

-- Attachments fulfil the oldest matching evidence request and touch the case.
create function journal_private.after_attachment()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  update public.journal_evidence_requests r
     set status = 'fulfilled', fulfilled_attachment_id = new.id, resolved_at = now()
   where r.id = (select id from public.journal_evidence_requests
                  where owner_id = new.owner_id and entry_id = new.entry_id
                    and status = 'pending' and role = new.role
                  order by created_at limit 1);
  update public.journal_entries set last_activity_at = now()
   where id = new.entry_id and owner_id = new.owner_id;
  insert into public.journal_audit_log(owner_id, actor, action, entity, entity_id, details)
  values (new.owner_id, case new.upload_source when 'private_upload_page' then 'private_upload_page'
            when 'streamlit_upload' then 'streamlit' else 'chatgpt' end,
          'attach_asset', 'journal_attachments', new.id,
          jsonb_build_object('entry_id', new.entry_id, 'role', new.role, 'sha256', new.sha256, 'bytes', new.byte_size));
  return new;
end $$;
create trigger journal_attachments_after_insert after insert on public.journal_attachments
for each row execute function journal_private.after_attachment();

---------------------------------------------------------------------------
-- 2. Instruments
---------------------------------------------------------------------------

create function journal_private.resolve_instrument(p_owner uuid, p_symbol text, p_broker text default '')
returns public.journal_instruments language plpgsql set search_path = '' as $$
declare
  sym text := journal_private.normalise_symbol(p_symbol);
  b text := coalesce(p_broker, '');
  i public.journal_instruments;
begin
  if sym is null then return null; end if;
  select x.* into i from public.journal_instrument_aliases a
    join public.journal_instruments x on x.id = a.instrument_id and x.owner_id = a.owner_id
   where a.owner_id = p_owner and a.alias = sym and a.broker in (b, '')
   order by (a.broker = b) desc limit 1;
  if found then return i; end if;
  select * into i from public.journal_instruments
   where owner_id = p_owner and canonical_symbol = sym and broker in (b, '')
   order by (broker = b) desc limit 1;
  if found then return i; end if;
  -- Create an identity-only record. Specifications stay unknown until supplied:
  -- broker contract sizes differ and are never assumed.
  insert into public.journal_instruments(owner_id, canonical_symbol, broker)
  values (p_owner, sym, '') returning * into i;
  return i;
end $$;

---------------------------------------------------------------------------
-- 3. Trade event replay
---------------------------------------------------------------------------

-- Events with corrections overlaid. Originals are never modified; a correction
-- event carries facts = {"set": {...}} for corrects_event_id. set_initial_facts
-- events may fill *unknown* fields of the opening fill: facts = {"entry_fill": {...}}.
create function journal_private.effective_trade_events(p_owner uuid, p_trade uuid)
returns setof public.journal_trade_events language plpgsql stable set search_path = '' as $$
declare
  e public.journal_trade_events;
  overlay jsonb;
  fill jsonb;
  k text;
begin
  for e in select * from public.journal_trade_events
            where owner_id = p_owner and trade_id = p_trade and event_type <> 'correction'
            order by seq loop
    select coalesce(jsonb_object_agg(kv.key, kv.value), '{}'::jsonb) into overlay
      from (select c.facts -> 'set' s, c.seq from public.journal_trade_events c
             where c.owner_id = p_owner and c.trade_id = p_trade and c.event_type = 'correction'
               and c.corrects_event_id = e.id and jsonb_typeof(c.facts -> 'set') = 'object'
             order by c.seq) cs, jsonb_each(cs.s) kv;
    if e.event_type = 'entry_fill' then
      for fill in select f.facts -> 'entry_fill' from public.journal_trade_events f
                   where f.owner_id = p_owner and f.trade_id = p_trade and f.event_type = 'set_initial_facts'
                     and jsonb_typeof(f.facts -> 'entry_fill') = 'object' order by f.seq loop
        for k in select jsonb_object_keys(fill) loop
          if (to_jsonb(e) -> k) is null or (to_jsonb(e) -> k) = 'null'::jsonb then
            if not overlay ? k then overlay := overlay || jsonb_build_object(k, fill -> k); end if;
          end if;
        end loop;
      end loop;
    end if;
    if overlay <> '{}'::jsonb then
      e := jsonb_populate_record(e, overlay);
    end if;
    return next e;
  end loop;
end $$;

create function journal_private.recompute_trade(p_owner uuid, p_trade uuid)
returns public.journal_trades language plpgsql set search_path = '' as $$
declare
  t public.journal_trades;
  e public.journal_trade_events;
  ins public.journal_instruments;
  acc public.journal_accounts;
  sgn integer;
  fills_p numeric[] := '{}'; fills_q numeric[] := '{}'; fill_count integer := 0;
  exits_p numeric[] := '{}'; exits_q numeric[] := '{}'; exit_count integer := 0;
  pnl numeric := 0; pnl_all boolean := true; pnl_src text := null; exit_ccy text;
  fees numeric := 0; fees_known boolean := true;
  cur_stop numeric; cur_target numeric; opened timestamptz; closed timestamptz;
  status text := 'open'; rep_r numeric; avg_in numeric; avg_out numeric;
  q_in numeric; q_out numeric; open_q numeric; i integer; remaining numeric; src text;
  void boolean := false; calc numeric; stop_at_entry boolean := false;
begin
  select * into t from public.journal_trades where id = p_trade and owner_id = p_owner for update;
  if not found then perform journal_private.err('NOT_FOUND', 'Trade not found.'); end if;
  sgn := journal_private.dir_sign(t.direction);
  cur_stop := t.initial_stop; cur_target := t.initial_target;

  for e in select * from journal_private.effective_trade_events(p_owner, p_trade) loop
    if e.fees is not null then fees := fees + e.fees;
    elsif e.event_type in ('entry_fill','add_fill','partial_close','close') then fees_known := false; end if;

    if e.event_type in ('entry_fill','add_fill') then
      fill_count := fill_count + 1;
      fills_p := fills_p || e.price; fills_q := fills_q || e.quantity;
      if e.occurred_at is not null and (opened is null or e.occurred_at < opened) then opened := e.occurred_at; end if;

    elsif e.event_type = 'stop_modified' then
      stop_at_entry := (e.value_reference = 'entry_price');
      cur_stop := e.new_value;

    elsif e.event_type = 'target_modified' then
      cur_target := e.new_value;

    elsif e.event_type in ('partial_close','close') then
      exit_count := exit_count + 1;
      q_in := null;
      if e.event_type = 'close' and e.quantity is null then
        -- "Close" with no quantity closes whatever remains, if that is knowable.
        if not journal_private.has_null(fills_q) and not journal_private.has_null(exits_q) then
          select coalesce(sum(x), 0) into q_in from unnest(fills_q) x;
          select coalesce(sum(x), 0) into remaining from unnest(exits_q) x;
          e.quantity := nullif(q_in - remaining, 0);
        end if;
      end if;
      exits_p := exits_p || e.price; exits_q := exits_q || e.quantity;
      if e.net_pnl is null then
        pnl_all := false;
      else
        if exit_ccy is not null and e.pnl_currency <> exit_ccy then
          perform journal_private.err('CURRENCY_MISMATCH', 'Exit P&L is reported in different currencies; record each in the account currency.');
        end if;
        exit_ccy := e.pnl_currency;
        pnl := pnl + e.net_pnl;
        src := coalesce(e.provenance ->> 'net_pnl', 'unknown');
        if pnl_src is null or journal_private.provenance_rank(src) > journal_private.provenance_rank(pnl_src) then
          pnl_src := src;
        end if;
      end if;
      if e.reported_r is not null then rep_r := coalesce(rep_r, 0) + e.reported_r; end if;
      if e.event_type = 'close' then
        status := 'closed';
        closed := coalesce(e.occurred_at, e.recorded_at);
      elsif status = 'open' then
        status := 'partially_closed';
      end if;

    elsif e.event_type = 'cancel' then
      status := 'cancelled';
    end if;
  end loop;

  -- Voided trades (explicit correction) are excluded from all statistics.
  if exists (select 1 from public.journal_trade_events where owner_id = p_owner and trade_id = p_trade
              and event_type = 'correction' and facts ->> 'void_trade' = 'true') then
    status := 'cancelled'; void := true;
  end if;

  -- Average entry: weighted when every fill has price and quantity; the single
  -- fill's price when there is exactly one priced fill; otherwise unknown.
  if fill_count > 0 and not journal_private.has_null(fills_p) then
    if not journal_private.has_null(fills_q) then
      select sum(p * q) / nullif(sum(q), 0), sum(q) into avg_in, q_in from unnest(fills_p, fills_q) as f(p, q);
    elsif fill_count = 1 then
      avg_in := fills_p[1]; q_in := null;
    end if;
  elsif not journal_private.has_null(fills_q) and fill_count > 0 then
    select sum(q) into q_in from unnest(fills_q) q;
  end if;
  if fill_count > 0 and not journal_private.has_null(fills_q) then
    select sum(q) into q_in from unnest(fills_q) q;
  end if;

  if exit_count > 0 and not journal_private.has_null(exits_p) then
    if not journal_private.has_null(exits_q) then
      select sum(p * q) / nullif(sum(q), 0) into avg_out from unnest(exits_p, exits_q) as x(p, q);
    elsif exit_count = 1 then
      avg_out := exits_p[1];
    end if;
  end if;
  if exit_count > 0 and not journal_private.has_null(exits_q) then
    select sum(q) into q_out from unnest(exits_q) q;
  end if;
  open_q := case when status in ('closed','cancelled') then 0
                 when q_in is not null and (exit_count = 0 or q_out is not null) then q_in - coalesce(q_out, 0) end;

  if stop_at_entry then cur_stop := avg_in; end if;  -- price breakeven resolves to the actual entry

  -- Calculated P&L only when every input is known and the instrument's quote
  -- currency is the P&L currency. Otherwise the user's figure is required.
  if status = 'closed' and exit_count > 0 and not pnl_all and fees_known
     and avg_in is not null and avg_out is not null and q_out is not null and t.instrument_id is not null then
    select * into ins from public.journal_instruments where id = t.instrument_id and owner_id = p_owner;
    select * into acc from public.journal_accounts where id = t.account_id and owner_id = p_owner;
    if ins.point_value is not null and ins.quote_currency is not null
       and ins.quote_currency = coalesce(t.pnl_currency, acc.currency)
       and not exists (select 1 from public.journal_trade_events where owner_id = p_owner and trade_id = p_trade
                        and event_type in ('partial_close','close') and net_pnl is not null) then
      calc := sgn * (avg_out - avg_in) * q_out * ins.point_value - fees;
      pnl := round(calc, 8); pnl_all := true; pnl_src := 'calculated'; exit_ccy := ins.quote_currency;
    end if;
  end if;

  update public.journal_trades set
    execution_status = status,
    opened_at = opened,
    closed_at = case when status = 'closed' then closed end,
    entry_quantity = q_in,
    avg_entry_price = avg_in,
    exit_quantity = q_out,
    avg_exit_price = avg_out,
    open_quantity = open_q,
    current_stop = case when status in ('closed','cancelled') then current_stop else cur_stop end,
    current_target = case when status in ('closed','cancelled') then current_target else cur_target end,
    realised_net_pnl = case when exit_count > 0 and pnl_all then pnl end,
    realised_pnl_source = case when exit_count > 0 and pnl_all then pnl_src end,
    realised_pnl_complete = (status = 'closed' and exit_count > 0 and pnl_all and not void),
    pnl_currency = coalesce(t.pnl_currency, exit_ccy),
    fees_total = case when fees_known then fees end,
    user_reported_r = rep_r
  where id = p_trade and owner_id = p_owner
  returning * into t;
  return t;
end $$;

-- The trade's state is derived from events; bypass the reopen guard only for
-- an explicit, audited correction (set by the correction tool).
create function journal_private.refresh_case(p_owner uuid, p_entry uuid)
returns text language plpgsql set search_path = '' as $$
declare
  cur text; nxt text; n_open int; n_partial int; n_closed int; n_cancel int; n_total int; managed boolean;
begin
  select lifecycle_state into cur from public.journal_entries where id = p_entry and owner_id = p_owner for update;
  select count(*) filter (where execution_status in ('open','partially_closed')),
         count(*) filter (where execution_status = 'partially_closed'),
         count(*) filter (where execution_status = 'closed'),
         count(*) filter (where execution_status = 'cancelled'),
         count(*)
    into n_open, n_partial, n_closed, n_cancel, n_total
    from public.journal_trades where entry_id = p_entry and owner_id = p_owner;
  nxt := cur;
  if n_open > 0 then
    select exists (select 1 from public.journal_trade_events ev join public.journal_trades tr
                     on tr.id = ev.trade_id and tr.owner_id = ev.owner_id
                   where tr.entry_id = p_entry and tr.owner_id = p_owner
                     and tr.execution_status in ('open','partially_closed')
                     and ev.event_type in ('stop_modified','target_modified','add_fill')) into managed;
    nxt := case when n_partial > 0 then 'partially_closed' when managed then 'managing' else 'executed' end;
  elsif n_total > 0 and cur not in ('reviewed','archived') then
    nxt := case when n_closed > 0 then 'closed' else 'cancelled' end;
  end if;
  if nxt is distinct from cur then
    perform set_config('journal.lifecycle_override', 'on', true);
    update public.journal_entries set lifecycle_state = nxt, last_activity_at = now()
     where id = p_entry and owner_id = p_owner;
    perform set_config('journal.lifecycle_override', 'off', true);
  else
    update public.journal_entries set last_activity_at = now() where id = p_entry and owner_id = p_owner;
  end if;
  return nxt;
end $$;

---------------------------------------------------------------------------
-- 4. Deterministic trade mathematics
---------------------------------------------------------------------------

-- Pure position mathematics. Rejects zero/negative risk and wrong-side stops.
-- Inputs: direction, entry, stop, target?, risk_amount?, point_value?, quantity?,
--         contract_size?, quote_currency?, account_currency?
create function journal_private.position_math(a jsonb)
returns jsonb language plpgsql immutable set search_path = '' as $$
declare
  d text := a ->> 'direction'; sgn int := journal_private.dir_sign(a ->> 'direction');
  e numeric := journal_private.n(a, 'entry'); s numeric := journal_private.n(a, 'stop');
  tg numeric := journal_private.n(a, 'target'); risk numeric := journal_private.n(a, 'risk_amount');
  pv numeric := journal_private.n(a, 'point_value'); q numeric := journal_private.n(a, 'quantity');
  qc text := a ->> 'quote_currency'; ac text := a ->> 'account_currency';
  out jsonb := '{}'::jsonb; warnings jsonb := '[]'::jsonb; dist numeric; reward numeric; fx_blocked boolean := false;
begin
  if sgn is null then perform journal_private.err('INVALID_ARGUMENTS', 'direction must be long or short'); end if;
  if e is null or s is null then perform journal_private.err('INVALID_ARGUMENTS', 'entry and stop are required'); end if;
  dist := sgn * (e - s);
  if dist = 0 then perform journal_private.err('ZERO_RISK', 'Stop equals entry: risk distance is zero.'); end if;
  if dist < 0 then perform journal_private.err('INVALID_STOP', format('For a %s the stop must be %s the entry.', d, case when sgn = 1 then 'below' else 'above' end)); end if;
  out := out || jsonb_build_object('risk_distance', dist, 'risk_distance_pct_of_entry', round(dist / e * 100, 6));
  if tg is not null then
    reward := sgn * (tg - e);
    if reward <= 0 then
      warnings := warnings || to_jsonb(format('Target is on the wrong side of entry for a %s.', d));
    else
      out := out || jsonb_build_object('reward_distance', reward, 'planned_rrr', round(reward / dist, 6));
    end if;
  end if;
  if pv is not null and qc is not null and ac is not null and qc <> ac then
    warnings := warnings || to_jsonb(format('Instrument quotes in %s but the account is %s; monetary values need an FX rate and are not calculated.', qc, ac));
    pv := null; fx_blocked := true;
  end if;
  if pv is not null then
    out := out || jsonb_build_object('risk_per_unit', dist * pv);
    if risk is not null then
      out := out || jsonb_build_object('position_size_units', trunc(risk / (dist * pv), 8),
        'position_size_note', 'Units of the instrument''s point_value basis (e.g. lots). Round down to your broker''s lot step.');
    end if;
    if q is not null then
      out := out || jsonb_build_object('monetary_risk', dist * pv * q);
      if reward is not null and reward > 0 then out := out || jsonb_build_object('monetary_reward', reward * pv * q); end if;
    end if;
  elsif (risk is not null or q is not null) and not fx_blocked then
    warnings := warnings || to_jsonb('Instrument point value is unknown, so position size and monetary risk cannot be calculated.'::text);
  end if;
  return out || jsonb_build_object('warnings', warnings);
end $$;

-- Per-trade metrics from cached, event-derived state. Every value is either
-- calculated from known facts or reported as null with a reason.
create function journal_private.trade_metrics(t public.journal_trades)
returns jsonb language plpgsql stable set search_path = '' as $$
declare
  sgn int := journal_private.dir_sign(t.direction);
  dist numeric; m jsonb := '{}'::jsonb; unknown jsonb := '{}'::jsonb; conflicts jsonb := '[]'::jsonb;
  realised_r numeric; price_r numeric; acc_ccy text;
begin
  select currency into acc_ccy from public.journal_accounts where id = t.account_id and owner_id = t.owner_id;
  if t.avg_entry_price is not null and t.initial_stop is not null then
    dist := sgn * (t.avg_entry_price - t.initial_stop);
    if dist > 0 then
      m := m || jsonb_build_object('initial_risk_distance', dist);
      if t.initial_target is not null and sgn * (t.initial_target - t.avg_entry_price) > 0 then
        m := m || jsonb_build_object('initial_reward_distance', sgn * (t.initial_target - t.avg_entry_price),
                                     'initial_rrr', round(sgn * (t.initial_target - t.avg_entry_price) / dist, 6));
      elsif t.initial_target is not null then
        conflicts := conflicts || jsonb_build_object('field', 'initial_target', 'issue', 'Initial target is on the wrong side of the actual entry.');
      end if;
      if t.avg_exit_price is not null then
        price_r := round(sgn * (t.avg_exit_price - t.avg_entry_price) / dist, 6);
        m := m || jsonb_build_object('price_based_r_estimate', price_r);
      else unknown := unknown || '{"price_based_r_estimate":"exit price unknown"}';
      end if;
    else
      conflicts := conflicts || jsonb_build_object('field', 'initial_stop', 'issue',
        format('Initial stop %s is not on the loss side of the actual entry %s for a %s.', t.initial_stop, t.avg_entry_price, t.direction));
    end if;
  else
    unknown := unknown || jsonb_build_object('initial_risk_distance',
      case when t.avg_entry_price is null then 'actual entry price unknown' else 'initial stop unknown' end);
  end if;

  if t.realised_net_pnl is not null and t.initial_risk_amount is not null then
    if t.risk_currency = t.pnl_currency then
      realised_r := round(t.realised_net_pnl / t.initial_risk_amount, 6);
      m := m || jsonb_build_object('realised_r', realised_r);
    else
      unknown := unknown || '{"realised_r":"risk and P&L are in different currencies"}';
    end if;
  else
    unknown := unknown || jsonb_build_object('realised_r',
      case when t.realised_net_pnl is null then 'net realised P&L unknown' else 'initial monetary risk unknown' end);
  end if;

  if realised_r is not null and t.user_reported_r is not null and abs(realised_r - t.user_reported_r) > 0.25 then
    conflicts := conflicts || jsonb_build_object('field', 'reported_r', 'issue',
      format('User-reported %sR differs from calculated realised %sR.', t.user_reported_r, realised_r));
  end if;
  if price_r is not null and t.realised_net_pnl is not null and t.realised_net_pnl <> 0 and price_r <> 0
     and sign(price_r) <> sign(t.realised_net_pnl) and abs(price_r) > 0.1 then
    conflicts := conflicts || jsonb_build_object('field', 'net_pnl', 'issue',
      'Net P&L sign disagrees with the direction of the price move. Check exit price or P&L.');
  end if;
  if t.pnl_currency is not null and acc_ccy is not null and t.pnl_currency <> acc_ccy then
    conflicts := conflicts || jsonb_build_object('field', 'pnl_currency', 'issue',
      format('P&L currency %s differs from account currency %s.', t.pnl_currency, acc_ccy));
  end if;

  if t.realised_net_pnl is not null then
    m := m || jsonb_build_object('net_pnl', t.realised_net_pnl, 'net_pnl_currency', t.pnl_currency,
                                 'net_pnl_source', t.realised_pnl_source);
  end if;
  if t.user_reported_r is not null then m := m || jsonb_build_object('user_reported_r', t.user_reported_r); end if;
  if t.fees_total is not null then m := m || jsonb_build_object('fees_total', t.fees_total); end if;
  if t.opened_at is not null and t.closed_at is not null then
    m := m || jsonb_build_object('holding_minutes', round(extract(epoch from (t.closed_at - t.opened_at)) / 60, 2));
  end if;
  if t.initial_risk_amount is not null then
    m := m || jsonb_build_object('initial_monetary_risk', t.initial_risk_amount, 'risk_currency', t.risk_currency);
  end if;
  if t.realised_net_pnl is not null and t.account_id is not null then
    m := m || coalesce((select jsonb_build_object('return_pct_of_initial_capital',
                round(t.realised_net_pnl / a.initial_capital * 100, 6))
              from public.journal_accounts a where a.id = t.account_id and a.owner_id = t.owner_id
               and a.initial_capital is not null and a.currency = t.pnl_currency), '{}'::jsonb);
  end if;

  return jsonb_build_object('metrics', m, 'unknown', unknown, 'conflicts', conflicts,
    'result', case when t.execution_status <> 'closed' or t.realised_net_pnl is null then null
                   when t.realised_net_pnl > 0 then 'win' when t.realised_net_pnl < 0 then 'loss' else 'breakeven' end,
    'loss_classification', case when t.execution_status = 'closed' and t.realised_net_pnl < 0 then
        case t.adherence when 'followed' then 'system_loss' when 'deviated' then 'execution_loss'
                         when 'partially_followed' then 'execution_loss' else 'unknown' end end,
    'verified_stats_eligible', journal_private.verified_eligible(t));
end $$;

create function journal_private.verified_eligible(t public.journal_trades)
returns boolean language sql stable set search_path = '' as $$
  select t.execution_status = 'closed'
     and t.confirmation_source in ('user_confirmed','broker_imported')
     and t.realised_pnl_complete
     and t.realised_pnl_source in ('user_confirmed','broker_imported','calculated')
     and t.pnl_currency is not null
$$;

---------------------------------------------------------------------------
-- 5. Intelligent questioning: completeness assessment
--    Retrieve -> Observe -> Derive -> Validate -> Ask
---------------------------------------------------------------------------

create function journal_private.assess_case(p_owner uuid, p_entry uuid)
returns jsonb language plpgsql set search_path = '' as $$
declare
  c public.journal_entries; t public.journal_trades; pl public.journal_trade_plans;
  sv public.journal_strategies; ob public.journal_observations; acc public.journal_accounts;
  ins public.journal_instruments;
  req jsonb := '[]'::jsonb; opt jsonb := '[]'::jsonb; derived jsonb := '[]'::jsonb;
  conflicts jsonb := '[]'::jsonb; uncertainty jsonb := '[]'::jsonb; tm jsonb;
  n_accounts int; verified jsonb := '[]'::jsonb; blockers jsonb := '[]'::jsonb;
  default_r numeric; risk_math jsonb; nextq jsonb; trade_label text; tl jsonb;
  has_original boolean; cats jsonb; pm jsonb;
begin
  select * into c from public.journal_entries where id = p_entry and owner_id = p_owner;
  if not found then perform journal_private.err('NOT_FOUND', 'Journal case not found.'); end if;
  select * into ob from public.journal_observations where entry_id = p_entry and owner_id = p_owner
    order by sealed_at desc limit 1;
  select * into pl from public.journal_trade_plans where entry_id = p_entry and owner_id = p_owner and status in ('active','executed')
    order by created_at desc limit 1;
  select count(*) into n_accounts from public.journal_accounts where owner_id = p_owner and status = 'active';
  select exists (select 1 from public.journal_attachments where entry_id = p_entry and owner_id = p_owner
                  and role in ('original_chart','original_position_screenshot')) into has_original;

  -- Case-level identification
  if c.symbol is null and not exists (select 1 from public.journal_trades where entry_id = p_entry and owner_id = p_owner) then
    req := req || jsonb_build_object('field', 'symbol', 'category', 'trade_identification', 'priority', 2,
      'question', 'Which instrument is this chart?', 'reason', 'Cases are grouped, matched and analysed by instrument.',
      'apply_with', jsonb_build_object('tool', 'update_journal_case', 'argument', 'changes.symbol'));
  end if;
  if c.lifecycle_state = 'pending_execution' then
    req := req || jsonb_build_object('field', 'execution_confirmation', 'category', 'execution_validity', 'priority', 1,
      'question', 'Was the position actually opened?', 'reason', 'A planned or drawn position is not an executed trade until you confirm it.',
      'apply_with', jsonb_build_object('tool', 'confirm_execution', 'argument', 'confirmation'));
  end if;
  if not has_original then
    opt := opt || jsonb_build_object('field', 'original_chart', 'category', 'evidence', 'priority', 6,
      'question', null, 'reason', 'No original screenshot is stored for this case.',
      'apply_with', jsonb_build_object('tool', 'attach_chart_image', 'fallback', 'get_chart_upload_link'));
  end if;
  if ob.id is not null then
    uncertainty := uncertainty || ob.uncertainties;
    for tl in select x from jsonb_array_elements(ob.trendlines) x
               where coalesce(x ->> 'origin_timeframe', 'unknown') = 'unknown' loop
      opt := opt || jsonb_build_object('field', 'trendline_origin_timeframe', 'category', 'strategy_classification', 'priority', 5,
        'ref', tl -> 'id',
        'question', format('Which timeframe does the trendline %s come from?', coalesce(tl ->> 'label', tl ->> 'id', '')),
        'reason', 'The visible chart timeframe is not necessarily the trendline''s origin timeframe; slope alone cannot establish it.',
        'apply_with', jsonb_build_object('tool', 'add_market_observation', 'argument', 'trendlines[].origin_timeframe (new observation superseding the previous)'));
    end loop;
  end if;
  if pl.id is not null then
    if pl.planned_stop is null and c.lifecycle_state in ('planned','pending_execution') then
      opt := opt || jsonb_build_object('field', 'planned_stop', 'category', 'risk_assessment', 'priority', 4,
        'question', 'Where is the planned stop (invalidation)?', 'reason', 'Planned risk and RRR need a stop.',
        'apply_with', jsonb_build_object('tool', 'create_trade_plan', 'argument', 'planned_stop (supersedes_id = current plan)'));
    end if;
    if pl.strategy_version_id is not null then
      select * into sv from public.journal_strategies where id = pl.strategy_version_id and owner_id = p_owner;
      default_r := journal_private.n(sv.rules -> 'defaults', 'target_r');
      if pl.planned_target is null and default_r is not null and pl.planned_entry is not null and pl.planned_stop is not null then
        derived := derived || jsonb_build_object('field', 'strategy_default_target', 'provenance', 'strategy_default',
          'value', pl.planned_entry + journal_private.dir_sign(pl.direction) * default_r * abs(pl.planned_entry - pl.planned_stop),
          'method', format('%sR from the strategy default (not the user''s actual order).', default_r));
      end if;
    end if;
    if pl.planned_entry is not null and pl.planned_stop is not null then
      begin
        pm := journal_private.position_math(jsonb_build_object('direction', pl.direction, 'entry', pl.planned_entry,
          'stop', pl.planned_stop, 'target', pl.planned_target));
        derived := derived || jsonb_build_object('field', 'planned_rrr', 'provenance', 'calculated', 'value', pm -> 'planned_rrr',
          'method', '|target - entry| / |entry - stop| on planned prices');
      exception when others then
        conflicts := conflicts || jsonb_build_object('field', 'planned_stop', 'issue', sqlerrm);
      end;
    end if;
  end if;
  if c.strategy_id is null and pl.strategy_version_id is null
     and not exists (select 1 from public.journal_trades where entry_id = p_entry and owner_id = p_owner and strategy_version_id is not null)
     and exists (select 1 from public.journal_strategies where owner_id = p_owner) then
    opt := opt || jsonb_build_object('field', 'strategy_version_id', 'category', 'strategy_classification', 'priority', 5,
      'question', 'Which strategy (and version) does this setup belong to?', 'reason', 'Strategy statistics only include classified cases.',
      'apply_with', jsonb_build_object('tool', 'update_journal_case', 'argument', 'changes.strategy_version_id'));
  end if;

  -- Trade-level checks
  for t in select * from public.journal_trades where entry_id = p_entry and owner_id = p_owner
            and execution_status <> 'cancelled' order by created_at loop
    trade_label := format('%s %s', t.symbol, t.direction);
    tm := journal_private.trade_metrics(t);
    conflicts := conflicts || coalesce((select jsonb_agg(x || jsonb_build_object('trade_id', t.id)) from jsonb_array_elements(tm -> 'conflicts') x), '[]'::jsonb);
    select * into acc from public.journal_accounts where id = t.account_id and owner_id = p_owner;
    select * into ins from public.journal_instruments where id = t.instrument_id and owner_id = p_owner;

    if t.account_id is null and n_accounts > 1 then
      req := req || jsonb_build_object('trade_id', t.id, 'field', 'account_id', 'category', 'trade_identification', 'priority', 2,
        'question', format('Which account was the %s trade on?', trade_label), 'reason', 'You have more than one active account; P&L and prop-firm limits are per account.',
        'apply_with', jsonb_build_object('tool', 'set_trade_facts', 'argument', 'account_id'));
    end if;
    if t.avg_entry_price is null then
      req := req || jsonb_build_object('trade_id', t.id, 'field', 'entry_price', 'category', 'financial_correctness', 'priority', 3,
        'question', format('What was your actual entry (fill) price on the %s?', trade_label),
        'reason', 'Planned or drawn prices are never copied into actual fills; risk distance and R need the real entry.',
        'apply_with', jsonb_build_object('tool', 'set_trade_facts', 'argument', 'entry_price'));
    end if;
    if t.initial_stop is null then
      req := req || jsonb_build_object('trade_id', t.id, 'field', 'initial_stop', 'category', 'risk_assessment', 'priority', 4,
        'question', format('What was your actual initial stop loss on the %s?', trade_label),
        'reason', 'Initial risk, R-multiples and rule adherence depend on the original stop.',
        'apply_with', jsonb_build_object('tool', 'set_trade_facts', 'argument', 'initial_stop'));
    end if;
    if t.initial_risk_amount is null then
      -- Derive before asking.
      risk_math := null;
      if t.avg_entry_price is not null and t.initial_stop is not null and t.entry_quantity is not null
         and ins.point_value is not null and ins.quote_currency is not null and ins.quote_currency = acc.currency then
        begin
          risk_math := journal_private.position_math(jsonb_build_object('direction', t.direction, 'entry', t.avg_entry_price,
            'stop', t.initial_stop, 'point_value', ins.point_value, 'quantity', t.entry_quantity));
        exception when others then risk_math := null; end;
      end if;
      if risk_math ? 'monetary_risk' then
        derived := derived || jsonb_build_object('trade_id', t.id, 'field', 'initial_risk_amount', 'provenance', 'calculated',
          'value', risk_math -> 'monetary_risk', 'currency', acc.currency,
          'method', 'risk distance × quantity × instrument point value (excludes commission and slippage)');
      end if;
    end if;
    if t.initial_risk_amount is null and not coalesce(risk_math ? 'monetary_risk', false) then
      if t.execution_status = 'closed' then
        req := req || jsonb_build_object('trade_id', t.id, 'field', 'initial_risk_amount', 'category', 'risk_assessment', 'priority', 4,
          'question', format('How much money did you initially risk on the %s (in %s)?', trade_label, coalesce(acc.currency, 'the account currency')),
          'reason', 'Realised R is net P&L divided by initial monetary risk.',
          'apply_with', jsonb_build_object('tool', 'set_trade_facts', 'argument', 'initial_risk_amount'));
      else
        opt := opt || jsonb_build_object('trade_id', t.id, 'field', 'initial_risk_amount', 'category', 'risk_assessment', 'priority', 4,
          'question', format('How much are you risking on the %s?', trade_label), 'reason', 'Needed later for realised R.',
          'apply_with', jsonb_build_object('tool', 'set_trade_facts', 'argument', 'initial_risk_amount'));
      end if;
    end if;
    if t.execution_status in ('open','partially_closed') and t.initial_target is null then
      opt := opt || jsonb_build_object('trade_id', t.id, 'field', 'initial_target', 'category', 'risk_assessment', 'priority', 4,
        'question', 'Did you place a take-profit order? If so, at what price?',
        'reason', 'The strategy''s default target is not the same as the order you actually placed.',
        'apply_with', jsonb_build_object('tool', 'set_trade_facts', 'argument', 'initial_target'));
    end if;
    if t.execution_status = 'closed' and not t.realised_pnl_complete then
      req := req || jsonb_build_object('trade_id', t.id, 'field', 'net_pnl', 'category', 'financial_correctness', 'priority', 3,
        'question', format('What was the actual net P&L on the %s after costs, in %s?', trade_label, coalesce(t.pnl_currency, acc.currency, 'the account currency')),
        'reason', case when t.user_reported_r is not null then 'A reported R-multiple is not a verified monetary result.'
                       else 'Net P&L could not be established from fills, fees and instrument specifications.' end,
        'apply_with', jsonb_build_object('tool', 'correct_trade_fact', 'argument', 'net_pnl on the close event'));
      if t.user_reported_r is not null and t.initial_risk_amount is not null then
        derived := derived || jsonb_build_object('trade_id', t.id, 'field', 'net_pnl_estimate', 'provenance', 'estimated',
          'value', t.user_reported_r * t.initial_risk_amount, 'currency', t.risk_currency,
          'method', 'user-reported R × initial monetary risk (estimate only; excluded from verified statistics)');
      end if;
    end if;
    if t.execution_status = 'closed' and t.avg_exit_price is null then
      opt := opt || jsonb_build_object('trade_id', t.id, 'field', 'exit_price', 'category', 'financial_correctness', 'priority', 3,
        'question', 'What was the actual exit price?', 'reason', 'Needed for price-based R and excursion research.',
        'apply_with', jsonb_build_object('tool', 'correct_trade_fact', 'argument', 'price on the close event'));
    end if;
    if t.strategy_version_id is null and exists (select 1 from public.journal_strategies where owner_id = p_owner) then
      opt := opt || jsonb_build_object('trade_id', t.id, 'field', 'strategy_version_id', 'category', 'strategy_classification', 'priority', 5,
        'question', 'Which strategy version was this trade taken under?', 'reason', 'Strategy performance is grouped by version.',
        'apply_with', jsonb_build_object('tool', 'set_trade_facts', 'argument', 'strategy_version_id'));
    end if;
    if t.execution_status = 'closed' and t.adherence = 'unknown' then
      opt := opt || jsonb_build_object('trade_id', t.id, 'field', 'adherence', 'category', 'strategy_classification', 'priority', 5,
        'question', 'Did you follow your strategy rules on this trade?', 'reason', 'Separates system losses from execution losses.',
        'apply_with', jsonb_build_object('tool', 'review_trade', 'argument', 'adherence'));
    end if;
    derived := derived || coalesce((select jsonb_agg(jsonb_build_object('trade_id', t.id, 'field', k, 'value', v, 'provenance', 'calculated'))
                 from jsonb_each(tm -> 'metrics') as m(k, v)
                 where k in ('initial_rrr','realised_r','price_based_r_estimate','initial_risk_distance','holding_minutes')), '[]'::jsonb);

    blockers := '[]'::jsonb;
    if t.execution_status <> 'closed' then blockers := blockers || '"trade is not closed"'::jsonb; end if;
    if not t.realised_pnl_complete then blockers := blockers || '"net realised P&L is not established"'::jsonb; end if;
    if t.realised_pnl_complete and t.realised_pnl_source not in ('user_confirmed','broker_imported','calculated') then
      blockers := blockers || to_jsonb(format('P&L provenance is %s, not confirmed', t.realised_pnl_source));
    end if;
    verified := verified || jsonb_build_object('trade_id', t.id, 'trading_mode', t.trading_mode,
      'eligible', (tm ->> 'verified_stats_eligible')::boolean, 'blockers', blockers);
  end loop;

  select jsonb_agg(x order by (x ->> 'priority')::int) into req from jsonb_array_elements(req) x;
  select jsonb_agg(x order by (x ->> 'priority')::int) into opt from jsonb_array_elements(opt) x;
  req := coalesce(req, '[]'::jsonb); opt := coalesce(opt, '[]'::jsonb);
  if jsonb_array_length(conflicts) > 0 then
    nextq := jsonb_build_object('question', 'Some recorded facts conflict: ' || (conflicts -> 0 ->> 'issue') || ' Which value is correct?',
      'field', conflicts -> 0 -> 'field', 'reason', 'Conflicting facts must be resolved before metrics are trusted.',
      'trade_id', conflicts -> 0 -> 'trade_id', 'apply_with', jsonb_build_object('tool', 'correct_trade_fact'));
  elsif jsonb_array_length(req) > 0 then
    nextq := (req -> 0) - 'category' - 'priority';
  end if;

  select jsonb_object_agg(cat, jsonb_build_object('missing_required', nreq, 'missing_optional', nopt))
    into cats from (
      select cat, count(*) filter (where kind = 'r') nreq, count(*) filter (where kind = 'o') nopt
        from (select x ->> 'category' cat, 'r' kind from jsonb_array_elements(req) x
              union all select x ->> 'category', 'o' from jsonb_array_elements(opt) x) z group by cat) s;

  update public.journal_entries set data_quality = jsonb_build_object(
      'assessed_at', now(), 'missing_required', jsonb_array_length(req), 'missing_optional', jsonb_array_length(opt),
      'conflicts', jsonb_array_length(conflicts), 'next_question', nextq -> 'question')
   where id = p_entry and owner_id = p_owner;

  return jsonb_build_object(
    'entry_id', c.id, 'entry_type', 'journal_case', 'lifecycle_state', c.lifecycle_state,
    'completeness_by_category', coalesce(cats, '{}'::jsonb),
    'missing_required', req, 'missing_optional', opt, 'derived', derived,
    'conflicts', conflicts, 'uncertainty', uncertainty,
    'next_question', nextq,
    'can_save', true,
    'metrics_calculable', jsonb_build_object(
      'planned_rrr', exists (select 1 from jsonb_array_elements(derived) d where d ->> 'field' = 'planned_rrr' and d -> 'value' <> 'null'::jsonb),
      'realised_r', exists (select 1 from jsonb_array_elements(derived) d where d ->> 'field' = 'realised_r')),
    'verified_statistics', verified,
    'resolution_order', '["journal case","trade events","strategy version","account","instrument specification","stored screenshots","calculations","user"]'::jsonb);
end $$;
