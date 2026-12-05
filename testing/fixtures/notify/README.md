# veritra-notify recorded responses

Recorded shapes of the three read-only APIs the bot polls, served by a local
fake in `mobile/test/notify_bot_e2e_test.dart`:

- `grafana-alerts.json`: Grafana Cloud's Alertmanager-compatible
  `GET /api/v2/alerts` with one active alert. Its summary carries hostile
  text: a right-to-left override, a NUL and markup.
- `grafana-after-revoke.json`: a new alert, used after the bot is revoked.
- `github-issues.json`: `GET /repos/{owner}/{repo}/issues?labels=alert`. It
  holds one issue, plus one pull request, which the issues API also returns
  and the bot ignores.
- `healthchecks-checks.json`: Healthchecks.io `GET /api/v3/checks/` with a
  read-only key. One check is down and one is up.

The IDs, keys and URLs are made up.
