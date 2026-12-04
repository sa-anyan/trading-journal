"""Synthetic network fixtures exercise the real sign-in and Trades UI.

This never contacts Supabase, never creates a product auth bypass, and does not
establish live authentication or deployment acceptance. Needs Python Playwright
and /usr/bin/chromium in the QA environment.
"""
import base64
import json
import os
from pathlib import Path
import subprocess
import signal
import time
from urllib.request import urlopen
from playwright.sync_api import sync_playwright

ROOT=Path(__file__).resolve().parents[1]
PORT=3191
BASE=f"http://localhost:{PORT}"
env={**os.environ,"NEXT_PUBLIC_SUPABASE_URL":"https://auth.example.invalid","NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY":"synthetic-publishable-key","NEXT_PUBLIC_TJ_API_URL":"https://journal.example.invalid","NEXT_TELEMETRY_DISABLED":"1"}
encode=lambda value:base64.urlsafe_b64encode(json.dumps(value).encode()).decode().rstrip('=')
token=encode({"alg":"HS256"})+'.'+encode({"sub":"synthetic-browser-owner","exp":int(time.time())+3600})+'.synthetic-signature'
user={"id":"synthetic-browser-owner","email":"browser@example.invalid","aud":"authenticated","role":"authenticated","app_metadata":{},"user_metadata":{},"created_at":"2026-12-04T10:00:00Z"}
fixture={"id":"synthetic-record","case_id":"synthetic-case-not-real-data","status":"Active","instrument":"TEST ONLY","asset_class":"FX","direction":"Long","strategy_name":"Synthetic UI fixture","setup_type":"Breakout","analysis_timeframe":"1H","entry_timeframe":"3M","session":"London","entry":"100","stop":"95","targets":["110"],"opened_at":"2026-12-04T10:00:00Z","user_note_raw":"Synthetic browser fixture. This is not a saved user trade.\nKeep these exact words.","user_note_simple":["A clearly labelled synthetic browser fixture."],"ai_note_simple":["Test interpretation only."],"image_refs":[]}
log=open('/tmp/tj-web-browser-smoke.log','w')
process=subprocess.Popen(['npm','run','dev','--','--port',str(PORT)],cwd=ROOT,env=env,stdout=log,stderr=subprocess.STDOUT,start_new_session=True)
try:
 for _ in range(60):
  try:
   with urlopen(BASE,timeout=2) as response:
    if response.status==200:break
  except Exception:time.sleep(.5)
 else:raise RuntimeError('QA server did not start')
 with sync_playwright() as p:
  browser=p.chromium.launch(executable_path='/usr/bin/chromium',headless=True)
  page=browser.new_page(viewport={"width":1280,"height":1000})
  requests=[]
  def auth(route):
   if '/token?' in route.request.url:
    credentials=route.request.post_data_json
    assert credentials=={"email":"browser@example.invalid","password":"synthetic-test-password","gotrue_meta_security":{}}
    route.fulfill(json={"access_token":token,"refresh_token":"synthetic-refresh","expires_in":3600,"expires_at":int(time.time())+3600,"token_type":"bearer","user":user})
   elif '/logout' in route.request.url:route.fulfill(status=204)
   elif '/user' in route.request.url:route.fulfill(json=user)
   else:raise AssertionError('Unexpected auth request')
  def trades(route):
   assert route.request.headers.get('authorization')=='Bearer '+token
   assert token not in route.request.url
   requests.append(route.request.url)
   route.fulfill(json={"environment":"development","items":[fixture]})
  page.route('https://auth.example.invalid/auth/v1/**',auth)
  page.route('https://journal.example.invalid/api/trades',trades)
  page.goto(BASE,wait_until='networkidle')
  page.get_by_label('Email',exact=True).fill('browser@example.invalid')
  page.get_by_label('Password',exact=True).fill('synthetic-test-password')
  page.get_by_role('button',name='Sign in',exact=True).click()
  page.get_by_role('heading',name='TEST ONLY').wait_for()
  assert requests
  page.get_by_text('Read my exact words',exact=True).click()
  assert page.get_by_text(fixture['user_note_raw'],exact=True).is_visible()
  assert page.get_by_role('img',name='Schematic Long position using recorded entry, initial stop and targets').is_visible()
  page.get_by_role('button',name='Refresh trades',exact=True).click()
  page.get_by_role('button',name='Refresh trades',exact=True).wait_for(state='visible')
  page.get_by_role('button',name='Switch to light mode').click()
  assert page.locator('html').get_attribute('data-theme')=='light'
  page.screenshot(path='/tmp/tjournal-synthetic-trades-desktop.png',full_page=True)
  page.set_viewport_size({"width":390,"height":844})
  page.screenshot(path='/tmp/tjournal-synthetic-trades-mobile.png',full_page=True)
  assert page.evaluate('document.documentElement.scrollWidth <= window.innerWidth')
  page.get_by_role('button',name='Sign out',exact=True).click()
  page.get_by_role('heading',name='Open your journal').wait_for()
  assert page.get_by_role('heading',name='TEST ONLY').count()==0
  browser.close()
 print('PASS synthetic browser sign-in, JWT header, trade display, verbatim notes, drawing, refresh, theme, mobile width and sign-out. No live service was contacted.')
finally:
 os.killpg(process.pid,signal.SIGTERM)
 try:process.wait(timeout=10)
 except subprocess.TimeoutExpired:os.killpg(process.pid,signal.SIGKILL)
 log.close()
