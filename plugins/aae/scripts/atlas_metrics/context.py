"""What every command receives: the CLI, the config, the parsed flags."""

from __future__ import annotations

import argparse
from dataclasses import dataclass, field
from typing import Any, Dict, List, Optional, Set, Tuple

from atlas_metrics.atlas_cli import AtlasCli
from atlas_metrics.constants import DATA_PROFILE_HINT, MAX_PAGES, PAGE_SIZE, OutputFormat, Severity
from atlas_metrics.errors import AtlasCliError, UsageError
from atlas_metrics.profiles import Config
from atlas_metrics.report import Report, Section
from atlas_metrics.summarize import SeriesSummary, human
from atlas_metrics.time_window import Window, iso


@dataclass
class RunContext:
    cli: AtlasCli
    config: Config
    args: argparse.Namespace
    fmt: OutputFormat
    notes: List[str] = field(default_factory=list)  # added to the report as warnings
    # Measurement names Atlas rejected, per process, so they aren't re-requested for
    # every disk or database of the same node.
    rejected: Dict[str, Set[str]] = field(default_factory=dict)
    # The optional second account for logs, access history and Search index names.
    data_profile: str = ""
    _data_cli: Optional[AtlasCli] = None

    def data_cli(self) -> AtlasCli:
        """The data-access CLI, created on first use; a UsageError if none is configured."""
        if not self.data_profile:
            raise UsageError(DATA_PROFILE_HINT)
        if self.data_profile == self.cli.profile:
            raise UsageError(f"the data-access profile {self.data_profile!r} is the same as the "
                             "main one; it must be a separate account so the read-only one "
                             "stays read-only")
        if self._data_cli is None:
            self._data_cli = AtlasCli(project_id=self.cli.project_id, profile=self.data_profile,
                                      data_access=True)
        return self._data_cli

    def flag(self, name: str, config_key: str = "", fallback: str = "") -> str:
        """Flag value, else the config default, else the built-in fallback."""
        value = getattr(self.args, name, None)
        if value:
            return value
        return self.config.default(config_key or name) or fallback


def require_list(payload: Any, key: str, what: str) -> List[Any]:
    """The list under `key`, or a loud error. A missing key is a changed response
    format, not an empty result: Atlas returns empty lists as `[]` (checked live
    2026-11-22), so treating absence as "nothing found" would hide a break."""
    if not isinstance(payload, dict) or not isinstance(payload.get(key), list):
        raise AtlasCliError(f"{what}: expected a '{key}' list in the response, got: "
                            f"{str(payload)[:200]}")
    return payload[key]


def all_pages(cli: AtlasCli, command: Tuple[str, ...], params: Dict[str, Any], what: str,
              section: Section) -> List[Dict[str, Any]]:
    """Every page of a `results` list endpoint, up to MAX_PAGES (then a note says so)."""
    items: List[Dict[str, Any]] = []
    for page in range(1, MAX_PAGES + 1):
        payload = cli.api(command, {**params, "itemsPerPage": PAGE_SIZE, "pageNum": page})
        batch = require_list(payload, "results", what)
        items += batch
        total = payload.get("totalCount") if isinstance(payload, dict) else None
        if len(batch) < PAGE_SIZE or (isinstance(total, int) and len(items) >= total):
            return items
    section.notes.append(f"Stopped after {MAX_PAGES * PAGE_SIZE} {what}; any further ones were "
                         "not fetched, so this list may be incomplete.")
    return items


def collect_atlas_notes(report: Report, payload: Any) -> None:
    """Keep Atlas's own warnings and tier limits; they explain empty results."""
    if not isinstance(payload, dict):
        return
    for key in ("warningMessage", "message"):
        if payload.get(key):
            report.add_warning(str(payload[key]))
    scale = payload.get("scale") or {}
    if scale.get("minimumTier"):
        report.add_warning(f"needs at least tier {scale['minimumTier']} "
                           f"({scale.get('docsUrl', 'see Atlas docs')})")


SERIES_COLUMNS = ["node", "measurement", "last", "avg", "max", "p95", "peak at", "gaps", "status"]
SNAPSHOT_COLUMNS = ["node", "measurement", "last", "max", "gaps", "status"]
COMPARE_COLUMNS = ["node", "measurement", "avg", "max", "baseline avg", "Δ avg %",
                   "baseline max", "Δ max %", "status"]


def series_row(scope: str, s: SeriesSummary, columns: List[str]) -> List[Any]:
    status = str(s.severity)
    if s.threshold is None and s.severity is Severity.OK:
        status = "no threshold"
    if s.stale:
        status = f"{status}, stale (silent since {s.last_at})"
    by_column: Dict[str, Any] = {
        "node": scope, "scope": scope, "namespace": scope, "measurement": s.name,
        "last": human(s.last, s.units), "avg": human(s.avg, s.units),
        "max": human(s.max, s.units), "min": human(s.min, s.units),
        "p95": human(s.p95, s.units), "peak at": s.peak_at, "gaps": s.gaps,
        "status": status,
    }
    if s.baseline:
        by_column.update({
            "baseline avg": human(s.baseline["avg"], s.units),
            "baseline max": human(s.baseline["max"], s.units),
            "Δ avg %": _pct(s.baseline["avg_change_pct"]),
            "Δ max %": _pct(s.baseline["max_change_pct"]),
        })
    return [by_column.get(c, "") for c in columns]


def series_data(scope: str, s: SeriesSummary) -> Dict[str, Any]:
    data = s.to_dict()
    data["scope"] = scope
    return data


def _pct(value: Optional[float]) -> str:
    return "—" if value is None else f"{value:+.1f}%"


def window_context(window: Window) -> Dict[str, str]:
    return {"window": f"{iso(window.start)} → {iso(window.end)}",
            "granularity": str(window.granularity)}
