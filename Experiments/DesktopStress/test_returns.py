"""Offline checks for the USB app-switch evaluator."""
import unittest

from returns import verify_return


class BackgroundReturnTests(unittest.TestCase):
    def setUp(self):
        self.log = ('open 22 9000\nopen 5900 9100\nclosed 5900 11300 0\n'
                    'test-closed-idle 17300\nclosed 22 17300 0\nopen 22 41005\n'
                    'open 5900 41040\nclosed 5900 45700 0\nclosed 22 45800 0')
        self.events = ('11000 background 1 0 0\n41000 window 0 0 1\n41000 back 30000 0 1 1 1\n'
                       '41050 drained 1 -1 0\n44000 presentedAgain 3000 5\n44200 fresh 1 200 7\n'
                       '44300 point 1 1024 640 205 128\n44800 point 1 1024 640 820 512\n'
                       '45200 recovered 2 2 0\n45900 done')
        self.positions = [(44320,1024,640,205,128), (44820,1024,640,820,512)]

    def check(self, policy='drop'):
        return verify_return([line.split() for line in self.events.splitlines()],
                             self.log, self.positions, policy, 30)

    def test_fresh_login_only_once_after_idle_loss(self):
        self.assertEqual(self.check()['sshConnections'], 2)
        self.log += '\nopen 22 49000'
        with self.assertRaisesRegex(RuntimeError, 'ssh-count'):
            self.check()

    def test_idle_fault_must_actually_happen_in_background(self):
        self.log = self.log.replace('17300', '41001')
        with self.assertRaisesRegex(RuntimeError, 'idle-fault'):
            self.check()

    def test_stale_guest_points_do_not_count(self):
        self.positions[0] = (9300, *self.positions[0][1:])
        with self.assertRaisesRegex(RuntimeError, 'movement-missing'):
            self.check()

    def test_source_loss_requires_video_release_before_foreground(self):
        self.log = ('open 22 9000\nopen 5900 9100\nclosed 5900 20200 0\n'
                    'open 5900 41040\nclosed 5900 45700 0\nclosed 22 45800 0')
        self.events = (self.events.replace('background 1 0 0', 'background 1 0 1\n19000 closeWindow')
                       .replace('window 0 0 1', 'window 1 174 1')
                       .replace('recovered 2 2 0', 'recovered 1 1 1'))
        self.assertEqual(self.check('close')['desktopConnections'], 2)
        self.log = self.log.replace('20200', '41010')
        with self.assertRaisesRegex(RuntimeError, 'released-in-background'):
            self.check('close')

    def test_pip_requires_background_frames_and_new_inline_receipt(self):
        self.log = 'open 22 9000\nopen 5900 9100\nclosed 5900 45700 0'
        self.events = (self.events.replace('background 1 0 0', 'background 1 0 1')
                       .replace('window 0 0 1', 'window 1 550 1').replace('drained 1', 'drained 0')
                       .replace('recovered 2 2 0', 'recovered 1 1 1'))
        self.assertEqual(self.check('saved')['pipFrames'], 550)
        for expected, wrong in [('550','0'), ('fresh 1','fresh 0'), ('window 1 550 1','window 1 550 0')]:
            original = self.events
            self.events = self.events.replace(expected, wrong)
            with self.assertRaises(RuntimeError):
                self.check('pip')
            self.events = original
