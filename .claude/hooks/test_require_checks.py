#!/usr/bin/env python3
"""Tests for require-checks.sh, the check gate, and for the part of
check.sh every repo shares: what it records. Standard library only.
Shared tests: the same file in every repository. Do not edit them here only.

Run: `python3 .claude/hooks/test_require_checks.py` (prints OK).
Each test builds a throwaway repository with a bare origin and feeds the gate
the JSON a Claude Code PreToolUse event carries, as Claude Code does, then
reads its exit code (2 = blocked) and its message. The gate acts in every
session, so each case runs with CLAUDE_CODE_REMOTE unset and set to true.
"""
import json
import os
import pathlib
import re
import shutil
import subprocess
import tempfile
import unittest

HERE = pathlib.Path(__file__).resolve().parent
GATE = HERE / "require-checks.sh"
CHECK = HERE / "check.sh"
BASH = shutil.which("bash")


class GateTest(unittest.TestCase):
    def setUp(self):
        self.tmp = pathlib.Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.origin = self.tmp / "origin.git"
        self.repo = self.tmp / "repo"
        self.git(self.tmp, "init", "-q", "--bare", str(self.origin))
        self.git(self.tmp, "init", "-q", "-b", "main", str(self.repo))
        self.git(self.repo, "remote", "add", "origin", str(self.origin))
        self.write("app/config.yaml", "a: 1\n")
        self.commit("start")
        self.git(self.repo, "push", "-q", "origin", "main")
        self.git(self.repo, "fetch", "-q", "origin")
        self.git(self.repo, "checkout", "-q", "-b", "work")

    def git(self, cwd, *args):
        env = dict(os.environ, GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@example.invalid",
                   GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@example.invalid")
        return subprocess.run(["git", "-c", "core.autocrlf=false", *args], cwd=cwd, env=env,
                              check=True, capture_output=True, text=True).stdout.strip()

    def write(self, rel, text):
        path = self.repo / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)

    def commit(self, message):
        self.git(self.repo, "add", "-A")
        self.git(self.repo, "commit", "-q", "-m", message)

    def mark_checked(self, cwd=None):
        cwd = cwd or self.repo
        marker = self.git(cwd, "rev-parse", "--git-path", "claude-checks-passed")
        (pathlib.Path(cwd) / marker).write_text(self.git(cwd, "rev-parse", "HEAD^{tree}") + "\n")

    def gate(self, payload, remote=None, cwd=None, path=None, project=None):
        env = {k: v for k, v in os.environ.items() if k != "CLAUDE_CODE_REMOTE"}
        env.pop("CLAUDE_PROJECT_DIR", None)
        if project is not None:
            env["CLAUDE_PROJECT_DIR"] = str(project)
        if remote is not None:
            env["CLAUDE_CODE_REMOTE"] = remote
        if path is not None:
            env["PATH"] = path
        if isinstance(payload, dict):
            payload = json.dumps(dict(payload, cwd=str(cwd or self.repo)))
        result = subprocess.run([BASH, str(GATE)], input=payload, env=env, cwd=self.tmp,
                                capture_output=True, text=True, timeout=60)
        return result.returncode, result.stderr

    def bash(self, command, **kwargs):
        return self.gate({"tool_name": "Bash", "tool_input": {"command": command}}, **kwargs)

    def both(self, check):
        for remote in (None, "true"):
            with self.subTest(CLAUDE_CODE_REMOTE=remote):
                check(remote)

    def test_unchecked_push_is_blocked_and_names_the_command(self):
        self.write("app/config.yaml", "a: 2\n")
        self.commit("change")

        def check(remote):
            code, err = self.bash("git push origin work", remote=remote)
            self.assertEqual(code, 2, err)
            self.assertIn("full checks have not passed", err)
            self.assertIn("`.claude/hooks/check.sh`", err)
            self.assertIn("instead of working around this gate", err)
        self.both(check)

    def test_marker_for_head_tree_unlocks_and_a_new_commit_locks_again(self):
        self.write("app/config.yaml", "a: 2\n")
        self.commit("change")
        self.mark_checked()
        self.both(lambda remote: self.assertEqual(self.bash("git push", remote=remote)[0], 0))
        self.write("app/config.yaml", "a: 3\n")
        self.commit("change again")
        self.both(lambda remote: self.assertEqual(self.bash("git push", remote=remote)[0], 2))

    def test_docs_only_change_set_passes(self):
        self.write("README.md", "doc\n")
        self.write("docs/x.yaml", "doc: 1\n")
        self.commit("docs")
        self.both(lambda remote: self.assertEqual(self.bash("git push -u origin work", remote=remote)[0], 0))

    def test_pull_requests_are_gated(self):
        self.write("app/config.yaml", "a: 2\n")
        self.commit("change")

        def check(remote):
            self.assertEqual(self.bash("gh pr create --fill", remote=remote)[0], 2)
            self.assertEqual(self.bash("gh pr\tnew --fill", remote=remote)[0], 2)
            self.assertEqual(self.bash("gh pr list", remote=remote)[0], 0)
            code, _ = self.gate({"tool_name": "mcp__github__create_pull_request", "tool_input": {}}, remote=remote)
            self.assertEqual(code, 2)
        self.both(check)

    def test_push_forms_are_recognised(self):
        self.write("app/config.yaml", "a: 2\n")
        self.commit("change")
        blocked = ["git push", "git -C . push origin work", "cd x && git push", "(git push)",
                   "echo $(git push)", "git status; git push --force-with-lease",
                   "git push origin --delete old && git push", "git push origin main :old",
                   'git -C "$(pwd)" push', "git -C $(pwd) push origin work", "git -C `pwd` push", 'git -C "/a(b)" push',
                   'git -c "a=b;c" push', 'git -c http.proxy="http://h/?a=1&b" push origin work',
                   'git -C "$(git rev-parse --show-toplevel)" push', 'git -C "$(dirname "$0")" push', "git -C 'my dir' push",
                   'bash -c "git push"', "git push>/dev/null", '"git" push', "git \\\n push", "git push origin work # -d",
                   "git push --tags origin :old", "git push origin :old > /dev/null work",
                   "git push origin :old &> /dev/null work", "git push origin :old 2>&1 work",
                   "git push origin :old > $LOG work", "git push origin :old `echo work`",
                   "git push origin :old\\> main", "/usr/bin/git push", "{ git push; }",
                   "gh -R a/b pr create", "gh pr -R a/b create", "gh pr create"]
        passed = ["git status", "git log --oneline", "ls", "echo push", "git pushx",
                  "git push origin --delete old", "git push -d origin old", "git push origin :old :older",
                  "git push -q origin :old", "git push --no-verify origin :old",
                  "echo create", "git status; echo push", "git push origin --delete old 2>/dev/null; ls",
                  "git push origin :old >/dev/null 2>&1 && ls", "git push origin :old &> out.log", "gh pr view 3"]

        def check(remote):
            for command in blocked:
                self.assertEqual(self.bash(command, remote=remote)[0], 2, command)
            for command in passed:
                self.assertEqual(self.bash(command, remote=remote)[0], 0, command)
        self.both(check)

    def test_other_tools_and_bad_input(self):
        self.write("app/config.yaml", "a: 2\n")
        self.commit("change")

        def check(remote):
            self.assertEqual(self.gate({"tool_name": "Read", "tool_input": {"file_path": "push.md"}}, remote=remote)[0], 0)
            full = {"session_id": "s", "transcript_path": "/home/u/.claude/projects/p/s.jsonl",
                    "permission_mode": "default", "hook_event_name": "PreToolUse", "tool_name": "Bash",
                    "tool_input": {"command": "mkdir x", "description": "Create a directory"}}
            self.assertEqual(self.gate(full, remote=remote)[0], 0)
            self.assertEqual(self.gate("{not json", remote=remote)[0], 0)
            self.assertEqual(self.gate("", remote=remote)[0], 0)
            code, err = self.gate('{"tool_input": {"command": "git push"', remote=remote)
            self.assertEqual(code, 2)
            self.assertIn("not valid JSON", err)
        self.both(check)

    def test_without_python_pushes_are_blocked_and_the_rest_passes(self):
        self.write("app/config.yaml", "a: 2\n")
        self.commit("change")
        bin_dir = self.tmp / "bin"
        bin_dir.mkdir()
        for tool in ("git", "cat", "grep", "tr"):
            (bin_dir / tool).symlink_to(shutil.which(tool))

        def check(remote):
            code, err = self.bash("git push", remote=remote, path=str(bin_dir))
            self.assertEqual(code, 2)
            self.assertIn("neither python3 nor python is installed", err)
            self.assertEqual(self.bash("ls", remote=remote, path=str(bin_dir))[0], 0)
        self.both(check)

    def test_without_python_a_passed_check_unlocks_the_push(self):
        self.write("app/config.yaml", "a: 2\n")
        self.commit("change")
        self.mark_checked()
        bin_dir = self.tmp / "bin"
        bin_dir.mkdir()
        for tool in ("git", "cat", "grep", "tr"):
            (bin_dir / tool).symlink_to(shutil.which(tool))
        self.assertEqual(self.bash("git push", path=str(bin_dir), project=self.repo)[0], 0)
        # Python that cannot run, such as the Microsoft Store placeholder.
        for name in ("python3", "python"):
            (bin_dir / name).write_text("#!%s\nexit 9\n" % BASH)
            (bin_dir / name).chmod(0o755)
        self.assertEqual(self.bash("git push", path=str(bin_dir), project=self.repo)[0], 0)
        self.write("app/config.yaml", "a: 3\n")
        self.commit("changed after the check")
        self.assertEqual(self.bash("git push", path=str(bin_dir), project=self.repo)[0], 2)
        # The session's folder counts, not the project folder: another checkout's pass is not its own.
        self.mark_checked()
        tree = self.tmp / "tree"
        self.git(self.repo, "worktree", "add", "-q", "-b", "other", str(tree))
        (tree / "app/config.yaml").write_text("a: 9\n")
        self.git(tree, "commit", "-q", "-am", "other change")
        self.assertEqual(self.bash("git push", path=str(bin_dir), project=self.repo, cwd=tree)[0], 2)
        self.mark_checked(tree)
        self.assertEqual(self.bash("git push", path=str(bin_dir), project=self.repo, cwd=tree)[0], 0)
        # A command cannot pose as the folder.
        self.write("app/config.yaml", "a: 4\n")
        self.commit("unchecked again")
        self.assertEqual(self.bash('echo \'"cwd":"%s"\'; git push' % tree, path=str(bin_dir))[0], 2)
        self.git(self.repo, "reset", "-q", "--hard", "origin/main")
        self.write("README.md", "doc\n")
        self.commit("docs")
        self.assertEqual(self.bash("git push", path=str(bin_dir))[0], 0)

    def test_the_powershell_tool_is_gated_like_bash(self):
        self.write("app/config.yaml", "a: 2\n")
        self.commit("change")
        push = {"tool_name": "PowerShell", "tool_input": {"command": "git push origin work"}}
        self.assertEqual(self.gate(push)[0], 2)
        self.assertEqual(self.gate({"tool_name": "PowerShell", "tool_input": {"command": "Get-ChildItem push"}})[0], 0)
        self.mark_checked()
        self.assertEqual(self.gate(push)[0], 0)

    def test_a_worktree_reads_its_own_marker(self):
        self.write("app/config.yaml", "a: 2\n")
        self.commit("change")
        tree = self.tmp / "tree"
        self.git(self.repo, "worktree", "add", "-q", "-b", "other", str(tree))
        (tree / "app/config.yaml").write_text("a: 9\n")
        self.git(tree, "commit", "-q", "-am", "other change")
        self.assertEqual(self.bash("git push", cwd=tree)[0], 2)
        self.mark_checked(tree)
        self.assertEqual(self.bash("git push", cwd=tree)[0], 0)
        # The main checkout's HEAD is another tree: still blocked.
        self.assertEqual(self.bash("git push")[0], 2)

    def check(self, body):
        """Runs this folder's check.sh in the test repository, with `body` in
        place of the repo's own checks, and returns its exit code."""
        source = CHECK.read_text(encoding="utf-8")
        script, count = re.subn(r"(?ms)^run_checks\(\) \{\n.*?^\}\n",
                                lambda _: "run_checks() {\n  " + body + "\n}\n", source, count=1)
        self.assertEqual(count, 1, "check.sh has no run_checks()")
        # Outside the tracked files: the script is not part of the change.
        path = self.repo / ".git" / "test-hooks" / "check.sh"
        path.parent.mkdir(exist_ok=True)
        path.write_text(script.replace('"$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"', '"$TEST_REPO"'),
                        encoding="utf-8", newline="\n")
        return subprocess.run([BASH, str(path)], env=dict(os.environ, TEST_REPO=str(self.repo)), cwd=self.repo,
                              capture_output=True, text=True, timeout=60).returncode

    def test_only_a_passed_check_of_this_tree_unlocks(self):
        self.write("app/config.yaml", "a: 2\n")
        self.commit("change")
        self.assertEqual(self.bash("git push")[0], 2, "never checked")
        self.assertEqual(self.check("return 1"), 1)
        self.assertEqual(self.bash("git push")[0], 2, "checked and failed")
        self.assertEqual(self.check("echo 'a: 3' > app/config.yaml"), 1)
        self.assertEqual(self.bash("git push")[0], 2, "the checks changed a file")
        self.git(self.repo, "checkout", "-q", "app/config.yaml")
        self.assertEqual(self.check("return 0"), 0)
        self.assertEqual(self.bash("git push")[0], 0, "checked and passed")
        self.write("app/config.yaml", "a: 4\n")
        self.commit("changed after the check")
        self.assertEqual(self.bash("git push")[0], 2, "changed since the check")
        self.assertEqual(self.check("return 1"), 1)
        self.assertEqual(self.bash("git push")[0], 2, "the new tree failed")

    def test_a_check_before_the_commit_counts_for_the_same_files(self):
        self.write("app/config.yaml", "a: 2\n")
        self.write("app/new.yaml", "b: 1\n")
        self.assertEqual(self.check("return 0"), 0)
        self.commit("the checked files")
        self.assertEqual(self.bash("git push")[0], 0)

    def test_outside_a_repository_passes(self):
        self.assertEqual(self.bash("git push", cwd=self.tmp)[0], 0)


if __name__ == "__main__":
    unittest.main(verbosity=2)
