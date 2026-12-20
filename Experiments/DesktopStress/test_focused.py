"""Offline coverage for the standalone physical verification run."""
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import Mock

from driver import Case, verify_first_receipt, verify_switch_moves
from focused import mixed, run, targeted


class FocusedTests(unittest.TestCase):
    def setUp(self):
        folder = TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.driver = Mock(output=Path(folder.name))
        self.driver.run.return_value = {'points': 2}

    def test_original_shapes_and_restoration(self):
        run(self.driver, False, 2)
        cases = [call.args[1] for call in self.driver.run.call_args_list]
        self.assertEqual(cases, [Case('modes', 10), Case('ssh', 2), Case('mixed', 4)] * 2)
        self.assertEqual(self.driver.restored.call_count, 6)
        self.driver.close.assert_called_once()

    def test_late_first_needs_current_receipt_before_input(self):
        events = [line.split() for line in (
            '0 start 1', '50 stamp submitted', '1305 firstReceipt 0 2 1',
            '1600 firstReceipt 3 3 0', '2750 firstReceipt 3 3 1',
            '2751 connected 1', '3000 point 0')]
        radio = 'open 22 1\nopen 5900 2\nclosed 5900 4000 0\nclosed 22 4100 0'
        verify_first_receipt(events, radio)
        for bad in ('2700 firstReceipt 2 3 1', '2700 firstReceipt 3 3 0'):
            with self.assertRaisesRegex(RuntimeError, 'missing-current-receipt'):
                verify_first_receipt(events[:4] + [bad.split()] + events[5:], radio)
        for bad in ('1350 motionWrite 1', '1350 point 0', '1350 standard', '1350 refresh 0'):
            with self.assertRaisesRegex(RuntimeError, 'unsafe-first-recovery'):
                verify_first_receipt(events[:3] + [bad.split()] + events[3:], radio)
        with self.assertRaisesRegex(RuntimeError, 'incorrect-first-session'):
            verify_first_receipt(events, radio + '\n' + radio)

    def test_reused_and_replaced_ssh_need_the_first_move_on_return_to_virtual(self):
        for mode, owner in [('modes', 'reuse'), ('ssh', 'fresh')]:
            case = Case(mode, 2)
            events = []
            for leg in range(3):
                if leg:
                    events.append(f'0 ready {leg} 4000 {owner}'.split())
                events.append(f'1 fresh {leg}'.split())
                for quadrant in (0, 3):
                    events.extend(['2 motionWrite 1'.split(), f'3 point {leg}'.split(),
                                   f'4 response {leg} {quadrant}'.split()])
            verify_switch_moves(case, events)
            # The guest may still show fresh video at (0,0) after a local
            # write. Even a successful second write cannot rescue this case.
            for bad in (events[:-4], events[:-6] + events[-5:],
                        events[:-6] + ['2 motionWrite 0'.split()] + events[-5:],
                        events[:-4] + events[-6:], events[:-4] + events[-3:]):
                with self.assertRaisesRegex(RuntimeError, 'unverified-switch-move'):
                    verify_switch_moves(case, bad)
            with self.assertRaisesRegex(RuntimeError, 'unverified-switch-move'):
                verify_switch_moves(Case('ssh' if mode == 'modes' else 'modes', 2), events)

    def test_complete_the_active_launch_after_thirty_minutes(self):
        calls = iter([0, *range(160, 2080, 160)])
        run(self.driver, True, clock=lambda: next(calls))
        self.assertEqual(self.driver.restored.call_count, 12)
        self.assertEqual([c.args[1] for c in self.driver.run.call_args_list],
                         [*mixed(), *targeted()[:2]])
        self.driver.close.assert_called_once()

    def test_keep_failed_case_and_stop(self):
        self.driver.run.return_value = {'failed': 'video-startup', 'stage': 130}
        with self.assertRaisesRegex(RuntimeError, 'workload-failed'):
            run(self.driver, True)
        row = json.loads((self.driver.output / 'results.jsonl').read_text())
        self.assertEqual(row['stage'], 130)
        self.driver.restored.assert_called_once()
        self.driver.close.assert_called_once()
