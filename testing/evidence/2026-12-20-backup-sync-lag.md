# Sync lag and writer wait during a scheduled backup (2026-12-20)

Review of 2026-12-12: "Test sync lag and writer wait during backups." This is
a measurement, not a pass/fail gate.

**How.** `VERITRA_CAPACITY_HOST=1 scripts/capacity.sh s backup -duration 3m`
(the backup scenario now also runs without Docker: `scheduled-backup` against
the live data directory a third into the window), then the same with `load`
as the baseline. Tier s: 50 accounts, 20,000 seeded messages, 200
attachments, data directory 314 MiB, 1 message per device per minute, 75
sockets. Host process on a 4-CPU cloud container, no CPU or memory limit
(host-process numbers), branch `claude/review-backups-releases`. Synthetic
data only.

| 3-min window | baseline | with backup |
|---|---|---|
| backup run (VACUUM INTO, restore drill) | — | 1 s |
| sync p50 / p99 / max ms | 9.0 / 25.6 / 43.1 | 10.5 / 29.1 / 60.3 |
| realtime delivery p50 / p99 / max ms | 14.0 / 35.4 / 46.7 | 15.4 / 40.4 / 65.3 |
| send p99 / max ms | 7.3 / 8.7 | 8.2 / 11.7 |
| writer acquires / waits | 2,074 / 1,324 | 2,081 / 1,319 |
| writer acquire mean / p99 bucket ms | 1.63 / ≤10 | 1.63 / ≤10 |
| writer mean queue | 0.0186 | 0.0185 |
| errors, 5xx, missed deliveries | 0 | 0 |

**Reading.** At this size the backup takes about a second, and the window
shows no writer-wait change; the worst sync and delivery times rose by about
17-19 ms, which fits a short stall while the backup ran, but one run each
cannot separate that from noise. The window-wide figures dilute a 1-second
event: the load tool keeps no per-second series, so the latency during the
backup itself is not isolated here.

**Not measured.** Larger data (tier m, c8), a CPU-limited container (needs
Docker), backups that take minutes, and offline catch-up during a backup.
Run `scripts/capacity.sh m backup` with Docker on the target host for those.
