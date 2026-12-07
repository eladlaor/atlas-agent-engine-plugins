"""Reads that need the optional data-access profile: one node's log, and access history.

They run as a second account (Project Cluster Log Viewer), never as the read-only metrics
account; RunContext.data_cli() refuses when that profile isn't configured. Neither reads any
document in the cluster.
"""

from __future__ import annotations

import gzip
import json
from collections import Counter
from pathlib import Path
from typing import Any, Dict, List, Tuple

from atlas_metrics.commands_cluster import nodes_for, window_for
from atlas_metrics.constants import (
    DEFAULT_ACCESS_LOG_LINES,
    LOG_SEVERITY_NAMES,
    LOG_TOP_MESSAGES,
    Command,
    Severity,
)
from atlas_metrics.context import RunContext, require_list
from atlas_metrics.errors import AtlasCliError, UsageError
from atlas_metrics.logging_setup import get_logger
from atlas_metrics.report import Report, Section
from atlas_metrics.time_window import epoch_ms, iso

log = get_logger("commands.data")

DEFAULT_LOG_WINDOW = "PT1H"
DEFAULT_ACCESS_WINDOW = "P1D"
AUDIT_MARKER = "audit"
LOUD_LEVELS = ("F", "E", "W")


# -------------------------------------------------------------------------- logs

def cmd_logs(ctx: RunContext) -> Report:
    if not ctx.args.host:
        raise UsageError("logs needs --host: Atlas serves one node's log at a time (`hosts` lists them)")
    data_cli = ctx.data_cli()  # fail on a missing profile before resolving anything else
    window = window_for(ctx, DEFAULT_LOG_WINDOW, check_points=False)
    cluster, nodes = nodes_for(ctx, default_nodes="all")
    if len(nodes) != 1:
        raise UsageError(f"--host {ctx.args.host!r} matches {len(nodes)} processes "
                         f"({', '.join(p.alias for p in nodes)}); make it specific to one")
    proc = nodes[0]
    hostname = proc.process_id.rsplit(":", 1)[0]
    log_name = ctx.args.log
    out_dir = Path(ctx.args.output_dir or ".").expanduser()
    if not out_dir.is_dir():
        raise UsageError(f"--output-dir {out_dir} is not a directory")
    path = out_dir / (f"{hostname}_{log_name}_{window.start:%Y%m%dT%H%M%SZ}_"
                      f"{window.end:%Y%m%dT%H%M%SZ}.log.gz")
    if path.exists():
        raise UsageError(f"{path} already exists; move it, or pass --output-dir <another directory>")
    size = data_cli.download(Command.CLUSTER_LOG, {
        "hostName": hostname, "logName": log_name,
        "startDate": int(window.start.timestamp()), "endDate": int(window.end.timestamp())},
        str(path))
    report = Report("logs", f"{log_name} log of {proc.alias}",
                    {"cluster": cluster, "node": proc.label(), "window":
                     f"{iso(window.start)} → {iso(window.end)}", "file": str(path), "bytes": size})
    lines = _read_lines(path)
    if AUDIT_MARKER in log_name:
        _audit_summary(lines, report)
    else:
        _server_summary(lines, report)
    return report


def _read_lines(path: Path) -> List[str]:
    try:
        with gzip.open(path, "rt", encoding="utf-8", errors="replace") as fh:
            return fh.read().splitlines()
    except (OSError, EOFError) as exc:
        raise AtlasCliError(f"the downloaded log {path} is not a readable gzip file: {exc}") from exc


def _parse(lines: List[str]) -> Tuple[List[Dict[str, Any]], int]:
    entries, unparsed = [], 0
    for line in lines:
        try:
            entry = json.loads(line)
        except json.JSONDecodeError:
            unparsed += 1
            continue
        if isinstance(entry, dict):
            entries.append(entry)
        else:
            unparsed += 1
    return entries, unparsed


def _server_summary(lines: List[str], report: Report) -> None:
    entries, unparsed = _parse(lines)
    levels = Counter(str(e.get("s", "?")) for e in entries)
    counts = Section("Lines by severity", ["severity", "lines"])
    for code, name in LOG_SEVERITY_NAMES.items():
        if levels.get(code):
            counts.rows.append([name, levels[code]])
    for code in sorted(set(levels) - set(LOG_SEVERITY_NAMES)):
        counts.rows.append([f"other ({code})", levels[code]])
    counts.notes.append(f"{len(lines)} lines; {unparsed} not structured JSON")
    report.sections.append(counts)
    if levels.get("F"):
        report.severities.append(Severity.CRIT)
    elif levels.get("E"):
        report.severities.append(Severity.WARN)
    top = Counter((e.get("s"), e.get("c"), e.get("msg")) for e in entries if e.get("s") in LOUD_LEVELS)
    messages = Section(f"Most frequent fatal, error and warning messages (top {LOG_TOP_MESSAGES})",
                       ["severity", "component", "message", "count"])
    for (level, component, msg), count in top.most_common(LOG_TOP_MESSAGES):
        messages.rows.append([LOG_SEVERITY_NAMES.get(level, level), component, msg, count])
    if not messages.rows:
        messages.notes.append("none in this window")
    report.sections.append(messages)


def _audit_summary(lines: List[str], report: Report) -> None:
    entries, unparsed = _parse(lines)
    section = Section("Audit events by action and result", ["action", "result", "count"])
    for (action, result), count in Counter((e.get("atype"), e.get("result"))
                                           for e in entries).most_common():
        section.rows.append([action, result, count])
    section.notes.append(f"{len(lines)} lines; {unparsed} not structured JSON; result 0 is success")
    report.sections.append(section)


# ------------------------------------------------------------------------ access

def cmd_access(ctx: RunContext) -> Report:
    cluster = ctx.flag("cluster")
    if not cluster:
        raise UsageError("--cluster is required")
    data_cli = ctx.data_cli()
    window = window_for(ctx, DEFAULT_ACCESS_WINDOW, check_points=False)
    payload = data_cli.api(Command.ACCESS_HISTORY, {
        "clusterName": cluster, "start": epoch_ms(window.start), "end": epoch_ms(window.end),
        "nLogs": ctx.args.lines or DEFAULT_ACCESS_LOG_LINES})
    entries = require_list(payload, "accessLogs", "access history")
    report = Report("access", f"Database authentication on {cluster}",
                    {"cluster": cluster, "window": f"{iso(window.start)} → {iso(window.end)}",
                     "entries": len(entries)})
    failed = [e for e in entries if e.get("authResult") is False]
    summary = Section("Failed authentications by user, address and reason",
                      ["user", "ip address", "reason", "count", "latest"])
    groups: Dict[Tuple[Any, Any, Any], List[Dict[str, Any]]] = {}
    for entry in failed:
        groups.setdefault((entry.get("username"), entry.get("ipAddress"),
                           entry.get("failureReason")), []).append(entry)
    for (user, ip, reason), items in sorted(groups.items(), key=lambda kv: -len(kv[1])):
        summary.rows.append([user, ip, reason, len(items),
                             max(str(i.get("timestamp") or "") for i in items)])
    summary.notes.append(f"{len(entries) - len(failed)} successful, {len(failed)} failed")
    if len(entries) >= (ctx.args.lines or DEFAULT_ACCESS_LOG_LINES):
        summary.notes.append("Atlas returned as many entries as asked for; raise --lines to see "
                             "the rest of the window.")
    if failed:
        report.severities.append(Severity.WARN)
    report.sections.append(summary)
    return report
