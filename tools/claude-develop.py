#!/usr/bin/env python3
"""Have Claude draft a reviewable patch in an isolated copy of named files.

python3 tools/claude-develop.py TASK.txt --edit src/foo.c [--edit tests/new.c]
        [--read src/foo.h] --output NEW_DIR

The repository is never modified and generated code is never executed.
"""
import argparse
import json
import os
from pathlib import Path
import re
import shutil
import signal
import stat
import subprocess
import sys
import tempfile

MODEL = "claude-opus-5-6"
TOOLS = "Read,Glob,Grep,Edit,Write"
MAX_BYTES = 2 * 1024 * 1024
ROOTS = {"src", "tests", "tools"}
EXTENSIONS = {
    ".c", ".h", ".cc", ".cpp", ".cxx", ".hh", ".hpp", ".inc", ".m", ".mm",
    ".swift", ".rs", ".go", ".py", ".sh", ".js", ".ts", ".sql", ".cmake",
}
BRANCH = re.compile(r"(feature|fix|refactor|experiment)/.+")
PART = re.compile(r"[A-Za-z0-9_][A-Za-z0-9_.+-]*")
SENSITIVE = re.compile(
    r"credential|secret|passw(or)?d|(private|api|access)[_-]?key|id_(rsa|dsa|ecdsa|ed25519)",
    re.I)
SECRET_TEXT = re.compile(
    r"sk-[A-Za-z0-9_-]{12,}|gh[a-z]_[A-Za-z0-9]{16,}|github_pat_\w+|AKIA[A-Z0-9]{16}")
# Model and endpoint overrides are deliberately not passed through.
ENV_KEYS = {
    "HOME", "PATH", "USER", "LOGNAME", "SHELL", "LANG", "TERM", "TMPDIR",
    "ANTHROPIC_API_KEY", "CLAUDE_CODE_OAUTH_TOKEN", "CLAUDE_CONFIG_DIR",
    "HTTP_PROXY", "HTTPS_PROXY", "NO_PROXY", "http_proxy", "https_proxy",
    "no_proxy", "SSL_CERT_FILE", "SSL_CERT_DIR", "NODE_EXTRA_CA_CERTS",
}


class Fail(Exception):
    pass


def require(condition, message):
    if not condition:
        raise Fail(message)


def git(cwd, *args, data=None, home=None):
    env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
    env.update(GIT_OPTIONAL_LOCKS="0", LC_ALL="C")
    command = ["git", "-c", "core.hooksPath=/dev/null", "-c", "core.fsmonitor=false"]
    if home:  # Isolate the scratch diff from user and system configuration.
        env.update(HOME=str(home), XDG_CONFIG_HOME=str(home),
                   GIT_CONFIG_NOSYSTEM="1", GIT_ATTR_NOSYSTEM="1")
    result = subprocess.run(command + list(args), cwd=str(cwd), env=env, input=data,
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if result.returncode:
        detail = result.stderr.decode("utf-8", "replace").strip()
        raise Fail("git %s failed: %s" % (args[0], detail))
    return result.stdout


def repo_state(repo):
    top = os.fsdecode(git(repo, "rev-parse", "--show-toplevel")).rstrip("\n")
    require(os.path.samefile(top, repo), "script must be in tools/ of the source repository")
    branch = git(repo, "symbolic-ref", "--short", "HEAD").decode().strip()
    require(BRANCH.fullmatch(branch),
            "branch must be feature/*, fix/*, refactor/* or experiment/*")
    require(not git(repo, "status", "--porcelain", "--untracked-files=all"),
            "repository is not clean")
    return branch, git(repo, "rev-parse", "--verify", "HEAD").decode().strip()


def read_regular(path, label):
    """Read a singly linked regular file without following a final symlink."""
    try:
        fd = os.open(str(path), os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    except OSError as error:
        raise Fail("cannot read %s: %s" % (label, error.strerror))
    with os.fdopen(fd, "rb") as handle:
        info = os.fstat(handle.fileno())
        require(stat.S_ISREG(info.st_mode) and info.st_nlink == 1,
                "not a plain regular file: " + label)
        data = handle.read(MAX_BYTES + 1)
    require(len(data) <= MAX_BYTES, "file too large: " + label)
    require(b"\0" not in data, "binary file: " + label)
    return data


def load_source(repo, name):
    """Validate a path; return (bytes, git mode), or (None, 100644) if new."""
    parts = name.split("/")
    require(len(parts) > 1 and parts[0] in ROOTS
            and all(PART.fullmatch(part) for part in parts)
            and Path(name).suffix.lower() in EXTENSIONS
            and not SENSITIVE.search(name), "path not allowed: %r" % name)
    current, exists = repo, True
    for index, part in enumerate(parts):
        parent, current = current, current / part
        if not os.path.lexists(str(current)):
            exists = False
            break
        require(part in os.listdir(str(parent)), "path case mismatch: " + name)
        mode = os.lstat(str(current)).st_mode
        expected = stat.S_ISREG if index == len(parts) - 1 else stat.S_ISDIR
        require(expected(mode), "symlink or non-regular path: " + name)
    entry = git(repo, "ls-files", "--stage", "--", name).decode()
    if not exists:
        require(not entry, "tracked file is missing: " + name)
        return None, "100644"
    mode = entry.split(" ", 1)[0]
    require(mode in ("100644", "100755"), "existing file is not tracked: " + name)
    return read_regular(repo / name, name), mode


def write_file(root, name, data, mode):
    path = root / name
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)
    path.chmod(mode)


def make_prompt(task, edits, reads, sources):
    lines = ["Implement the task below in the current directory, a partial copy of a repository.",
             "Create or edit only the files listed as editable. Do not create, delete or",
             "rename anything else. You cannot run code. Finish with a brief summary.",
             "", "Editable files:"]
    lines += ["- %s%s" % (n, " (new)" if sources[n][0] is None else "") for n in edits]
    lines += ["", "Read-only files:"] + (["- " + n for n in reads] or ["(none)"])
    return "\n".join(lines + ["", "Task:", task, ""])


def run_claude(claude, workspace, prompt, timeout):
    command = [
        claude, "--print", "--restricted", "--model", MODEL,
        "--permission-mode", "dontAsk", "--tools", TOOLS, "--allowedTools", TOOLS,
        "--strict-mcp-config", "--mcp-config", '{"mcpServers":{}}',
        "--no-session-persistence", "--output-format", "json",
    ]
    env = {k: v for k, v in os.environ.items() if k in ENV_KEYS or k.startswith("LC_")}
    process = subprocess.Popen(command, cwd=str(workspace), env=env, start_new_session=True,
                               stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                               stderr=subprocess.DEVNULL)
    try:
        output, _ = process.communicate(prompt.encode("utf-8"), timeout=timeout)
    except subprocess.TimeoutExpired:
        raise Fail("Claude timed out after %d seconds" % timeout)
    finally:
        try:
            os.killpg(process.pid, signal.SIGKILL)
        except (ProcessLookupError, PermissionError):
            pass
        process.wait()
    try:
        response = json.loads(output.decode("utf-8"))
    except ValueError:
        response = None
    # Raw output is withheld from messages because it may contain credentials.
    require(process.returncode == 0,
            "Claude exited with status %d (output withheld)" % process.returncode)
    require(isinstance(response, dict), "Claude returned invalid JSON")
    require(response.get("type") == "result" and response.get("subtype") == "success"
            and response.get("is_error") is False, "Claude reported an error")
    usage = response.get("modelUsage")
    require(isinstance(usage, dict) and set(usage) == {MODEL},
            "modelUsage is not exactly " + MODEL)
    summary = response.get("result")
    require(isinstance(summary, str) and summary.strip(), "Claude returned no summary")
    denials = response.get("permission_denials") or []
    require(isinstance(denials, list), "invalid permission_denials")
    return summary, len(denials)


def clean_summary(text):
    for key in ("ANTHROPIC_API_KEY", "CLAUDE_CODE_OAUTH_TOKEN"):
        if os.environ.get(key):
            text = text.replace(os.environ[key], "[redacted]")
    text = SECRET_TEXT.sub("[redacted]", text)
    text = "".join(c for c in text if c in "\n\t" or c.isprintable())
    return text.strip()[:8000]


def collect(workspace, edits, sources):
    """Verify the entire workspace and return {path: new bytes} for changes."""
    directories = {p.as_posix() for name in sources for p in Path(name).parents} - {"."}
    found = set()

    def walk_error(error):
        raise error

    for root, dirs, files in os.walk(str(workspace), onerror=walk_error):
        for item in dirs + files:
            path = Path(root) / item
            name = path.relative_to(workspace).as_posix()
            mode = os.lstat(str(path)).st_mode
            if stat.S_ISDIR(mode):
                require(name in directories, "unexpected directory: %r" % name)
            else:
                require(name in sources, "unexpected file: %r" % name)
                require(stat.S_ISREG(mode), "symlink or special file: " + name)
                found.add(name)
    changes = {}
    for name, (before, _) in sources.items():
        if name not in found:
            require(before is None, "file was deleted: " + name)
            continue
        after = read_regular(workspace / name, name)
        if after != before:
            require(name in edits, "read-only file was edited: " + name)
            changes[name] = after
    require(changes, "Claude made no changes")
    return changes


def make_patch(changes, sources):
    with tempfile.TemporaryDirectory(prefix="claude-diff-") as temporary:
        root = Path(temporary)
        git(root, "init", "-q", "--template=", home=root)
        for name in changes:
            before, mode = sources[name]
            if before is not None:
                write_file(root, name, before, int(mode[-3:], 8))
                git(root, "add", "-f", "--", name, home=root)
        tree = git(root, "write-tree", home=root).decode().strip()
        for name, after in changes.items():
            write_file(root, name, after, int(sources[name][1][-3:], 8))
            git(root, "add", "-f", "--", name, home=root)
        return git(root, "diff", "--cached", "--no-ext-diff", "--no-textconv",
                   "--no-color", "--no-renames", "--full-index",
                   "--src-prefix=a/", "--dst-prefix=b/", tree, "--", home=root)


def outside(path, repo):
    return not any(os.path.samefile(str(p), str(repo)) for p in [path, *path.parents])


def output_path(value, repo):
    path = Path(value)
    require(path.name not in ("", ".."), "invalid output directory")
    require(path.parent.is_dir(), "output parent directory does not exist")
    path = path.parent.resolve() / path.name
    require(not os.path.lexists(str(path)), "output already exists")
    require(outside(path.parent, repo), "output must be outside the repository")
    require(os.access(str(path.parent), os.W_OK | os.X_OK), "output parent is not writable")
    return path


def develop(args):
    repo = Path(__file__).resolve().parent.parent
    state = repo_state(repo)
    output = output_path(args.output, repo)
    names = args.edit + args.read
    require(len({n.casefold() for n in names}) == len(names), "duplicate paths")
    require(args.timeout > 0, "timeout must be positive")
    sources = {name: load_source(repo, name) for name in names}
    for name in args.read:
        require(sources[name][0] is not None, "read-only file does not exist: " + name)
    try:
        task = read_regular(args.task, "task file").decode("utf-8").strip()
    except UnicodeDecodeError:
        raise Fail("task file is not UTF-8")
    require(task, "task file is empty")
    claude = shutil.which("claude")
    require(claude, "claude executable not found")

    with tempfile.TemporaryDirectory(prefix="claude-develop-") as temporary:
        workspace = Path(temporary).resolve()
        require(outside(workspace, repo), "temporary directory is inside the repository")
        for name, (data, _) in sources.items():
            (workspace / name).parent.mkdir(parents=True, exist_ok=True)
            if data is not None:
                write_file(workspace, name, data, 0o600 if name in args.edit else 0o400)
        summary, denials = run_claude(
            os.path.abspath(claude), workspace,
            make_prompt(task, args.edit, args.read, sources), args.timeout)
        changes = collect(workspace, args.edit, sources)

    patch = make_patch(changes, sources)
    require(repo_state(repo) == state, "repository changed during the run")
    git(repo, "apply", "--check", "--whitespace=nowarn", "-", data=patch)

    report = ["Model: " + MODEL, "Branch: " + state[0], "HEAD: " + state[1],
              "Patch check: git apply --check passed (not applied, built or tested)",
              "Permission denials: %d" % denials, "", "Changed files:"]
    report += ["- %s%s" % (n, " (new)" if sources[n][0] is None else "") for n in changes]
    unchanged = [n for n in args.edit if n not in changes]
    if unchanged:
        report += ["", "Editable files left unchanged or not created:"]
        report += ["- " + n for n in unchanged]
    report += ["", "Summary (from Claude, unverified):", clean_summary(summary), ""]

    output.mkdir(mode=0o700)
    try:
        (output / "changes.patch").write_bytes(patch)
        (output / "report.txt").write_text("\n".join(report), encoding="utf-8")
    except BaseException:
        shutil.rmtree(str(output), ignore_errors=True)
        raise
    print("Wrote %s and report.txt" % (output / "changes.patch"))


def main():
    parser = argparse.ArgumentParser(description="Draft a patch with Claude in isolation.")
    parser.add_argument("task", metavar="TASK.txt")
    parser.add_argument("--edit", action="append", required=True, metavar="PATH")
    parser.add_argument("--read", action="append", default=[], metavar="PATH")
    parser.add_argument("--output", required=True, metavar="NEW_DIR")
    parser.add_argument("--timeout", type=int, default=1800, metavar="SECONDS")
    args = parser.parse_args()
    os.umask(0o077)
    try:
        develop(args)
    except (Fail, OSError) as error:
        print("claude-develop: %s" % error, file=sys.stderr)
        return 1
    except KeyboardInterrupt:
        print("claude-develop: interrupted", file=sys.stderr)
        return 130
    return 0


if __name__ == "__main__":
    sys.exit(main())
