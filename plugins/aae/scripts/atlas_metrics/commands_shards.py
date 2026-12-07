"""Sharded clusters: balancer and config-server state, load per shard, series per shard.

The per-shard numbers come from Atlas's sharding insights, which average each shard's member
processes. A replica set has none: Atlas answers 400, which is turned into a plain usage error.
"""

from __future__ import annotations

from typing import Any, List, Tuple

from atlas_metrics.commands_cluster import add_series_section, require_answerable, window_for
from atlas_metrics.constants import (
    DEFAULT_HISTORY_WINDOW,
    SHARD_ALERT_CRIT,
    SHARD_ALERT_WARN,
    SHARD_GRANULARITY_SECONDS,
    SHARD_MAX_POINTS,
    SHARD_MEASUREMENTS,
    UNSHARDED_ERROR_CODE,
    Command,
    Severity,
)
from atlas_metrics.context import SERIES_COLUMNS, RunContext, all_pages, require_list
from atlas_metrics.errors import AtlasCliError, UsageError
from atlas_metrics.logging_setup import get_logger
from atlas_metrics.report import Report, Section
from atlas_metrics.summarize import SeriesSummary, human, summarize_series
from atlas_metrics.time_window import Window, iso

log = get_logger("commands.shards")

UNAVAILABLE = "UNAVAILABLE"


def shard_granularity(window: Window) -> str:
    """The finest per-shard granularity that keeps the window under Atlas's 1000-point cap."""
    span = window.span.total_seconds()
    for name, seconds in SHARD_GRANULARITY_SECONDS:
        if span / seconds <= SHARD_MAX_POINTS:
            return name
    raise UsageError(f"a {window.describe()} window is too long for per-shard series: Atlas "
                     f"returns at most {SHARD_MAX_POINTS} points per series, even at "
                     f"{SHARD_GRANULARITY_SECONDS[-1][0]}. Shorten it.")


def cmd_shards(ctx: RunContext) -> Report:
    cluster = ctx.flag("cluster")
    if not cluster:
        raise UsageError("--cluster is required")
    if ctx.args.granularity:
        raise UsageError("shards takes no --granularity: it picks the finest one Atlas allows "
                         "for the window (per-shard series have their own scale)")
    measurements = list(dict.fromkeys(ctx.args.measurement or []))
    bad = [m for m in measurements if m not in SHARD_MEASUREMENTS]
    if bad:
        raise UsageError(f"--measurement {bad} not offered per shard; choose from "
                         f"{', '.join(SHARD_MEASUREMENTS)}")
    require_answerable(ctx, cluster)
    report = Report("shards", f"Shards of {cluster}", {"cluster": cluster})
    _state(ctx, cluster, report)
    _load(ctx, cluster, report)
    if measurements:
        _series(ctx, cluster, measurements, report)
    return report


def _state(ctx: RunContext, cluster: str, report: Report) -> None:
    try:
        insights = ctx.cli.api(Command.SHARDING_INSIGHTS, {"clusterName": cluster})
    except AtlasCliError as exc:
        if UNSHARDED_ERROR_CODE in str(exc):
            raise UsageError(f"{cluster} is a replica set, not a sharded cluster, so it has no "
                             "shards. Use snapshot or history for its nodes.") from exc
        raise
    if not isinstance(insights, dict):
        raise AtlasCliError(f"sharding insights: expected an object, got {str(insights)[:200]}")
    window = insights.get("balancingWindow") or {}
    section = Section("Sharding state", ["item", "value"])
    section.rows += [
        ["shards", insights.get("totalShards")],
        ["balancer", insights.get("balancerState")],
        ["config servers", insights.get("configServerStatus")],
        ["balancing window", f"{window.get('status')} {window.get('startTime') or ''}"
                             f"{'–' + window['endTime'] if window.get('endTime') else ''}".strip()],
    ]
    if insights.get("configServerStatus") == UNAVAILABLE:
        report.severities.append(Severity.CRIT)
        section.notes.append("The config servers are unavailable: chunk migrations and metadata "
                             "changes stop until they are back.")
    report.sections.append(section)


def _load(ctx: RunContext, cluster: str, report: Report) -> None:
    section = Section("Load per shard (now)",
                      ["shard", "data", "sharded colls", "CPU avg/max %", "reads/s avg/max",
                       "writes/s avg/max", "read latency", "range deletions", "alerts"])
    shards = all_pages(ctx.cli, Command.SHARD_METRICS, {"clusterName": cluster},
                       "shard metrics", section)
    for shard in shards:
        alerts = shard.get("alerts") or []
        for alert in alerts:
            level = str(alert.get("severity", "")).upper()
            if level in SHARD_ALERT_CRIT:
                report.severities.append(Severity.CRIT)
            elif level in SHARD_ALERT_WARN:
                report.severities.append(Severity.WARN)
        for warning in shard.get("warnings") or []:
            report.add_warning(f"{shard.get('replicaSetName')}: {warning}")
        section.rows.append([
            shard.get("replicaSetName"), human(shard.get("dataSizeBytes"), "BYTES"),
            shard.get("shardedCollections"), _pair(shard.get("cpuUtilization"), "averagePercent",
                                                   "maximumPercent"),
            _pair(shard.get("readOperationsPerSecond"), "average", "maximum"),
            _pair(shard.get("writeOperationsPerSecond"), "average", "maximum"),
            human(shard.get("readLatencyMicroseconds"), "MICROSECONDS"),
            shard.get("rangeDeleterTasks"),
            "; ".join(f"{a.get('severity')}: {a.get('message')}" for a in alerts)])
        section.data.append(shard)
    sizes = [s.get("dataSizeBytes") for s in shards if isinstance(s.get("dataSizeBytes"), (int, float))]
    if len(sizes) > 1 and min(sizes) > 0:
        section.notes.append(f"Data skew: the largest shard holds {max(sizes) / min(sizes):.1f}× "
                             "the data of the smallest.")
    report.sections.append(section)


def _pair(values: Any, avg_key: str, max_key: str) -> str:
    if not isinstance(values, dict):
        return ""
    return f"{_num(values.get(avg_key))} / {_num(values.get(max_key))}"


def _num(value: Any) -> str:
    return "—" if value is None else f"{value:.1f}" if isinstance(value, float) else str(value)


def _series(ctx: RunContext, cluster: str, measurements: List[str], report: Report) -> None:
    window = window_for(ctx, DEFAULT_HISTORY_WINDOW, check_points=False)
    granularity = shard_granularity(window)
    node_type = ctx.args.node_type or "ALL"
    payload = ctx.cli.api(Command.SHARD_MEASUREMENTS, {
        "clusterName": cluster, "m": measurements, "granularity": granularity,
        "start": iso(window.start), "end": iso(window.end), "nodeType": node_type})
    rows: List[Tuple[str, SeriesSummary]] = []
    for raw in require_list(payload, "measurements", "shard measurements"):
        rows.append((str(raw.get("replicaSetName", "?")), summarize_series(raw)))
    report.context.update({"window": f"{iso(window.start)} → {iso(window.end)}",
                           "shard granularity": granularity, "node type": node_type})
    section = add_series_section(report, "Series per shard (each averages its members)", rows,
                                 SERIES_COLUMNS)
    section.notes.append("A null point means Atlas had no reading (it is a gap, never zero load); "
                         "new shards have none for their first minutes.")
