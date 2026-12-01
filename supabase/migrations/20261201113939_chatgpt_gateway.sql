-- Server-only bridge credentials and explicit ChatGPT-to-Supabase account links.
-- No credentials or account links are exposed through user/anonymous Data API roles.
create table public.journal_gateway_config (
  id integer primary key check (id = 1),
  key_sha256 text not null check (key_sha256 ~ '^[a-f0-9]{64}$')
);
create table public.journal_chatgpt_links (
  chatgpt_subject text primary key,
  owner_id uuid not null references auth.users(id),
  created_at timestamptz not null default now()
);
create index journal_chatgpt_links_owner_idx on public.journal_chatgpt_links(owner_id);
alter table public.journal_gateway_config enable row level security;
alter table public.journal_chatgpt_links enable row level security;
revoke all on public.journal_gateway_config, public.journal_chatgpt_links from public, anon, authenticated;
grant select on public.journal_gateway_config to service_role;
grant select, insert, update, delete on public.journal_chatgpt_links to service_role;

-- Only the authenticated server bridge may request a summary for a resolved owner.
create function public.journal_gateway_summary(p_owner_id uuid)
returns jsonb language sql stable security invoker set search_path = '' as $$
select jsonb_build_object(
  'entries', (select count(*) from public.journal_entries where owner_id = p_owner_id),
  'drafts', (select count(*) from public.journal_entries where owner_id = p_owner_id and status = 'draft'),
  'strategies', (select count(*) from public.journal_strategies where owner_id = p_owner_id and not archived),
  'screenshots', (select count(*) from public.journal_attachments where owner_id = p_owner_id),
  'analyses', (select count(*) from public.journal_analyses where owner_id = p_owner_id),
  'confirmed_trade_pnl_by_currency', coalesce((select jsonb_agg(t) from (
    select pnl_currency as currency, count(*) as trades, sum(net_pnl) as net_pnl,
      count(*) filter (where net_pnl > 0)::numeric / count(*) * 100 as win_rate
    from public.journal_entries where owner_id = p_owner_id
      and entry_kind = 'trade' and status = 'confirmed' and net_pnl is not null
    group by pnl_currency order by pnl_currency
  ) t), '[]'::jsonb)
);
$$;
revoke execute on function public.journal_gateway_summary(uuid) from public, anon, authenticated;
grant execute on function public.journal_gateway_summary(uuid) to service_role;
