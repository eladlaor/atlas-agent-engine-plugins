"""Finer-scope commands: per collection, per query shape, per Search index."""

from __future__ import annotations

from typing import Any, Dict, List, Tuple

from atlas_metrics.constants import (
    DEFAULT_HISTORY_WINDOW,
    DEFAULT_TOP_N,
    SHAPE_HASH_LENGTH,
    SHAPE_SUMMARY_LIMIT,
    ClusterView,
    Command,
    Severity,
    Source,
)
from atlas_metrics.commands_cluster import (
    add_series_section,
    nodes_for,
    require_answerable,
    resolve_profile,
    summarize_payload,
    window_for,
)
from atlas_metrics.context import (
    SERIES_COLUMNS,
    RunContext,
    all_pages,
    collect_atlas_notes,
    require_list,
    window_context,
)
from atlas_metrics.errors import AtlasCliError, NoDataError, UsageError
from atlas_metrics.logging_setup import get_logger
from atlas_metrics.measurement_catalog import QUERY_SHAPE_COMMANDS
from atlas_metrics.report import Report, Section
from atlas_metrics.summarize import SeriesSummary, human
from atlas_metrics.time_window import epoch_ms, iso

log = get_logger("commands.finer")

NAMESPACE_COLUMNS = ["namespace", "measurement", "last", "avg", "max", "p95", "peak at", "status"]

PIN_HINT = (
    "Collection latency is collected for the busiest namespaces automatically and for any "
    "namespace you pin. Pinning changes a cluster setting, so these skills never do it: pin in "
    "the Atlas UI (Metrics → Collection latency) or with `atlas api collectionLevelMetrics "
    "pinNamespaces` yourself."
)


def _split_namespace(namespace: str) -> Tuple[str, str]:
    db, dot, coll = namespace.partition(".")
    if not dot or not db or not coll:
        raise UsageError(f"namespace {namespace!r} must look like <database>.<collection>")
    return db, coll


# ------------------------------------------------------------------ collections

def cmd_collections(ctx: RunContext) -> Report:
    profile = resolve_profile(ctx, Source.COLLECTION, "collection-latency")
    window = window_for(ctx, DEFAULT_HISTORY_WINDOW)
    cluster = ctx.flag("cluster")
    if not cluster:
        raise UsageError("--cluster is required")
    require_answerable(ctx, cluster)
    view = ClusterView(ctx.args.view.upper()) if ctx.args.view else ClusterView.PRIMARY
    top = ctx.args.top or DEFAULT_TOP_N
    span = {"start": iso(window.start), "end": iso(window.end)}
    report = Report("collections", f"Collection latency on {cluster} — profile {profile.name}",
                    {"cluster": cluster, "view": str(view), "profile": profile.name,
                     **window_context(window)})
    if ctx.args.granularity:
        raise UsageError("collections takes no --granularity: Atlas picks it for this endpoint")
    report.context.pop("granularity")  # Atlas picks it for this endpoint
    if ctx.args.host:
        if ctx.args.view:
            raise UsageError("--view picks a cluster-wide view; with --host the node is the view")
        return _collections_per_node(ctx, profile, span, top, report)

    ranked_payload = ctx.cli.api(Command.COLL_NAMESPACES,
                                 {"clusterName": cluster, "clusterView": str(view), **span})
    collect_atlas_notes(report, ranked_payload)
    ranked = list(require_list(ranked_payload, "rankedNamespaces", "collection ranking"))
    pinned_payload = ctx.cli.api(Command.COLL_PINNED, {"clusterName": cluster})
    pinned = list(require_list(pinned_payload, "pinnedNamespaces", "pinned namespaces"))

    ranking = Section("Busiest namespaces by total execution time", ["rank", "namespace", "pinned"])
    for i, ns in enumerate(ranked[:top], 1):
        ranking.rows.append([i, ns, "yes" if ns in pinned else ""])
        ranking.data.append({"rank": i, "namespace": ns, "pinned": ns in pinned})
    ranking.notes.append(PIN_HINT)
    report.sections.append(ranking)

    targets = list(ctx.args.namespace or []) or ranked[:top]
    if not targets:
        raise NoDataError(f"no collection-level activity recorded for {cluster} in "
                          f"{window.describe()}, and no --namespace given. {PIN_HINT}")
    rows: List[Tuple[str, SeriesSummary]] = []
    for ns in targets:
        db, coll = _split_namespace(ns)
        payload = ctx.cli.api(Command.COLL_MEASUREMENTS, {
            "clusterName": cluster, "clusterView": str(view), "databaseName": db,
            "collectionName": coll, "metrics": list(profile.measurements), **span})
        collect_atlas_notes(report, payload)
        rows += [(ns, s) for s in summarize_payload(payload, profile, f"collStats {ns}")]
    add_series_section(report, profile.description, rows, NAMESPACE_COLUMNS)
    return report


def _collections_per_node(ctx: RunContext, profile, span: Dict[str, str], top: int,
                          report: Report) -> Report:
    """The same latency, measured on the nodes whose hostname contains --host."""
    _, nodes = nodes_for(ctx, default_nodes="all")
    rows: List[Tuple[str, SeriesSummary]] = []
    for proc in nodes:
        ranked_payload = ctx.cli.api(Command.PROC_NAMESPACES, {"processId": proc.process_id, **span})
        collect_atlas_notes(report, ranked_payload)
        ranked = list(require_list(ranked_payload, "rankedNamespaces", "collection ranking"))
        ranking = Section(f"Busiest namespaces on {proc.label()}", ["rank", "namespace"])
        for i, ns in enumerate(ranked[:top], 1):
            ranking.rows.append([i, ns])
        ranking.notes.append(PIN_HINT)
        report.sections.append(ranking)
        for ns in list(ctx.args.namespace or []) or ranked[:top]:
            db, coll = _split_namespace(ns)
            payload = ctx.cli.api(Command.PROC_COLL_MEASUREMENTS, {
                "processId": proc.process_id, "databaseName": db, "collectionName": coll,
                "metrics": list(profile.measurements), **span})
            collect_atlas_notes(report, payload)
            rows += [(f"{proc.alias} {ns}", s)
                     for s in summarize_payload(payload, profile, f"collStats {ns} on {proc.alias}")]
    if not rows:
        raise NoDataError(f"no collection-level activity recorded on {ctx.args.host!r} in "
                          f"this window, and no --namespace given. {PIN_HINT}")
    report.context["host"] = ctx.args.host
    add_series_section(report, profile.description, rows, NAMESPACE_COLUMNS)
    return report


# ----------------------------------------------------------------- query shapes

_SHAPE_SORT_KEYS = {
    "total-time": "totalWorkingMillis", "avg-time": "avgWorkingMillis", "count": "execCount",
    "p99": "p99ExecMicros", "docs-examined": "docsExamined", "docs-ratio": "docsExaminedRatio",
    "keys-ratio": "keysExaminedRatio", "cpu": "cpuTime", "bytes-read": "bytesRead",
}
SHAPE_SORTS = tuple(_SHAPE_SORT_KEYS)


def cmd_query_shapes(ctx: RunContext) -> Report:
    window = window_for(ctx, DEFAULT_HISTORY_WINDOW)
    cluster = ctx.flag("cluster")
    if not cluster:
        raise UsageError("--cluster is required")
    require_answerable(ctx, cluster)
    commands = ctx.args.shape_command or []
    bad = [c for c in commands if c not in QUERY_SHAPE_COMMANDS]
    if bad:
        raise UsageError(f"--command {bad} not in {sorted(QUERY_SHAPE_COMMANDS)}")
    span = {"since": epoch_ms(window.start), "until": epoch_ms(window.end)}
    report = Report("query-shapes", f"Query shapes on {cluster}",
                    {"cluster": cluster, "window": f"{iso(window.start)} → {iso(window.end)}"})
    if ctx.args.shape:
        return _shape_details(ctx, cluster, span, report)
    top = ctx.args.top or DEFAULT_TOP_N
    if top > SHAPE_SUMMARY_LIMIT:
        raise UsageError(f"--top can be at most {SHAPE_SUMMARY_LIMIT}: Atlas ranks only that many "
                         "query shapes per request")
    sort_key = _SHAPE_SORT_KEYS[ctx.args.sort or "total-time"]
    payload = ctx.cli.api(Command.SHAPE_SUMMARIES, {
        "clusterName": cluster, "namespaces": ctx.args.namespace or [], "commands": commands,
        "nSummaries": SHAPE_SUMMARY_LIMIT, **span})
    collect_atlas_notes(report, payload)
    returned = require_list(payload, "summaries", "query shape summaries")
    summaries = [s for s in returned if ctx.args.include_system or not s.get("systemQuery")]
    summaries.sort(key=lambda s: s.get(sort_key) or 0, reverse=True)
    report.context["sorted by"] = ctx.args.sort or "total-time"
    section = Section(f"Top {top} query shapes", ["#", "namespace", "command", "count",
                                                   "avg working time", "p99 exec time",
                                                   "total working time", "docs examined/returned",
                                                   "keys examined/returned", "shape hash"])
    for i, s in enumerate(summaries[:top], 1):
        section.rows.append([
            i, s.get("namespace"), s.get("command"), human(s.get("execCount"), "SCALAR"),
            human(s.get("avgWorkingMillis"), "MILLISECONDS"), human(s.get("p99ExecMicros"), "MICROSECONDS"),
            human(s.get("totalWorkingMillis"), "MILLISECONDS"), human(s.get("docsExaminedRatio"), "SCALAR"),
            human(s.get("keysExaminedRatio"), "SCALAR"), (s.get("queryShapeHash") or "")[:16]])
        section.data.append(s)
    if not summaries:
        section.notes.append("No query shapes recorded in this window. Either no matching "
                             "queries ran (a paused or idle cluster has none), or the cluster "
                             "doesn't meet the requirements: MongoDB 8.0+ on a dedicated (M10+) "
                             "cluster. Widen --last before concluding.")
    if len(returned) >= SHAPE_SUMMARY_LIMIT:
        section.notes.append(f"Ranked among the {len(returned)} summaries Atlas returned, not "
                             "every shape in the window. Narrow with --namespace or --command "
                             "for an exact top list.")
    section.notes.append("Show one shape in full with --shape <hash>; the shortened hash "
                         "shown here works for the same window.")
    report.sections.append(section)
    _rejected_shapes(ctx, cluster, report)
    return report


def _rejected_shapes(ctx: RunContext, cluster: str, report: Report) -> None:
    """Shapes the cluster refuses to run. A rejected shape fails every matching query, which
    looks like an application error, not a slow query."""
    section = Section("Rejected query shapes (the cluster refuses these queries)",
                      ["namespace", "command", "shape hash", "shape"])
    for item in all_pages(ctx.cli, Command.REJECTED_SHAPES,
                          {"clusterName": cluster, "status": "REJECTED"}, "rejected shapes", section):
        section.rows.append([item.get("namespace"), item.get("command"),
                             (item.get("queryShapeHash") or "")[:16],
                             (item.get("queryShape") or "")[:120]])
        section.data.append(item)
    if section.rows:
        report.severities.append(Severity.WARN)
    else:
        section.notes.append("none")
    report.sections.append(section)


def _full_shape_hash(ctx: RunContext, cluster: str, span: Dict[str, Any]) -> str:
    """Atlas wants the full 64-character hash; the table shows the first 16."""
    given = ctx.args.shape.strip().upper()
    if len(given) == SHAPE_HASH_LENGTH:
        return given
    payload = ctx.cli.api(Command.SHAPE_SUMMARIES, {
        "clusterName": cluster, "namespaces": [], "commands": [],
        "nSummaries": SHAPE_SUMMARY_LIMIT, **span})
    hashes = {(s.get("queryShapeHash") or "").upper()
              for s in require_list(payload, "summaries", "query shape summaries")}
    matches = sorted(h for h in hashes if h.startswith(given))
    if len(matches) == 1:
        return matches[0]
    if not matches:
        raise UsageError(f"no query shape in this window has a hash starting {given}. Use the "
                         "same window as the list it came from, or the full hash from --format json.")
    raise UsageError(f"{len(matches)} shapes start with {given}; give more of the hash.")


def _shape_details(ctx: RunContext, cluster: str, span: Dict[str, Any], report: Report) -> Report:
    payload = ctx.cli.api(Command.SHAPE_DETAILS, {"clusterName": cluster,
                                                  "queryShapeHash": _full_shape_hash(ctx, cluster, span),
                                                  **span})
    collect_atlas_notes(report, payload)
    stats = (payload or {}).get("queryStats") or {}
    section = Section(f"Query shape {ctx.args.shape}", ["field", "value"])
    for key in ("namespace", "command", "queryShape", "execCount", "avgWorkingMillis",
                "p50ExecMicros", "p90ExecMicros", "p99ExecMicros", "docsExamined", "docsReturned",
                "docsExaminedRatio", "keysExamined", "keysExaminedRatio", "bytesRead", "cpuTime"):
        section.rows.append([key, stats.get(key)])
    for seen in ("firstSeen", "lastSeen"):
        info = (payload or {}).get(seen) or {}
        section.rows.append([seen, f"{info.get('applicationName', '')} "
                                   f"{info.get('driverName', '')} {info.get('driverVersion', '')}".strip()])
    section.data.append(payload or {})
    report.sections.append(section)
    return report


# ----------------------------------------------------------------------- search

def cmd_search(ctx: RunContext) -> Report:
    if ctx.args.list_indexes:
        return _list_indexes(ctx)
    mode = "index" if (ctx.args.namespace or ctx.args.index) else "hardware"
    profile = resolve_profile(ctx, Source.SEARCH_INDEX if mode == "index" else Source.SEARCH_HARDWARE,
                              "search-index" if mode == "index" else "search-hardware")
    window = window_for(ctx, DEFAULT_HISTORY_WINDOW)
    cluster, nodes = nodes_for(ctx, default_nodes="primary")
    span = {"granularity": str(window.granularity), "start": iso(window.start), "end": iso(window.end)}
    report = Report("search", f"Atlas Search {mode} metrics on {cluster} — profile {profile.name}",
                    {"cluster": cluster, "profile": profile.name, **window_context(window)})
    rows: List[Tuple[str, SeriesSummary]] = []
    for proc in nodes:
        base = {"processId": proc.process_id, **span, "metrics": list(profile.measurements)}
        if mode == "hardware":
            payload = ctx.cli.api(Command.FTS_HARDWARE, base)
            collect_atlas_notes(report, payload)
            series = require_list(payload, "hardwareMeasurements", "search hardware")
            if isinstance((payload or {}).get("statusMeasurements"), list):
                series = series + payload["statusMeasurements"]
            rows += [(proc.label(), s) for s in
                     summarize_payload({"measurements": series}, profile, "search hardware")]
            continue
        if not ctx.args.namespace:
            raise UsageError("--index needs --namespace <database>.<collection>")
        if ctx.args.index and len(ctx.args.namespace) > 1:
            raise UsageError("--index names one index, so give exactly one --namespace")
        for namespace in ctx.args.namespace:
            db, coll = _split_namespace(namespace)
            params = {**base, "databaseName": db, "collectionName": coll}
            if ctx.args.index:
                payload = ctx.cli.api(Command.FTS_ONE_INDEX, {**params, "indexName": ctx.args.index})
            else:
                payload = ctx.cli.api(Command.FTS_INDEXES, params)
            collect_atlas_notes(report, payload)
            label = ctx.args.index or _single_index_label(ctx, cluster, payload, namespace)
            rows += [(f"{proc.alias} {namespace} {label}", s)
                     for _, s in _index_series(payload, profile)]
    if not rows:
        raise NoDataError(f"no Atlas Search {mode} metrics for {cluster} in {window.describe()}. "
                          "Search metrics exist only where an Atlas Search or Vector Search index "
                          "is defined.", {"warnings": report.atlas_warnings})
    if ctx.args.index and all(s.severity is Severity.NO_DATA for _, s in rows):
        # Live 2026-11-24: Atlas answers an index name that doesn't exist with empty series,
        # not an error, so a typo looks exactly like an idle index.
        raise NoDataError(f"index {ctx.args.index!r} on {ctx.args.namespace[0]} returned only empty "
                          "series. Atlas does this both for an index with no activity in the window "
                          f"and for a name that doesn't exist: check the name. {INDEX_NAMES_HINT}",
                          {"warnings": report.atlas_warnings})
    add_series_section(report, profile.description, rows, SERIES_COLUMNS,
                       node_window=window if mode == "hardware" else None)
    return report


def _index_series(payload: Any, profile) -> List[Tuple[Dict[str, Any], SeriesSummary]]:
    if not isinstance(payload, dict):
        raise AtlasCliError(f"search index metrics returned an unexpected shape: {str(payload)[:200]}")
    out = []
    for raw in require_list(payload, "indexStatsMeasurements", "search index metrics"):
        summaries = summarize_payload({"measurements": [raw]}, profile, "search index")
        out += [(raw, s) for s in summaries]
    return out


def _index_names(ctx: RunContext, cluster: str) -> Dict[str, str]:
    """Search index ID → name, through the data-access profile; {} when none is configured."""
    if not ctx.data_profile:
        return {}
    payload = ctx.data_cli().api(Command.SEARCH_INDEXES, {"clusterName": cluster})
    if not isinstance(payload, list):
        raise AtlasCliError(f"search indexes: expected a list, got {str(payload)[:200]}")
    return {str(i.get("indexID")): str(i.get("name")) for i in payload if isinstance(i, dict)}


def _single_index_label(ctx: RunContext, cluster: str, payload: Any, namespace: str) -> str:
    """The per-collection response lists the collection's index IDs, but its series carry
    only a name and a unit (checked live 2026-11-22). With one index the series are
    unambiguous; with several, they can't be attributed, so ask for --index."""
    ids = require_list(payload, "indexIds", "search index metrics")
    if not ids:
        raise NoDataError(f"{namespace} has no Atlas Search or Vector Search index, so it has no "
                          "per-index metrics. Leave out --namespace to see the Search process itself.")
    names = _index_names(ctx, cluster)
    if len(ids) == 1:
        return f"index {names.get(str(ids[0]), ids[0])}"
    known = [names[str(i)] for i in ids if str(i) in names]
    which = f"Its indexes: {', '.join(known)}." if known else INDEX_NAMES_HINT
    raise UsageError(f"{namespace} has {len(ids)} Search indexes, and Atlas's per-collection "
                     f"response doesn't say which series belongs to which. Name one with "
                     f"--index <name>. {which}")


def _list_indexes(ctx: RunContext) -> Report:
    cluster = ctx.flag("cluster")
    if not cluster:
        raise UsageError("--cluster is required")
    payload = ctx.data_cli().api(Command.SEARCH_INDEXES, {"clusterName": cluster})
    if not isinstance(payload, list):
        raise AtlasCliError(f"search indexes: expected a list, got {str(payload)[:200]}")
    report = Report("search", f"Atlas Search indexes on {cluster}", {"cluster": cluster})
    section = Section("Indexes", ["namespace", "name", "type", "status", "queryable"])
    for item in payload:
        status = item.get("status")
        section.rows.append([f"{item.get('database')}.{item.get('collectionName')}", item.get("name"),
                             item.get("type"), status, item.get("queryable")])
        section.data.append(item)
        if status == "FAILED" or item.get("queryable") is False:
            report.severities.append(Severity.WARN)
    if not payload:
        section.notes.append("no Search or Vector Search indexes on this cluster")
    report.sections.append(section)
    return report


# The read-only identity can't list Search indexes (the listing needs data access), and the
# metrics responses carry index IDs only, so the user has to bring the name.
INDEX_NAMES_HINT = ("Index names are on the cluster's Search tab in the Atlas UI, or come from "
                    "db.<collection>.getSearchIndexes() in mongosh; the read-only metrics account "
                    "can't list them. A data-access profile with Project Data Access Read Only "
                    "can: search --list-indexes.")
