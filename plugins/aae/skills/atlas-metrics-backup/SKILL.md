---
name: atlas-metrics-backup
description: "MongoDB Atlas backup health, read-only through the atlas CLI: the snapshot policy, every snapshot with its status and size, whether the newest completed snapshot is on schedule, failed snapshots, the point-in-time restore window, and online archives. Use when the user asks \"are my backups running\", \"when was the last snapshot\", \"did a backup fail\", \"what is my backup policy\", \"how far back can I restore\", \"is the online archive healthy\". Never changes the cluster and never starts a backup or restore."
---

# Atlas metrics: backup

Checks the cluster against its own snapshot policy. The newest **completed** snapshot is
compared with the most frequent policy interval: older than 2× warns, older than 4× is
critical. A policy with no completed snapshot at all is critical.

## Run it

The engine is `../../scripts/atlas-metrics.sh`, resolved relative to the directory
of this `SKILL.md`. Call it `$AM` below.

```bash
$AM backup --cluster <name>
$AM backup --cluster <name> --format json
```

## Read the result

- **Lead with the schedule verdict**, then any failed snapshots.
- An hourly policy item "every 6" means every six hours. For weekly and monthly items the
  number is a day of the week or month, not a multiplier.
- The read-only account can't see restore jobs, exports or the compliance policy (Atlas
  answers 401). Check those in the Atlas UI.

Exit codes are as in `atlas-metrics-snapshot`: 1 means overdue or failed snapshots.
