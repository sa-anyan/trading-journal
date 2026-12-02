# Deployment and operations

## Current topology

- Supabase London project: qsislwwqnayfczbdrucb.
- Private Site: https://trading-journal-tools.saanyan002.chatgpt.site.
- Canonical Edge function: journal-gateway, with custom authentication.
- Streamlit dashboard: this repository's app.py. Production branch/host settings
  are separate from the deployed private tools Site; see release status.

The December rebuild is additive. Do not replay the old clean-start reset, run
`supabase db reset` against production, remove historical tables or overwrite
original assets. The user's newer preservation instruction supersedes the earlier
December 1 reset request.

## Streamlit configuration

Use Python 3.12 and the hashed requirements.lock. Configure deployment secrets,
never a tracked file:

```toml
SUPABASE_URL = "https://qsislwwqnayfczbdrucb.supabase.co"
SUPABASE_PUBLISHABLE_KEY = "your publishable key"
AUTHORIZED_EMAILS = "your verified sign-in email"
LEGACY_OWNER_EMAIL = "the owner of the historical archive"
# Optional server-only connection for historical import/archive features:
# DATABASE_URL = "your PostgreSQL/pooler URL"
```

OWNER_EMAIL can provide a sole-owner allowlist instead of AUTHORIZED_EMAILS.
Without an allowlist, access fails closed. The current user must also link their
existing account through the private tools page before making gateway calls.
Sessions have their own Supabase clients and are revalidated/refreshed on reruns.
Sign-out clears that session. The canonical dashboard uses user JWT/RLS reads,
not DATABASE_URL or a service-role key. Ownerless legacy access requires an explicit
owner or a single unambiguous allowlisted owner.

Deploy the reviewed branch with app.py as the entrypoint, or merge the reviewed PR
into the branch selected by Streamlit Cloud. Reboot/redeploy the host. Verify login,
Command Centre, a saved case, private image and logout. Keep database/runtime
secrets in their respective hosting secret stores.

## Migration and Edge release

Historical migration versions are reconciled with production history. The new
migration is 20261202122947_intelligence_domain.sql. It adds columns/tables,
indexes, RLS, append-only guards and transactional RPCs. It also makes canonical
native Data API writes gateway-only, preventing public Auth signups from bypassing
membership. This is intentional and differs from the old foundation policy.

Before future releases:

1. Inspect schema/migration history and project issues. Record non-content counts
   and hashes of historical columns; do not commit private trading data.
2. Apply the exact migration chain to a disposable PostgreSQL baseline; run SQL,
   finance, security, concurrency and legacy tests before applying production DDL.
3. Verify database backup coverage and separate original-object backup policy.
4. Apply only the unapplied migration through the management tool or linked CLI.
   Preserve server-assigned migration versions in source. Do not reapply the chain.
5. Deploy all files under supabase/functions/journal-gateway with index.ts as
   entrypoint. verify_jwt remains false because the body authenticates bridge
   credentials or verified linked native JWTs itself. Do not expose the service key.
6. Check old content hashes, migration history, issues, connection and summary.
   Refresh PostgREST's schema cache if necessary.

The old 11 tool names remain compatible. Old reported legacy results are retained
but no longer automatically count as verified lifecycle executions. Avoid rolling
back only the Edge function to old accounting logic on the new schema. Prefer a
forward fix; there is deliberately no destructive down migration. To roll back
UI presentation, select its previous deployment while retaining the additive
schema/history. Use tested backup restore into a separate project for incidents.

## Private Site release

Canonical source is mirrored with scripts/sync_journal_gateway.py. Copy authored
integration files to the existing Site repository, preserve .openai/hosting.json
and its project ID, run npm ci/test/build, commit and push the exact source state.
The Sites source helper is preferred when installed. A repo-scoped short-lived
credential must be passed by hidden stdin, never command arguments, logs or files.

The archive contains .openai/hosting.json and dist/server/index.js. Preserve the
server-only JOURNAL_GATEWAY_KEY runtime secret and owner-private audience. Use
save_version_and_deploy_private for this known owner-only Site, then poll only
nonterminal deployments. Do not create another Site or duplicate journal. A
successful Site publication does not deploy the Python Streamlit app.

## Disposable integration testing

CI defines pinned PostgreSQL 17 and PostgREST images in .github/workflows/tests.yml.
For local testing create a disposable DB named tjournal_test at loopback:55432 and
PostgREST at loopback:55433. Bootstrap supplies synthetic Supabase auth/storage
schemas; no production credentials or records are used. The PostgREST JWT secret
is the explicitly synthetic value in CI and the test file.

```bash
TJOURNAL_TEST_DATABASE_URL=postgresql://postgres@127.0.0.1:55432/tjournal_test python scripts/test_postgres.py
```

Then insert the two synthetic acceptance Auth UUIDs shown in CI, notify PostgREST
to reload schema, and run:

```bash
TJOURNAL_TEST_REST_URL=http://127.0.0.1:55433 npm test --prefix integrations/chatgpt
```

The script refuses nonloopback databases and names other than tjournal_test.
Foundation-stage tests run before the new gateway-only permissions; newer tests
then verify the final policy. The original-byte Storage fixture is controlled
in memory in the relational acceptance test, so production Storage needs its own
smoke test. Streamlit AppTest uses explicit test fixtures, not a product auth bypass.

## Backup and restore

A custom-format pg_dump of the synthetic staging database was restored into a
separate disposable database and its historical reasoning/event rows verified.
This demonstrates the procedure, not current production backup coverage.

For production, verify managed backups/PITR availability in Supabase and maintain
a separately authorised, encrypted offsite database backup. Back up original Storage
objects with their metadata/checksums separately: a database backup does not contain
image bytes. Do not store real database dumps or screenshots in Git. Ignored
backups/*.dump is not an adequate security or offsite retention policy by itself.

Test restore into an isolated empty target using pg_restore with the appropriate
roles/extensions/auth schema. Confirm counts, owner links, event ordering,
checksums, locked versions and private image access before changing live routing.
Never test restore by overwriting the live journal. Backup scheduling and production
backup entitlement were not configured or verified in this release.

## Troubleshooting

| Symptom | Check |
| --- | --- |
| ACCOUNT_NOT_LINKED | Open the private page and link the existing verified journal login; native JWT alone does not grant membership |
| Old tool list | Enable plugin in a fresh ChatGPT conversation after publication |
| CONFLICT | Read current case/strategy revision; compare payloads and reuse request IDs only for identical retries |
| UPLOAD_FAILED | Case remains saved; retry original bytes against the same entry and inspect attachment attempt ledger |
| INTEGRITY_CONFLICT | Preserve evidence; inspect storage checksum mismatch rather than overwriting an original |
| No verified performance | Read assessment; actual confirmation, closed result, costs/currency and conflict checks may be missing |
| RATE_LIMITED | Wait for the next minute window; avoid parallel retry storms |
| Empty legacy archive | Confirm historical DATABASE_URL and explicit legacy owner; new canonical cases are on separate screens |
| Unknown market history | No provider is connected; provide authorised OHLC with source or use labelled hypothetical/schematic analysis |

The project currently reports leaked-password protection disabled. Review the
Supabase Auth setting and entitlement:
https://supabase.com/docs/guides/auth/password-security#password-strength-and-leaked-password-protection
