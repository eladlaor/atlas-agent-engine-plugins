"""Immutable values for the atlas-metrics engine.

Every Atlas CLI command the engine may run is named here, and nowhere else. The
CLI wrapper refuses anything that is not in READ_ONLY_COMMANDS, which is what
makes "these skills never change your cluster" a property of the code rather
than a promise in prose.

Operation names are pinned to the CLI version below. The CLI renames `atlas api`
operations between releases (the Admin API spec already calls
`getProcessMeasurements` `getGroupProcessMeasurements`), so `doctor` re-checks
every name against `--help` on the installed binary.
"""

from __future__ import annotations

from enum import Enum

ENGINE_NAME = "atlas-metrics"
VERIFIED_CLI_VERSION = "1.60.1"
ATLAS_BINARY_ENV = "ATLAS_METRICS_ATLAS_BIN"
DEFAULT_ATLAS_BINARY = "atlas"
CONFIG_PATH_ENV = "ATLAS_METRICS_CONFIG"
DEFAULT_CONFIG_RELATIVE_PATH = (".config", "atlas-metrics", "config.json")
LOG_LEVEL_ENV = "ATLAS_METRICS_LOG_LEVEL"
BUILTIN_PROFILES_FILE = "builtin_profiles.json"
CLI_TIMEOUT_SECONDS = 120

# Exit codes, shared by every command.
EXIT_OK = 0
EXIT_FINDINGS = 1  # ran fine, and at least one threshold was crossed
EXIT_USAGE = 2
EXIT_ATLAS = 3
EXIT_NO_DATA = 4
EXIT_INTERNAL = 5  # a bug in the engine, never a finding about the cluster


class StrValueEnum(str, Enum):
    """A string enum whose str() is its value (StrEnum needs 3.11; macOS ships 3.9)."""

    def __str__(self) -> str:
        return self.value


class Granularity(StrValueEnum):
    TEN_SECONDS = "PT10S"
    ONE_MINUTE = "PT1M"
    FIVE_MINUTES = "PT5M"
    ONE_HOUR = "PT1H"
    ONE_DAY = "P1D"


class NodeSelector(StrValueEnum):
    PRIMARY = "primary"
    SECONDARIES = "secondaries"
    ALL = "all"


class ClusterView(StrValueEnum):
    PRIMARY = "PRIMARY"
    SECONDARY = "SECONDARY"
    INDIVIDUAL_PROCESS = "INDIVIDUAL_PROCESS"


class OutputFormat(StrValueEnum):
    TABLE = "table"
    MARKDOWN = "markdown"
    JSON = "json"


class Direction(StrValueEnum):
    ABOVE = "above"
    BELOW = "below"


class Severity(StrValueEnum):
    OK = "ok"
    WARN = "warn"
    CRIT = "crit"
    NO_DATA = "no-data"


class Source(StrValueEnum):
    """Which Atlas endpoint family a profile reads from."""

    PROCESS = "process"
    DISK = "disk"
    DATABASE = "database"
    COLLECTION = "collection"
    SEARCH_INDEX = "search-index"
    SEARCH_HARDWARE = "search-hardware"


class ProcessRole(StrValueEnum):
    PRIMARY = "REPLICA_PRIMARY"
    SECONDARY = "REPLICA_SECONDARY"
    SHARD_PRIMARY = "SHARD_PRIMARY"
    SHARD_SECONDARY = "SHARD_SECONDARY"
    MONGOS = "SHARD_MONGOS"
    CONFIG = "SHARD_CONFIG"


PRIMARY_ROLES = frozenset({ProcessRole.PRIMARY.value, ProcessRole.SHARD_PRIMARY.value})
SECONDARY_ROLES = frozenset({ProcessRole.SECONDARY.value, ProcessRole.SHARD_SECONDARY.value})


class Command:
    """Argv prefixes for every CLI command the engine runs. All are reads."""

    PROCESSES_LIST = ("processes", "list")
    CLUSTERS_DESCRIBE = ("clusters", "describe")
    METRICS_PROCESSES = ("metrics", "processes")
    METRICS_DISKS_LIST = ("metrics", "disks", "list")
    METRICS_DISKS_DESCRIBE = ("metrics", "disks", "describe")
    METRICS_DATABASES_LIST = ("metrics", "databases", "list")
    METRICS_DATABASES_DESCRIBE = ("metrics", "databases", "describe")
    COLL_NAMESPACES = ("api", "collectionLevelMetrics", "getClusterNamespaces")
    COLL_MEASUREMENTS = ("api", "collectionLevelMetrics", "listCollStatMeasurements")
    COLL_PINNED = ("api", "collectionLevelMetrics", "listPinnedNamespaces")
    SHAPE_SUMMARIES = ("api", "queryShapeInsights", "listQueryShapeSummaries")
    SHAPE_DETAILS = ("api", "queryShapeInsights", "getQueryShapeDetails")
    FTS_METRIC_TYPES = ("api", "monitoringAndLogs", "listHostFtsMetrics")
    FTS_HARDWARE = ("api", "monitoringAndLogs", "listMeasurements")
    FTS_INDEXES = ("api", "monitoringAndLogs", "listIndexMeasurements")
    FTS_ONE_INDEX = ("api", "monitoringAndLogs", "getIndexMeasurements")
    AUTH_WHOAMI = ("auth", "whoami")
    ADVISOR_NAMESPACES = ("api", "performanceAdvisor", "listPerformanceAdvisorNamespaces")
    ADVISOR_SLOW_LOGS = ("api", "performanceAdvisor", "listSlowQueryLogs")
    ADVISOR_SUGGESTED = ("api", "performanceAdvisor", "listClusterSuggestedIndexes")
    ADVISOR_DROP = ("api", "performanceAdvisor", "listDropIndexSuggestions")
    ADVISOR_SCHEMA = ("api", "performanceAdvisor", "listSchemaAdvice")
    ALERTS = ("api", "alerts", "listAlerts")
    EVENTS = ("api", "events", "listGroupEvents")
    # Sharding (sharded clusters only; Atlas answers 400 for a replica set).
    SHARDING_INSIGHTS = ("api", "shardingInsights", "getClusterShardingInsights")
    SHARD_METRICS = ("api", "shardingInsights", "listClusterShardMetrics")
    SHARD_MEASUREMENTS = ("api", "shardingInsights", "listShardMetricMeasurements")
    # Collection latency per node.
    PROC_NAMESPACES = ("api", "collectionLevelMetrics", "getProcessNamespaces")
    PROC_COLL_MEASUREMENTS = ("api", "collectionLevelMetrics", "listProcessMeasurements")
    REJECTED_SHAPES = ("api", "queryShapeInsights", "listClusterQueryShapes")
    MANAGED_SLOW_MS = ("api", "performanceAdvisor", "getManagedSlowMs")
    # Cluster context: configuration, maintenance, pending changes, simulations.
    CLUSTER_STATUS = ("api", "clusters", "getClusterStatus")
    PROCESS_ARGS = ("api", "clusters", "getProcessArgs")
    ADAPTIVE_SETTINGS = ("api", "clusters", "getClusterAdaptiveSettings")
    MAINTENANCE_WINDOW = ("api", "maintenanceWindows", "getMaintenanceWindow")
    OVERLOAD_SIMULATIONS = ("api", "overloadProtectionSimulation", "listClusterOverloadSimulations")
    ALERT_CONFIGS = ("api", "alertConfigurations", "listAlertConfigs")
    # Backup and archive health.
    BACKUP_SNAPSHOTS = ("api", "cloudBackups", "listBackupSnapshots")
    BACKUP_SCHEDULE = ("api", "cloudBackups", "getBackupSchedule")
    ONLINE_ARCHIVES = ("api", "onlineArchive", "listOnlineArchives")
    # Only through the optional data-access profile (Project Cluster Log Viewer; Search
    # index names also need Project Data Access Read Only). See DATA_ACCESS_COMMANDS.
    CLUSTER_LOG = ("api", "monitoringAndLogs", "downloadClusterLog")
    ACCESS_HISTORY = ("api", "accessTracking", "getAccessHistoryCluster")
    SEARCH_INDEXES = ("api", "atlasSearch", "listClusterSearchIndexes")


READ_ONLY_COMMANDS = frozenset(
    value for key, value in vars(Command).items() if not key.startswith("_")
)

# Reads that need more than the read-only account's roles. They run only through the
# data-access profile (`--data-profile` or defaults.data_access_profile), never the main one.
DATA_ACCESS_COMMANDS = frozenset({Command.CLUSTER_LOG, Command.ACCESS_HISTORY, Command.SEARCH_INDEXES})
DATA_ACCESS_ROLES = ("Project Cluster Log Viewer",)
SEARCH_NAMES_ROLE = "Project Data Access Read Only"
DATA_PROFILE_HINT = (
    "This command needs the optional data-access profile: a second service account "
    f"'atlas-metrics-logs' with the role {DATA_ACCESS_ROLES[0]} (add {SEARCH_NAMES_ROLE} only "
    "if you want Search index names), saved as an atlas CLI profile, and named with "
    "--data-profile <name> or defaults.data_access_profile in the config."
)

# Atlas's answer when sharding insights are asked of a replica set.
UNSHARDED_ERROR_CODE = "SHARDING_INSIGHTS_NOT_AVAILABLE_UNSHARDED_CLUSTER"
# Measurements the per-shard endpoint offers (Admin API spec, 2025-03-12).
SHARD_MEASUREMENTS = ("SYSTEM_CPU", "SYSTEM_MEMORY", "SYSTEM_NETWORK", "DISK_IOPS", "DISK_LATENCY",
                      "DISK_THROUGHPUT", "DISK_SPACE", "CONNECTIONS", "OPCOUNTERS", "QUEUES",
                      "REPLICATION_LAG")
SHARD_NODE_TYPES = ("ALL", "PRIMARIES", "SECONDARIES")
# Its own granularities, finest first; Atlas refuses more than 1000 points per series.
SHARD_GRANULARITY_SECONDS = (("PT1M", 60), ("PT3M", 180), ("PT15M", 900), ("PT1H", 3600),
                             ("PT3H", 10800))
SHARD_MAX_POINTS = 1000

# A cluster is overdue for a snapshot when its newest completed one is older than this many
# times its most frequent policy interval (warn), or the crit multiple.
SNAPSHOT_OVERDUE_WARN = 2
SNAPSHOT_OVERDUE_CRIT = 4
SNAPSHOT_FREQUENCY_SECONDS = {"hourly": 3600, "daily": 86400, "weekly": 7 * 86400,
                              "monthly": 31 * 86400, "yearly": 366 * 86400}

# Severity Atlas attaches to a shard's own alerts.
SHARD_ALERT_CRIT = ("ERROR", "CRITICAL")
SHARD_ALERT_WARN = ("WARNING",)

# Lines of a downloaded log shown per severity; MongoDB's structured log codes.
LOG_TOP_MESSAGES = 10
LOG_SEVERITY_NAMES = {"F": "fatal", "E": "error", "W": "warning", "I": "info", "D": "debug"}
LOG_NAMES = ("mongodb", "mongos", "mongodb-audit-log", "mongos-audit-log")
DEFAULT_ACCESS_LOG_LINES = 500

# Commands that exist on the CLI and change state. Named so a test can prove the
# allowlist above never grows to include one of them.
KNOWN_MUTATING_OPERATIONS = frozenset(
    {
        "pinNamespaces",
        "unpinNamespaces",
        "updatePinnedNamespaces",
        "enableManagedSlowMs",
        "disableManagedSlowMs",
        "updateClusterQueryShape",
        "slowOperationThreshold",
        "acknowledgeAlert",
        # Siblings of the operations added in 1.0.0, in the same tags.
        "startOutageSimulation", "endOutageSimulation",
        "createClusterOverloadSimulation", "deleteClusterOverloadSimulation",
        "createClusterQuerySampling", "deleteClusterQuerySampling", "createShardKeyAnalysis",
        "createAlertConfig", "updateAlertConfig", "toggleAlertConfig", "deleteAlertConfig",
        "deferMaintenanceWindow", "resetMaintenanceWindow", "updateMaintenanceWindow",
        "toggleMaintenanceAutoDefer",
        "takeSnapshots", "createBackupRestoreJob", "cancelBackupRestoreJob", "updateBackupSchedule",
        "deleteClusterBackupSchedule", "deleteClusterBackupSnapshot",
        "createOnlineArchive", "updateOnlineArchive", "deleteOnlineArchive",
        "updateProcessArgs", "updateClusterAdaptiveSettings",
        "createClusterSearchIndex", "updateClusterSearchIndex", "deleteClusterSearchIndex",
    }
)

# Flag names, by command family. The CLI is not consistent between the curated
# commands and `atlas api`, so each family carries its own spelling.
CURATED_PROJECT_FLAG = "--projectId"
API_PROJECT_FLAG = "--groupId"
PROFILE_FLAG = "--profile"

# Variables through which the atlas CLI takes credentials or a default target.
# They outrank saved profiles, so they are removed when a profile is named.
CREDENTIAL_ENV_VARS = frozenset({
    "MONGODB_ATLAS_CLIENT_ID",
    "MONGODB_ATLAS_CLIENT_SECRET",
    "MONGODB_ATLAS_PUBLIC_API_KEY",
    "MONGODB_ATLAS_PRIVATE_API_KEY",
    # User-account tokens; they too outrank a named profile's credentials.
    "MONGODB_ATLAS_ACCESS_TOKEN",
    "MONGODB_ATLAS_REFRESH_TOKEN",
    "MONGODB_ATLAS_ORG_ID",
    "MONGODB_ATLAS_PROJECT_ID",
    # Legacy names some atlascli versions still read.
    "MCLI_PUBLIC_API_KEY",
    "MCLI_PRIVATE_API_KEY",
    "MCLI_ORG_ID",
    "MCLI_PROJECT_ID",
})
CURATED_OUTPUT_ARGS = ("--output", "json")

# Granularity is chosen from the window so Atlas never rejects the pair.
# (upper bound of window in seconds, granularity), checked in order.
GRANULARITY_RULES = (
    (60 * 60, Granularity.ONE_MINUTE),
    (24 * 60 * 60, Granularity.FIVE_MINUTES),
    (7 * 24 * 60 * 60, Granularity.ONE_HOUR),
)
GRANULARITY_FALLBACK = Granularity.ONE_DAY

# How long Atlas keeps each granularity before compacting it into the next coarser one
# (Atlas docs, "Review Metrics" > "Metrics Data Retention"; None = kept forever). A window
# that starts further back than this has no data at that granularity: Atlas answers with
# empty series, or HTTP 500 for PT10S.
GRANULARITY_RETENTION_SECONDS = {
    Granularity.TEN_SECONDS: 8 * 60 * 60,
    Granularity.ONE_MINUTE: 48 * 60 * 60,
    Granularity.FIVE_MINUTES: 48 * 60 * 60,
    Granularity.ONE_HOUR: 63 * 24 * 60 * 60,
    Granularity.ONE_DAY: None,
}

# Pins "now" to an ISO instant. For the offline tests only: their fixture windows are
# fixed dates, which would otherwise age past the retention limits above.
NOW_OVERRIDE_ENV = "ATLAS_METRICS_NOW"

# The identity these skills are meant to run as. Printed whenever Atlas refuses
# the credentials, because the fix is almost always this setup.
SERVICE_ACCOUNT_NAME = "atlas-metrics-readonly"
SERVICE_ACCOUNT_ROLES = ("Project Read Only", "Project Observability Viewer")
METRICS_CLI_PROFILE = "metrics"
AUTH_FAILURE_MARKERS = ("unauthorized", "not logged in", "forbidden")
SETUP_HINT = (
    "Setup: in the Atlas project that holds the cluster, create a service account "
    f"'{SERVICE_ACCOUNT_NAME}' (Project Identity & Access > Applications > Create service "
    f"account) with the roles {' + '.join(SERVICE_ACCOUNT_ROLES)}; then run "
    "`env -u MONGODB_ATLAS_CLIENT_ID -u MONGODB_ATLAS_CLIENT_SECRET atlas auth login "
    f"--profile {METRICS_CLI_PROFILE}` (choose ServiceAccount) and pass "
    f"--atlas-profile {METRICS_CLI_PROFILE}, or set defaults.atlas_profile in the config."
)

# Organizations can require every API call to come from an access-listed IP.
# The account then authenticates fine and every read fails with one of these
# codes. Atlas puts the caller's IP in "Params: [<ip>]".
ACCESS_LIST_ERROR_CODES = ("ORG_REQUIRES_ACCESS_LIST", "IP_ADDRESS_NOT_ON_ACCESS_LIST")
ACCESS_LIST_HINT = (
    "Access list: this organization only accepts API calls from listed IP addresses, and "
    "Atlas saw this request come from {ip}. Add it in the project: Project Identity & Access "
    f"> Applications > '{SERVICE_ACCOUNT_NAME}' > API Access List > Add Access List Entry, "
    "or run as a Project Owner (your own login, never the read-only profile): "
    "echo '[{{\"ipAddress\": \"{ip}\"}}]' | atlas api serviceAccounts createAccessList "
    "--groupId <project-id> --clientId <service-account-client-id> --version 2024-08-05 "
    "-P <your-owner-profile>. "
    "These skills never run that command themselves. A laptop's address changes with the "
    "network; a VPN with a fixed exit IP needs one entry."
)

# Every `atlas api` call pins the version its `--help` lists on CLI 1.60.1, so a
# CLI upgrade cannot silently change a response shape under the engine.
API_VERSIONS = {
    "collectionLevelMetrics": "2023-11-15",
    "queryShapeInsights": "2025-03-12",
    "monitoringAndLogs": "2023-01-01",
    "alerts": "2023-01-01",
    "events": "2023-01-01",
    ("performanceAdvisor", "listPerformanceAdvisorNamespaces"): "2023-01-01",
    ("performanceAdvisor", "listSlowQueryLogs"): "2023-01-01",
    ("performanceAdvisor", "listClusterSuggestedIndexes"): "2024-08-05",
    ("performanceAdvisor", "listDropIndexSuggestions"): "2024-08-05",
    ("performanceAdvisor", "listSchemaAdvice"): "2024-08-05",
    ("performanceAdvisor", "getManagedSlowMs"): "2023-01-01",
    "shardingInsights": "2025-03-12",
    ("clusters", "getClusterStatus"): "2023-01-01",
    ("clusters", "getProcessArgs"): "2024-08-05",
    ("clusters", "getClusterAdaptiveSettings"): "2025-03-12",
    "maintenanceWindows": "2023-01-01",
    "overloadProtectionSimulation": "2025-03-12",
    "alertConfigurations": "2023-01-01",
    ("cloudBackups", "listBackupSnapshots"): "2023-01-01",
    ("cloudBackups", "getBackupSchedule"): "2024-08-05",
    "onlineArchive": "2023-01-01",
    "accessTracking": "2023-01-01",
    ("monitoringAndLogs", "downloadClusterLog"): "2023-02-01",
    "atlasSearch": "2024-05-30",
}
API_VERSION_FLAG = "--version"

# Atlas's error code when a measurement name is not offered for a node.
INVALID_MEASUREMENT_CODE = "INVALID_METRIC_NAME"

# Paging for list endpoints (alerts, events).
PAGE_SIZE = 500
MAX_PAGES = 20

# A node's series is stale (the node stopped reporting) when its last real point is older
# than this many granularity steps plus REPORTING_DELAY_SECONDS before the window's end.
# Atlas doesn't send empty points after a node goes quiet; the series just ends (checked
# live 2026-11-26), so the last point's time is the only signal. The delay covers the
# minute or two Atlas takes to publish the newest points.
STALE_GRANULARITY_STEPS = 2
REPORTING_DELAY_SECONDS = 5 * 60

# Query shape summaries requested per call (Atlas returns them in its own order).
SHAPE_SUMMARY_LIMIT = 100
# Query shape hashes are SHA-256, upper-case hex.
SHAPE_HASH_LENGTH = 64
# Databases are ranked by this measurement when the profile has it.
DATABASE_SIZE_MEASUREMENT = "DATABASE_STORAGE_SIZE"

DEFAULT_SNAPSHOT_WINDOW = "PT15M"
DEFAULT_HISTORY_WINDOW = "PT6H"
DEFAULT_TOP_N = 10
DEFAULT_SLOW_LOG_LINES = 50
INCIDENT_PADDING_SECONDS = 15 * 60
