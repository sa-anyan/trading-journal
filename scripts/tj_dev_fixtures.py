"""Print SQL for 30 labelled development-only fixtures or their complete removal.
Usage: python scripts/tj_dev_fixtures.py seed|delete OWNER_UUID > /tmp/fixtures.sql
Run the reviewed SQL with an admin SQL connection. No credentials read or stored.
Never deletes non-synthetic cases or any production journal tables.
"""
import sys,uuid,json,datetime
mode,owner=sys.argv[1:];linked=owner=='--linked-account'
if linked:owner='00000000-0000-4000-8000-000000000099'
uuid.UUID(owner)
output=[]
def print(value):output.append(value)
assert mode in ('seed','delete')
print('begin;')
if mode=='delete':
 print("alter table tj_development.journal_case_events disable trigger tj_dev_events_immutable;")
 print("delete from tj_development.journal_case_events where entry_id in (select id from tj_development.journal_entries where owner_id='%s' and product_fields->>'synthetic'='true');"%owner)
 print("delete from tj_development.journal_entries where owner_id='%s' and product_fields->>'synthetic'='true';"%owner)
 print("delete from tj_development.journal_strategies s where owner_id='%s' and name in ('SYNTHETIC Breakout','SYNTHETIC Retest','SYNTHETIC Reversal') and not exists(select 1 from tj_development.journal_entries e where e.strategy_id=s.id);"%owner)
 print("alter table tj_development.journal_case_events enable trigger tj_dev_events_immutable;")
else:
 print("select set_config('request.jwt.claim.sub','%s',true);"%owner)
 for i in range(30):
  rid=str(uuid.uuid5(uuid.NAMESPACE_URL,'tjournal-synthetic-v1:'+owner+':'+str(i)))
  status='Closed' if i<24 else 'Active' if i<27 else 'Idea'
  day=datetime.datetime(2026,11,1,tzinfo=datetime.timezone.utc)+datetime.timedelta(days=i,hours=8+i%10)
  opened=day.isoformat();closed=(day+datetime.timedelta(hours=3)).isoformat() if status=='Closed' else None
  direction='Long' if i%2==0 else 'Short';r=[2,-1,0,1.5,None,1][i%6]
  reported=str(r) if i%6==5 and status=='Closed' else None
  exit=str(100+(r or 0)*5*(1 if direction=='Long' else -1)) if r is not None and not reported and status=='Closed' else None
  strategy=['SYNTHETIC Breakout','SYNTHETIC Retest','SYNTHETIC Reversal'][i%3]
  card=dict(version=1,request_id=rid,title=f'[SYNTHETIC] Fixture {i+1:02d}',status=status,trade_taken=status!='Idea',instrument=['EURUSD','XAUUSD','GBPUSD'][i%3],asset_class='Commodities' if i%3==1 else 'FX',direction=direction,strategy=dict(id=None,name=strategy,version='v1',proposed=True,original_explanation='Clearly labelled synthetic development-only strategy.'),setup_type=['Breakout','Pullback/Retest','Reversal'][i%3],analysis_timeframe='1H',entry_timeframe='5M',session=['London','New York','Asia','Overlap'][i%4],entry='100',stop='95' if direction=='Long' else '105',targets=['110' if direction=='Long' else '90'],exit=exit,opened_at=opened if status!='Idea' else None,closed_at=closed,user_note_raw=f'[SYNTHETIC] Fixture {i+1:02d}. These are invented test notes, not a real trade.',user_note_simple=['Synthetic setup for visual checks.'],ai_note_simple=['AI interpretation of synthetic data only.'],tags=['Followed plan'] if i%3 else ['Early entry'],confidence=1+i%5,planned_rr='2',drawing=dict(basis='levels',entry='100',stop='95' if direction=='Long' else '105',targets=['110' if direction=='Long' else '90']),image_refs=[],synthetic=True,outcome='Unknown' if r is None else 'Win' if r>0 else 'Loss' if r<0 else 'Breakeven',reported_r=reported,lesson='[SYNTHETIC] Wait for confirmation.' if status=='Closed' else None)
  if i%4==0 and status=='Closed' and r is not None:card.update(pnl=str(r*50),costs='2',currency='USD')
  raw=json.dumps(card).replace("'","''")
  print("select public.tj_slice_send('%s','%s'::jsonb,true);"%(rid,raw))
  print("update tj_development.journal_entries set created_at='%s',updated_at='%s' where owner_id='%s' and client_request_id='%s';"%(opened,closed or opened,owner,rid))
print('commit;')

result='\n'.join(output)+'\n'
if linked:
 result=result.removeprefix('begin;\n').removesuffix('commit;\n').replace("'00000000-0000-4000-8000-000000000099'",'seed_owner::text').replace('owner_id=seed_owner::text','owner_id=seed_owner').replace('select set_config','perform set_config').replace('select public.tj_slice_send','perform public.tj_slice_send')
 result="""do $seed$ declare seed_owner uuid;begin
if (select count(distinct owner_id) from public.journal_chatgpt_links)<>1 then raise exception 'Use authenticated account-specific seeding; no identity export';end if;
select min(owner_id::text)::uuid into seed_owner from public.journal_chatgpt_links;
"""+result+'end $seed$;\n'
sys.stdout.write(result)
