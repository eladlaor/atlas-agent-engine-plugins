---
name: atlas-metrics-config
description: "MongoDB Atlas cluster configuration, read-only through the atlas CLI: advanced settings that are set (oplog size and retention, default timeouts and write concern, TLS, table scans), whether a change is still being applied, the project's maintenance window, adaptive load shedding, overload simulations, managed slow ms, and every enabled metric alert threshold. Use when the user asks \"what is this cluster configured with\", \"when is maintenance\", \"is a change pending\", \"which alerts do we have\", \"what are our alert thresholds\", \"is slowms managed\". Never changes the cluster."
---

# Atlas metrics: config

What the cluster is set to, as opposed to what it measures. Useful before trusting a
metric ("is slowms managed?") and when a behaviour changed ("is a change pending?").

## Run it

The engine is `../../scripts/atlas-metrics.sh`, resolved relative to the directory
of this `SKILL.md`. Call it `$AM` below.

```bash
$AM config --cluster <name>
$AM config --cluster <name> --format json
```

## Read the result

- **Advanced configuration** lists only settings with a value; the rest are Atlas defaults.
- **Configuration change** `PENDING` means Atlas is still applying a change, which can mean
  rolling restarts. Atlas keeps no history of past changes; for that, `atlas-metrics-incident`
  shows the project's events.
- **Maintenance window:** "no preferred window set" means Atlas picks the time.
- **Metric alert thresholds** are the project's enabled alert lines. Reuse one in a profile
  (`atlas-metrics-profiles`, `--threshold`) to measure against the same line Atlas alerts on.

Exit codes are as in `atlas-metrics-snapshot`.
