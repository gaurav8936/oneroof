"""ONR-52 review · the battery's size verdict (judge_sizes) on recorded and made-up size sequences.
python3.11 -m unittest discover -s ios/Tests -p "test_sim_battery_judge.py"
"""
import importlib.util
import os
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
_spec = importlib.util.spec_from_file_location("sim_battery", os.path.join(HERE, "sim-battery.py"))
sb = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(sb)

MAC, PHONE, RAIL = (169, 72), (50, 45), (48, 45)


class JudgeSizes(unittest.TestCase):
    def test_a_stable_takeover_passes(self):
        # Antigravity, 14 Dec 23:2x, with the fixes: open → phone; its rail → 48 cols; the Mac's key → back.
        self.assertIsNone(sb.judge_sizes([(0.0, MAC), (51.41, PHONE), (51.57, RAIL), (60.33, MAC)], mac_keys=7))

    def test_the_regression_fails(self):
        # The negative control (fixes removed): after every Mac keypress the phone retook the size.
        s = [(0.0, MAC), (40.12, PHONE), (40.32, RAIL), (48.27, MAC), (48.47, RAIL), (60.31, MAC), (60.5, RAIL),
             (72.36, MAC), (72.77, RAIL), (84.39, MAC), (84.57, RAIL), (87.16, MAC)]
        self.assertIn("retook the size 4 time", sb.judge_sizes(s, mac_keys=8))

    def test_a_mac_that_never_gets_its_size_back_fails(self):
        why = sb.judge_sizes([(0.0, MAC), (10.0, PHONE), (10.2, RAIL)], mac_keys=3)
        self.assertIn("did not get its size back", why)

    def test_a_phone_that_never_took_the_size_fails(self):
        self.assertIn("never took", sb.judge_sizes([(0.0, MAC)], mac_keys=5))

    def test_a_slow_reversion_after_the_mac_took_it_fails(self):
        # The phone takes it back seconds later (not a flap), and keeps it: the last size is not the Mac's.
        why = sb.judge_sizes([(0.0, MAC), (5.0, PHONE), (17.0, MAC), (20.0, PHONE)], mac_keys=2)
        self.assertIn("retook the size", why)

    def test_no_watch_fails(self):
        self.assertIn("no size", sb.judge_sizes([], mac_keys=3))


if __name__ == "__main__":
    unittest.main()
