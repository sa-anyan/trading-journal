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
import re
import time
from urllib.request import urlopen
from urllib.parse import urlparse,parse_qs
from playwright.sync_api import sync_playwright

ROOT=Path(__file__).resolve().parents[1]
PORT=3191
BASE=f"http://localhost:{PORT}"
env={**os.environ,"NEXT_PUBLIC_SUPABASE_URL":"https://auth.example.invalid","NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY":"synthetic-publishable-key","NEXT_PUBLIC_TJ_API_URL":"https://journal.example.invalid","NEXT_TELEMETRY_DISABLED":"1"}
encode=lambda value:base64.urlsafe_b64encode(json.dumps(value).encode()).decode().rstrip('=')
token=encode({"alg":"HS256"})+'.'+encode({"sub":"synthetic-browser-owner","exp":int(time.time())+3600})+'.synthetic-signature'
user={"id":"synthetic-browser-owner","email":"browser@example.invalid","aud":"authenticated","role":"authenticated","app_metadata":{},"user_metadata":{},"created_at":"2026-12-04T10:00:00Z"}
fixture={"id":"synthetic-record","case_id":"synthetic-case-not-real-data","status":"Active","instrument":"TEST ONLY","asset_class":"FX","direction":"Long","strategy_name":"Synthetic UI fixture","setup_type":"Breakout","analysis_timeframe":"1H","entry_timeframe":"3M","session":"London","entry":"100","stop":"95","targets":["110"],"opened_at":"2026-12-04T10:00:00Z","user_note_raw":"Synthetic browser fixture. This is not a saved user trade.\nKeep these exact words.","user_note_simple":["A clearly labelled synthetic browser fixture."],"ai_note_simple":["Test interpretation only."],"image_refs":[]}
sql=subprocess.check_output(['python',str(ROOT.parents[1]/'scripts/tj_dev_fixtures.py'),'seed','00000000-0000-4000-8000-000000000099'],text=True)
cards=[json.loads(x.replace("''","'")) for x in re.findall(r"select public.tj_slice_send\('[^']+','(.*?)'::jsonb,true\);",sql)]
records=[{**card,'id':card['request_id'],'case_id':card['request_id'],'strategy_name':card['strategy']['name'],'revision':2,'updated_at':card['closed_at'] or card['opened_at'],'stale':card['status']=='Active','timeline':[{'id':'event-'+str(i),'action':'capture_confirmed','created_at':card['opened_at'] or '2026-12-01T10:00:00Z','revision':1,'payload':{}},{'id':'review-'+str(i),'action':'note','created_at':'2026-12-04T10:00:00Z','revision':2,'payload':{'card':{'changes':{'user_note_raw':'[SYNTHETIC] Exact management notes','what_went_right':'Patient execution','lesson':'Wait for confirmation'}}}}]} for i,card in enumerate(cards)]
records[0].update(fixture);records[0].update(status='Closed',exit='110',synthetic=True)
records=json.loads(subprocess.check_output(['node','--input-type=module','-e',"import {enrichTrade} from './integrations/tj-slice/analytics.mjs';let s='';for await(const c of process.stdin)s+=c;console.log(JSON.stringify(JSON.parse(s).map(enrichTrade)));"],input=json.dumps(records),cwd=ROOT.parents[1],text=True))
assert len(records)==30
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
   filters={k:v[0] for k,v in parse_qs(urlparse(route.request.url).query).items()}
   filtered=json.loads(subprocess.check_output(['node','--input-type=module','-e',"import {filterTrades,facets} from './integrations/tj-slice/filters.mjs';let s='';for await(const c of process.stdin)s+=c;const x=JSON.parse(s);console.log(JSON.stringify({environment:'development',items:filterTrades(x.items,x.filters),facets:facets(x.items)}));"],input=json.dumps({'items':records,'filters':filters}),cwd=ROOT.parents[1],text=True))
   route.fulfill(json=filtered)
  def stats(route):
   assert route.request.headers.get('authorization')=='Bearer '+token
   filters={k:v[0] for k,v in parse_qs(urlparse(route.request.url).query).items()}
   data=json.loads(subprocess.check_output(['node','--input-type=module','-e',"import {getStats} from './integrations/tj-slice/analytics.mjs';let s='';for await(const c of process.stdin)s+=c;const x=JSON.parse(s);console.log(JSON.stringify(getStats(x.items,x.filters)));"],input=json.dumps({'items':records,'filters':filters}),cwd=ROOT.parents[1],text=True))
   route.fulfill(json=data)
  page.route('https://journal.example.invalid/api/stats*',stats)
  page.route('https://auth.example.invalid/auth/v1/**',auth)
  page.route('https://journal.example.invalid/api/trades*',trades)
  page.goto(BASE,wait_until='networkidle')
  page.get_by_label('Email',exact=True).fill('browser@example.invalid')
  page.get_by_label('Password',exact=True).fill('synthetic-test-password')
  page.get_by_role('button',name='Sign in',exact=True).click()
  page.get_by_role('heading',name='TEST ONLY').wait_for()
  assert requests
  page.get_by_role('article',name='TEST ONLY').get_by_text('Read my exact words',exact=True).click()
  assert page.get_by_text(fixture['user_note_raw'],exact=True).is_visible()
  assert page.get_by_role('article',name='TEST ONLY').get_by_role('img').is_visible()
  page.get_by_role('button',name='Refresh trades',exact=True).click()
  page.get_by_role('button',name='Refresh trades',exact=True).wait_for(state='visible')
  page.get_by_role('button',name='Switch to light mode').click()
  assert page.locator('html').get_attribute('data-theme')=='light'
  page.screenshot(path='/tmp/tjournal-synthetic-trades-desktop.png',full_page=False)
  page.get_by_label('Instrument',exact=True).select_option('EURUSD')
  page.wait_for_function("document.querySelectorAll('.trade-card').length===9")
  page.get_by_label('Search notes',exact=True).fill('[SYNTHETIC] Fixture 04')
  page.wait_for_function("document.querySelectorAll('.trade-card').length===1")
  page.get_by_label('Group by',exact=True).select_option('strategy_name')
  page.evaluate('window.scrollTo(0,0)')
  page.screenshot(path='/tmp/tjournal-step3-filters.png',full_page=False)
  page.get_by_role('button',name='Clear filters',exact=True).click()
  page.wait_for_function("document.querySelectorAll('.trade-card').length===30")
  page.get_by_role('button',name='Open trades and ideas',exact=True).click()
  assert page.get_by_text('Taken · open',exact=True).count()==3
  assert page.get_by_text('Not taken · idea',exact=True).count()==3
  page.screenshot(path='/tmp/tjournal-step2-open.png',full_page=False)
  page.get_by_role('button',name='Trades',exact=True).click()
  page.get_by_role('button',name='Open details · TEST ONLY',exact=True).click()
  assert page.get_by_role('dialog').is_visible()
  assert page.get_by_text('R (price)',exact=True).is_visible()
  assert page.get_by_role('heading',name='Timeline',exact=True).is_visible()
  page.screenshot(path='/tmp/tjournal-step2-detail.png',full_page=False)
  page.keyboard.press('Escape')
  assert page.get_by_role('dialog').count()==0
  page.set_viewport_size({"width":390,"height":844})
  page.screenshot(path='/tmp/tjournal-synthetic-trades-mobile.png',full_page=False)
  assert page.evaluate('document.documentElement.scrollWidth <= window.innerWidth')
  page.set_viewport_size({'width':1280,'height':1000})
  page.get_by_role('button',name='Dashboard',exact=True).click()
  page.get_by_role('heading',name='Equity curve in R',exact=True).wait_for()
  assert page.get_by_role('img',name='Cumulative realised R by closed trade',exact=True).is_visible()
  assert page.get_by_text('20 of 24 closed trades',exact=False).count()>0
  page.locator('.kpi-grid').scroll_into_view_if_needed()
  page.screenshot(path='/tmp/tjournal-step4-dashboard-light.png',full_page=False)
  page.get_by_role('button',name='Switch to dark mode').click()
  page.locator('.kpi-grid').scroll_into_view_if_needed()
  page.screenshot(path='/tmp/tjournal-step4-dashboard-dark.png',full_page=False)
  page.set_viewport_size({'width':390,'height':844})
  assert page.evaluate('document.documentElement.scrollWidth <= window.innerWidth')
  page.locator('.kpi-grid').scroll_into_view_if_needed()
  page.screenshot(path='/tmp/tjournal-step4-dashboard-mobile.png',full_page=False)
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
