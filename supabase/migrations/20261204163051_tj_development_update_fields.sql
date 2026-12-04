-- Development only. Append management to the same case, never create another trade.
create or replace function tj_development.tj_slice_update(p_card jsonb,p_confirmed boolean default false) returns jsonb
language plpgsql security definer set search_path='' as $$
declare owner uuid:=tj_development.require_owner();e tj_development.journal_entries;old tj_development.journal_case_events;
 c jsonb:=p_card->'changes';f jsonb;s jsonb;pos jsonb;a text:=p_card->>'action';status text;fraction numeric;exited numeric;rid text;begin
 if p_confirmed is distinct from true or p_card->>'kind' is distinct from 'update' then raise exception 'Explicit update confirmation required' using errcode='23514';end if;
 if jsonb_typeof(p_card->'expected_revision') is distinct from 'number' or (p_card->>'expected_revision')!~'^[1-9][0-9]*$'
 or exists(select 1 from jsonb_object_keys(c) k where k not in ('user_note_raw','user_note_simple','ai_note_simple','exit','current_stop','entry','outcome','reported_r','what_went_right','what_went_wrong','lesson','occurred_at','pnl','costs','currency','close_fraction','trade_taken')) then raise exception 'Invalid update fields/revision' using errcode='23514';end if;
 rid:='update:'||(p_card->>'request_id')::uuid::text;
 perform pg_advisory_xact_lock(hashtextextended(owner::text||rid,0));
 select * into old from tj_development.journal_case_events where owner_id=owner and client_request_id=rid;
 if found then
  if old.payload->'card'<>p_card then raise exception 'Changed retry' using errcode='23505';end if;
  return jsonb_build_object('entry_id',old.entry_id,'trade_id',old.entry_id,'revision',old.resulting_revision,'duplicate',true,'environment','development');
 end if;
 select * into e from tj_development.journal_entries where owner_id=owner and id=(p_card->>'case_id')::uuid for update;
 if not found then raise exception 'Case unavailable' using errcode='42501';end if;
 if e.revision<>(p_card->>'expected_revision')::integer then raise exception 'Trade changed; draft again' using errcode='40001';end if;
 if a not in ('note','activate','move_stop','partial_close','full_close','cancel','missed') or a is null or jsonb_typeof(c) is distinct from 'object'
 or jsonb_typeof(c->'user_note_raw') is distinct from 'string' or length(c->>'user_note_raw')>30000 then raise exception 'Invalid update' using errcode='23514';end if;
 f:=e.product_fields;s:=e.case_state;pos:=s->'positions'->0;status:=f->>'status';
 if a in ('activate','cancel','missed') and status<>'Idea' then raise exception 'Idea required' using errcode='23514';end if;
 if a in ('move_stop','partial_close','full_close') and status<>'Active' then raise exception 'Active trade required' using errcode='23514';end if;
 if (c?'outcome' and c->>'outcome' not in ('Win','Loss','Breakeven','Unknown'))
 or (c?'reported_r' and c->>'reported_r'!~'^-?[0-9]+(\.[0-9]{1,12})?$') then raise exception 'Invalid outcome/R' using errcode='23514';end if;
 if exists(select 1 from jsonb_each(c) x where x.key in ('entry','exit','current_stop','close_fraction') and (x.value#>>'{}')::numeric<=0) then raise exception 'Positive levels required' using errcode='23514';end if;
 if a='activate' then
  if c->>'trade_taken' is distinct from 'true' then raise exception 'Actual execution confirmation required' using errcode='23514';end if;
  f:=f||jsonb_build_object('status','Active','trade_taken',true,'opened_at',c->'occurred_at','entry',coalesce(c->'entry',f->'entry'));
  pos:=jsonb_build_object('id',gen_random_uuid(),'status','executed','mode','actual_executed','execution_confirmed',true,'initial_stop',f->'stop','actual_entry_price',f->'entry');
 end if;
 if a='move_stop' then
  if not c?'current_stop' then raise exception 'New stop required' using errcode='23514';end if;
  f:=f||jsonb_build_object('current_stop',c->'current_stop');
 end if;
 if a in ('partial_close','full_close') then
  select coalesce(sum((x->>'fraction')::numeric),0) into exited from jsonb_array_elements(coalesce(f->'exits','[]'::jsonb)) x;
  fraction:=(c->>'close_fraction')::numeric;
  if fraction is null or fraction<=0 or (a='partial_close' and (not c?'exit' or fraction+exited>=1)) or (a='full_close' and fraction+exited<>1) then raise exception 'Invalid original-position exit fraction' using errcode='23514';end if;
  f:=f||jsonb_build_object('exits',coalesce(f->'exits','[]'::jsonb)||jsonb_build_array(jsonb_build_object('fraction',fraction::text,'price',c->'exit','occurred_at',c->'occurred_at')));
  if a='full_close' then f:=f||jsonb_build_object('status','Closed','exit',c->'exit','closed_at',c->'occurred_at');pos:=pos||jsonb_build_object('status','closed');end if;
 end if;
 if a='cancel' then f:=f||'{"status":"Cancelled"}';end if;
 if a='missed' then f:=f||'{"status":"Missed"}';end if;
 -- Preserve original thesis/notes/initial stop: updates live in immutable timeline.
 f:=f||(c-'trade_taken'-'user_note_raw'-'user_note_simple'-'ai_note_simple'-'entry'-'exit'-'current_stop'-'close_fraction'-'occurred_at');
 if pos is not null then s:=jsonb_set(s,'{positions}',jsonb_build_array(pos));end if;
 update tj_development.journal_entries set product_fields=f,case_state=s,revision=revision+1,updated_at=now(),entry_kind=case when f->>'trade_taken'='true' then 'trade' else entry_kind end where id=e.id returning * into e;
 insert into tj_development.journal_case_events(owner_id,entry_id,action,payload,resulting_revision,client_request_id)
 values(owner,e.id,a,jsonb_build_object('card',p_card,'confirmation','explicit_send'),e.revision,rid);
 return jsonb_build_object('entry_id',e.id,'trade_id',e.id,'revision',e.revision,'duplicate',false,'environment','development');
end $$;
