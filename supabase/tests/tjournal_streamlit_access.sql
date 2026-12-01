-- The Streamlit wrapper acts only for the signed-in user.
begin;
insert into auth.users (id, email, email_confirmed_at) values
 ('00000000-0000-4000-8000-0000000000d4', 'tj-st-a@example.invalid', now()),
 ('00000000-0000-4000-8000-0000000000e5', 'tj-st-b@example.invalid', now());

set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-0000000000d4', true);
do $$
declare r jsonb; ok boolean := false;
begin
  r := public.journal_tool_user('create_journal_case', '{"title":"From Streamlit","symbol":"EURUSD"}', 'st-1');
  if (r ->> 'ok')::boolean is not true then raise exception 'FAILED: create %', r; end if;
  if (select count(*) from public.journal_entries) <> 1 then raise exception 'FAILED: RLS read of own case'; end if;
  if (select actor from public.journal_audit_log where request_key = 'st-1') is distinct from null then
    null; -- audit log is not readable by authenticated; checked below as postgres
  end if;
  begin
    perform public.journal_tool_user('get_journal_profile', '{"owner_id":"00000000-0000-4000-8000-0000000000e5"}');
  exception when others then ok := sqlerrm like '%cannot select an owner%';
  end;
  if not ok then raise exception 'FAILED: owner_id argument accepted'; end if;
  ok := false;
  begin
    perform public.journal_tool('00000000-0000-4000-8000-0000000000e5'::uuid, 'get_journal_profile', '{}'::jsonb, null::text, 'streamlit');
  exception when insufficient_privilege then ok := true;
  end;
  if not ok then raise exception 'FAILED: authenticated can call the service dispatcher'; end if;
end $$;

-- Another user sees nothing.
select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-0000000000e5', true);
do $$
begin
  if (select count(*) from public.journal_entries) <> 0 then raise exception 'FAILED: cross-user read'; end if;
  begin
    perform public.journal_tool_user('search_journal_cases', '{}');
  exception when others then raise exception 'FAILED: second user search %', sqlerrm;
  end;
end $$;

-- Signed out: no access.
reset role;
set local role anon;
do $$
declare ok boolean := false;
begin
  begin perform public.journal_tool_user('get_journal_profile', '{}');
  exception when insufficient_privilege then ok := true;
  end;
  if not ok then raise exception 'FAILED: anon can call the wrapper'; end if;
end $$;
reset role;
do $$ begin
  if (select actor from public.journal_audit_log where request_key = 'st-1') <> 'streamlit' then raise exception 'FAILED: audit actor'; end if;
end $$;

select 'passed' as tjournal_streamlit_access;
rollback;
