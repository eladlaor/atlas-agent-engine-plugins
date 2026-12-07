# Atlas metrics: Admin API coverage plan

- [Summary](#summary)
- [Where coverage stands](#where-coverage-stands)
- [What is in scope](#what-is-in-scope)
- [Phase 1: sharding and finer per-node data](#phase-1-sharding-and-finer-per-node-data)
- [Phase 2: incident context](#phase-2-incident-context)
- [Phase 3: backup and archive health](#phase-3-backup-and-archive-health)
- [Phase 4: reads that need Project Data Access Read Only](#phase-4-reads-that-need-project-data-access-read-only)
- [Phase 5: optional](#phase-5-optional)
- [Out of scope](#out-of-scope)
- [How to add one operation](#how-to-add-one-operation)
- [Blockers and open decisions](#blockers-and-open-decisions)

## Summary

**Status: phases 1 to 4 shipped in 1.0.0 (2026-12-07); phase 5 is open.** The CHANGELOG
records what shipped. Differences from the plan below:

- **Dropped:**
  - restore jobs, exports, the compliance policy and outage simulations, because the
    read-only roles get 401;
  - `listEventTypes` and `listMatcherFieldNames`, because they are not project-scoped;
  - per-node suggested indexes, because the cluster-level call already covers them.
- **Phase 4's role** is Project Cluster Log Viewer, not Project Data Access Read Only. The
  latter is needed only for Search index names.

The engine calls 18 of the Atlas Administration API's read operations through `atlas api`,
plus 6 curated CLI commands. Atlas CLI 1.60.1 exposes 525 operations in 60 tags, and about
269 of them are reads. "All of the Admin API" isn't the right target for a read-only metrics
plugin: most reads cover identity, networking, secrets or billing, not cluster health.

This plan adds about 45 monitoring-relevant reads in five phases, with phases 1 to 3 first:

1. Sharding and finer per-node data.
2. Incident context.
3. Backup and archive health.

Phase 4 needs one more Atlas role and so a user decision. Phase 5 is optional.

The read-only `metrics` identity works again (restored 2026-12-07), so each phase can be
verified live.

## Where coverage stands

Inventory taken 2026-12-07 from `atlas api <tag> --help` on CLI 1.60.1.

| Tag | Used today |
|---|---|
| `collectionLevelMetrics` | `getClusterNamespaces`, `listCollStatMeasurements`, `listPinnedNamespaces` |
| `queryShapeInsights` | `listQueryShapeSummaries`, `getQueryShapeDetails` |
| `monitoringAndLogs` | `listHostFtsMetrics`, `listMeasurements`, `listIndexMeasurements`, `getIndexMeasurements` |
| `performanceAdvisor` | `listPerformanceAdvisorNamespaces`, `listSlowQueryLogs`, `listClusterSuggestedIndexes`, `listDropIndexSuggestions`, `listSchemaAdvice` |
| `alerts` | `listAlerts` |
| `events` | `listGroupEvents` |
| curated | `processes list`, `clusters describe`, `metrics processes/disks/databases`, `auth whoami` |

The user guide's known-limits table says CLI 1.60.1 has no per-shard aggregate
measurements. That is no longer true: the `shardingInsights` tag provides them (phase 1).

## What is in scope

An operation belongs here if it answers "how is this cluster doing, and why", and if it is a
GET. Name prefixes are not proof that an operation is a read. For example,
`validateGroupClusterConfigurations`, `validateLiveMigrations`, `verifyUserSecurityLdap` and
`getUserSecurityVerify` are not plain reads. Confirm the HTTP method on each operation's API
page (linked from its `--help`) before adding it to the allowlist.

## Phase 1: sharding and finer per-node data

This phase closes the "sharded clusters" gap and needs no new role.

| Operation | Version | Use |
|---|---|---|
| `shardingInsights getClusterShardingInsights` | 2025-03-12 | Shard count, balancer state, config server availability, balancing window |
| `shardingInsights listClusterShardMetrics` | 2025-03-12 | Size and load per shard: data stored, CPU, reads and writes |
| `shardingInsights getClusterShardMetric` | to pin | One shard |
| `shardingInsights listShardMetricMeasurements` | 2025-03-12 | Time series per shard (`--nodeType`, at most 1000 points per series) |
| `shardingInsights getShardMetricMeasurements` | to pin | One shard's time series |
| `collectionLevelMetrics listProcessMeasurements` | 2023-11-15 | Collection latency per node, not only per cluster |
| `collectionLevelMetrics getProcessNamespaces` | to pin | Namespaces per node |
| `collectionLevelMetrics listCollStatMetrics` | 2023-11-15 | Catalog of latency metric names and units, for `profiles validate` |
| `queryShapeInsights listClusterQueryShapes` / `getClusterQueryShape` | 2025-03-12 | Rejected (blocked) query shapes |
| `performanceAdvisor getManagedSlowMs` | 2023-01-01 | Explains why slow-query logs are sparse or dense |
| `performanceAdvisor listSuggestedIndexes` | to pin | Index suggestions per node |

Deliverables:

- A new `shards` subcommand and an `atlas-metrics-shards` skill. Alternatively, a shard
  section in `snapshot` and `history` when the cluster is sharded; decide while writing the
  tests.
- `--host` on `collections`.
- A rejected-shapes section in `query-shapes`.
- The managed-slowMs state shown in `advisor`.
- Fix the user guide's known-limits row.

Success: offline tests with sharded fixtures, including null points read as "no reading"
and never as zero; the 1000-point limit refused before the call is made, like retention is.

## Phase 2: incident context

Phase 2 makes `incident` answer "was it us or Atlas?". All operations are project reads.

| Operation | Version | Use |
|---|---|---|
| `maintenanceWindows getMaintenanceWindow` | 2023-01-01 | Was maintenance scheduled in the window? |
| `clusters getClusterStatus` | 2023-01-01 | Is a change still being applied? |
| `clusters getProcessArgs` | 2024-08-05 | Advanced configuration (oplog size, slowms, and so on) |
| `clusters getClusterAdaptiveSettings` | 2025-03-12 | Effective adaptive settings |
| `clusterOutageSimulation getOutageSimulation` | 2023-01-01 | A test outage explains a failover |
| `overloadProtectionSimulation listClusterOverloadSimulations` / `getClusterOverloadSimulation` | 2025-03-12 | The same, for overload tests |
| `alertConfigurations listAlertConfigs` / `getAlertConfig` / `listMatcherFieldNames` | 2023-01-01 | Which measurements are alerted on, and at what threshold |
| `alerts getAlert` / `getAlertConfigAlerts` | to pin | One alert, or every alert from one configuration |
| `events listEventTypes` | 2023-01-01 | Labels for event types in the timeline |

Deliverables:

- `incident` adds maintenance, simulations and pending changes to its timeline.
- A new `config` subcommand in an existing skill shows the cluster's configuration.
- `profiles` can import Atlas alert thresholds as starting thresholds.

## Phase 3: backup and archive health

This phase adds a new `atlas-metrics-backup` skill.

| Operation | Version | Use |
|---|---|---|
| `cloudBackups listBackupSnapshots` | 2023-01-01 | When the last snapshot ran and its status; snapshot gaps |
| `cloudBackups getBackupSchedule` | 2024-08-05 | Policy against what actually happened |
| `cloudBackups listBackupRestoreJobs` / `listBackupExports` | to pin | Restores and exports that failed or are running |
| `cloudBackups getCompliancePolicy` | to pin | Backup compliance policy in force |
| `onlineArchive listOnlineArchives` | 2023-01-01 | Archive state and failures |
| `standbyLinks listGroupStandbyLinks` / `listStandbyLinkFailovers` | preview | Disaster-recovery links. Pin only if they leave preview. |

Success: a check that exits 1 when the last snapshot is older than the schedule allows.

## Phase 4: reads that need Project Data Access Read Only

These reads return data or logs, so Atlas requires a stronger role. The earlier 401 on
listing Search indexes came from this.

| Operation | Use |
|---|---|
| `atlasSearch listClusterSearchIndexes` / `listSearchIndex` / `getIndexByName` | Search index names and status, so the per-collection `indexIds` can be shown with names |
| `atlasSearch getClusterSearchDeployment` | Search node tier and count |
| `monitoringAndLogs downloadClusterLog` | mongod and mongos logs for the incident window (gzip, needs `--outputFile`) |
| `accessTracking getAccessHistoryCluster` / `getAccessHistoryProcess` | Failed authentication attempts around an incident |

**Decision needed:** keep the single read-only identity and leave these out, or support an
optional second profile that has the extra role and is named only for these commands.

Check each operation's role requirement on its API page before deciding.

## Phase 5: optional

| Area | Operations |
|---|---|
| Stream processing | `streams getStreamProcessors` / `getStreamProcessor` (processor stats) |
| Data federation | `dataFederation downloadFederationQueryLogs` |
| Headroom | `projects listGroupLimits` / `getGroupLimit` (connection and cluster limits) |
| Sharding advice | `shardingRecommendations getClusterShardingRecommendations`; `shardKeyAnalyzer listShardKeyAnalyses` / `getShardKeyAnalysis` (reads existing results only) |
| Query sampling | `querySampling getClusterQuerySampling` |
| Platform | `root getSystemStatus`, `rateLimiting listRateLimits` |

## Out of scope

- **Mutating operations.** They never join the allowlist. Add the ones that sit in tags
  this plan touches to `KNOWN_MUTATING_OPERATIONS`:
  - `startOutageSimulation`, `endOutageSimulation`
  - `createClusterOverloadSimulation`, `deleteClusterOverloadSimulation`
  - `createClusterQuerySampling`, `deleteClusterQuerySampling`
  - `createShardKeyAnalysis`
  - `createAlertConfig`, `updateAlertConfig`, `toggleAlertConfig`, `deleteAlertConfig`
  - `deferMaintenanceWindow`, `resetMaintenanceWindow`, `updateMaintenanceWindow`,
    `toggleMaintenanceAutoDefer`
  - `takeSnapshots`, `createBackupRestoreJob`, `cancelBackupRestoreJob`, `updateBackupSchedule`
  - `createOnlineArchive`, `updateOnlineArchive`, `deleteOnlineArchive`
  - `inspectFailoverReadiness`, `createStandbyLinkFailover`
- **Identity, access and secrets:** database users, roles, API keys, service accounts, MCP
  configurations and secrets, federated authentication, LDAP, X.509, IP access lists.
- **Networking and encryption:** peering, private endpoints, DNS, Encryption at Rest.
- **Billing:** invoices and Cost Explorer. These need an organization billing role. If
  wanted, they belong in a separate cost skill, not in metrics.
- **Organization-level reads** (`listOrgEvents`, organization settings): the identity is
  project-scoped by design.

## How to add one operation

1. Confirm it is a GET on its API page, and pick the version from the operation's `--help`
   (`--version ... [options: ...]`).
2. Write the failing test first in `tests/cases/atlas_metrics.sh`, with a fixture
   `tests/fixtures/atlas_metrics/responses/api_<tag>_<operation>.json`.
3. Add `NAME = ("api", "<tag>", "<operation>")` to `Command`, and pin the version in
   `API_VERSIONS`.
4. Call it with `AtlasCli.api(Command.NAME, params)`. Check the response shape with
   `require_list`, and use `_all_pages` for paginated lists.
5. `doctor` picks the operation up automatically. Update the count it expects.
6. Add any mutating siblings to `KNOWN_MUTATING_OPERATIONS`.
7. Add a case to `tests/live/atlas_metrics_live.sh`, update the user guide and the skill's
   `SKILL.md`, and add an `[Unreleased]` changelog entry.

## Blockers and open decisions

- **Resolved 2026-12-07: the `metrics` identity was locked out.** Every call returned
  `401 USER_CANNOT_ACCESS_ORG` because the project had moved to another organization and
  the CLI was still using the old organization's account. Three things kept it hidden:
  - credentials exported in the shell, which outrank `-P <profile>`;
  - a cached access token in the CLI profile, which outlived the credential change;
  - a missing engine config, so the engine named no profile and didn't strip those
    variables.

  With the new account configured, `doctor` passes again. Worth adding: a `doctor` check
  that warns when `MONGODB_ATLAS_CLIENT_ID` is set and differs from the profile's account.
- **Phase 4:** whether to support a second profile with stronger access (above).
- **Sharded output:** a separate `shards` skill, or shard sections inside the existing skills.
- **Live coverage of phase 1** needs a sharded cluster (M30 or larger), which costs money.
