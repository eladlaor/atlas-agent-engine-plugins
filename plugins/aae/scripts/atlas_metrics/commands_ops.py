"""Operational context: cluster configuration, maintenance and simulations, and backup health.

Every read here is a Project Read Only call. None of them is a metric: they explain metrics
("a change was still being applied", "an overload test was running") or check what the
cluster promises (backups on schedule).
"""

from __future__ import annotations

from datetime import datetime, timedelta
from typing import Any, Dict, List, Optional

from atlas_metrics.constants import (
    SNAPSHOT_FREQUENCY_SECONDS,
    SNAPSHOT_OVERDUE_CRIT,
    SNAPSHOT_OVERDUE_WARN,
    Command,
    Severity,
)
from atlas_metrics.context import RunContext, all_pages
from atlas_metrics.errors import AtlasCliError, UsageError
from atlas_metrics.logging_setup import get_logger
from atlas_metrics.report import Report, Section
from atlas_metrics.summarize import human
from atlas_metrics.time_window import Window, iso, parse_instant, utc_now

log = get_logger("commands.ops")

DAY_NAMES = {1: "Sunday", 2: "Monday", 3: "Tuesday", 4: "Wednesday", 5: "Thursday",
             6: "Friday", 7: "Saturday"}
PENDING_CHANGE = "PENDING"


def _cluster(ctx: RunContext) -> str:
    cluster = ctx.flag("cluster")
    if not cluster:
        raise UsageError("--cluster is required")
    return cluster


def _require_dict(payload: Any, what: str) -> Dict[str, Any]:
    if not isinstance(payload, dict):
        raise AtlasCliError(f"{what}: expected an object in the response, got: {str(payload)[:200]}")
    return payload


def _instant(item: Dict[str, Any], key: str, what: str) -> Optional[datetime]:
    stamp = item.get(key)
    if not stamp:
        return None
    try:
        return parse_instant(stamp)
    except UsageError as exc:
        raise AtlasCliError(f"{what}: unreadable {key} time {stamp!r}") from exc


def maintenance_text(window: Dict[str, Any]) -> str:
    """The project's maintenance window in one line."""
    if window.get("dayOfWeek") is None:
        return "no preferred window set (Atlas picks the time)"
    day = DAY_NAMES.get(window["dayOfWeek"], f"day {window['dayOfWeek']}")
    text = f"{day} {window.get('hourOfDay', '?')}:00 {window.get('timeZoneId') or 'UTC'}"
    if window.get("startASAP"):
        text += ", pending maintenance set to start as soon as possible"
    if window.get("numberOfDeferrals"):
        text += f", deferred {window['numberOfDeferrals']} time(s)"
    return text


def managed_slow_ms(ctx: RunContext) -> bool:
    """Whether Atlas tunes the slow-operation threshold itself (a project setting)."""
    value = ctx.cli.api(Command.MANAGED_SLOW_MS)
    if not isinstance(value, bool):
        raise AtlasCliError(f"managed slow ms: expected true or false, got {str(value)[:100]}")
    return value


# ------------------------------------------------------ incident: cluster context

def add_cluster_context(ctx: RunContext, cluster: str, window: Optional[Window],
                        report: Report) -> Section:
    """What else was going on: a pending change, the maintenance window, adaptive behaviour,
    overload simulations (those overlapping `window`, or all of them without one)."""
    section = Section("Cluster context", ["item", "value"])
    status = _require_dict(ctx.cli.api(Command.CLUSTER_STATUS, {"clusterName": cluster}),
                           "cluster status")
    change = status.get("changeStatus")
    section.rows.append(["configuration change", f"{change} (now; Atlas keeps no history)"])
    if change == PENDING_CHANGE:
        section.notes.append("A configuration change is still being applied. If it started "
                             "before the incident, rolling restarts can explain elections, "
                             "connection drops and latency spikes.")
    maintenance = _require_dict(ctx.cli.api(Command.MAINTENANCE_WINDOW), "maintenance window")
    section.rows.append(["maintenance window", maintenance_text(maintenance)])
    adaptive = _require_dict(ctx.cli.api(Command.ADAPTIVE_SETTINGS, {"clusterName": cluster}),
                             "adaptive settings")
    effective = adaptive.get("effectiveAdaptiveSettings") or {}
    section.rows.append(["adaptive settings",
                         ", ".join(f"{k}={v}" for k, v in sorted(effective.items())) or "none"])
    for sim in all_pages(ctx.cli, Command.OVERLOAD_SIMULATIONS, {"clusterName": cluster},
                         "overload simulations", section):
        started = _instant(sim, "requestDate", "overload simulation")
        if started is None:
            raise AtlasCliError(f"overload simulation {sim.get('simulationId', '?')} has no requestDate")
        ended = started + timedelta(seconds=sim.get("durationSeconds") or 0)
        if window is None or (started <= window.end and ended >= window.start):
            section.rows.append(["overload simulation",
                                 f"{iso(started)} for {sim.get('durationSeconds')}s, "
                                 f"state {sim.get('state')}"])
            if window is not None:
                section.notes.append("An overload protection simulation overlapped the window: "
                                     "its load is synthetic.")
    report.sections.append(section)
    return section


# ------------------------------------------------------------------------ config

def cmd_config(ctx: RunContext) -> Report:
    cluster = _cluster(ctx)
    report = Report("config", f"Configuration of {cluster}", {"cluster": cluster})
    args = _require_dict(ctx.cli.api(Command.PROCESS_ARGS, {"clusterName": cluster}),
                         "advanced configuration")
    section = Section("Advanced configuration (set values only)", ["setting", "value"])
    for key in sorted(k for k in args if k != "links"):
        value = args[key]
        if value not in (None, [], {}, ""):
            section.rows.append([key, value])
    report.sections.append(section)
    context = add_cluster_context(ctx, cluster, None, report)
    context.rows.append(["managed slow ms", "on" if managed_slow_ms(ctx) else "off"])
    alerts = Section("Metric alert thresholds (enabled)",
                     ["metric", "operator", "threshold", "units", "mode", "event"])
    configs = all_pages(ctx.cli, Command.ALERT_CONFIGS, {}, "alert configurations", alerts)
    for item in configs:
        metric = item.get("metricThreshold") or item.get("threshold")
        if not item.get("enabled") or not isinstance(metric, dict):
            continue
        alerts.rows.append([metric.get("metricName", ""), metric.get("operator"),
                            metric.get("threshold"), metric.get("units"), metric.get("mode"),
                            item.get("eventTypeName")])
        alerts.data.append(item)
    alerts.notes.append(f"{len(configs)} alert configurations in the project; only enabled ones "
                        "with a numeric threshold are listed. Copy a threshold into a profile with "
                        "--threshold or the config file to measure against the same line.")
    report.sections.append(alerts)
    return report


# ------------------------------------------------------------------------ backup

def _smallest_interval(schedule: Dict[str, Any]) -> Optional[int]:
    """Seconds between snapshots under the most frequent policy item, or None without one."""
    seconds: List[int] = []
    for policy in schedule.get("policies") or []:
        for item in policy.get("policyItems") or []:
            kind = item.get("frequencyType")
            if kind not in SNAPSHOT_FREQUENCY_SECONDS:
                raise AtlasCliError(f"backup schedule: unknown frequencyType {kind!r}")
            # Only hourly and daily intervals are multipliers; for weekly and longer the
            # interval is a day of the week or month.
            factor = (item.get("frequencyInterval") or 1) if kind in ("hourly", "daily") else 1
            seconds.append(SNAPSHOT_FREQUENCY_SECONDS[kind] * factor)
    return min(seconds) if seconds else None


def cmd_backup(ctx: RunContext) -> Report:
    cluster = _cluster(ctx)
    now = utc_now()
    report = Report("backup", f"Backups of {cluster}", {"cluster": cluster, "checked at": iso(now)})
    schedule = _require_dict(ctx.cli.api(Command.BACKUP_SCHEDULE, {"clusterName": cluster}),
                             "backup schedule")
    policy = Section("Snapshot policy", ["frequency", "every", "kept for"])
    for item in [i for p in schedule.get("policies") or [] for i in p.get("policyItems") or []]:
        policy.rows.append([item.get("frequencyType"), item.get("frequencyInterval"),
                            f"{item.get('retentionValue')} {item.get('retentionUnit')}"])
    policy.notes.append(f"next scheduled snapshot: {schedule.get('nextSnapshot') or 'unknown'}; "
                        f"point-in-time restore window: {schedule.get('restoreWindowDays')} days")
    report.sections.append(policy)

    snaps_section = Section("Snapshots, newest first",
                            ["created", "status", "type", "frequency", "size", "expires"])
    snapshots = all_pages(ctx.cli, Command.BACKUP_SNAPSHOTS, {"clusterName": cluster},
                          "backup snapshots", snaps_section)
    snapshots.sort(key=lambda s: s.get("createdAt") or "", reverse=True)
    for snap in snapshots:
        snaps_section.rows.append([snap.get("createdAt"), snap.get("status"), snap.get("snapshotType"),
                                   snap.get("frequencyType"), human(snap.get("storageSizeBytes"), "BYTES"),
                                   snap.get("expiresAt")])
        snaps_section.data.append(snap)
    _judge_snapshots(snapshots, _smallest_interval(schedule), now, report, snaps_section)
    report.sections.append(snaps_section)

    archives = Section("Online archives", ["namespace", "state", "paused"])
    for item in all_pages(ctx.cli, Command.ONLINE_ARCHIVES, {"clusterName": cluster},
                          "online archives", archives):
        archives.rows.append([f"{item.get('dbName')}.{item.get('collName')}", item.get("state"),
                              item.get("paused")])
        archives.data.append(item)
        if item.get("state") in ("ORPHANED", "DELETED") or item.get("paused"):
            report.severities.append(Severity.WARN)
    if not archives.rows:
        archives.notes.append("none configured")
    report.sections.append(archives)
    return report


def _judge_snapshots(snapshots: List[Dict[str, Any]], interval: Optional[int], now: datetime,
                     report: Report, section: Section) -> None:
    failed = [s for s in snapshots if s.get("status") == "failed"]
    if failed:
        report.severities.append(Severity.WARN)
        section.notes.append(f"{len(failed)} failed snapshot(s), newest {failed[0].get('createdAt')}.")
    completed = [s for s in snapshots if s.get("status") == "completed"]
    if interval is None:
        section.notes.append("No snapshot policy: scheduled backups are not configured.")
        return
    if not completed:
        report.severities.append(Severity.CRIT)
        section.notes.append("No completed snapshot exists although a policy is set.")
        return
    newest = _instant(completed[0], "createdAt", "backup snapshot")
    age = (now - newest).total_seconds()
    expected = timedelta(seconds=interval)
    verdict = ("CRIT" if age > SNAPSHOT_OVERDUE_CRIT * interval else
               "WARN" if age > SNAPSHOT_OVERDUE_WARN * interval else "ok")
    if verdict != "ok":
        report.severities.append(Severity.CRIT if verdict == "CRIT" else Severity.WARN)
    section.notes.append(f"Newest completed snapshot is {timedelta(seconds=int(age))} old; the "
                         f"most frequent policy expects one every {expected} ({verdict}; warn "
                         f"past {SNAPSHOT_OVERDUE_WARN}×, crit past {SNAPSHOT_OVERDUE_CRIT}×).")
