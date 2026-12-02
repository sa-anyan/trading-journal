-- Historical foundation-stage test. scripts/test_postgres.py runs this BEFORE
-- the intelligence migration makes native table writes gateway-only.
-- Run as the project database owner. All fixtures roll back, including Auth users.
begin;
insert into auth.users (id, email) values
 ('00000000-0000-4000-8000-000000000001', 'journal-test-a@example.invalid'),
 ('00000000-0000-4000-8000-000000000002', 'journal-test-b@example.invalid');

set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000001', true);
insert into public.journal_strategies(id, name) values
 ('00000000-0000-4000-8000-000000000010', 'Test strategy');
insert into public.journal_entries(id, title, client_request_id, strategy_id) values
 ('00000000-0000-4000-8000-000000000020', 'Draft chart', 'test-request',
  '00000000-0000-4000-8000-000000000010');

do $$ begin
  if (public.journal_dashboard()->>'drafts')::int <> 1 then
    raise exception 'Expected one draft';
  end if;
  if public.journal_dashboard()->'confirmed_trade_pnl_by_currency' <> '[]'::jsonb then
    raise exception 'Draft must not contribute P&L';
  end if;
  begin
    insert into public.journal_entries(title, client_request_id) values ('Retry', 'test-request');
    raise exception 'Duplicate request unexpectedly accepted';
  exception when unique_violation then null;
  end;
  begin
    insert into public.journal_entries(title, entry_kind, status, symbol, occurred_at)
      values ('Missing direction', 'trade', 'confirmed', 'TEST', now());
    raise exception 'Incomplete confirmed trade unexpectedly accepted';
  exception when check_violation then null;
  end;
end $$;

update public.journal_entries set notes = 'Updated' where
  id = '00000000-0000-4000-8000-000000000020' and revision = 1;
do $$ declare n int; begin
  update public.journal_entries set notes = 'Stale update' where
    id = '00000000-0000-4000-8000-000000000020' and revision = 1;
  get diagnostics n = row_count;
  if n <> 0 then raise exception 'Stale update unexpectedly accepted'; end if;
  if (select revision from public.journal_entries where client_request_id = 'test-request') <> 2
    then raise exception 'Revision did not advance'; end if;
end $$;

insert into public.journal_attachments(entry_id, object_path, filename, mime_type, byte_size)
 values ('00000000-0000-4000-8000-000000000020',
 '00000000-0000-4000-8000-000000000001/00000000-0000-4000-8000-000000000020/chart.png',
 'chart.png','image/png',100);
do $$ begin
  if (public.journal_dashboard()->>'screenshots')::int <> 1 then
    raise exception 'Expected screenshot metadata in summary'; end if;
  begin
    insert into public.journal_attachments(entry_id, object_path, filename, mime_type, byte_size)
    values ('00000000-0000-4000-8000-000000000020',
      '00000000-0000-4000-8000-000000000002/00000000-0000-4000-8000-000000000020/spoof.png',
      'spoof.png','image/png',100);
    raise exception 'Foreign image path unexpectedly accepted';
  exception when check_violation then null;
  end;
end $$;

insert into public.journal_entries(title, entry_kind, status, symbol, direction, occurred_at, net_pnl, pnl_currency)
 values ('USD result','trade','confirmed','TEST','long',now(),100,'USD'),
        ('GBP result','trade','confirmed','TEST','short',now(),50,'GBP');
do $$ begin
  if jsonb_array_length(public.journal_dashboard()->'confirmed_trade_pnl_by_currency') <> 2
    then raise exception 'Currencies must be separate'; end if;
end $$;

select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000002', true);
do $$ begin
  if exists(select 1 from public.journal_entries) then raise exception 'Cross-user read leaked'; end if;
  if exists(select 1 from public.journal_attachments) then raise exception 'Cross-user image metadata leaked'; end if;
  if (public.journal_dashboard()->>'entries')::int <> 0 then
    raise exception 'Dashboard leaked another user''s data'; end if;
  begin
    insert into public.journal_entries(title, owner_id) values
      ('Spoof owner', '00000000-0000-4000-8000-000000000001');
    raise exception 'Spoofed ownership unexpectedly accepted';
  exception when insufficient_privilege then null;
  end;
  begin
    insert into public.journal_entries(title, strategy_id) values
      ('Cross-user strategy', '00000000-0000-4000-8000-000000000010');
    raise exception 'Cross-user strategy unexpectedly accepted';
  exception when foreign_key_violation then null;
  end;
  begin
    insert into public.journal_analyses(entry_id, summary) values
      ('00000000-0000-4000-8000-000000000020', 'Cross-user analysis');
    raise exception 'Cross-user analysis unexpectedly accepted';
  exception when foreign_key_violation then null;
  end;
  if has_table_privilege(current_user, 'public.journal_entries', 'TRUNCATE') then
    raise exception 'Client must not have TRUNCATE privilege'; end if;
end $$;

set local role anon;
do $$ begin
  if has_table_privilege(current_user, 'public.journal_entries', 'SELECT') then
    raise exception 'Anonymous role must not have journal access'; end if;
end $$;
select 'passed' as journal_foundation_checks;
rollback;
