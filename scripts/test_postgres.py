"""Apply and test migrations on a disposable loopback PostgreSQL database only."""
import os, sys
from pathlib import Path
import psycopg
from sqlalchemy import create_engine
from sqlalchemy.engine import make_url

root = Path(__file__).resolve().parents[1]
sys.path.insert(0,str(root))
url = os.environ["TJOURNAL_TEST_DATABASE_URL"]
parsed = make_url(url)
if parsed.host not in {"127.0.0.1", "localhost"} or parsed.database != "tjournal_test":
    raise SystemExit("Refusing to run staging checks outside loopback/tjournal_test")
with psycopg.connect(url, autocommit=True) as conn:
    conn.execute((root / "tests/postgres_bootstrap.sql").read_text(), prepare=False)
# Historical DDL is now version-controlled from the actual production migration
# history, so staging starts from that exact baseline rather than a new ORM model.
with psycopg.connect(url, autocommit=True) as conn:
    migrations = sorted((root / "supabase/migrations").glob("*.sql"))
    for migration in migrations:
        if "intelligence_domain" in migration.name:
            conn.execute("insert into auth.users(id,email) values ('00000000-0000-4000-8000-000000000099','baseline@example.invalid')")
            conn.execute("insert into public.journal_entries(id,owner_id,title,notes) values ('00000000-0000-4000-8000-000000000098','00000000-0000-4000-8000-000000000099','Preservation fixture','Exact pre-rebuild reasoning')")
        with conn.transaction():
            conn.execute(migration.read_text(), prepare=False)
        print("PASS migration", migration.name)
        if "chatgpt_gateway" in migration.name:
            conn.execute((root / "supabase/tests/journal_foundation.sql").read_text(), prepare=False)
            print("PASS historical foundation-stage checks")
    conn.execute((root / "tests/postgres_domain.sql").read_text(), prepare=False)
    print("PASS PostgreSQL transaction, security, lifecycle and preservation checks")
