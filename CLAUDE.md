# CLAUDE.md

Read [AGENTS.md](AGENTS.md). It is the only instruction file for this
repository; this pointer exists so agents that look for `CLAUDE.md` find it.

## Checks before a push

- In Claude web sessions, `.claude/hooks/session-start.sh` installs the dependencies.
- Commit, then run the checks before every push and pull request. They take a while: run them in the background.
  - Claude web and Linux: `.claude/hooks/check.sh`.
  - Windows and Mac: `.claude/hooks/check-in-container.sh`, which runs the same checks on the commit at `HEAD` in a Linux container. It needs Docker Desktop running.
- In every Claude session, on the web and on a computer, pushes and pull requests are blocked until the checks passed on the exact code being pushed. A change that touches only documents passes. A push typed by hand in a terminal is not checked.
