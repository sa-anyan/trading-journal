"""Append-only chat journal. No broker integration."""
import hashlib
import uuid
from datetime import datetime, timezone
from sqlalchemy import Table, Column, String, Text, LargeBinary, DateTime, JSON, ForeignKey, select
from src.db import metadata
from src.database import ENGINE

events = Table("chat_journal_events", metadata,
    Column("id", String(36), primary_key=True),
    Column("case_id", String(36), nullable=False, index=True),
    Column("owner", String(255), nullable=False, index=True),
    Column("kind", String(40), nullable=False),
    Column("symbol", String(40), nullable=False),
    Column("observed_at", String(64)),
    Column("created_at", DateTime(timezone=True), nullable=False),
    Column("payload", JSON, nullable=False),
)
assets = Table("chat_journal_assets", metadata,
    Column("id", String(36), primary_key=True),
    Column("event_id", String(36), ForeignKey(events.c.id), nullable=False, index=True),
    Column("role", String(24), nullable=False),
    Column("mime", String(40), nullable=False),
    Column("sha256", String(64), nullable=False),
    Column("data", LargeBinary, nullable=False),
)
KINDS = {"observation", "watch", "proposal", "execution", "modification", "close", "review", "account_snapshot", "behaviour", "experiment"}

def init_chat_db():
    with ENGINE.begin() as conn:
        events.create(conn, checkfirst=True)
        assets.create(conn, checkfirst=True)
        if ENGINE.dialect.name == "postgresql":
            for table in ("chat_journal_events", "chat_journal_assets"):
                conn.exec_driver_sql(f"ALTER TABLE {table} ENABLE ROW LEVEL SECURITY")
                conn.exec_driver_sql(f"REVOKE ALL ON TABLE {table} FROM anon, authenticated")

def _uuid(value):
    return str(uuid.UUID(str(value)))

def append_event(owner, event_id, kind, symbol, payload, case_id=None, observed_at=None):
    owner = owner.strip().lower()
    event_id = _uuid(event_id)
    case_id = _uuid(case_id) if case_id else event_id
    if not owner or kind not in KINDS or not isinstance(payload, dict):
        raise ValueError("Invalid event")
    if kind in {"execution", "modification", "close"} and payload.get("user_confirmed") is not True:
        raise ValueError("Explicit user confirmation required")
    with ENGINE.begin() as conn:
        old = conn.execute(select(events).where(events.c.id == event_id)).mappings().first()
        if old:
            if old["owner"] != owner or old["kind"] != kind or old["payload"] != payload or old["symbol"] != symbol.upper() or old["case_id"] != case_id or old["observed_at"] != observed_at:
                raise ValueError("Idempotency conflict")
            return {"event_id": event_id, "case_id": case_id, "duplicate": True}
        if case_id != event_id:
            root = conn.execute(select(events).where(events.c.id == case_id, events.c.owner == owner)).mappings().first()
            if not root or root["case_id"] != case_id:
                raise ValueError("Unknown case")
            if root["symbol"] != symbol.upper():
                raise ValueError("Case symbol mismatch")
        elif kind in {"modification", "close", "review"}:
            raise ValueError("Existing case required")
        if kind in {"modification", "close"}:
            history = conn.execute(select(events.c.kind).where(events.c.case_id == case_id, events.c.owner == owner)).scalars().all()
            if "execution" not in history or "close" in history:
                raise ValueError("No open executed position in case")
        if kind == "execution":
            prior = conn.execute(select(events.c.kind).where(events.c.case_id == case_id, events.c.owner == owner)).scalars().all()
            if "execution" in prior:
                raise ValueError("Case already contains an execution")
        conn.execute(events.insert().values(id=event_id,case_id=case_id,owner=owner,kind=kind,symbol=symbol.upper(),observed_at=observed_at,created_at=datetime.now(timezone.utc),payload=payload))
    return {"event_id": event_id, "case_id": case_id, "duplicate": False}

def attach_asset(owner, event_id, role, mime, data):
    if role not in {"original", "generated"} or mime not in {"image/png","image/jpeg","image/webp"} or not data or len(data)>12*1024*1024:
        raise ValueError("Invalid image or size")
    valid = (mime=="image/png" and data.startswith(b"\x89PNG\r\n\x1a\n")) or (mime=="image/jpeg" and data.startswith(b"\xff\xd8\xff")) or (mime=="image/webp" and data[:4]==b"RIFF" and data[8:12]==b"WEBP")
    if not valid:
        raise ValueError("Image signature mismatch")
    event_id = _uuid(event_id)
    digest=hashlib.sha256(data).hexdigest()
    asset_id=str(uuid.uuid5(uuid.UUID(event_id), role+":"+digest))
    with ENGINE.begin() as conn:
        if not conn.execute(select(events.c.id).where(events.c.id==event_id,events.c.owner==owner.strip().lower())).first():
            raise ValueError("Unknown event")
        if not conn.execute(select(assets.c.id).where(assets.c.id==asset_id)).first():
            conn.execute(assets.insert().values(id=asset_id,event_id=event_id,role=role,mime=mime,sha256=digest,data=data))
    return {"asset_id":asset_id,"sha256":digest,"bytes":len(data),"role":role}

def list_events(owner, limit=200, case_id=None):
    q=select(events).where(events.c.owner==owner.strip().lower())
    if case_id:
        q=q.where(events.c.case_id==_uuid(case_id))
    with ENGINE.connect() as conn:
        return [dict(r) for r in conn.execute(q.order_by(events.c.created_at.desc()).limit(min(max(limit,1),500))).mappings()]

def list_assets(owner,event_id):
    q=select(assets).join(events,assets.c.event_id==events.c.id).where(events.c.owner==owner.strip().lower(),assets.c.event_id==_uuid(event_id))
    with ENGINE.connect() as conn:
        return [dict(r) for r in conn.execute(q).mappings()]
