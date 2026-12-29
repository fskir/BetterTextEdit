import json
import unittest
from perf_check import CONFIG, METRICS, compare, report, summarize


class BudgetTests(unittest.TestCase):
    def test_toolbar_frame_calibration(self):
        from perf_collect import FRAME, saved_frame
        self.assertEqual(saved_frame(701), FRAME)
        self.assertEqual(saved_frame(741), FRAME.replace('787 701', '787 661'))

    def setUp(self):
        self.config = json.loads(CONFIG.read_text())
        self.raw = {k:[self.config['limits'].get(k,100)]*n for k,(_,_,n) in METRICS.items()}

    def test_exact_limit_and_each_failure(self):
        rows = compare(self.raw,self.config)
        self.assertEqual(sum(r['status']=='OK' for r in rows.values()),7)
        self.assertEqual(rows['rss']['status'],'INFO')
        for k in self.config['limits']:
            r = compare({**self.raw,k:[x+.01 for x in self.raw[k]]},self.config)
            self.assertEqual([m for m in r if r[m]['status']=='FAIL'],[k])
            self.assertAlmostEqual(r[k]['margin'],-.01)

    def test_missing_bad_or_nonfinite(self):
        for bad in ([],[1,1],[0,0,0],[1,float('nan'),1],[1,-1,1]):
            with self.assertRaises(ValueError):
                summarize({**self.raw,'ready':bad})

    def test_percentile_and_zero(self):
        self.raw['scroll']=list(range(45,0,-1))
        self.config['reference']['idle']=0
        result=compare(self.raw,self.config)
        self.assertEqual(result['scroll']['value'],43)
        self.assertIsNone(result['idle']['percent'])
        self.assertIn('FAIL',report(result,47))

if __name__=='__main__':
    unittest.main()
