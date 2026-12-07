---
name: atlas-metrics-logs
description: "MongoDB Atlas server logs and database login history, read-only through the atlas CLI with a separate log-viewer account: download one node's mongod or mongos log (or audit log) for a time window and summarize it by severity with the most frequent errors and warnings, and list failed database authentications by user, address and reason. Use when the user asks \"show me the errors in the logs around 14:00\", \"why did the primary step down\", \"download the mongod log\", \"who failed to log in\", \"are there authentication failures\". Never reads documents and never changes the cluster."
---

# Atlas metrics: logs and access

Both need the **data-access profile**: a second service account, `atlas-metrics-logs`,
with the role **Project Cluster Log Viewer**. It reads logs, not data. The read-only
metrics account never runs these calls, and this account runs nothing else.

Setup once: create the account in the project (Project Identity & Access > Applications),
save it as an `atlas` CLI profile, and set `"data_access_profile": "<profile>"` under
`defaults` in `~/.config/atlas-metrics/config.json` (or pass `--data-profile`). Add the
role **Project Data Access Read Only** only if you also want Search index names
(`atlas-metrics-search --list-indexes`). `doctor` checks the profile's login.

## Run it

The engine is `../../scripts/atlas-metrics.sh`, resolved relative to the directory
of this `SKILL.md`. Call it `$AM` below.

```bash
$AM logs --cluster <name> --host shard-00-01 --start 2026-11-20T13:45:00Z --end 2026-11-20T14:30:00Z
$AM logs --cluster <name> --host shard-00-01 --last 1h --log mongodb-audit-log --output-dir /tmp
$AM access --cluster <name> --last 24h
```

- `--host` must match exactly one node (`atlas-metrics-snapshot`'s `hosts` lists them).
- The `.log.gz` is kept (current directory by default) for grep or a support case.
- Atlas publishes logs in roughly five-minute chunks, so the newest minutes may be missing.

## Read the result

- **Logs:** fatal lines are critical, error lines warn. Lead with the most frequent error
  messages and their component (REPL, NETWORK, STORAGE...), then match their times
  against `atlas-metrics-incident`.
- **Access:** failed logins grouped by user, address and reason. Many failures from one
  address is usually a stale password in one client; from many addresses, look further.

Exit codes are as in `atlas-metrics-snapshot`. Exit 2 with "data-access profile" means
the setup above is missing.
