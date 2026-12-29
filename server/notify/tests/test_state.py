import tempfile, unittest
from pathlib import Path
from state import State
from platforms import room_id
class Tests(unittest.TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory();self.s=State(Path(self.tmp.name)/'test.sqlite')
        self.room={'id':'https://live.bilibili.com/600560','title':'风彩丶'}
    def tearDown(self): self.tmp.cleanup()
    def test_pair_roles_and_expiry(self):
        code=self.s.new_pair(100)
        self.assertIsNone(self.s.pair('wrong','native',101))
        n=self.s.pair(code,'native',101);w=self.s.pair(code,'web',101)
        self.assertEqual(self.s.role(n),'native');self.assertEqual(self.s.role(w),'web')
        self.assertIsNone(self.s.pair(code,'native',101))
        self.assertIsNone(self.s.pair(self.s.new_pair(100),'web',100000))
    def test_one_time_native_link(self):
        link=self.s.new_native_link(100)
        self.assertIsNone(self.s.pair(link,'web',101))
        self.assertIsNone(self.s.pair(link,'native',401))
        link=self.s.new_native_link(500)
        self.assertEqual(self.s.role(self.s.pair(link,'native',501)),'native')
        self.assertIsNone(self.s.pair(link,'native',501))
    def enable(self):
        self.s.sync(True,[self.room]);self.s.set_subscription({'endpoint':'test'})
        return self.s.snapshot()[0]
    def test_baseline_unknown_dedup(self):
        e=self.enable()
        self.s.observe(e,True,100);self.assertEqual(self.s.pending(100),[])
        self.s.observe(e,False,101);self.s.observe(e,None,102);self.s.observe(e,True,103)
        p=self.s.pending(103);self.assertEqual(len(p),1)
        self.s.observe(e,True,104);self.assertEqual(self.s.pending(104),p)
        self.s.finish(p[0],False,104);self.assertFalse(self.s.pending(110))
        self.assertEqual(len(self.s.pending(134)),1);self.s.finish(p[0],True,134)
        self.assertFalse(self.s.pending(135))
    def test_disable_cancel_and_stale_scan(self):
        e=self.enable();self.s.observe(e,False,100)
        self.s.sync(False,[self.room]);self.s.sync(True,[self.room]);self.s.observe(e,True,101)
        self.assertFalse(self.s.pending(101))
        e=self.s.snapshot()[0];self.s.observe(e,False,102);self.s.observe(e,True,103)
        self.assertEqual(len(self.s.pending(103)),1);self.s.sync(True,[]);self.assertFalse(self.s.pending(103))
    def test_idempotent_sync_preserves_baseline(self):
        e=self.enable();self.s.observe(e,False,100);self.s.sync(True,[self.room])
        self.s.observe(e,True,101);self.assertEqual(len(self.s.pending(101)),1)
    def test_no_subscription_no_poll(self):
        self.s.sync(True,[self.room]);self.assertFalse(self.s.snapshot())
    def test_validation(self):
        for v in ['https://localhost/1','https://live.bilibili.com/abc','https://www.huya.com/123?token=x','https://www.huya.com/../a']:
            with self.assertRaises(ValueError):room_id(v)
        self.assertEqual(room_id(self.room['id']),('live.bilibili.com','600560'))
        with self.assertRaises(ValueError):self.s.sync(True,[{'id':'https://localhost/1','title':'X'}])
if __name__=='__main__':unittest.main()
