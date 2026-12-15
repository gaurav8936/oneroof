"""ONR-52 review · the battery's verdicts on recorded and made-up runs: the size verdict (judge_sizes) and the
session-list verdict (list_verdict).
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
KEYS = [12.0, 24.0, 36.0, 48.0, 60.0, 72.0, 84.0]   # the Mac stand-in presses a key every 12 s


class JudgeSizes(unittest.TestCase):
    def test_an_observed_stable_takeover_passes(self):
        # Antigravity, 14 Dec, with the fixes: open → phone; its rail → 48 cols; the Mac's key at 60 → back, and stays.
        self.assertIsNone(sb.judge_takeover([(0.0, MAC), (51.41, PHONE), (51.57, RAIL), (60.33, MAC)], KEYS))

    def test_a_hand_back_in_the_same_millisecond_as_the_key_passes(self):
        # Antigravity, 15 Dec 00:2x (live run): the size came back 1 ms after the key; rounded, it looked earlier.
        s = [(1797321538.14, MAC), (1797321605.75, PHONE), (1797321605.91, RAIL), (1797321610.55, MAC)]
        self.assertIsNone(sb.judge_takeover(s, [1797321598.5, 1797321610.551162]))

    def test_the_regression_fails(self):
        # The negative control (fixes removed): 0.2 s after every Mac key the phone retook the size.
        s = [(0.0, MAC), (40.12, PHONE), (40.32, RAIL), (48.27, MAC), (48.47, RAIL), (60.31, MAC), (60.5, RAIL),
             (72.36, MAC), (72.77, RAIL), (84.39, MAC), (84.57, RAIL), (87.16, MAC)]
        self.assertIn("retook the size 4 time", sb.judge_takeover(s, KEYS))

    def test_empty_history_fails(self):
        self.assertIn("no size", sb.judge_takeover([], KEYS))
        self.assertIn("no size", sb.judge_takeover([], []))

    def test_a_constant_mac_size_fails(self):
        self.assertIn("never took", sb.judge_takeover([(0.0, MAC)], KEYS))
        self.assertIn("never took", sb.judge_takeover([(0.0, MAC)], []))

    def test_a_take_with_no_mac_key_after_it_fails(self):
        # 169×72 → 40×20, no key at all (the reviewer's trace), or keys only before the take.
        self.assertIn("no Mac keypress after", sb.judge_takeover([(0.0, MAC), (5.0, (40, 20))], []))
        self.assertIn("no Mac keypress after", sb.judge_takeover([(0.0, MAC), (50.0, (40, 20))], [12.0, 24.0]))

    def test_a_mac_that_never_gets_its_size_back_fails(self):
        self.assertIn("did not get its size back", sb.judge_takeover([(0.0, MAC), (10.0, PHONE), (10.2, RAIL)], KEYS))

    def test_a_return_before_the_mac_key_does_not_count(self):
        # Back to 169×72 by itself (the phone left?) before any Mac key, then the phone again: not a hand-back.
        why = sb.judge_takeover([(0.0, MAC), (5.0, PHONE), (8.0, MAC), (9.0, PHONE)], [30.0])
        self.assertIsNotNone(why)

    def test_a_slow_reversion_after_the_mac_took_it_fails(self):
        why = sb.judge_takeover([(0.0, MAC), (5.0, PHONE), (12.3, MAC), (20.0, PHONE)], KEYS)
        self.assertIn("retook the size", why)

    def test_a_disconnected_watcher_fails(self):
        ok = [(0.0, MAC), (51.41, PHONE), (51.57, RAIL), (60.33, MAC)]
        self.assertIn("not connected", sb.judge_takeover(ok, KEYS, watch_ok=False))


class ListVerdict(unittest.TestCase):
    PASSES = ["list x PASS a family's strip toggles open/closed", "list x PASS the review sessions show under",
              "list x PASS and back"]

    def test_all_three_checks_pass(self):
        self.assertEqual(sb.list_verdict(True, self.PASSES), "PASS")

    def test_no_family_is_incomplete_not_pass(self):
        self.assertEqual(sb.list_verdict(True, ["list x SKIP no session family on this Mac right now"]), "INCOMPLETE")

    def test_a_missing_strip_can_never_pass(self):
        self.assertNotEqual(sb.list_verdict(True, []), "PASS")
        self.assertNotEqual(sb.list_verdict(True, self.PASSES[:1]), "PASS")

    def test_a_failed_check_or_run_fails(self):
        self.assertEqual(sb.list_verdict(True, self.PASSES[:2] + ["list x FAIL and back"]), "FAIL")
        self.assertEqual(sb.list_verdict(False, self.PASSES), "FAIL")


class FollowUpReplyTests(unittest.TestCase):
    """ONR-69 review R2: the echoed prompt never counts as the agent's reply."""

    def test_echo_only_is_not_an_answer(self):
        screen = "> " + sb.follow_up_prompt(0) + "\n\n  ⏺ Thinking…\n"
        self.assertFalse(sb.follow_up_answered(screen, 0))
        self.assertFalse(sb.follow_up_answered("> " + sb.follow_up_prompt(0), 0))

    def test_real_reply_after_the_prompt_is_an_answer(self):
        screen = "> " + sb.follow_up_prompt(0) + "\n\n⏺ 102\n\n> \n"
        self.assertTrue(sb.follow_up_answered(screen, 0))

    def test_reply_still_generating_or_wrong_number_is_not(self):
        self.assertFalse(sb.follow_up_answered("> " + sb.follow_up_prompt(1) + "\n⏺ 103\nesc to interrupt\n", 1))
        self.assertFalse(sb.follow_up_answered("> " + sb.follow_up_prompt(1) + "\n⏺ 1103\n", 1))
        self.assertFalse(sb.follow_up_answered("no prompt here 103", 1))


class NeedsTurnsTests(unittest.TestCase):
    """Review R3: --turns asks for follow-ups only where the phone reads the conversation."""

    def test_readable_signed_in_agents_need_turns(self):
        for a in ("claude", "codex", "agy"):
            self.assertEqual(sb.needs_turns(a, None), a in sb.READABLE, a)

    def test_shell_kimi_and_signed_out_never_do(self):
        self.assertFalse(sb.needs_turns("shell", None))
        self.assertFalse(sb.needs_turns("kimi", None))
        self.assertFalse(sb.needs_turns("claude", "Sign in with Google"))


class ReviewR4Tests(unittest.TestCase):
    """Review R4: a follow-up counts only for a bare-number answer; PASS needs both rail checks."""

    def p(self, k=0):
        return "> " + sb.follow_up_prompt(k) + "\n"

    def test_usage_text_is_not_an_answer(self):
        self.assertFalse(sb.follow_up_answered(self.p() + "No response\n102 tokens used\n", 0))
        self.assertFalse(sb.follow_up_answered(self.p() + "⏺ I think it is 102 maybe\n", 0))
        self.assertFalse(sb.follow_up_answered(self.p() + "⏺ 101\n102 tokens used\n", 0))

    def test_bare_number_reply_counts(self):
        self.assertTrue(sb.follow_up_answered(self.p() + "\n⏺ 102\n\n> \n", 0))
        self.assertTrue(sb.follow_up_answered(self.p(1) + "• 103.\n", 1))

    def test_rail_checks_need_both_passes(self):
        on = "claude -[SimBattery test_1_live_session] PASS a drag on the rail shows a turn preview (previews 0 → 1) | x"
        off = "claude -[SimBattery test_1_live_session] PASS a swipe 34 pt from the edge is a scroll, never a preview | x"
        skip = "claude -[SimBattery test_1_live_session] INFO rail previews not checked: fewer than 2 turns (run with --turns)"
        self.assertFalse(sb.rail_checks_passed([]))
        self.assertFalse(sb.rail_checks_passed([skip]))
        self.assertFalse(sb.rail_checks_passed([on, skip]))
        self.assertFalse(sb.rail_checks_passed([off]))
        self.assertFalse(sb.rail_checks_passed([on.replace(" PASS ", " FAIL "), off]))
        self.assertTrue(sb.rail_checks_passed([on, off]))


class OpenOnlyWatchesTests(unittest.TestCase):
    """ONR-70: opening on the phone never changes the Mac's size."""

    def test_constant_mac_size_passes(self):
        self.assertIsNone(sb.judge_sizes([(1.0, sb.MAC_SIZE), (5.0, sb.MAC_SIZE)], []))

    def test_any_phone_size_fails(self):
        why = sb.judge_sizes([(1.0, sb.MAC_SIZE), (2.0, (48, 45)), (3.0, sb.MAC_SIZE)], [2.5])
        self.assertIn("changed the Mac's size by only opening", why)

    def test_no_watch_or_no_size_fails(self):
        self.assertIsNotNone(sb.judge_sizes([], []))
        self.assertIsNotNone(sb.judge_sizes([(1.0, sb.MAC_SIZE)], [], watch_ok=False))


if __name__ == "__main__":
    unittest.main()

