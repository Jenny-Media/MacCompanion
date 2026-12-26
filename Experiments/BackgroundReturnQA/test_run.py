"""Exercise optional evidence without touching a simulator."""
from contextlib import redirect_stderr
import io
from pathlib import Path
import subprocess
import unittest
from unittest.mock import patch

import run


class ScreenshotTests(unittest.TestCase):
    def test_default_skips_all_devices(self):
        for model in (run.DUO, 'iPhone'):
            self.assertIsNone(run.screenshot_options(model, False, None))

    def test_duo_skips_unspecified_display(self):
        with redirect_stderr(io.StringIO()) as warning:
            self.assertIsNone(run.screenshot_options('com.apple.CoreSimulator.SimDeviceType.iPhone-Duo', True, None))
        self.assertIn('--display', warning.getvalue())

    def test_capture_arguments(self):
        for model, display, flags in ((run.DUO, 1, ['--display=1']), ('iPhone', None, [])):
            with patch.object(run, 'sim') as sim:
                run.capture('device', Path('Vn30.png'), run.screenshot_options(model, True, display))
                sim.assert_called_once_with('io', 'device', 'screenshot', *flags, 'Vn30.png')

    def test_capture_failures_warn_and_continue(self):
        for error in (subprocess.CalledProcessError(22, 'simctl'), subprocess.TimeoutExpired('simctl', 30), OSError()):
            with patch.object(run, 'sim', side_effect=error), redirect_stderr(io.StringIO()) as warning:
                run.capture('device', Path('Vn30.png'), ())
            self.assertIn('Skipping Vn30.png', warning.getvalue())
