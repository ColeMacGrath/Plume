"""Exercise publication with an offline GitHub fixture and no network or signing material."""
from pathlib import Path
import sys
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import engine_pr as bot


class PullRequestTests(unittest.TestCase):
    def setUp(self):
        self.base = "a" * 64
        self.head = "b" * 64
        self.tree = "c" * 64
        self.branch = "automation/cef-" + self.head
        self.pr = dict(number=7, state="open", draft=False, user=dict(login="github-actions[bot]"),
                       head=dict(ref=self.branch, sha=self.head, repo=dict(full_name=bot.REPO)),
                       base=dict(ref="main", sha=self.base, repo=dict(full_name=bot.REPO)))
        self.tip = dict(sha="d" * 64, parents=[dict(sha=self.base), dict(sha=self.head)],
                        commit=dict(tree=dict(sha=self.tree)))

    def attempt(self, pulls, current=None, result=None):
        with patch.object(bot, "api") as api, patch.object(bot, "push") as push:
            self.api = api
            api.side_effect = [dict(sha=self.base), pulls] + ([] if pulls else [self.pr]) + [
                dict(sha=current or self.base), result or dict(merged=True, sha=self.tip["sha"]), self.tip]
            sha = bot.merge(self.base, self.head, self.tree, "fixture")
            push.assert_called_once_with(self.branch)
            api.assert_any_call("PUT", "pulls/7/merge", sha=self.head, merge_method="merge")
            self.assertFalse(any("reviews" in call.args[1] for call in api.call_args_list))
            return sha

    def test_create_or_resume_only_our_exact_pr(self):
        for pulls in [[], [self.pr]]:
            self.assertEqual(self.attempt(pulls), self.tip["sha"])

    def test_no_merge_on_wrong_author_ref_head_or_stale_main(self):
        for invalid in [dict(self.pr, user=dict(login="other")), dict(self.pr, draft=True),
                        dict(self.pr, head=dict(self.pr["head"], sha=self.base)),
                        dict(self.pr, base=dict(self.pr["base"], ref="develop")),
                        dict(self.pr, head=dict(self.pr["head"], repo=dict(full_name="other/Plume")))]:
            with self.assertRaises(ValueError):
                self.attempt([invalid])
            self.assertFalse(any(call.args[0] == "PUT" for call in self.api.call_args_list))
        with self.assertRaises(ValueError):
            self.attempt([self.pr], current=self.head)
        self.assertFalse(any(call.args[0] == "PUT" for call in self.api.call_args_list))

    def test_no_release_after_rejection_or_different_merge(self):
        with self.assertRaises(ValueError):
            self.attempt([self.pr], result=dict(merged=False))
        self.tip["commit"]["tree"]["sha"] = self.head
        with self.assertRaises(ValueError):
            self.attempt([self.pr])

    def test_a_change_during_the_merge_stops_everything_after_it(self):
        """GitHub compares only the head, so main can move after the last look. The merge then stays, unpublished."""
        self.tip["parents"][0]["sha"] = "e" * 64
        with self.assertRaises(ValueError):
            self.attempt([self.pr])
        self.assertEqual([call.args[0] for call in self.api.call_args_list].count("PUT"), 1)

    def test_no_release_when_main_moved_again_after_the_merge(self):
        moved = dict(merged=True, sha="f" * 64)
        with self.assertRaises(ValueError):
            self.attempt([self.pr], result=moved)

    def test_ordinary_release_never_creates_pr(self):
        with patch.dict(bot.os.environ, GITHUB_ACTIONS="true", GITHUB_REPOSITORY=bot.REPO,
                        GITHUB_REF="refs/heads/main", GITHUB_SHA=self.base, REVISION=self.base), \
                patch.object(bot, "git", return_value=self.base), patch.object(bot, "merge") as merge, \
                patch("builtins.print") as output:
            bot.main()
            merge.assert_not_called()
            output.assert_called_once_with(self.base)


if __name__ == "__main__":
    unittest.main()
