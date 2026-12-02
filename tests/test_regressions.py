"""Synthetic regression fixtures only. No private trading data or credentials."""
import io
import json
import math
import unittest
from datetime import datetime, timezone
from unittest.mock import patch,MagicMock
import pandas as pd
from sqlalchemy import create_engine
from src import db,auth
from src.parser import parse_replay_csv
from src.paper_parser import parse_paper_activity_log
from src.analytics import metrics,enrich_time_fields
from src.workbook_import import read_workbook,map_workbook
from src.journal_client import JournalClient,JournalUnavailable
from views.intelligence import schematic_figure

CSV="""Trade number,Type,Date and time,Signal,Price USD,Size (qty),Net PnL USD,Return %,Duration (bars)
1,Entry long,2026-04-27 10:00,Buy,100,1,,,0
1,Exit long,2026-04-27 10:05,Sell,110,1,10,10,1
"""

class RegressionTests(unittest.TestCase):
    def test_replay_iso_dates_and_missing_costs(self):
        frame=parse_replay_csv(io.StringIO(CSV),'Replay_Trading_TEST_TEST_2026-04-27.csv')
        self.assertEqual(frame.iloc[0].entry_time.day,27)
        self.assertEqual(frame.iloc[0].net_pnl,10)
        self.assertIsNone(frame.iloc[0].commission)

    def test_unreadable_financial_result_remains_unknown(self):
        frame=parse_replay_csv(io.StringIO(CSV.replace('110,1,10,10,1','110,1,not-a-result,,1')))
        self.assertIsNone(frame.iloc[0].net_pnl)
        self.assertTrue(math.isnan(metrics(frame)['Net P&L']))
        self.assertTrue(math.isnan(metrics(frame)['Max drawdown']))
        self.assertTrue(math.isnan(metrics(frame)['Avg winner']))
        self.assertEqual(enrich_time_fields(frame).iloc[0].trade_result,'Unknown')

    def test_first_loss_drawdown_and_missing_outcomes(self):
        frame=pd.DataFrame({'net_pnl':[-100,None,50],'return_pct':[-1,None,.5]})
        result=metrics(frame)
        self.assertEqual(result['Max drawdown'],-100)
        self.assertEqual(result['Known P&L trades'],2)
        self.assertEqual(result['Win rate'],50)

    def test_all_winning_profit_factor_is_undefined(self):
        result=metrics(pd.DataFrame({'net_pnl':[10],'return_pct':[1]}))
        self.assertTrue(math.isnan(result['Profit factor']))
        self.assertTrue(math.isnan(result['Avg loser']))

    def test_sqlite_roundtrip_and_duplicate_receipt(self):
        engine=create_engine('sqlite:///:memory:')
        with patch.object(db,'ENGINE',engine):
            db.init_db();db.create_strategy_version('Synthetic strategy','v1',{})
            version=int(db.list_strategy_versions().iloc[0].strategy_version_id)
            frame=parse_replay_csv(io.StringIO(CSV))
            first=db.save_session({'strategy_version_id':version,'pnl_currency':'USD'},frame)
            retry=db.save_session({'strategy_version_id':version,'pnl_currency':'USD'},frame)
            self.assertEqual(first,(1,0));self.assertEqual(retry,(0,1))
            loaded=db.load_trades();self.assertEqual(len(loaded),1)
            self.assertEqual(loaded.iloc[0].pnl_currency,'USD')
            self.assertTrue(pd.isna(loaded.iloc[0].followed_rules))
        engine.dispose()

    def test_locked_legacy_versions_cannot_be_overwritten(self):
        engine=create_engine('sqlite:///:memory:')
        with patch.object(db,'ENGINE',engine):
            db.init_db();db.create_strategy_version('Rules','v1',{'target_rule':'2R'})
            with self.assertRaises(ValueError):db.create_strategy_version('Rules','v1',{'target_rule':'5R'})
        engine.dispose()

    def test_paper_log_keeps_monetary_pnl_unknown(self):
        records=[
          ['2026-12-02 10:20:00','Order 2 for symbol TEST has been executed at price 110 for 1 units'],
          ['2026-12-02 10:19:59','Call to place market order to sell 1 units of symbol TEST'],
          ['2026-12-02 10:00:00','Order 1 for symbol TEST has been executed at price 100 for 1 units'],
          ['2026-12-02 09:59:59','Call to place market order to buy 1 units of symbol TEST with SL 90 and TP 120'],
        ]
        data=io.StringIO(pd.DataFrame(records,columns=['Time','Text']).to_csv(index=False))
        frame=parse_paper_activity_log(data)
        self.assertEqual(len(frame),1);self.assertIsNone(frame.iloc[0].net_pnl)
        self.assertEqual(frame.iloc[0].price_movement_estimate,10)
        self.assertEqual(frame.iloc[0].entry_time.month,12)

    def test_workbook_mapping_preserves_original_row_and_unknown_costs(self):
        frame=pd.DataFrame([{'symbol':'TEST','direction':'buy','entry_time':'2026-12-02 10:00','exit_time':'2026-12-02 10:20','net_pnl':'12.50'}])
        mapping={name:name for name in frame.columns}
        result,errors=map_workbook(frame,mapping,'a'*64,'Europe/London')
        self.assertFalse(errors);self.assertEqual(result.iloc[0].net_pnl,12.5)
        self.assertIsNone(result.iloc[0].commission)
        self.assertEqual(json.loads(result.iloc[0].trade_notes)['original_row']['net_pnl'],'12.50')
        self.assertEqual(result.iloc[0].entry_time.tzname(),'GMT')

    def test_workbook_bad_dates_are_reported_not_silently_skipped(self):
        frame=pd.DataFrame([{'symbol':'TEST','direction':'buy','entry_time':'unknown','exit_time':'2026-12-02'}])
        result,errors=map_workbook(frame,{name:name for name in frame.columns},'a'*64,'UTC')
        self.assertTrue(result.empty);self.assertEqual(len(errors),1)

    def test_xlsx_roundtrip_and_size_limit(self):
        output=io.BytesIO();pd.DataFrame({'symbol':['TEST']}).to_excel(output,index=False)
        self.assertEqual(read_workbook(output.getvalue(),'synthetic.xlsx').iloc[0].symbol,'TEST')
        with self.assertRaises(ValueError):read_workbook(b'','empty.csv')
        with self.assertRaises(ValueError):read_workbook(b'x'*(10*1024*1024+1),'large.csv')

    def test_auth_client_is_per_streamlit_session(self):
        state={};client=MagicMock()
        with patch.object(auth.st,'session_state',state),patch.object(auth,'create_client',return_value=client):
            self.assertIs(auth.auth_client(),auth.auth_client())
            self.assertIs(state['supabase_auth_client'],client)
        other={}
        with patch.object(auth.st,'session_state',other),patch.object(auth,'create_client',return_value=MagicMock()):
            self.assertIsNot(auth.auth_client(),client)

    def test_logout_uses_authenticated_client_and_clears_tokens(self):
        client=MagicMock();state={'auth_user_email':'fixture@example.invalid','auth_access_token':'synthetic-token','supabase_auth_client':client}
        with patch.object(auth.st,'session_state',state),patch.object(auth.st,'rerun'):
            auth.logout()
        client.auth.sign_out.assert_called_once();self.assertFalse(state)

    def test_native_client_sends_user_jwt_and_never_admin_key(self):
        response=MagicMock();response.__enter__.return_value=response;response.read.return_value=b'[]';seen=[]
        def transport(request,timeout):seen.append(request);return response
        client=JournalClient(token='synthetic-user-token',transport=transport)
        self.assertEqual(client.rows('journal_entries'),[])
        self.assertEqual(seen[0].get_header('Authorization'),'Bearer synthetic-user-token')
        self.assertNotIn('service_role',str(seen[0].headers))
        with self.assertRaises(ValueError):client.rows('auth.users')

    def test_schematic_renderer_never_renders_image_guesses_as_ohlc(self):
        fig=schematic_figure({'basis':'schematic','price_path':[[0,0],[1,1]],'trendlines':[{'timeframe':'1H','points':[[0,.2],[1,.8]]}]})
        self.assertEqual(len(fig.data),2)
        self.assertIn('not verified',fig.layout.title.text)
        with self.assertRaises(ValueError):schematic_figure({'basis':'verified_ohlc','price_path':[[0,0],[1,1]]})

if __name__=='__main__':unittest.main()
