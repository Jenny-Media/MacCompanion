"""Pure offline tests. No phone, guest, signing assets or sockets required."""
from collections import Counter
from dataclasses import asdict
import io
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from driver import Case, event_lines, stopped_case, injection, streams_closed, verify
from relay import Impairment
from report import matrix_results
from suite import FAULTS, QUOTAS, confirmed_freeze, gate, overnight, pending, phases, stats


def video(stream, number):
    return b'\x80\x64' + number.to_bytes(2,'big') + bytes(4) + stream.to_bytes(4,'big')


class RelayTests(unittest.TestCase):
    def test_boundaries_and_burst(self):
        for fault in FAULTS:
            rule = Impairment(fault)
            first = video(10,0)
            self.assertEqual(rule.video(first), (first,))
            packets = [video(20,i) for i in range(200)]
            delivered = [p for v in packets for p in rule.video(v)]
            self.assertCountEqual(packets, delivered)
            self.assertEqual(delivered[:21],packets[:21])
            if fault=='burst':
                self.assertEqual(delivered[115:130],packets[21:36])
                self.assertEqual(rule.released,15)
            else:
                self.assertEqual(delivered.index(packets[21])-21,int(fault[4:]))
                self.assertEqual(rule.released,1)
            self.assertEqual(rule.dropped,0)
            untouched = [video(30,i) for i in range(200)]
            self.assertEqual(untouched,[p for v in untouched for p in rule.video(v)])

    def test_loss_window(self):
        for mode,count in [('loss12',12),('rate5',3),('rate20',11),('rate50',26)]:
            rule=Impairment(mode)
            rule.video(video(1,0))
            delivered=[p for i in range(750) for p in rule.video(video(2,i))]
            self.assertEqual((len(delivered),rule.dropped),(750-count,count))
            self.assertEqual(delivered[-1],video(2,749))

    def test_pause_starts_with_selected_stream(self):
        rule=Impairment('pause')
        with patch('relay.time.monotonic',side_effect=[200,200,201.99,202]):
            self.assertTrue(rule.video(video(1,1)))
            self.assertFalse(rule.video(video(2,1)))
            self.assertFalse(rule.video(video(2,2)))
            self.assertTrue(rule.video(video(2,3)))

    def test_distinguish_ssh_from_video_cleanup(self):
        r='open 22 1\nopen 5900 2\nclosed 22 3 0\n'
        self.assertFalse(streams_closed(r))
        self.assertTrue(streams_closed(r+'closed 5900 4 0\n'))

    def test_missing_injection_rejected(self):
        case=Case('cold',fault='late65')
        for radio in ('', 'fault late65 0 0','fault late64 1 0'):
            with self.assertRaisesRegex(RuntimeError,'missing-fault'):
                injection(case,radio)


class EvidenceTests(unittest.TestCase):
    events=[line.split() for line in [
        '0 waiting','1 resources 0 14 60','4 initial 1200 2048 1280 1',
        '100 point 0 1024 640 201 128','175 response 0 0 75 2',
        '370 point 0 1024 640 819 512','480 response 0 3 110 0',
        '500 decoder 32 32 0 1 0 0','510 resources 0 56 450','520 done']]
    events.insert(3,'85 fresh 0 73 2'.split())
    positions=[(110,1024,640,201,128),(401,1024,640,819,512)]

    def test_correlate_picture_and_guest(self):
        result=verify(Case('cold'),self.events,self.positions,'')
        self.assertEqual((result['points'],result['maxResponseMS']),(2,110))
        for samples in ([],self.positions[1:],self.positions[:1]+[(405,1024,768,819,512)],
                        self.positions[:1]+[(3500,1024,640,819,512)]):
            with self.assertRaisesRegex(RuntimeError,'guest-input-mismatch'):
                verify(Case('cold'),self.events,samples,'')

    def test_reject_bad_outcomes(self):
        for i,value in [(1,'1 resources 2 15 60'),(7,'480 response 0 0 110 1'),
                        (7,'480 stale 0 3 1'),(8,'500 noDecoder'),(-1,'520 failure')]:
            rows=self.events.copy()
            rows[i]=value.split()
            with self.assertRaises(RuntimeError):
                verify(Case('cold'),rows,self.positions,'')
        for mode in ('standardVirtual','ssh','cancel','soak','mixed'):
            with self.assertRaises(RuntimeError):
                verify(Case(mode),self.events,self.positions,'')

    def test_freeze_not_relabelled_as_success(self):
        events=self.events[:7]+[line.split() for line in (
            '12400 stale 0 3 0','12401 stop response -1 1 1',
            '12402 decoder 200 2 1 1 0 0','12403 failure response')]
        case=Case('soak',fault='late64',seconds=10)
        radio='fault late64 1 0'
        self.assertEqual(stopped_case(case,events,self.positions,radio)['failed'],'response')
        for missing in ([],self.positions[:1]):
            with self.assertRaises(RuntimeError):
                stopped_case(case,events,missing,radio)
        self.assertFalse(stopped_case(Case('soak'),events,self.positions,radio)['beforeInput'])
        with self.assertRaises(RuntimeError):
            stopped_case(case,events,self.positions,'')
        events.insert(-1,'12402 point 0 1024 640 819 512'.split())
        with self.assertRaisesRegex(RuntimeError,'input-after-freeze'):
            stopped_case(case,events,self.positions,radio)

    def test_pre_input_freeze_requires_matching_geometry(self):
        events=self.events[:3]+[line.split() for line in (
            '12400 stationary 0 11 25 1024 640','12401 stop freshness -1 1 1',
            '12402 decoder 200 2 1 1 0 0','12403 failure freshness')]
        case=Case('cold')
        sample=[(12340,1024,640,0,0)]
        self.assertTrue(stopped_case(case,events,sample,'')['beforeInput'])
        with self.assertRaisesRegex(RuntimeError,'wrong-layout'):
            stopped_case(case,events,[(12340,1024,768,0,0)],'')

    def test_distinct_record_during_cleanup_is_not_a_decoder_error(self):
        case=Case('cold',delay=5,other=True)
        events=[s.split() for s in ('0 waiting','5 resources 0 14 80',
            '711 metrics protectedSetup - 590 -1 1','790 stop open 149 1 0','795 failure open')]
        radio='open 22 20\nopen 5900 25\nclosed 22 27 0\nclosed 5900 28 0\n'
        result=stopped_case(case,events,[],radio)
        self.assertEqual(result['failed'],'display-state')
        self.assertTrue(result['aliasConflict'])
        for wrong_case in [Case('cold',delay=5),Case('cold',other=True)]:
            with self.assertRaises(RuntimeError):
                stopped_case(wrong_case,events,[],radio)
        for bad in (events[:2]+events[3:],events[:3]+[self.events[4]]+events[3:]):
            with self.assertRaises(RuntimeError):
                stopped_case(case,bad,[],radio)

    def test_startup_stop_is_counted_only_with_matching_evidence(self):
        case=Case('soak',fault='late63',seconds=10)
        events=[s.split() for s in ('0 waiting','1 resources 0 15 363','10 start 1',
            '11000 decoder 158 1 1 1 0 0','11003 metrics protectedSetup - 1327 -1 1',
            '11046 stage 130','11046 stop open 130 1 0','11061 failure open')]
        radio='open 22 1\nopen 5900 2\nclosed 5900 8 0\nclosed 22 9 0\nfault late63 1 0\n'
        result=stopped_case(case,events,[],radio)
        self.assertEqual(result['failed'],'video-startup')
        self.assertEqual(result['stage'],130)
        for missing in (3,4,5):
            with self.assertRaises(RuntimeError):
                stopped_case(case,events[:missing]+events[missing+1:],[],radio)
        for broken in (radio.replace('late63','clean'),radio.replace('open 22','closed 22')):
            with self.assertRaises(RuntimeError):
                stopped_case(case,events,[],broken)

    def test_silent_ssh_replacement_requires_new_verified_connection(self):
        case=Case('ssh',2)
        events=self.events[:8]+[r.split() for r in (
            '510 arm-ssh 1','520 decoder 24 24 0 1 0 0','530 start 2',
            '7780 metrics protectedSetup silent 1095 -1 1','7782 stage 144',
            '7782 stop replace-1 144 2 1','7783 failure replace-1')]
        channel='open 22 20\nopen 5900 25\nclosed 22 510 0\nclosed 5900 515 0\n'
        self.assertEqual(stopped_case(case,events,self.positions,channel*2)['stage'],144)
        for short in (channel,'',channel*3):
            with self.assertRaises(RuntimeError):
                stopped_case(case,events,self.positions,short)
        with self.assertRaises(RuntimeError):
            stopped_case(case,events,[],channel*2)
        with self.assertRaises(RuntimeError):
            stopped_case(case,events[:10]+[self.events[4]]+events[10:],self.positions,channel*2)

    def test_no_input_claim_when_the_guest_stays_at_origin(self):
        events=self.events[:8]+[r.split() for r in (
            '505 fresh 2 70 10','510 point 2 1024 640 206 128',
            '3500 delayed 2 0 5 50','6500 delayed 2 0 1 96','9500 delayed 2 0 1 140',
            '12520 stale 2 0 1','12521 stop response -1 3 3',
            '12522 decoder 200 200 0 1 0 0','12525 failure response')]
        samples=self.positions+[(t,1024,640,0,0) for t in range(800,12300,500)]
        failure=stopped_case(Case('modes',2),events,samples,'')
        self.assertEqual(failure['failed'],'missed-first-move')
        self.assertFalse(failure['beforeInput'])
        for bad in (samples[:10],samples[:6]+samples[12:],samples+[(12100,1024,768,0,0)]):
            with self.assertRaisesRegex(RuntimeError,'guest-input-mismatch'):
                stopped_case(Case('modes',2),events,bad,'')

    def test_filter_console(self):
        feed=io.BytesIO(b'other output\nQA 1234567890000 point 0 20 10 4 5\nQA 1234567890000 /private/path\n')
        with tempfile.TemporaryDirectory() as tmp:
            events=[]
            event_lines(feed,Path(tmp)/'events',events)
            self.assertEqual(events,[['1234567890000','point','0','20','10','4','5']])


class SequenceTests(unittest.TestCase):
    def test_separate_pilot_failures_from_mixed_operations(self):
        records=[dict(phase='mixed',failed='silent-replacement'),dict(phase='cooldown'),
                 dict(phase='modes'),dict(phase='health'),dict(phase='mixed',failed='freshness')]
        self.assertEqual(matrix_results(records,QUOTAS)[-1][1:],(100,100,99,1))
        self.assertEqual(matrix_results(records[:-1],QUOTAS)[-1][1:],(100,100,100,0))
    def test_resume_partial_batch_preserves_every_quota(self):
        completed=Counter(modes=250,resize=54)
        jobs=list(pending(255,completed))
        self.assertEqual(jobs[0],('resize',2,(Case('resize',2),)))
        for phase,count,_ in jobs:
            completed[phase]+=count
        self.assertEqual(completed,QUOTAS)
        self.assertEqual(list(pending(255,completed)),[])
        completed['modes']+=1
        with self.assertRaises(RuntimeError):
            list(pending(255,completed))

    def test_declaring_a_freeze_requires_stalled_presentations(self):
        rows=[r.split() for r in ('3000 delayed 1 3 0 26','6000 delayed 1 3 0 26',
              '9000 delayed 1 3 0 26','12000 stale 1 3 0','12001 surface retired 26 0 83 11988')]
        self.assertTrue(confirmed_freeze(rows))
        self.assertFalse(confirmed_freeze(rows[:-1]))
        rows[2][5]='64'
        self.assertFalse(confirmed_freeze(rows))

    def test_exact_plan_and_directions(self):
        jobs=overnight(255)
        self.assertEqual(jobs,overnight(255))
        self.assertNotEqual(jobs,overnight(256))
        totals=Counter()
        for category,count,group in jobs:
            totals[category]+=count
            if category=='modes':
                self.assertEqual(count%2,0)
            if len(group)==2:
                self.assertEqual(group[0],Case('standardVirtual',2))
                self.assertEqual(count,1)
        self.assertEqual(totals,QUOTAS)
        self.assertEqual(sum(totals.values()),1000)

    def test_pilot_gate(self):
        rows=[dict(phase=p,**asdict(c)) for p,_,groups in phases() for group in groups for c in group]
        gate(rows,3600)
        for bad,t in [(rows,3599.99),(rows[:-1],3600),(rows[1:],4500)]:
            with self.assertRaises(RuntimeError):
                gate(bad,t)
        rows[0]['failed']='response'
        with self.assertRaises(RuntimeError):
            gate(rows,3600)
        rows.insert(0,dict(rows[0],failed=None))
        with self.assertRaises(RuntimeError):
            gate(rows,3600)
        rows[1].update(failed='freshness',beforeInput=True)
        gate(rows,3600)

    def test_percentiles(self):
        self.assertEqual(stats([]),{})
        self.assertEqual(stats(range(1,101)),dict(n=100,median=50,p95=95,worst=100))


if __name__=='__main__':
    unittest.main()
