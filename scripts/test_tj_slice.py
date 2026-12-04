"""Exercise the exact development migration on disposable PostgreSQL only."""
import json,os,subprocess,uuid
from pathlib import Path
import psycopg
from psycopg.types.json import Jsonb
from sqlalchemy.engine import make_url
url=os.environ['TJOURNAL_TEST_DATABASE_URL']
parsed=make_url(url)
if parsed.host not in {'127.0.0.1','localhost'} or parsed.database!='tjournal_test':raise SystemExit('Disposable loopback database required')
root=Path(__file__).resolve().parents[1]
owner='00000000-0000-4000-8000-000000000101';other='00000000-0000-4000-8000-000000000102';unlinked='00000000-0000-4000-8000-000000000103'
script="""import {draftEntry} from './integrations/tj-slice/contract.mjs';console.log(JSON.stringify(draftEntry({request_id:'00000000-0000-4000-8000-000000000120',instrument:'fiber',status:'Active',trade_taken:true,direction:'Long',entry:'100',stop:'95',targets:['110'],user_note_raw:'  Exact original words\\nDo not rewrite.',user_note_simple:['User summary'],ai_note_simple:['AI interpretation'],strategy:{name:'Synthetic slice strategy'}},{owner_id:'00000000-0000-4000-8000-000000000101',strategies:[]},{secret:'synthetic-postgres-fixture-signing-only'}).card));"""
card=json.loads(subprocess.check_output(['node','--input-type=module','-e',script],cwd=root,text=True))
with psycopg.connect(url) as c:
 c.execute("insert into auth.users(id,email) values(%s,'slice-a@example.invalid'),(%s,'slice-b@example.invalid'),(%s,'slice-unlinked@example.invalid')",(owner,other,unlinked))
 c.execute("insert into public.journal_chatgpt_links(chatgpt_subject,owner_id) values('synthetic-slice-a',%s),('synthetic-slice-b',%s)",(owner,other))
 production=c.execute('select count(*) from public.journal_entries').fetchone()[0]
 def as_owner(uid):
  c.execute('set local role authenticated');c.execute("select set_config('request.jwt.claim.sub',%s,true)",(uid,))
 def rpc(sql,args=()):return c.execute(sql,args).fetchone()[0]
 def denied(sql,args=()):
  try:
   with c.transaction():c.execute(sql,args)
  except psycopg.Error:return
  raise AssertionError('Expected denial')
 as_owner(owner)
 assert rpc('select public.tj_slice_start()')['open_count']==0
 assert rpc('select public.tj_slice_list()')['items']==[]
 denied('select public.tj_slice_send(%s,%s,false)',(card['request_id'],Jsonb(card)))
 malformed={'request_id':str(uuid.uuid4()),'title':'Incomplete card'}
 denied('select public.tj_slice_send(%s,%s,true)',(malformed['request_id'],Jsonb(malformed)))
 result=rpc('select public.tj_slice_send(%s,%s,true)',(card['request_id'],Jsonb(card)))
 assert result['duplicate'] is False
 retry=rpc('select public.tj_slice_send(%s,%s,true)',(card['request_id'],Jsonb(card)))
 assert retry['entry_id']==result['entry_id'] and retry['duplicate'] is True
 changed={**card,'user_note_raw':'changed'}
 denied('select public.tj_slice_send(%s,%s,true)',(card['request_id'],Jsonb(changed)))
 items=rpc('select public.tj_slice_list()')['items']
 assert len(items)==1 and items[0]['status']=='Active'
 assert items[0]['user_note_raw']==card['user_note_raw'] and items[0]['instrument']=='EURUSD'
 assert items[0]['entry']=='100' and items[0]['planned_rr']=='2'
 assert rpc('select public.tj_slice_start()')['open_count']==1
 nonce=str(uuid.uuid4())
 assert rpc("select public.tj_slice_consume_code(%s,now()+interval '60 seconds')",(nonce,)) is True
 denied("select public.tj_slice_consume_code(%s,now()+interval '60 seconds')",(nonce,))
 assert rpc('select public.tj_slice_can_upload(%s)',(result['entry_id'],)) is True
 as_owner(other)
 assert rpc('select public.tj_slice_list()')['items']==[]
 assert rpc('select public.tj_slice_can_upload(%s)',(result['entry_id'],)) is False
 denied('select public.tj_slice_attach(%s,%s,%s,%s,%s,%s)',(result['entry_id'],'invalid','0'*64,'fixture.png','image/png',68))
 as_owner(unlinked)
 denied('select public.tj_slice_start()')
 as_owner(owner)
 denied('insert into tj_development.journal_entries(owner_id,title,entry_kind,case_state,product_fields,client_request_id) values(%s,%s,%s,%s,%s,%s)',(owner,'bypass','chart',Jsonb({}),Jsonb(card),str(uuid.uuid4())))
 # An existing strategy owned by another user cannot be linked.
 c.execute('reset role')
 foreign=str(uuid.uuid4())
 c.execute("insert into public.journal_strategies(id,owner_id,name,version) values(%s,%s,'Synthetic other strategy','v1')",(foreign,other))
 as_owner(owner)
 forged={**card,'request_id':str(uuid.uuid4()),'strategy':{'id':foreign,'name':'Other','proposed':False}}
 denied('select public.tj_slice_send(%s,%s,true)',(forged['request_id'],Jsonb(forged)))
 # The development uploader cannot record metadata before bytes exist.
 path=f"{owner}/{result['entry_id']}/"+'0'*64+'.png'
 denied('select public.tj_slice_attach(%s,%s,%s,%s,%s,%s)',(result['entry_id'],path,'0'*64,'synthetic.png','image/png',68))
 c.execute('reset role')
 c.execute("insert into storage.objects(bucket_id,name,metadata) values('journal-slice-dev',%s,%s)",(path,Jsonb({'size':68,'mimetype':'image/png'})))
 as_owner(owner)
 image=rpc('select public.tj_slice_attach(%s,%s,%s,%s,%s,%s)',(result['entry_id'],path,'0'*64,'synthetic.png','image/png',68))
 assert image['stored'] and not image['duplicate']
 image_retry=rpc('select public.tj_slice_attach(%s,%s,%s,%s,%s,%s)',(result['entry_id'],path,'0'*64,'synthetic.png','image/png',68))
 assert image_retry['duplicate']
 after_image=rpc('select public.tj_slice_send(%s,%s,true)',(card['request_id'],Jsonb(card)))
 assert after_image['duplicate'] and after_image['revision']==2
 assert rpc('select public.tj_slice_list()')['items'][0]['image_refs'][0]['status']=='stored'

 def update(action,changes,rev):return {'kind':'update','case_id':result['entry_id'],'request_id':str(uuid.uuid4()),'expected_revision':rev,'action':action,'changes':{'user_note_raw':'Exact update words',**changes}}
 move=update('move_stop',{'current_stop':'100'},2)
 denied('select public.tj_slice_update(%s,false)',(Jsonb(move),))
 as_owner(other);denied('select public.tj_slice_update(%s,true)',(Jsonb(move),));as_owner(owner)
 denied('select public.tj_slice_update(%s,true)',(Jsonb({**move,'changes':{'user_note_raw':'x','stop':'1'}}),))
 moved=rpc('select public.tj_slice_update(%s,true)',(Jsonb(move),));assert moved['revision']==3
 assert rpc('select public.tj_slice_update(%s,true)',(Jsonb(move),))['duplicate']
 denied('select public.tj_slice_update(%s,true)',(Jsonb(update('note',{},2)),))
 partial=update('partial_close',{'exit':'110','close_fraction':'0.5'},3)
 assert rpc('select public.tj_slice_update(%s,true)',(Jsonb(partial),))['revision']==4
 close=update('full_close',{'exit':'105','close_fraction':'0.5','lesson':'Synthetic learning'},4)
 assert rpc('select public.tj_slice_update(%s,true)',(Jsonb(close),))['revision']==5
 row=rpc('select public.tj_slice_list()')['items'][0]
 assert row['status']=='Closed' and row['stop']=='95' and row['current_stop']=='100'
 assert row['user_note_raw']==card['user_note_raw'] and len(row['timeline'])==5 and len(row['exits'])==2
 assert row['lesson']=='Synthetic learning' and row['outcome']=='Unknown'
 denied('select public.tj_slice_update(%s,true)',(Jsonb(update('partial_close',{'exit':'110','close_fraction':'0.1'},5)),))
 assert len(rpc('select public.tj_slice_list()')['items'])==1

 # Complete idea -> actual execution -> stop -> partial -> close, same case.
 idea={**card,'request_id':str(uuid.uuid4()),'status':'Idea','trade_taken':False,'strategy':None}
 captured=rpc('select public.tj_slice_send(%s,%s,true)',(idea['request_id'],Jsonb(idea)))
 case=captured['entry_id'];rev=1
 for action,changes in [('activate',{'trade_taken':True,'entry':'100','occurred_at':'2026-12-04T10:00:00Z'}),('move_stop',{'current_stop':'100'}),('partial_close',{'exit':'110','close_fraction':'0.5'}),('full_close',{'exit':'105','close_fraction':'0.5','lesson':'Wait for confirmation','occurred_at':'2026-12-04T14:00:00Z'})]:
  draft={'kind':'update','case_id':case,'request_id':str(uuid.uuid4()),'expected_revision':rev,'action':action,'changes':{'user_note_raw':'Exact journey update',**changes}}
  sent=rpc('select public.tj_slice_update(%s,true)',(Jsonb(draft),));rev+=1;assert sent['entry_id']==case and sent['revision']==rev
 journey=next(t for t in rpc('select public.tj_slice_list()')['items'] if t['case_id']==case)
 assert journey['status']=='Closed' and journey['stop']=='95' and journey['user_note_raw']==idea['user_note_raw'] and len(journey['timeline'])==5
 assert len(rpc('select public.tj_slice_list()')['items'])==2
 denied("update tj_development.journal_case_events set action='rewritten'")
 c.execute('reset role')
 assert c.execute('select count(*) from public.journal_entries').fetchone()[0]==production
 assert c.execute("select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname like 'tj_slice_%' and p.prosecdef").fetchone()[0]==0
 c.execute('set local role anon')
 denied('select public.tj_slice_list()')
 c.rollback()
print('PASS slice atomic send/retry, original notes, owner and membership isolation, one-use OAuth code, private image metadata and immutable history; no production entries changed')
