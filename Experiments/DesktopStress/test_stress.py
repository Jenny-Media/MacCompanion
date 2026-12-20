"""Pure offline tests. No phone, guest, signing assets or sockets required."""
from collections import Counter
from dataclasses import asdict
import io
import json
from types import SimpleNamespace
from pathlib import Path
import tempfile
import unittest
from unittest.mock import Mock, patch

from driver import Case, control_sessions, event_lines, stopped_case, injection, run_workloads, streams_closed, verify, verify_redraw, verify_soak
from relay import Impairment, Relay
from report import matrix_results
from suite import (FAULTS, QUOTAS, STARTS, starts, Suite, check_build, checked_pilot, confirmed_freeze,
                   gate, overnight, pending, phases, stats, summary)


def video(stream, number):
    return b'\x80\x64' + number.to_bytes(2,'big') + bytes(4) + stream.to_bytes(4,'big')


class RelayTests(unittest.TestCase):
    def test_initial_delay_holds_incoming_media_until_udp_ready_plus_2200ms(self):
        rule=Impairment('delay2200')
        sent=[]
        send=lambda port,data: sent.append((port,data))
        for i in range(20):
            self.assertTrue(rule.intercept(5900+i%2,video(1,i),1))
        rule.release_opening(10,send)
        rule.started=10
        rule.release_opening(12.19,send)
        self.assertFalse(sent)
        rule.release_opening(12.21,send)
        self.assertTrue(rule.intercept(5900,video(1,20),12.22))
        rule.release_opening(12.23,send)
        self.assertEqual(sent,[(5900+i%2,video(1,i)) for i in range(21)])
        self.assertEqual(rule.released,21)
        self.assertFalse(rule.intercept(5900,video(1,21),13))
        self.assertFalse(Impairment('clean').intercept(5900,video(1,22),13))
        silent=Impairment('silent')
        self.assertTrue(silent.intercept(5902,b'audio',1))
        self.assertFalse(silent.opening)
        self.assertEqual(silent.dropped,1)

    def test_startup_plan_has_real_mirror_and_independent_reopens(self):
        jobs=list(starts())
        self.assertEqual(len(jobs),100)
        self.assertEqual(Counter(name for name,_ in jobs),STARTS)
        self.assertEqual(Counter(c.mode for name,c in jobs if name=='delayed'),
                         {'cold':10,'coldMirror':10})
        self.assertTrue(all(jobs[i-1]==('virtual',Case('cold')) for i,(k,c) in enumerate(jobs)
                            if k=='reopen'))
        self.assertEqual([c.fault for k,c in jobs if k=='blocked'],['silent']*10)

    def test_overlapping_greeting_reports_one_window_at_last_close(self):
        with tempfile.TemporaryDirectory() as tmp, patch('relay.threading.Thread') as thread, \
                patch('relay.socket.socket', side_effect=OSError), patch('sys.stdout', new_callable=io.StringIO) as output:
            root = Path(tmp)
            (root/'mode').write_text('rate20')
            relay = Relay(SimpleNamespace(root=root, settings={'phone':'phone'}))
            listener = Mock()
            listener.accept.return_value = (io.BytesIO(), ('phone',0))
            relay.accept(listener,5900)
            original = thread.call_args.kwargs['args']
            listener.accept.return_value = (io.BytesIO(), ('phone',0))
            relay.accept(listener,5900)
            greeting = thread.call_args.kwargs['args']
            self.assertIs(greeting[2], original[2])
            relay.pipe(*greeting)
            self.assertNotIn('fault ',output.getvalue())
            relay.rule.video(video(1,0))
            for i in range(700):
                relay.rule.video(video(2,i))
            relay.pipe(*original)
            self.assertEqual(output.getvalue().count('fault rate20 0 11'),1)
            self.assertTrue(streams_closed(output.getvalue()))
            self.assertEqual(control_sessions(output.getvalue()),1)
            relay.accept(listener,5900)
            self.assertIsNot(relay.rule,original[2])
            self.assertEqual(relay.rule.dropped,0)

    def test_final_loss_stays_on_current_replacement(self):
        rule = Impairment('finalLoss')
        rule.video(video(1,0))
        for i in range(700):
            self.assertTrue(rule.video(video(2,i)))
        with patch('builtins.print') as logs:
            rule.begin_final_loss()
            for i in range(700,1400):
                rule.begin_final_loss()
                self.assertTrue(rule.video(video(1,i)))
                rule.video(video(2,i))
        self.assertEqual(rule.dropped,11)
        self.assertEqual([c.args[0] for c in logs.call_args_list], ['final-window','final-drop'])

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

    def test_redraw_requires_new_receipt_without_input_or_second_session(self):
        events=[s.split() for s in ('0 start 1','1 connected 1','2 withheld 6','3 withheld 7',
                                    '4 renderFence 5','5 renderReceipt 18','6 point 1')]
        verify_redraw(events)
        verify_redraw(events[:3]+[events[4],events[3]]+events[5:])
        with self.assertRaisesRegex(RuntimeError,'missing-render-recovery'):
            verify_redraw(events[:3]+events[4:6]+[events[3]]+events[6:])
        for item in ('4 start 2','4 point 1','4 motionWrite 1','4 refresh 0'):
            with self.assertRaisesRegex(RuntimeError,'invalid-render-recovery'):
                verify_redraw(events[:5]+[item.split()]+events[5:])
        for item in ('5 renderReceipt 5','5 renderReceipt 7'):
            with self.assertRaisesRegex(RuntimeError,'invalid-render-recovery'):
                verify_redraw(events[:5]+[item.split()]+events[6:])
        with self.assertRaisesRegex(RuntimeError,'invalid-render-recovery'):
            verify_redraw(events[:-1])

    def test_silent_launch_requires_real_udp_and_verified_automatic_handoff(self):
        events=self.events[:-3]+[e.split() for e in ('490 start 1','491 connected 1',
            '492 metrics standard silent 900 -1 2','493 standardReady 0 4500','494 standardPass 0')]+self.events[-2:]
        radio='open 22 1\nopen 5900 2\nfault silent 0 100\nclosed 5900 20 0\nclosed 22 21 0'
        case=Case('silentVirtual',fault='silent')
        self.assertEqual(verify(case,events,self.positions,radio)['fallbacks'],1)
        for missing in ('start','metrics','connected','standardReady','standardPass'):
            with self.assertRaises(RuntimeError):
                verify(case,[e for e in events if e[1]!=missing],self.positions,radio)
        with self.assertRaisesRegex(RuntimeError,'missing-fault'):
            verify(case,events,self.positions,radio.replace('0 100','0 0'))

    def test_full_hour_requires_two_motion_periods_and_quiet_middle(self):
        case=Case('soak',seconds=3600)
        events=[e.split() for e in ('0 start 1','1 connected 1','2 initial','3 soakBegin 3600 1')]
        for i in range(1,361):
            ms=i*10000
            if i in (120,240):
                events.append(f'{ms+3} segment {i//120} {ms}'.split())
            if i in (5,310):
                events.append(f'{ms} point {i} 1024 640 201 128'.split())
            events.append(f'{ms+3} tick {i} {i+1} {ms} {ms}'.split())
        events += [e.split() for e in ('3600004 endBaseline 3600001 361 0',
                                       '3600254 tick 361 362 3600251 3600250',
                                       '3600255 soaked 3600 3600252 362 1')]
        verify_soak(case,events,'')
        with self.assertRaisesRegex(RuntimeError,'segment-input'):
            verify_soak(case,events[:-1]+[['1810000','point'],events[-1]],'')
        for name in ('point','segment'):
            with self.assertRaises(RuntimeError):
                verify_soak(case,[e for e in events if e[1]!=name],'')

    def test_soak_requires_full_live_interval_and_recent_final_marker(self):
        case = Case('soak',seconds=10)
        events = self.events[:2]+[e.split() for e in ('2 start 1','3 connected 1')]+self.events[2:8]
        events += [e.split() for e in ('500 soakBegin 10 3','8000 tick 1 30 7500 7200',
                '10500 endBaseline 10000 43 1','10750 tick 2 45 10250 10249','10751 soaked 10 10251 45 2',
                '10752 surface retired 45 1 400 2','10753 decoder 45 45 0 1 0 0',
                '10754 metal 46 45 0 0 1 45 0 0 1 1','10760 done')]
        radio = 'open 22 1\nopen 5900 2\nclosed 5900 10755 0\nclosed 22 10756 0'
        self.assertEqual(verify(case,events,self.positions,radio)['points'],2)
        for kind in ('surface','decoder','metal'):
            with self.assertRaisesRegex(RuntimeError,'missing-soak-teardown'):
                verify(case,[e for e in events if e[1]!=kind],self.positions,radio)
        with self.assertRaisesRegex(RuntimeError,'missing-soak-teardown'):
            verify(case,events,self.positions,'')
        for event in ('9600 ended','9600 surface retired 45 1 400 2','9600 decoder 45 45 0 1 0 0'):
            with self.assertRaisesRegex(RuntimeError,'soak-interrupted'):
                verify(case,events[:-6]+[event.split()]+events[-6:],self.positions,'')
        with self.assertRaisesRegex(RuntimeError,'soak-duration'):
            verify(Case('soak',seconds=1800),events,self.positions,'')
        for row in ('10750 tick 2 45 10250 9800','10750 tick 2 30 10250 10249'):
            with self.assertRaisesRegex(RuntimeError,'soak-stale'):
                verify(case,events[:-6]+[row.split()]+events[-5:],self.positions,'')

    def test_last_poll_cannot_credit_picture_frozen_before_deadline(self):
        case = Case('soak',seconds=10)
        start = [e.split() for e in ('0 start 1','1 connected 1','2 initial','3 soakBegin 10 1',
                                     '7503 tick 1 30 7500 7300')]
        # The 9.99 s frame is first observed at 10.13 s. A later poll of
        # the same pixels cannot establish a post-deadline presentation.
        finish = [e.split() for e in ('10383 tick 2 45 10380 10379','10384 soaked 10 10381 45 2')]
        with self.assertRaisesRegex(RuntimeError,'soak-incomplete'):
            verify_soak(case,start+finish,'')
        for row in ('9993 endBaseline 9990 44 1', '10133 endBaseline 10130 45 1',
                    '10133 endBaseline 10130 44 2', '10383 endBaseline 10380 44 1'):
            with self.assertRaisesRegex(RuntimeError,'soak-stale'):
                verify_soak(case,start+[row.split()]+finish,'')
        verify_soak(case,start+['10133 endBaseline 10130 44 1'.split()]+finish,'')

    def test_soak30_motion_is_independent_of_output_name(self):
        for label, name, expected in (('quiet-check','soak30',True),('smoke','soak30',True),
                                      ('quiet-check','cold',False)):
            driver = Mock()
            driver.run.return_value = {}
            driver.start.side_effect = lambda: self.assertIs(driver.motion, expected)
            with patch('builtins.print'):
                run_workloads(driver,label,[name])
            driver.start.assert_called_once()
            if name=='soak30':
                driver.run.assert_called_once_with(label+'0',Case('soak',fault='finalLoss',seconds=1800),permit=False)

    def test_thirty_minute_segments_require_late_loss_and_quiet_input(self):
        case = Case('soak',seconds=1800,fault='finalLoss')
        events = [e.split() for e in ('0 start 1','1 connected 1','2 initial','3 soakBegin 1800 1')]
        for i in range(1,241):
            ms = i*7500
            if i in (80,160):
                events.append(f'{ms+3} segment {i//80} {ms}'.split())
            if i==190:
                events.extend([f'{ms} point 188 1024 640 201 128'.split(),
                               f'{ms+75} response 188 0 75 1'.split()])
            events.append(f'{ms+3} tick {i} {i+1} {ms} {ms}'.split())
        events += [e.split() for e in ('1800004 endBaseline 1800001 241 0',
                                        '1800254 tick 241 242 1800251 1800250',
                                        '1800255 soaked 1800 1800252 242 1')]
        radio = 'final-window 1200300\nfinal-drop 1201600\nfault finalLoss 0 11'
        samples = [(1425025,1024,640,201,128)]
        verify_soak(case,events,radio,samples)
        for bad in (radio.replace('1200300','300'),radio.replace('1201600','300'),
                    radio.replace('final-drop 1201600\n',''),radio.replace('0 11','11 0')):
            with self.assertRaisesRegex(RuntimeError,'wrong-loss-window'):
                verify_soak(case,events,bad,samples)
        with self.assertRaisesRegex(RuntimeError,'segment-input'):
            verify_soak(case,events[:-1]+[['810000','point'],events[-1]],radio,samples)
        with self.assertRaisesRegex(RuntimeError,'missing-post-loss-response'):
            verify_soak(case,events,radio,[])
        early = [e if e[1] not in ('point','response') else [str(int(e[0])-224155), *e[1:]] for e in events]
        with self.assertRaisesRegex(RuntimeError,'missing-post-loss-response'):
            verify_soak(case,early,radio,[(1200900,1024,640,201,128)])

    def test_soak30_counts_early_failures_and_checks_restore(self):
        case = Case('soak',seconds=1800,fault='finalLoss')
        radio = 'open 22 1\nopen 5900 2\nclosed 5900 13000 0\nclosed 22 13001 0\nfault finalLoss 0 0'
        for events, samples, reason in (
            (self.events[:2]+[e.split() for e in ('1000 decoder 158 1 1 1 0 0',
                '1003 metrics protectedSetup - 527 -1 1','1100 stage 130',
                '1101 stop open 130 1 0','1103 failure open')], [], 'video-startup'),
            (self.events[:3]+[e.split() for e in ('12400 stationary 0 11 25 1024 640',
                '12401 stop freeze -1 1 1','12402 decoder 200 2 1 1 0 0','12403 failure freeze')],
                [(12340,1024,640,0,0)],'freeze'),
            (self.events[:7]+[e.split() for e in ('12400 stale 0 3 0','12401 stop response -1 1 1',
                '12402 decoder 200 2 1 1 0 0','12403 failure response')], self.positions, 'response')):
            result = stopped_case(case,events,samples,radio)
            self.assertEqual((result['failed'],result['affected']),(reason,0))
            with self.assertRaisesRegex(RuntimeError,'missing-fault'):
                stopped_case(case,events,samples,radio.split('fault')[0])
            with self.assertRaisesRegex(RuntimeError,'missing-fault'):
                injection(case,radio)
            driver = Mock()
            driver.run.return_value = result
            with patch('builtins.print'), self.assertRaisesRegex(RuntimeError,'workload-failed'):
                run_workloads(driver,'test',['soak30','cold'])
            driver.run.assert_called_once()
            driver.restored.assert_called_once()
            driver.close.assert_called_once()

    def test_soak_classifies_only_confirmed_recovery_exhaustion(self):
        case = Case('soak',fault='late64',seconds=10)
        events = self.events[:2]+[e.split() for e in ('2 start 1','3 connected 1',
            '4 metrics highPerformance - 1 2 1')]+self.events[2:8]+[e.split() for e in (
            '500 soakBegin 10 4','600 refresh 0 4','1300 refresh 1 4','2700 refresh 1 4',
            '4800 exhausted','4801 decoder 200 4 1 1 0 0','4802 surface retired 4 0 0 1',
            '4803 metal 5 5 0 0 0 4 1 0 1 1','4810 stop soak 142 1 1','4811 failure soak')]
        samples = self.positions+[(4750,1024,640,819,512)]
        radio = 'open 22 1\nopen 5900 2\nclosed 5900 4801 0\nclosed 22 4802 0\nfault late64 1 0'
        result = stopped_case(case,events,samples,radio)
        self.assertEqual((result['failed'],result['affected'],result['stage']),('video-exhausted',1,142))
        for missing in ('refresh','exhausted','initial','decoder','metal','surface','soakBegin','response'):
            with self.assertRaises(RuntimeError):
                stopped_case(case,[e for e in events if e[1]!=missing],samples,radio)
        for bad in (radio.replace('late64 1','late64 0'),radio.replace('closed 22','lost 22')):
            with self.assertRaises(RuntimeError):
                stopped_case(case,events,samples,bad)
        with self.assertRaisesRegex(RuntimeError,'wrong-layout'):
            stopped_case(case,events,self.positions,radio)
        with self.assertRaisesRegex(RuntimeError,'input-after-freeze'):
            stopped_case(case,events[:-2]+['4804 motionWrite 1'.split()]+events[-2:],samples,radio)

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
        with_probe = channel + channel.replace('closed 22 510 0',
            'open 5900 100\nclosed 5900 200 1\nclosed 22 510 0')
        self.assertEqual(stopped_case(case,events,self.positions,with_probe)['stage'],144)
        with self.assertRaisesRegex(RuntimeError,'unverified-replacement-stop'):
            stopped_case(case,events,self.positions,with_probe.replace('200 1','200 0'))
        with self.assertRaisesRegex(RuntimeError,'unverified-replacement-stop'):
            stopped_case(case,events,self.positions,with_probe.replace('200 1','200 1\nopen 5900 210\nclosed 5900 240 1'))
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
        # A regular 550 ms observer can span <10 seconds after trimming.
        short=[r[:] for r in events]
        short[-4][0]='11763'
        observed=self.positions+[(t,1024,640,0,0) for t in range(583,11764,550)]
        self.assertEqual(stopped_case(Case('modes',2),short,observed,'')['failed'],'missed-first-move')
        for bad in (observed[:-3],observed[:2]+[(583,1024,640,112,135)]+observed[3:]):
            with self.assertRaisesRegex(RuntimeError,'guest-input-mismatch'):
                stopped_case(Case('modes',2),short,bad,'')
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
    def test_mixed_resume_consumes_real_second_replacement_failure_once(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            prior, current = root/'prior', root/'current'
            identity = dict(binarySHA256='a'*64,transportPackageSHA256='b'*64)
            sources = {key:'same' for key in ('Phone.swift','Marker.m','build.py','Target.swift','lab.py','relay.py')}
            for path in (prior,current):
                path.mkdir()
                (path/'manifest.json').write_text(json.dumps(dict(seed=255,build=identity,sources=sources)))
            driver = Mock(output=prior)
            driver.lab.root = root
            suite = Suite(driver,255)
            suite.elapsed = Mock(return_value=2410)
            first = Case('mixed',4)
            driver.run.return_value = dict(**asdict(first),points=10,responseMS=[],changeMS=[],opened=1,peakMiB=5)
            suite.group('mixed',(first,))
            (prior/'0001-mixed.events').write_text('QA 1 done\n')
            events = [['10','waiting',identity['binarySHA256']]] + EvidenceTests.events[1:8]
            events += [e.split() for e in (
                '520 arm-ssh 1','535 start 2','770 connected 2','780 ready 1 244 fresh 2048 1536 2',
                '820 fresh 1 40 2','840 point 1 1024 768 205 153','910 response 1 0 70 2',
                '1060 point 1 1024 768 820 614','1150 response 1 3 90 0','1170 pass 1 8 0',
                '1420 arm-ssh 2','1430 decoder 24 24 0 1 0 0','1450 start 3',
                '8800 metrics protectedSetup silent 1095 -1 1','8801 stage 144',
                '8802 stop replace-2 144 3 2','8803 failure replace-2')]
            samples = EvidenceTests.positions+[(864,1024,768,205,153),(1085,1024,768,820,614),
                                               (9000,1024,768,0,0),(9600,1024,768,0,0)]
            radio = ('open 22 20\nopen 5900 25\nclosed 5900 510 0\nclosed 22 515 0\n'
                     'open 22 521\nopen 5900 530\nclosed 5900 1425 0\nclosed 22 1430 0\n'
                     'open 22 1460\nopen 5900 1500\nopen 5900 3090\nclosed 5900 3100 1\n'
                     'closed 5900 8790 0\nclosed 22 8795 0\n')
            (prior/'0002-mixed.events').write_text(''.join('QA '+' '.join(e)+'\n' for e in events))
            (prior/'relay.log').write_text(radio)
            (prior/'positions').write_text(''.join(' '.join(map(str,p))+'\n' for p in samples))
            case = Case('ssh',2)
            driver.run.return_value = stopped_case(case,events,samples,radio)
            suite.elapsed.return_value = 2420
            with self.assertRaisesRegex(RuntimeError,'mixed-ssh-interrupted') as failure:
                suite.group('mixed',(case,))
            suite.status('stopped',str(failure.exception))
            driver.output = current
            resumed = Suite(driver,255)
            # A missing overlap close must invalidate the persisted evidence.
            (prior/'relay.log').write_text(radio.replace('closed 5900 3100 1\n',''))
            with self.assertRaisesRegex(RuntimeError,'unexpected-stop'):
                resumed.resume_mixed('prior')
            (prior/'relay.log').write_text(radio)
            for truncated in (samples[:-2],samples[:-1],[],samples[:-2]+[(8794,1024,768,0,0),samples[-1]]):
                (prior/'positions').write_text(''.join(' '.join(map(str,p))+'\n' for p in truncated))
                with self.assertRaisesRegex(RuntimeError,'previous-layout-not-restored'):
                    resumed.resume_mixed('prior')
            (prior/'positions').write_text(''.join(' '.join(map(str,p))+'\n' for p in samples))
            self.assertEqual(resumed.resume_mixed('prior'),2420)
            self.assertEqual(resumed.rows,suite.rows)
            self.assertEqual(resumed.rows[-1]['failed'],'silent-replacement')
            self.assertEqual(json.loads((current/'checkpoint.json').read_text())['creditedSeconds'],2400)
            self.assertFalse(resumed.reliable)
            for r in suite.rows:
                name = r['tag']+'.events'
                self.assertEqual((current/name).read_bytes(),(prior/name).read_bytes())
            # A second real interruption after one more completed group.
            resumed.elapsed = Mock(return_value=2450)
            driver.run.return_value = suite.rows[0].copy()
            resumed.group('mixed',(first,))
            (current/'0003-mixed.events').write_bytes((prior/'0001-mixed.events').read_bytes())
            (current/'0004-mixed.events').write_bytes((prior/'0002-mixed.events').read_bytes())
            for name in ('relay.log','positions'):
                (current/name).write_bytes((prior/name).read_bytes())
            driver.run.return_value = stopped_case(case,events,samples,radio)
            resumed.elapsed.return_value = 2460
            with self.assertRaisesRegex(RuntimeError,'mixed-ssh-interrupted') as failure:
                resumed.group('mixed',(case,))
            resumed.status('stopped',str(failure.exception))
            final = root/'final'
            final.mkdir()
            (final/'manifest.json').write_bytes((current/'manifest.json').read_bytes())
            driver.output = final
            third = Suite(driver,255)
            self.assertEqual(third.resume_mixed('current'),2460)
            self.assertEqual([r['tag'] for r in third.rows if r.get('failed')],['0002-mixed','0004-mixed'])
            self.assertEqual(len(list(final.glob('*.events'))),4)

    def test_resume_requires_same_build_and_transport(self):
        identity = dict(binarySHA256='a'*64,transportPackageSHA256='b'*64)
        check_build(dict(build=identity),dict(build=identity))
        for prior in ({}, *(dict(build={**identity,key:'c'*64}) for key in identity)):
            with self.assertRaisesRegex(RuntimeError,'changed-qa-build'):
                check_build(prior,dict(build=identity))

    def test_resume_matrix_preserves_pilot_wait_and_setup_retry(self):
        def success(phase, case):
            return dict(phase=phase,end=3585,points=2,responseMS=[],changeMS=[],opened=1,peakMiB=5,**asdict(case))
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            prior, current = root/'prior', root/'current'
            prior.mkdir()
            current.mkdir()
            pilot = [success(p,c) for p,_,groups in phases() for group in groups for c in group]
            records = pilot.copy()
            totals = Counter()
            for phase,count,cases in overnight(255):
                if len(cases)==2:
                    records.append(dict(success('setup-failure',cases[0]),failed='interrupted-standard'))
                    records.append(success('health',Case('cold')))
                records.extend(success(phase,c) for c in cases)
                totals[phase]+=count
                if len(cases)==2:
                    break
            evidence = dict(summary=summary(pilot),elapsed=3600)
            sources = {key:'same' for key in ('Phone.swift','Marker.m','build.py','Target.swift','lab.py','relay.py')}
            meta = dict(build=dict(binarySHA256='a'*64,transportPackageSHA256='b'*64),
                        seed=255,planned=[],sources=sources)
            state = dict(state='stopped',pilotVerified=True,reason='guest-input-mismatch',tag='unconfirmed',
                         completed=len(records),elapsed=4200,overnightScenarios=totals)
            (prior/'results.jsonl').write_text(''.join(json.dumps(r)+'\n' for r in records))
            (prior/'unconfirmed.events').write_text('QA 999 done\n')
            for name,data in [('pilot',evidence),('status',state),('manifest',meta)]:
                (prior/(name+'.json')).write_text(json.dumps(data))
            driver = SimpleNamespace(output=current,lab=SimpleNamespace(root=root))
            (current/'manifest.json').write_text(json.dumps(dict(meta,build={})))
            for resume in (Suite.resume_mixed,Suite.resume_matrix):
                with self.assertRaisesRegex(RuntimeError,'changed-qa-build'):
                    resume(Suite(driver,255),'prior')
            (current/'manifest.json').write_text(json.dumps(dict(meta,sources={**sources,'Target.swift':'changed'})))
            for resume in (Suite.resume_mixed,Suite.resume_matrix):
                with self.assertRaisesRegex(RuntimeError,'changed-qa-inputs'):
                    resume(Suite(driver,255),'prior')
            (current/'manifest.json').write_text(json.dumps(meta))
            suite = Suite(driver,255)
            suite.resume_matrix('prior')
            self.assertEqual(suite.totals,totals)
            self.assertEqual(suite.totals['recovery'],51)
            self.assertEqual(next(pending(255,suite.totals))[2][-1].delay,5)
            self.assertEqual(json.loads((current/'pilot.json').read_text()),evidence)

    def test_resume_credits_verified_wait_after_last_pilot_case(self):
        rows = [dict(phase=p,end=3585,points=2,responseMS=[],changeMS=[],opened=1,peakMiB=5,**asdict(c))
                for p,_,groups in phases() for group in groups for c in group]
        evidence = dict(summary=summary(rows),elapsed=3600)
        checked_pilot(rows,evidence,3650)
        with self.assertRaisesRegex(RuntimeError,'short-pilot'):
            checked_pilot(rows,dict(evidence,elapsed=3585),3650)
        with self.assertRaisesRegex(RuntimeError,'invalid-pilot-time'):
            checked_pilot(rows,evidence,3590)

    def test_recovery_setup_failure_preserved_outside_scheduled_quota(self):
        with tempfile.TemporaryDirectory() as tmp:
            driver = Mock(output=Path(tmp))
            suite = Suite(driver,255)
            setup = Case('standardVirtual',2)
            pair = (setup,Case('cold',delay=1))
            good = dict(points=2,responseMS=[],changeMS=[],opened=1,peakMiB=5)
            driver.run.side_effect = [
                dict(**asdict(Case('modes')),**good),
                dict(**asdict(setup),failed='interrupted-standard',beforeInput=True),
                dict(**asdict(Case('cold')),**good),
                *(dict(**asdict(c),**good) for c in pair)]
            suite.group('modes',(Case('modes'),))
            suite.group('recovery',pair)
            suite.group('health',(Case('cold'),))
            suite.group('recovery',pair)
            rows = [json.loads(r) for r in (driver.output/'results.jsonl').read_text().splitlines()]
            self.assertEqual([r['phase'] for r in rows],
                             ['modes','setup-failure','health','recovery','recovery'])
            self.assertEqual(matrix_results(rows,{'recovery':1})[2][3:],(1,0))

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
