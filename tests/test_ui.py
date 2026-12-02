import unittest
from unittest.mock import patch,MagicMock
from streamlit.testing.v1 import AppTest

CASE={'id':'00000000-0000-4000-8000-000000000020','title':'Synthetic chart fixture','revision':1,'updated_at':'2026-12-02T10:00:00Z','symbol':'TEST','notes':'Original fixture reasoning','case_state':{'lifecycle':'observation','positions':[],'plan':None}}
class UITests(unittest.TestCase):
    def test_sections_render_without_backend_or_auth_bypass_in_product(self):
        client=MagicMock()
        client.rows.side_effect=lambda table,**kwargs:[CASE] if table=='journal_entries' else []
        client.request.return_value={'entries':1,'drafts':1,'strategies':0,'screenshots':0,'analyses':0,'confirmed_trade_pnl_by_currency':[]}
        sections=['Command Centre','Market Observations','Active Opportunities','Trade Journal','Open Positions','Strategy Intelligence','Research Lab','Visual Evidence','Trading Psychology','Account Intelligence','Lessons and Playbook','Mentorship Centre','Data Quality','Settings']
        with patch('views.intelligence.JournalClient',return_value=client):
            for section in sections:
                with self.subTest(section=section):
                    app=AppTest.from_string(f'from views.intelligence import render\nrender({section!r})').run(timeout=20)
                    self.assertEqual(len(app.exception),0)
                    self.assertEqual(app.header[0].value,section)

if __name__=='__main__':unittest.main()
