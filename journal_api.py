"""Private single-owner HTTP ingestion service. Deploy behind HTTPS."""
import os, secrets, base64, binascii
from fastapi import FastAPI, HTTPException, Depends, Header
from pydantic import BaseModel, Field
from src.chat_journal import init_chat_db, append_event, attach_asset, list_events

TOKEN=os.environ["JOURNAL_API_TOKEN"]
OWNER=os.environ["JOURNAL_OWNER_EMAIL"].strip().lower()
if len(TOKEN)<32 or not OWNER or not os.environ.get("DATABASE_URL"):
    raise RuntimeError("Configure strong token, owner and shared database")
init_chat_db()
app=FastAPI(title="Private Trading Journal",docs_url=None,redoc_url=None)
def auth(authorization: str = Header(default="")):
    if not secrets.compare_digest(authorization.encode(), ("Bearer "+TOKEN).encode()):
        raise HTTPException(401,"Unauthorised")
class Event(BaseModel):
    event_id:str
    kind:str
    symbol:str=Field(max_length=40)
    case_id:str|None=None
    observed_at:str|None=None
    payload:dict
class Asset(BaseModel):
    role:str
    mime:str
    data_base64:str=Field(max_length=16777216)

@app.post("/events",dependencies=[Depends(auth)],operation_id="append_journal_event")
def add_event(body:Event):
    try:
        return append_event(OWNER,**body.model_dump())
    except ValueError as exc:
        raise HTTPException(400,str(exc))
@app.get("/events",dependencies=[Depends(auth)],operation_id="list_journal_events")
def get_events(limit:int=50,case_id:str|None=None):
    try:
        return list_events(OWNER,limit,case_id)
    except ValueError as exc:
        raise HTTPException(400,str(exc))
@app.post("/events/{event_id}/assets",dependencies=[Depends(auth)],operation_id="attach_journal_image")
def add_asset(event_id:str,body:Asset):
    try:
        return attach_asset(OWNER,event_id,body.role,body.mime,base64.b64decode(body.data_base64,validate=True))
    except (ValueError,binascii.Error) as exc:
        raise HTTPException(400,str(exc))


from src.journal_intelligence import assess_trade, performance, schematic

@app.post("/intelligence/completeness",dependencies=[Depends(auth)],operation_id="assess_trade_completeness")
def completeness(facts:dict):
    return assess_trade(facts)

@app.post("/intelligence/schematic",dependencies=[Depends(auth)],operation_id="validate_chart_schematic")
def validate_schematic(spec:dict):
    try:
        return schematic(spec)
    except (ValueError,KeyError,TypeError) as exc:
        raise HTTPException(400,str(exc))
