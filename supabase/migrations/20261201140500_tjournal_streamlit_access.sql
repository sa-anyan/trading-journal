-- T-Journal: let the signed-in Streamlit user call the same domain tools.
--
-- Streamlit holds only the user's Supabase session (publishable key + user
-- JWT), never the service role. Reads go through row-level security. Writes
-- go through this wrapper, which takes the owner from the verified JWT
-- (auth.uid()) and can never be pointed at another owner. Every rule,
-- idempotency check and audit entry is the same as for ChatGPT; the audit
-- actor is 'streamlit'.

create function public.journal_tool_user(p_tool text, p_args jsonb default '{}'::jsonb, p_request_key text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare uid uuid := auth.uid();
begin
  if uid is null then
    perform journal_private.err('UNAUTHORISED', 'Sign in to use the journal.');
  end if;
  return public.journal_tool(uid, p_tool, p_args, p_request_key, 'streamlit');
end $$;

revoke execute on function public.journal_tool_user(text, jsonb, text) from public, anon, service_role;
grant execute on function public.journal_tool_user(text, jsonb, text) to authenticated;
