begin;
do $$ begin
 if (select notes from public.journal_entries where id='00000000-0000-4000-8000-000000000098')<>'Exact pre-rebuild reasoning' then raise exception 'Historical reasoning changed'; end if;
 if not exists(select 1 from public.journal_case_events where entry_id='00000000-0000-4000-8000-000000000098' and action='legacy_snapshot') then raise exception 'Baseline history missing'; end if;
end $$;
insert into auth.users(id,email) values
 ('00000000-0000-4000-8000-000000000001','staging-a@example.invalid'),
 ('00000000-0000-4000-8000-000000000002','staging-b@example.invalid');
insert into public.journal_entries(id,owner_id,title) values
 ('00000000-0000-4000-8000-000000000020','00000000-0000-4000-8000-000000000001','Lifecycle fixture');
set local role service_role;
select public.journal_commit_case_event('00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000020',1,'event-one',
 '{"action":"plan","data":{"direction":"long"}}','{"lifecycle":"planned","positions":[]}');
do $$ declare r jsonb; begin
 r=public.journal_commit_case_event('00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000020',1,'event-one',
 '{"action":"plan","data":{"direction":"long"}}','{"lifecycle":"planned","positions":[]}');
 if r->>'duplicate'<>'true' or r->>'revision'<>'2' then raise exception 'Retry duplicated event';end if;
 begin
  perform public.journal_commit_case_event('00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000020',1,'stale','{"action":"watch"}','{"lifecycle":"watching","positions":[]}');
  raise exception 'Stale revision accepted';
 exception when serialization_failure then null;end;
 begin
  perform public.journal_commit_case_event('00000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000020',2,'spoof','{"action":"watch"}','{"lifecycle":"watching","positions":[]}');
  raise exception 'Cross-user mutation accepted';
 exception when no_data_found then null;end;
 begin
  perform public.journal_commit_case_event('00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000020',2,'no-execution','{"action":"confirm_execution","data":{}}','{"lifecycle":"executed","positions":[]}');
  raise exception 'Unconfirmed execution accepted';
 exception when check_violation then null;end;
 begin
  update public.journal_entries set case_state='{"lifecycle":"executed","positions":[]}' where id='00000000-0000-4000-8000-000000000020';
  raise exception 'Direct lifecycle bypass accepted';
 exception when check_violation then null;end;
 begin
  update public.journal_case_events set action='rewritten' where client_request_id='event-one';
  raise exception 'Immutable event was rewritten';
 exception when check_violation then null;end;
end $$;
select public.journal_strategy_command('00000000-0000-4000-8000-000000000001','strategy-one','create_draft',null,null,
 '{"name":"Staging strategy","version":"v1","original_explanation":"Exact strategy explanation","rules":{"target_r":"2"}}');
do $$ declare s public.journal_strategies; begin
 select * into s from public.journal_strategies where name='Staging strategy';
 perform public.journal_strategy_command(s.owner_id,'strategy-lock','lock',s.id,s.revision,'{}');
 begin
  update public.journal_strategies set rules='{"target_r":"5"}' where id=s.id;
  raise exception 'Locked strategy rewritten';
 exception when check_violation then null;end;
end $$;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',true);
do $$ begin
 if exists(select 1 from public.journal_case_events) then raise exception 'History leaked across users';end if;
 if has_function_privilege(current_user,'public.journal_commit_case_event(uuid,uuid,integer,text,jsonb,jsonb)','EXECUTE') then raise exception 'Native client can impersonate owner';end if;
 if has_table_privilege(current_user,'public.journal_case_events','INSERT') then raise exception 'Native client can forge audit events';end if;
 if has_table_privilege(current_user,'public.journal_entries','INSERT') then raise exception 'Public Auth signups can bypass the membership gateway';end if;
 if has_table_privilege(current_user,'public.journal_attachments','INSERT') then raise exception 'Native client can fabricate storage receipts';end if;
end $$;
set local role anon;
do $$ begin
 if has_table_privilege(current_user,'public.journal_accounts','SELECT') then raise exception 'Anonymous account access';end if;
end $$;
select 'all PostgreSQL checks passed' as result;
rollback;
