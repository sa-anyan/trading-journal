"""Data access for the T-Journal views.

Streamlit never holds the service role. It talks to Supabase as the signed-in
user: reads go through row-level security (owners see only their own rows) and
writes go through ``public.journal_tool_user``, which takes the owner from the
verified session, applies the same rules as ChatGPT and records the audit actor
``streamlit``.

``PgBackend`` does the same against a plain PostgreSQL connection (local tests
and self-hosted setups): it switches to the ``authenticated`` role and sets the
JWT subject for each transaction, so row-level security still decides access.
"""

from __future__ import annotations

import json
import uuid
from dataclasses import dataclass, field
from typing import Any, Iterable

# Tables the views may read. Everything else is refused before a query is built.
READABLE = {
    "journal_entries", "journal_trades", "journal_trade_events", "journal_trade_plans",
    "journal_observations", "journal_reconstructions", "journal_attachments", "journal_analyses",
    "journal_strategies", "journal_strategy_families", "journal_accounts", "journal_account_snapshots",
    "journal_prop_rule_sets", "journal_behaviour_events", "journal_forward_evaluations",
    "journal_experiments", "journal_lessons", "journal_evidence_requests", "journal_rule_assessments",
    "journal_instruments", "journal_market_candles", "journal_user_profiles",
}


class JournalError(Exception):
    """A rule violation or failure reported by the journal, with its typed code."""

    def __init__(self, code: str, message: str, details: Any = None):
        super().__init__(message)
        self.code = code
        self.message = message
        self.details = details

    def __str__(self) -> str:  # pragma: no cover - display only
        return f"{self.code}: {self.message}"


def new_request_id() -> str:
    return str(uuid.uuid4())


def _parse_details(raw: Any) -> Any:
    if isinstance(raw, str):
        try:
            return json.loads(raw)
        except ValueError:
            return raw
    return raw


@dataclass
class Query:
    table: str
    eq: dict = field(default_factory=dict)
    in_: dict = field(default_factory=dict)
    order: str | None = "created_at"
    desc: bool = True
    limit: int | None = 500
    columns: str = "*"

    def check(self) -> None:
        if self.table not in READABLE:
            raise JournalError("INVALID_ARGUMENTS", f"{self.table} is not readable from the app.")


class SupabaseBackend:
    """Supabase as the signed-in user (publishable key + user session)."""

    def __init__(self, client, access_token: str, refresh_token: str | None = None):
        self.client = client
        try:
            if refresh_token:
                client.auth.set_session(access_token, refresh_token)
        except Exception:
            pass
        # Make sure every PostgREST and Storage call carries the user JWT.
        client.postgrest.auth(access_token)
        try:
            client.storage._client.headers["Authorization"] = f"Bearer {access_token}"  # noqa: SLF001
        except Exception:
            pass

    def rows(self, q: Query) -> list[dict]:
        q.check()
        req = self.client.table(q.table).select(q.columns)
        for k, v in q.eq.items():
            req = req.eq(k, v)
        for k, v in q.in_.items():
            req = req.in_(k, list(v))
        if q.order:
            req = req.order(q.order, desc=q.desc)
        if q.limit:
            req = req.limit(q.limit)
        try:
            return list(req.execute().data or [])
        except Exception as exc:  # postgrest.APIError
            raise self._error(exc) from None

    def tool(self, name: str, args: dict | None = None, request_id: str | None = None) -> dict:
        try:
            res = self.client.rpc("journal_tool_user", {
                "p_tool": name, "p_args": args or {}, "p_request_key": request_id}).execute()
            return res.data
        except Exception as exc:
            raise self._error(exc) from None

    def signed_url(self, object_path: str, seconds: int = 300) -> str | None:
        try:
            res = self.client.storage.from_("journal-charts").create_signed_url(object_path, seconds)
            return res.get("signedURL") or res.get("signedUrl") or res.get("signed_url")
        except Exception:
            return None

    @staticmethod
    def _error(exc: Exception) -> JournalError:
        hint = getattr(exc, "hint", None)
        message = getattr(exc, "message", None) or str(exc)
        if "jwt" in message.lower() and "expired" in message.lower():
            return JournalError("SESSION_EXPIRED", "Your session expired. Refreshing it.")
        if hint and str(hint).isupper():
            return JournalError(str(hint), message, _parse_details(getattr(exc, "details", None)))
        # Never surface raw backend text (it can name internal relations).
        return JournalError("BACKEND_ERROR", "The journal could not complete the request.")


class PgBackend:
    """PostgreSQL directly, acting as one user through row-level security."""

    def __init__(self, dsn: str, user_id: str):
        import psycopg  # local import: only needed for tests / self-hosting

        self._psycopg = psycopg
        self.dsn = dsn
        self.user_id = str(uuid.UUID(str(user_id)))

    def _run(self, sql, params: Iterable[Any] = ()):
        from psycopg.rows import dict_row

        with self._psycopg.connect(self.dsn, row_factory=dict_row) as conn:
            with conn.cursor() as cur:
                cur.execute("set local role authenticated")
                cur.execute("select set_config('request.jwt.claim.sub', %s, true)", (self.user_id,))
                cur.execute(sql, tuple(params))
                out = cur.fetchall() if cur.description else []
            conn.commit()
            return out

    def rows(self, q: Query) -> list[dict]:
        from psycopg import sql

        q.check()
        cols = sql.SQL("*") if q.columns == "*" else sql.SQL(", ").join(
            sql.Identifier(c.strip()) for c in q.columns.split(","))
        where, params = [], []
        for k, v in q.eq.items():
            where.append(sql.SQL("{} = %s").format(sql.Identifier(k)))
            params.append(v)
        for k, v in q.in_.items():
            where.append(sql.SQL("{} = any(%s)").format(sql.Identifier(k)))
            params.append(list(v))
        stmt = sql.SQL("select {} from public.{}").format(cols, sql.Identifier(q.table))
        if where:
            stmt += sql.SQL(" where ") + sql.SQL(" and ").join(where)
        if q.order:
            stmt += sql.SQL(" order by {} {} nulls last").format(sql.Identifier(q.order), sql.SQL("desc" if q.desc else "asc"))
        if q.limit:
            stmt += sql.SQL(" limit {}").format(sql.Literal(int(q.limit)))
        return [_jsonable(r) for r in self._run(stmt, params)]

    def tool(self, name: str, args: dict | None = None, request_id: str | None = None) -> dict:
        from psycopg.types.json import Jsonb

        try:
            rows = self._run("select public.journal_tool_user(%s, %s, %s) as r", (name, Jsonb(args or {}), request_id))
        except self._psycopg.Error as exc:
            diag = getattr(exc, "diag", None)
            hint = getattr(diag, "message_hint", None)
            if hint and hint.isupper():
                raise JournalError(hint, diag.message_primary, _parse_details(diag.message_detail)) from None
            raise JournalError("BACKEND_ERROR", "The journal could not complete the request.") from None
        return rows[0]["r"]

    def signed_url(self, object_path: str, seconds: int = 300) -> str | None:
        return None


def _jsonable(row: dict) -> dict:
    """Match what PostgREST returns: numbers stay numbers, times become ISO strings."""
    import datetime as dt
    from decimal import Decimal

    out = {}
    for k, v in row.items():
        if isinstance(v, Decimal):
            out[k] = float(v)
        elif isinstance(v, (dt.datetime, dt.date)):
            out[k] = v.isoformat()
        elif isinstance(v, uuid.UUID):
            out[k] = str(v)
        elif isinstance(v, list):
            out[k] = [str(x) if isinstance(x, uuid.UUID) else x for x in v]
        else:
            out[k] = v
    return out
