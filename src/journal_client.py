"""User-JWT access to the canonical journal. Never uses database/admin credentials."""
import json
from urllib.error import HTTPError
from urllib.parse import urlencode, quote
from urllib.request import Request, urlopen
import streamlit as st
from src.auth import _secret, DEFAULT_SUPABASE_URL, DEFAULT_SUPABASE_PUBLISHABLE_KEY

SITE = "https://trading-journal-tools.saanyan002.chatgpt.site"

class JournalUnavailable(RuntimeError):
    pass

class JournalClient:
    def __init__(self, token=None, transport=urlopen):
        self.token = token or st.session_state.get("auth_access_token")
        self.base = _secret("SUPABASE_URL", DEFAULT_SUPABASE_URL).rstrip("/")
        self.key = _secret("SUPABASE_PUBLISHABLE_KEY", DEFAULT_SUPABASE_PUBLISHABLE_KEY)
        self.transport = transport
        if not self.token:
            raise JournalUnavailable("Sign in to load your journal.")

    def request(self, path, method="GET", body=None, raw=False):
        request = Request(self.base + path, method=method,
            data=json.dumps(body).encode() if body is not None else None,
            headers={"apikey": self.key,"Authorization":"Bearer "+self.token,"Content-Type":"application/json"})
        try:
            with self.transport(request, timeout=30) as response:
                content=response.read()
                return content if raw else json.loads(content)
        except HTTPError as exc:
            try:
                code=json.loads(exc.read()).get("error",{})
                code=code.get("code") if isinstance(code,dict) else code
            except (ValueError,AttributeError):code=None
            if code=="ACCOUNT_NOT_LINKED":
                raise JournalUnavailable("Link your journal account through the private connection page before using ChatGPT tools.") from None
            if exc.code in (401,403):
                raise JournalUnavailable("Your journal session needs refreshing. Sign out and sign in again.") from None
            if exc.code in (404,400):
                raise JournalUnavailable("The journal intelligence schema or gateway is not available on this deployment yet. Historical tools remain available.") from None
            if exc.code == 429:
                raise JournalUnavailable("Journal request limit reached. Wait a minute and refresh.") from None
            raise JournalUnavailable("The journal service could not complete the request. Your saved records have not been replaced.") from None
        except (OSError,ValueError):
            raise JournalUnavailable("The journal service is unavailable. Refresh when the connection is restored.") from None

    def rows(self, table, **filters):
        allowed={"journal_entries","journal_strategies","journal_analyses","journal_attachments","journal_attachment_attempts","journal_case_events","journal_accounts","journal_account_snapshots","journal_instruments","journal_preferences"}
        if table not in allowed:
            raise ValueError("Unsupported journal resource")
        return self.request("/rest/v1/"+table+"?"+urlencode({"select":"*","limit":"100",**filters}))

    def call(self, name, arguments=None):
        data=self.request("/functions/v1/journal-gateway/call","POST",{"name":name,"arguments":arguments or {},"origin":SITE})
        if data.get("error"):
            raise JournalUnavailable("The journal tool could not complete the request.")
        return data["result"]

    def image_url(self, attachment):
        path=quote(attachment["object_path"],safe="/")
        data=self.request("/storage/v1/object/sign/journal-charts/"+path,"POST",{"expiresIn":60})
        return self.base+"/storage/v1"+data["signedURL"]

    def image_bytes(self, attachment):
        return self.request("/storage/v1/object/authenticated/journal-charts/"+quote(attachment["object_path"],safe="/"),raw=True)
