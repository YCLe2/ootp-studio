#!/usr/bin/env python3
"""Offline tests for claude-develop.py. Run: python3 tools/test-develop.py"""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().with_name("claude-develop.py")
MODEL = "claude-opus-5-6"
FAKE = """#!%s
import json, os, sys, time
from pathlib import Path
prompt = sys.stdin.read()
files = sorted(str(p) for p in Path(".").rglob("*") if p.is_file())
Path(%r).write_text(json.dumps(dict(argv=sys.argv[1:], prompt=prompt, files=files,
                                    cwd=os.getcwd(), git=os.path.exists(".git"))))
response = dict(type="result", subtype="success", is_error=False,
                result="Did the work. sk-ant-abcdefghijklmnop",
                modelUsage={%r: {}}, session_id="raw-session-id")
foo, new, header = Path("src/foo.c"), Path("tests/sub/new.c"), Path("src/foo.h")
%s
print(json.dumps(response))
"""
EDIT = "foo.write_text('int foo(void) { return 2; }\\n')\n"


class DevelopTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve()
        self.repo = self.root / "repo"
        self.bin = self.root / "bin"
        self.log = self.root / "log.json"
        self.output = self.root / "out"
        self.task = self.root / "task.txt"
        self.task.write_text("Return two.")
        self.bin.mkdir()
        self.env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
        self.env.update(HOME=str(self.root), XDG_CONFIG_HOME=str(self.root),
                        GIT_CONFIG_NOSYSTEM="1",
                        PATH=str(self.bin) + os.pathsep + os.environ["PATH"])
        for name in ("src", "tests", "tools"):
            (self.repo / name).mkdir(parents=True)
        (self.repo / "src/foo.c").write_text("int foo(void) { return 1; }\n")
        (self.repo / "src/foo.h").write_text("int foo(void);\n")
        (self.repo / "src/link.c").symlink_to("foo.c")
        (self.repo / "src/dir").symlink_to("../tests")
        shutil.copyfile(str(SCRIPT), str(self.repo / "tools/claude-develop.py"))
        self.git("init", "-q")
        self.git("checkout", "-q", "-b", "feature/test")
        self.git("add", ".")
        self.git("-c", "user.name=Test", "-c", "user.email=test@example.invalid",
                 "-c", "commit.gpgsign=false", "commit", "-q", "-m", "base")

    def git(self, *args):
        return subprocess.run(["git", *args], cwd=str(self.repo), env=self.env, check=True,
                              stdout=subprocess.PIPE).stdout.decode().strip()

    def run_tool(self, body=EDIT, edits=("src/foo.c",), reads=(), output=None, extra=()):
        fake = self.bin / "claude"
        fake.write_text(FAKE % (sys.executable, str(self.log), MODEL, body))
        fake.chmod(0o755)
        command = [sys.executable, str(self.repo / "tools/claude-develop.py"), str(self.task)]
        for flag, names in (("--edit", edits), ("--read", reads)):
            for name in names:
                command += [flag, name]
        command += ["--output", str(output or self.output), *extra]
        return subprocess.run(command, cwd=str(self.root), env=self.env, timeout=60,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                              universal_newlines=True)

    def blocked(self, message, launched=False, **kwargs):
        result = self.run_tool(**kwargs)
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn(message, result.stderr)
        self.assertNotIn("raw-session-id", result.stdout + result.stderr)
        self.assertEqual(self.log.exists(), launched)
        self.assertFalse(self.output.exists())

    def test_happy_path_with_new_file(self):
        head = self.git("rev-parse", "HEAD")
        result = self.run_tool(EDIT + "new.write_text('int test;\\n')",
                               edits=("src/foo.c", "tests/sub/new.c"), reads=("src/foo.h",))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.git("status", "--porcelain"), "")
        self.assertEqual(self.git("rev-parse", "HEAD"), head)
        self.assertEqual({p.name for p in self.output.iterdir()},
                         {"changes.patch", "report.txt"})
        patch = (self.output / "changes.patch").read_text()
        self.assertIn("diff --git a/src/foo.c b/src/foo.c", patch)
        self.assertIn("diff --git a/tests/sub/new.c b/tests/sub/new.c", patch)
        self.assertIn("--- /dev/null\n+++ b/tests/sub/new.c", patch)
        self.assertNotIn(str(self.root), patch)
        report = (self.output / "report.txt").read_text()
        for text in (MODEL, head, "Did the work.", "[redacted]", "tests/sub/new.c (new)"):
            self.assertIn(text, report)
        for text in ("sk-ant-", "raw-session-id", "modelUsage"):
            self.assertNotIn(text, report)

        log = json.loads(self.log.read_text())
        tools = "Read,Glob,Grep,Edit,Write"
        self.assertEqual(log["argv"], [
            "--print", "--restricted", "--model", MODEL, "--permission-mode", "dontAsk",
            "--tools", tools, "--allowedTools", tools, "--strict-mcp-config",
            "--mcp-config", '{"mcpServers":{}}', "--no-session-persistence",
            "--output-format", "json"])
        self.assertEqual(log["files"], ["src/foo.c", "src/foo.h"])
        self.assertFalse(log["git"])
        self.assertIn("Return two.", log["prompt"])
        self.assertFalse(Path(log["cwd"]).exists())

        self.git("apply", str(self.output / "changes.patch"))
        self.assertIn("return 2", (self.repo / "src/foo.c").read_text())
        self.assertEqual((self.repo / "tests/sub/new.c").read_text(), "int test;\n")

    def test_bad_paths(self):
        for name in ("../foo.c", "src/../src/foo.c", "/tmp/foo.c", "src//foo.c", "./src/foo.c",
                     "src/.hidden.c", "src/.git/foo.c", "docs/foo.c", "src/foo.txt", "src",
                     "src/credentials.py", "src/api_key.h", "src/foo\n.c", "src\\foo.c"):
            with self.subTest(name=name):
                self.blocked("path not allowed", edits=(name,))
        for name in ("src/link.c", "src/dir/new.c"):
            with self.subTest(name=name):
                self.blocked("symlink", edits=(name,))
        self.blocked("duplicate", reads=("src/foo.c",))
        self.blocked("does not exist", reads=("src/missing.h",))

    def test_repository_state(self):
        for branch in ("main", "develop", "other/test"):
            with self.subTest(branch=branch):
                self.git("checkout", "-q", "-B", branch)
                self.blocked("branch must be")
        self.git("checkout", "-q", "feature/test")
        (self.repo / "untracked").write_text("x")
        self.blocked("not clean")

    def test_output_location(self):
        self.blocked("outside the repository", output=self.repo / "out")
        existing = self.root / "existing"
        existing.mkdir()
        self.blocked("already exists", output=existing)

    def test_bad_responses(self):
        cases = {
            "wrong model": ("response['modelUsage'] = {'other': {}}", "modelUsage"),
            "extra model": ("response['modelUsage']['other'] = {}", "modelUsage"),
            "no usage": ("del response['modelUsage']", "modelUsage"),
            "error": ("response['is_error'] = True", "reported an error"),
            "exit": ("print(json.dumps(response)); sys.exit(3)", "status 3"),
            "not json": ("print('raw-session-id')", "invalid JSON"),
        }
        for label, (body, message) in cases.items():
            with self.subTest(label):
                self.blocked(message, launched=True, body=EDIT + body)

    def test_bad_workspace_changes(self):
        cases = {
            "unexpected": ("Path('src/extra.c').write_text('x')", "unexpected file"),
            "directory": ("Path('extra').mkdir()", "unexpected directory"),
            "read-only": ("header.chmod(0o600); header.write_text('x')", "read-only"),
            "symlink": ("foo.unlink(); foo.symlink_to('foo.h')", "symlink"),
            "delete": ("foo.unlink()", "deleted"),
            "delete read-only": ("header.unlink()", "deleted"),
            "unchanged": ("foo.write_text('int foo(void) { return 1; }\\n')", "no changes"),
        }
        for label, (body, message) in cases.items():
            with self.subTest(label):
                self.blocked(message, launched=True, body=EDIT + body, reads=("src/foo.h",))

    def test_timeout(self):
        self.blocked("timed out", launched=True, body="time.sleep(30)", extra=("--timeout", "2"))

    def test_repository_changed_during_run(self):
        body = EDIT + "Path(%r).write_text('changed')" % str(self.repo / "src/foo.c")
        self.blocked("not clean", launched=True, body=body)


if __name__ == "__main__":
    unittest.main()
