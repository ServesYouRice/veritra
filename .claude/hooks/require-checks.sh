#!/bin/bash
# Gate: blocks `git push` and pull-request creation (`gh pr create`, the
# GitHub pull-request tool) in every Claude session, web or local,
# until .claude/hooks/check.sh has passed on exactly the code
# being pushed: check.sh records the tree it passed in the marker file
# `git rev-parse --git-path claude-checks-passed`, and it must equal the tree
# of HEAD. On Windows check.sh runs in a Linux container instead:
# .claude/hooks/check-in-container.sh records the same marker.
# A branch delete passes, and so does a change that touches only docs.
# Runs on macOS's bash 3.2 and on Git Bash. Needs python3 or python (to read
# the hook's JSON input), not jq. Without either, anything that may be a push is
# blocked unless the session's folder has passed the check or changed only docs.
# Known limit: the hook judges the repository of the session's working
# directory, so `cd elsewhere && git push` and `git -C elsewhere push` are
# checked against the wrong repository; and a push typed by hand in a terminal
# never reaches it. It reads the command as text, so a push hidden in a script,
# an alias or a variable, or a pull request made with `gh api`, is not seen, and
# text that only mentions a push counts as one.
# Shared gate: the same file in every repository. Do not edit it here only.
set -uo pipefail

IFS= read -r -d '' input || true

# Fast path, no subprocess: input without "push", "pull_request" or the word
# "pr" (as in `gh pr create`) is no push and no pull request. Most Bash calls
# end here.
case $input in
  *[Pp][Uu][Ss][Hh]*|*[Pp]ull_request*|*[Pp][Rr][[:space:]\\]*) ;;
  *) exit 0 ;;
esac

case ${OSTYPE:-} in
  msys*|cygwin*|win32*) run='.claude/hooks/check-in-container.sh' ;;
  *) run='.claude/hooks/check.sh' ;;
esac

# True when check.sh passed on exactly the tree of HEAD in the current folder.
checked() {
  local tree marker
  tree=$(git rev-parse 'HEAD^{tree}' 2>/dev/null) || return 1
  marker=$(git rev-parse --git-path claude-checks-passed) || return 1
  [ -f "$marker" ] && [ "$(tr -d '\r\n' < "$marker")" = "$tree" ]
}

# True when the branch changes only docs, which need no checks.
docs_only() {
  local base='' ref changed
  for ref in origin/HEAD origin/main origin/master; do
    base=$(git merge-base HEAD "$ref" 2>/dev/null) && break
  done
  [ -n "$base" ] || return 1
  changed=$(git diff --name-only "$base" HEAD) || return 1
  [ -z "$changed" ] || ! grep -Evq '(\.(md|txt)$|^docs/)' <<<"$changed"
}

block_unreadable() {
  # Code that needs no block is let through whatever the command turns out to be. The folder is
  # the "cwd" of the input; quotes inside a command are escaped there, so they cannot pose as it.
  local cwd_field='"cwd"[[:space:]]*:[[:space:]]*"([^"]*)"' folder
  if [[ $input =~ $cwd_field ]]; then
    folder=${BASH_REMATCH[1]}
    folder=${folder//\\\\//}
    (cd "$folder" 2>/dev/null && { checked || docs_only; }) && exit 0
  fi
  cat >&2 <<MSG
Blocked: $1, so this gate cannot tell whether the command is a push.
Tell the user; never work around this gate.
MSG
  exit 2
}

# Decide with python3, else python: prints the decision (skip, gate or
# unreadable) and the working directory, each ended by a NUL.
decide='
import json, re, shlex, sys
raw = sys.stdin.buffer.read().decode("utf-8", "replace")
# A shell word: quoted text and $(...) stay whole, so `git -C "$(pwd)" push` is one push.
word = r"""(?:"(?:\\.|[^"\\])*"|\x27[^\x27]*\x27|\$\([^()]*\)|`[^`]*`|\\.|[^\s"\x27`;|&()<>\\])+"""
options = r"""(?:\s+-(?:%s)?(?:\s+(?!-)%s)?)*""" % (word, word)
start = r"""(?:^|[^\w.-])"""
end = r"""(?=[\s;|&()<>`"\x27]|$)"""
git_push = re.compile(start + r"""(?i:git)(?:\.exe)?["\x27]?""" + options + r"\s+push" + end)
# The plain reading as well: any run of characters is one option value.
git_push_plain = re.compile(start + r"(?i:git)(?:\.exe)?(?:\s+-\S+(?:\s+[^-\s]\S*)?)*\s+push" + end)
pr_create = re.compile(start + r"""gh(?:\.exe)?["\x27]?""" + options + r"\s+pr" + options + r"\s+(?:create|new)" + end)
def deletes_only(rest):
    # What follows `git push` in the same simple command: `[<remote>] --delete|-d ...`
    # or `<remote> :a :b` pushes no code. Anything this cannot read counts as a push.
    # A redirection and its target are not arguments, but the words after them are.
    rest = re.sub(r"(?<=\s)(?:\d|&)?>{1,2}(?:&\d|[ \t]*[\w./-]+)(?=[\s;|&)]|$)", " ", rest)
    cut = re.search(r"&?[<>]|[;|&\n()`]", rest)
    if cut and cut.group() not in (";", "|", "&", "\n", ")"):
        return False
    try:
        words = shlex.split(rest[:cut.start()] if cut else rest, comments=True)
    except ValueError:
        return False
    if "--delete" in words or "-d" in words:
        return True
    harmless = ("-q", "--quiet", "-v", "--verbose", "-f", "--force", "--no-verify", "--porcelain")
    names = [w for w in words if w not in harmless]
    return len(names) >= 2 and not names[0].startswith("-") and all(w.startswith(":") and len(w) > 1 for w in names[1:])
def out(decision, cwd=""):
    sys.stdout.buffer.write((decision + "\0" + cwd.replace("\0", " ") + "\0").encode("utf-8"))
    sys.exit(0)
try:
    data = json.loads(raw)
except ValueError:
    data = None
if not isinstance(data, dict):
    out("unreadable" if re.search(r"push|pull_request|pr[\s\\]", raw, re.I) else "skip")
cwd = data.get("cwd") if isinstance(data.get("cwd"), str) else ""
tool = data.get("tool_name")
if tool == "mcp__github__create_pull_request":
    out("gate", cwd)
if tool not in ("Bash", "PowerShell"):
    out("skip")
tool_input = data.get("tool_input") if isinstance(data.get("tool_input"), dict) else {}
cmd = tool_input.get("command") if isinstance(tool_input.get("command"), str) else ""
cmd = cmd.replace("\\\r\n", " ").replace("\\\n", " ")
if pr_create.search(cmd):
    out("gate", cwd)
# Every push in the command is judged: a branch delete passes only when all of them delete.
for pattern in (git_push, git_push_plain):
    for push in pattern.finditer(cmd):
        if not deletes_only(cmd[push.end():]):
            out("gate", cwd)
out("skip")
'
decision=''
dir=''
found=''
for py in python3 python; do
  command -v "$py" >/dev/null 2>&1 || continue
  found=1
  if { IFS= read -r -d '' decision && IFS= read -r -d '' dir; } \
      < <(printf '%s' "$input" | "$py" -I -c "$decide" 2>/dev/null); then
    break
  fi
  decision=''
done
[ -n "$found" ] || block_unreadable 'neither python3 nor python is installed'
case $decision in
  skip) exit 0 ;;
  gate) ;;
  unreadable) block_unreadable 'the hook input is not valid JSON' ;;
  *) block_unreadable 'python could not read the hook input' ;;
esac

cd "${dir:-${CLAUDE_PROJECT_DIR:-.}}" 2>/dev/null || cd "${CLAUDE_PROJECT_DIR:-.}" || exit 0
git rev-parse --git-dir >/dev/null 2>&1 || exit 0

git rev-parse 'HEAD^{tree}' >/dev/null 2>&1 || exit 0
checked && exit 0
docs_only && exit 0

cat >&2 <<MSG
Blocked: the full checks have not passed on this exact code.
Run \`$run\` (use run_in_background if it is slow), fix any
failures, commit, then push or open the pull request again.
If this computer lacks a tool or service they need, run
.claude/hooks/check-in-container.sh, which runs them in a Linux container.
If the checks cannot run here (missing tool or service), say so to the user
instead of working around this gate.
MSG
exit 2
