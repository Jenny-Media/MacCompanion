import unittest

from header import check_header


class HeaderTest(unittest.TestCase):
    events=[('0','start'), ('1','connected')]*3 + [
        ('2','stamp','standardStarted'), ('3','standardReady'), ('4','standardPass')]

    events=list(map(list,events))

    @staticmethod
    def trace(mode,elapsed,checks):
        return ('open 22 0\nheader start '+mode+'\nheader released '+str(elapsed)+' '+str(int(checks>0))+'\n'
                +'header greeting-closed\n'*checks)

    def test_single_silent_wake(self):
        self.assertEqual(check_header('silent',self.trace('silent',1591,1),self.events,False),1591)
        for ms,count in ((10,1),(1720,2),(4530,0),(4510,1)):
            with self.assertRaises(RuntimeError):
                check_header('silent',self.trace('silent',ms,count),self.events,False)

    def test_clean_and_partial_must_not_open_another_channel(self):
        for mode,ms in [('partial',2603),('normal',0)]:
            self.assertEqual(check_header(mode,self.trace(mode,ms,0),self.events,False),ms)
            with self.assertRaises(RuntimeError):
                check_header(mode,self.trace(mode,ms,1),self.events,False)

    def test_baseline_needs_a_real_unassisted_timeout_and_no_restart(self):
        trace=self.trace('silent',4510,0)
        self.assertEqual(check_header('silent',trace,self.events,True),4510)
        for change in (trace+'open 22 1\n',trace+'header pipe-error\n',trace+'header start silent\n'):
            with self.assertRaises(RuntimeError):
                check_header('silent',change,self.events,True)
        for change in (self.events+[('5','start')],self.events[:-1]):
            with self.assertRaises(RuntimeError):
                check_header('silent',trace,change,True)
