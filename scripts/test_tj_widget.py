"""Local simulated Apps SDK bridge; never evidence of a real ChatGPT host pass."""
import json,subprocess
from pathlib import Path
from playwright.sync_api import sync_playwright
root=Path(__file__).resolve().parents[1]
owner='00000000-0000-4000-8000-000000000101';secret='synthetic-local-widget-only-signing-secret';rid='00000000-0000-4000-8000-000000000102'
def draft(args):
 script="import {draftEntry} from './integrations/tj-slice/contract.mjs';let s='';for await(const x of process.stdin)s+=x;const input=JSON.parse(s);const data=draftEntry(input,{owner_id:'"+owner+"',strategies:[]},{secret:'"+secret+"'});console.log(JSON.stringify({...data,draft_input:input}));"
 return json.loads(subprocess.check_output(['node','--input-type=module','-e',script],input=json.dumps(args),text=True,cwd=root))
initial={'request_id':rid,'status':'Active','trade_taken':True,'instrument':'EURUSD','direction':'Long','entry':'100','stop':'95','targets':['110'],'user_note_raw':'[SYNTHETIC WIDGET TEST] <img src=x onerror="window.xss=1"> Exact original words.'}
html=subprocess.check_output(['node','--input-type=module','-e',"import {widgetHtml} from './integrations/tj-slice/widget.mjs';process.stdout.write(widgetHtml('https://tjournal-slice-dev.vercel.app'));"],text=True,cwd=root)
with sync_playwright() as p:
 browser=p.chromium.launch(executable_path='/usr/bin/chromium',headless=True)
 page=browser.new_page(viewport={'width':700,'height':1000});page.route('**/*',lambda r:r.abort())
 page.set_content(html);assert page.get_by_role('button',name='Send to TJ',exact=True).is_disabled();assert 'Host bridge unavailable' in page.locator('#status').inner_text()
 page.close();page=browser.new_page(viewport={'width':700,'height':1000});page.route('**/*',lambda r:r.abort())
 calls=[]
 def call(name,args):
  calls.append((name,args))
  if name=='tj_draft_entry':return {'structuredContent':draft(args)}
  if name=='tj_send_entry':return {'structuredContent':{'entry_id':'synthetic-case','environment':'development','tj_url':'https://tjournal-slice-dev.vercel.app/?trade=synthetic-case'}}
  if name=='tj_send_update':return {'structuredContent':{'entry_id':'synthetic-case','environment':'development'}}
  raise AssertionError('Unexpected tool')
 page.expose_function('localTestCall',call)
 page.evaluate('(data)=>{window.openai={toolOutput:data,toolInput:{},callTool:window.localTestCall};}',draft(initial));page.set_content(html)
 assert not calls;assert page.locator('img').count()==0;assert page.evaluate('window.xss') is None
 page.get_by_text('Edit this unsaved card',exact=True).click();page.get_by_label('entry',exact=True).fill('101');assert page.locator('#send').is_disabled()
 page.get_by_role('button',name='Review changes',exact=True).click();page.wait_for_function("document.querySelector('#card').textContent.includes('Entry: 101')")
 assert len(calls)==1 and calls[0][0]=='tj_draft_entry' and calls[0][1]['request_id']==rid
 page.locator('details').evaluate('(el)=>el.open=false')
 page.screenshot(path='/tmp/tjournal-step5-widget.png',full_page=True)
 reviewed=page.evaluate('window.openai.toolOutput')
 page.evaluate("document.querySelector('#send').click();document.querySelector('#send').click()")
 page.wait_for_function("document.querySelector('#status').textContent.startsWith('Saved to TJ')")
 sends=[args for name,args in calls if name=='tj_send_entry'];assert len(sends)==1;assert sends[0]['client_request_id']==rid and sends[0]['confirmed'] is True
 assert page.locator('#send').is_disabled()
 # Same renderer dispatches update cards through the update tool, never capture.
 update={'card':{'kind':'update','request_id':rid,'case_id':'synthetic-case','expected_revision':3,'action':'note','changes':{'user_note_raw':'[SYNTHETIC] lesson'}},'draft_token':'synthetic-update-token','markdown':'[SYNTHETIC LOCAL BRIDGE TEST] Unsaved trade update','draft_input':{'case_id':'synthetic-case','action':'note','user_note_raw':'[SYNTHETIC] lesson'}}
 page.evaluate('(data)=>{window.openai.toolOutput=data;window.dispatchEvent(new Event("openai:set_globals"));}',update)
 page.get_by_role('button',name='Send to TJ',exact=True).click();page.wait_for_function("document.querySelector('#status').textContent.startsWith('Saved to TJ')")
 assert calls[-1][0]=='tj_send_update';assert calls[-1][1]['client_request_id']==rid
 browser.close()
print('PASS local simulated widget: no load/edit writes, XSS inert, signed redraft, same request ID, duplicate-click guard, update dispatch. Real host still unverified.')
