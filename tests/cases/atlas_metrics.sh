#!/usr/bin/env bash
#
# The atlas-metrics engine behind the atlas-metrics-* skills.
#
# Why these tests exist: the skills promise two things a reader cannot check by
# eye. They never change the cluster, and they never turn a failure into an
# empty "all quiet" report. Both are pinned here against a fake atlas binary
# that records every command it is asked to run, so the suite needs no Atlas
# account and runs in CI.

AM_ENGINE="plugins/aae/scripts/atlas-metrics.sh"
AM_FIXTURES="tests/fixtures/atlas_metrics"
AM_WINDOW=(--cluster demo-cluster --start 2026-11-20T14:00:00Z --end 2026-11-20T14:20:00Z)
AM_PRIMARY="atlas-abc123-shard-00-00.abcde.example.net:27017"

am_setup() {
  mkdir -p "${SANDBOX}/fx" "${SANDBOX}/home"
  cp "${REPO_ROOT}/${AM_FIXTURES}/responses/"*.json "${REPO_ROOT}/${AM_FIXTURES}/responses/"*.log "${SANDBOX}/fx/"
  export ATLAS_METRICS_ATLAS_BIN="${REPO_ROOT}/${AM_FIXTURES}/fake-atlas"
  export FAKE_ATLAS_FIXTURES="${SANDBOX}/fx"
  export FAKE_ATLAS_LOG="${SANDBOX}/atlas.log"
  export HOME="${SANDBOX}/home"
  unset ATLAS_METRICS_CONFIG FAKE_ATLAS_MISSING FAKE_ATLAS_VERSION
  # The developer's own exported Atlas credentials must not change what a test sees.
  unset MONGODB_ATLAS_CLIENT_ID MONGODB_ATLAS_CLIENT_SECRET MONGODB_ATLAS_PUBLIC_API_KEY \
    MONGODB_ATLAS_PRIVATE_API_KEY MONGODB_ATLAS_ACCESS_TOKEN MONGODB_ATLAS_REFRESH_TOKEN
  # The fixture windows are fixed dates on 2026-11-20. Pin "now" just after them so the
  # engine's retention rules see them as recent, whatever the real date is.
  export ATLAS_METRICS_NOW="2026-11-20T15:00:00Z"
}

# am <args...> : run the engine; sets AM_OUT (stdout), AM_ERR (stderr), AM_RC.
am() {
  AM_OUT="$("${REPO_ROOT}/${AM_ENGINE}" "$@" 2>"${SANDBOX}/err")"
  AM_RC=$?
  AM_ERR="$(cat "${SANDBOX}/err")"
}

am_json() {  # am_json <python expr over `d`> ; reads AM_OUT
  printf '%s' "$AM_OUT" | python3 -c "import json,sys; d=json.load(sys.stdin); print($1)"
}

# ------------------------------------------------------------------ read-only

# The allowlist is the safety boundary. If someone adds a pin / acknowledge /
# enable command to it, this fails before the change ships.
test_the_allowlist_contains_no_known_mutating_operation() {
  local out
  out="$(cd "${REPO_ROOT}/plugins/aae/scripts" && python3 -c '
from atlas_metrics.constants import READ_ONLY_COMMANDS, KNOWN_MUTATING_OPERATIONS
bad = [c for c in READ_ONLY_COMMANDS if set(c) & KNOWN_MUTATING_OPERATIONS]
verbs = [c for c in READ_ONLY_COMMANDS if c[-1].startswith(("create","delete","update","pin","unpin","enable","disable","acknowledge","pause","start"))]
print(bad + verbs)')"
  assert_eq "[]" "$out" "no mutating operation may be allowlisted"
}

test_the_wrapper_refuses_a_command_outside_the_allowlist() {
  am_setup
  local out rc
  out="$(cd "${REPO_ROOT}/plugins/aae/scripts" && python3 -c '
from atlas_metrics.atlas_cli import AtlasCli
from atlas_metrics.errors import ReadOnlyViolation
cli = AtlasCli()
try:
    cli.api(("api", "collectionLevelMetrics", "pinNamespaces"), {"clusterName": "x"})
    print("RAN")
except ReadOnlyViolation as exc:
    print("REFUSED", exc)
' 2>&1)"
  assert_contains "$out" "REFUSED" "a pin call must be refused" || return 1
  [ ! -s "${FAKE_ATLAS_LOG}" ] || { fail "the refused command still reached the binary"; return 1; }
}

# Run every command, then read what the fake binary was actually asked to do.
test_every_command_run_by_every_subcommand_is_allowlisted() {
  am_setup
  local c
  for c in "hosts --cluster demo-cluster" "snapshot" "history --compare 1d" "storage" \
           "collections" "collections --host shard-00-00" "query-shapes" "search" \
           "search --namespace app.orders --data-profile logs" "advisor" "incident" \
           "shards --measurement SYSTEM_CPU" "config --cluster demo-cluster" \
           "backup --cluster demo-cluster" "logs --host shard-00-00 --data-profile logs --output-dir ${SANDBOX}" \
           "access --data-profile logs" "search --list-indexes --data-profile logs" \
           "doctor --cluster demo-cluster --data-profile logs"; do
    case "$c" in
      hosts*|doctor*|config*|backup*) am ${c} ;;
      *) am ${c%% *} "${AM_WINDOW[@]}" $( [ "${c#* }" != "$c" ] && echo "${c#* }") ;;
    esac
    case "$AM_RC" in 0|1) : ;; *) fail "$c exited $AM_RC: $AM_ERR"; return 1 ;; esac
  done
  local bad
  bad="$(cd "${REPO_ROOT}/plugins/aae/scripts" && python3 -c '
import json, sys
from atlas_metrics.constants import READ_ONLY_COMMANDS
bad = []
for line in open(sys.argv[1]):
    argv = json.loads(line)
    if argv in (["--version"],):
        continue
    if not any(tuple(argv[:len(c)]) == c for c in READ_ONLY_COMMANDS):
        bad.append(argv[:4])
print(bad)' "${FAKE_ATLAS_LOG}")"
  assert_eq "[]" "$bad" "every command sent to atlas must be allowlisted"
}

# ------------------------------------------------------------ credentials

# The atlas CLI lets exported MONGODB_ATLAS_* credentials beat a saved profile.
# A named profile must therefore reach the CLI without them, or an unrelated
# exported key silently replaces the identity the user configured.
test_a_named_profile_is_not_overridden_by_exported_credentials() {
  am_setup
  export FAKE_ATLAS_ENV_LOG="${SANDBOX}/env.log"
  MONGODB_ATLAS_CLIENT_ID=stale MONGODB_ATLAS_CLIENT_SECRET=stale MONGODB_ATLAS_BASE_URL=keep \
  MONGODB_ATLAS_ACCESS_TOKEN=stale MONGODB_ATLAS_REFRESH_TOKEN=stale \
    am hosts --cluster demo-cluster --atlas-profile metrics
  assert_eq 0 "$AM_RC" "hosts with a named profile" || return 1
  assert_eq '["MONGODB_ATLAS_BASE_URL"]' "$(sort -u "${SANDBOX}/env.log")" \
    "only non-credential variables may reach the CLI" || return 1
  grep -q '"--profile", "metrics"' "${FAKE_ATLAS_LOG}" \
    || { fail "the named profile was not passed to the CLI"; return 1; }
}

# Found live: doctor's auth row reported the CLI's default profile while the
# data commands used the named one, so it vouched for the wrong identity.
test_doctor_checks_the_identity_of_the_named_profile() {
  am_setup
  am doctor --atlas-profile metrics
  grep -q '\["auth", "whoami", "--profile", "metrics"\]' "${FAKE_ATLAS_LOG}" \
    || { fail "auth whoami must run with the named profile: $(grep whoami "${FAKE_ATLAS_LOG}")"; return 1; }
}

test_without_a_named_profile_exported_credentials_are_left_alone() {
  am_setup
  export FAKE_ATLAS_ENV_LOG="${SANDBOX}/env.log"
  MONGODB_ATLAS_CLIENT_ID=x MONGODB_ATLAS_CLIENT_SECRET=y am hosts --cluster demo-cluster
  assert_eq '["MONGODB_ATLAS_CLIENT_ID", "MONGODB_ATLAS_CLIENT_SECRET"]' "$(sort -u "${SANDBOX}/env.log")" \
    "with no profile named, the CLI's normal precedence applies"
}

# ---------------------------------------------------------------- topology

test_hosts_lists_only_the_named_clusters_processes() {
  am_setup
  am hosts --cluster demo-cluster --format json
  assert_eq 0 "$AM_RC" "hosts exit" || return 1
  assert_eq 3 "$(am_json 'len(d["sections"][0]["rows"])')" "three demo-cluster nodes" || return 1
  assert_not_contains "$AM_OUT" "other-cluster" "another cluster's process leaked in"
}

test_nodes_primary_selects_the_primary_only() {
  am_setup
  am snapshot "${AM_WINDOW[@]}" --nodes primary --format json
  assert_eq "['demo-cluster-shard-00-00.abcde.example.net:27017 (REPLICA_PRIMARY)']" \
    "$(am_json 'sorted({r["scope"] for r in d["sections"][0]["rows"]})')" "primary only"
}

test_a_paused_cluster_fails_loudly() {
  am_setup
  python3 - "${SANDBOX}/fx/clusters_describe__demo-cluster.json" <<'EOF'
import json, sys
p = sys.argv[1]; d = json.load(open(p)); d["paused"] = True; json.dump(d, open(p, "w"))
EOF
  am snapshot --cluster demo-cluster --last 15m
  assert_eq 3 "$AM_RC" "a 'now' question on a paused cluster must fail" || return 1
  assert_contains "$AM_ERR" "is paused" "the error must say the cluster is paused" || return 1
  assert_contains "$AM_ERR" "--start" "and point to an explicit past window"
}

# Atlas keeps what a cluster recorded before it was paused; an explicit past
# window is a legitimate post-mortem and must work, with a warning.
test_a_paused_cluster_answers_for_an_explicit_past_window() {
  am_setup
  am_edit_json "${SANDBOX}/fx/clusters_describe__demo-cluster.json" 'd["paused"] = True'
  am_edit_json "${SANDBOX}/fx/processes_list.json" \
    'for p in d["results"]: p["lastPing"] = "2026-11-20T22:59:39Z"'
  am snapshot "${AM_WINDOW[@]}" --nodes primary
  case "$AM_RC" in 0|1) : ;; *) fail "explicit window on a paused cluster exited $AM_RC: $AM_ERR"; return 1 ;; esac
  assert_contains "$AM_OUT" "is paused; it last reported at 2026-11-20T22:59:39Z" "paused warning"
}

test_doctor_warns_on_a_paused_cluster() {
  am_setup
  am_edit_json "${SANDBOX}/fx/clusters_describe__demo-cluster.json" 'd["paused"] = True'
  am doctor --cluster demo-cluster
  assert_contains "$AM_OUT" "PAUSED" "doctor names the paused state"
}

# Live 2026-11-22: a primary rejects oplog-lag measurements (INVALID_METRIC_NAME);
# one rejected name must not fail the whole node, and must be named in the report.
test_a_measurement_a_node_rejects_is_dropped_and_named() {
  am_setup
  export FAKE_ATLAS_REJECT="shard-00-00:OPLOG_REPLICATION_LAG_TIME"
  am snapshot "${AM_WINDOW[@]}" --format json
  case "$AM_RC" in 0|1) : ;; *) fail "one rejected measurement failed the run ($AM_RC): $AM_ERR"; return 1 ;; esac
  assert_contains "$AM_OUT" "does not offer OPLOG_REPLICATION_LAG_TIME" "the rejection is reported" || return 1
  assert_contains "$AM_OUT" "secondaries only" "with the reason" || return 1
  local lag_rows
  lag_rows="$(am_json 'sorted({r["scope"].split()[0] for r in d["sections"][0]["rows"] if r["name"]=="OPLOG_REPLICATION_LAG_TIME"})')"
  assert_not_contains "$lag_rows" "shard-00-00" "the primary has no lag row" || return 1
  assert_contains "$lag_rows" "shard-00-01" "the secondaries still do"
}

# Live 2026-11-22: some data points arrive without a "value" key at all.
test_a_data_point_without_a_value_key_is_a_gap() {
  am_setup
  am_edit_json "${SANDBOX}/fx/metrics_processes__${AM_PRIMARY}.json" \
    'for m in d["measurements"]: del m["dataPoints"][1]["value"]'
  am history "${AM_WINDOW[@]}" --nodes primary --format json
  case "$AM_RC" in 0|1) : ;; *) fail "missing value key crashed ($AM_RC): $AM_ERR"; return 1 ;; esac
  assert_contains "$(am_json '[r["gaps"] for r in d["sections"][0]["rows"]][:1]')" "1" "counted as a gap"
}

test_units_seen_live_are_formatted() {
  local out
  out="$(cd "${REPO_ROOT}/plugins/aae/scripts" && python3 -c '
from atlas_metrics.summarize import human
print(human(2048, "KILOBYTES"), "|", human(3, "MEGABYTES"), "|", human(12, "SECONDS"), "|", human(600, "SECONDS"), "|", human(18000, "SECONDS"), "|", human(3319014, "SECONDS"))')"
  assert_eq "2.0 MB | 3.0 MB | 12.0 s | 10.0 min | 5.0 h | 38.4 days" "$out" "KILOBYTES / MEGABYTES / SECONDS formatting"
}

test_an_unknown_cluster_fails_with_the_describe_error() {
  am_setup
  am hosts --cluster nope-cluster
  assert_eq 3 "$AM_RC" "unknown cluster exit" || return 1
  assert_contains "$AM_ERR" "could not describe cluster 'nope-cluster'" "message"
}

# A cluster Atlas knows but with no per-process metrics (Flex / M0, or a name
# whose hosts the matcher misses) must say so and show what it did see.
test_a_cluster_with_no_matching_processes_names_what_was_seen() {
  am_setup
  printf '{"name": "ghost", "paused": false, "connectionStrings": {"standardSrv": "mongodb+srv://ghost.abcde.example.net"}}' \
    > "${SANDBOX}/fx/clusters_describe__ghost.json"
  am hosts --cluster ghost
  assert_eq 3 "$AM_RC" "no-process exit" || return 1
  assert_contains "$AM_ERR" "no processes in this project belong to cluster 'ghost'" "message" || return 1
  assert_contains "$AM_ERR" "Processes seen" "the processes it saw are listed"
}

# ------------------------------------------------------------ fail fast

test_an_atlas_failure_surfaces_the_command_and_its_error() {
  am_setup
  printf 'Error: unauthorized\n' > "${SANDBOX}/fx/processes_list.error"
  am snapshot "${AM_WINDOW[@]}"
  assert_eq 3 "$AM_RC" "CLI failure exit" || return 1
  assert_contains "$AM_ERR" "atlas processes list" "the failing command is shown" || return 1
  assert_contains "$AM_ERR" "unauthorized" "the CLI's own error is shown" || return 1
  assert_eq "" "$AM_OUT" "no report may be printed on failure"
}

# A refused credential is almost always the missing service-account setup, so
# the error must say how to do it, not just "unauthorized".
test_an_auth_failure_prints_the_service_account_setup() {
  am_setup
  printf 'Error: https://cloud.mongodb.com/api/atlas/v2/groups/x/processes GET: HTTP 401 Unauthorized (Error code: "UNAUTHORIZED")\n' \
    > "${SANDBOX}/fx/processes_list.error"
  am hosts --cluster demo-cluster
  assert_eq 3 "$AM_RC" "auth failure exit" || return 1
  assert_contains "$AM_ERR" "atlas-metrics-readonly" "names the service account to create" || return 1
  assert_contains "$AM_ERR" "Project Read Only + Project Observability Viewer" "names its roles" || return 1
  assert_contains "$AM_ERR" "--profile metrics" "names the CLI profile"
}

# An org that enforces an API access list accepts the login and refuses every
# read. The message must name the IP Atlas saw and how to list it, and must not
# send the user off to recreate a service account that is fine.
test_an_access_list_refusal_names_the_ip_to_add() {
  am_setup
  printf 'Error: https://cloud.mongodb.com/api/atlas/v2/groups/x/clusters/demo-cluster GET: HTTP 403 Forbidden (Error code: "ORG_REQUIRES_ACCESS_LIST") Detail: This organization requires access through an access list of ip ranges. Reason: Forbidden. Params: [203.0.113.7]\n' \
    > "${SANDBOX}/fx/clusters_describe.error"
  am hosts --cluster demo-cluster
  assert_eq 3 "$AM_RC" "access-list exit" || return 1
  assert_contains "$AM_ERR" "come from 203.0.113.7" "names the caller IP" || return 1
  assert_contains "$AM_ERR" '[{"ipAddress": "203.0.113.7"}]' "gives the request body" || return 1
  assert_contains "$AM_ERR" "never run that command themselves" "says it will not self-list" || return 1
  assert_not_contains "$AM_ERR" "create a service account" "not the account-setup hint"
}

test_a_non_auth_failure_does_not_print_the_setup() {
  am_setup
  printf 'Error: cluster is being created\n' > "${SANDBOX}/fx/processes_list.error"
  am hosts --cluster demo-cluster
  assert_not_contains "$AM_ERR" "atlas-metrics-readonly" "setup hint only on auth failures"
}

test_doctor_shows_the_setup_when_auth_fails() {
  am_setup
  printf 'Error: not logged in with an Atlas account, Service Account or API key\n' \
    > "${SANDBOX}/fx/auth_whoami.error"
  am doctor
  assert_eq 1 "$AM_RC" "doctor reports findings" || return 1
  assert_contains "$AM_OUT" "setup" "a setup row" || return 1
  assert_contains "$AM_OUT" "Project Observability Viewer" "with the roles"
}

test_non_json_output_is_an_error_not_an_empty_report() {
  am_setup
  printf 'not json' > "${SANDBOX}/fx/metrics_processes.json"
  cp "${SANDBOX}/fx/metrics_processes.json" "${SANDBOX}/fx/metrics_processes__${AM_PRIMARY}.json"
  am snapshot "${AM_WINDOW[@]}"
  assert_eq 3 "$AM_RC" "non-JSON exit" || return 1
  assert_contains "$AM_ERR" "not JSON" "message"
}

# ----------------------------------------------------- thresholds and stats

test_a_crossed_threshold_sets_the_verdict_and_exit_code() {
  am_setup
  am snapshot "${AM_WINDOW[@]}" --format json
  assert_eq 1 "$AM_RC" "findings exit code" || return 1
  assert_eq crit "$(am_json 'd["verdict"]')" "primary CPU at 95% is crit"
}

test_missing_points_are_gaps_not_zeros() {
  am_setup
  am history "${AM_WINDOW[@]}" --nodes primary --format json
  local row
  row="$(am_json '[r for r in d["sections"][0]["rows"] if r["name"]=="PROCESS_NORMALIZED_CPU_USER"][0]')"
  assert_contains "$row" "'gaps': 1" "the null point is counted as a gap" || return 1
  assert_contains "$row" "'min': 40.0" "the null point is not averaged in as 0"
}

test_a_threshold_flag_overrides_the_profile() {
  am_setup
  am snapshot "${AM_WINDOW[@]}" --threshold PROCESS_NORMALIZED_CPU_USER:warn=99,crit=100 \
     --threshold SYSTEM_NORMALIZED_CPU_IOWAIT:warn=50,crit=60 \
     --threshold OPLOG_REPLICATION_LAG_TIME:warn=100,crit=200 --format json
  assert_eq 0 "$AM_RC" "with relaxed thresholds nothing is crossed" || return 1
  assert_eq ok "$(am_json 'd["verdict"]')" "verdict"
}

test_a_unit_mismatch_stops_instead_of_comparing() {
  am_setup
  am snapshot "${AM_WINDOW[@]}" --threshold PROCESS_NORMALIZED_CPU_USER:warn=1,units=MILLISECONDS
  assert_eq 2 "$AM_RC" "unit mismatch exit" || return 1
  assert_contains "$AM_ERR" "expects units MILLISECONDS" "message"
}

test_compare_fetches_a_second_window_and_reports_deltas() {
  am_setup
  am history --cluster demo-cluster --start 2026-11-20T08:00:00Z --end 2026-11-20T14:00:00Z \
    --nodes primary --compare 7d --format json
  assert_contains "$AM_OUT" "avg_change_pct" "baseline deltas present" || return 1
  grep -q '"2026-11-13T08:00:00Z"' "${FAKE_ATLAS_LOG}" \
    || { fail "the baseline window 7 days earlier was not requested"; return 1; }
  # Atlas keeps 5-minute data for 48 hours, so a baseline a week back moves both windows to
  # PT1H: the comparison stays like for like.
  grep -q '"PT5M"' "${FAKE_ATLAS_LOG}" && { fail "PT5M requested for a week-old baseline"; return 1; }
  grep -q '"PT1H"' "${FAKE_ATLAS_LOG}" || { fail "both windows must use PT1H"; return 1; }
}

# Atlas keeps 1- and 5-minute data for 48 hours, hourly for 63 days. Asking for an expired
# granularity returns empty series (or HTTP 500 for PT10S), which used to read as "no data".
test_an_old_window_gets_a_granularity_atlas_still_keeps() {
  am_setup
  export ATLAS_METRICS_NOW="2026-11-24T00:00:00Z"
  am history --cluster demo-cluster --start 2026-11-20T12:00:00Z --end 2026-11-20T14:00:00Z --nodes primary
  case "$AM_RC" in 0|1) : ;; *) fail "history exited $AM_RC: $AM_ERR"; return 1 ;; esac
  grep -q '"PT1H"' "${FAKE_ATLAS_LOG}" || { fail "a 3-day-old window must use PT1H"; return 1; }
  grep -q '"PT1M"' "${FAKE_ATLAS_LOG}" && { fail "PT1M requested past its retention"; return 1; }
  return 0
}

test_an_expired_granularity_the_user_chose_is_refused_before_calling_atlas() {
  am_setup
  export ATLAS_METRICS_NOW="2026-11-24T00:00:00Z"
  am history --cluster demo-cluster --start 2026-11-20T12:00:00Z --end 2026-11-20T14:00:00Z \
    --granularity PT1M --nodes primary
  assert_eq 2 "$AM_RC" "usage exit" || return 1
  assert_contains "$AM_ERR" "Atlas keeps PT1M data for 2 days only" "message" || return 1
  assert_contains "$AM_ERR" "--granularity PT1H" "suggests the granularity Atlas still has" || return 1
  if grep -q '"metrics"' "${FAKE_ATLAS_LOG}" 2>/dev/null; then fail "Atlas was called"; return 1; fi
}

test_an_old_window_shorter_than_the_only_granularity_left_is_refused() {
  am_setup
  export ATLAS_METRICS_NOW="2026-11-24T00:00:00Z"
  am snapshot "${AM_WINDOW[@]}" --nodes primary
  assert_eq 2 "$AM_RC" "usage exit" || return 1
  assert_contains "$AM_ERR" "Widen the window to at least 1 hour" "message" || return 1
  export ATLAS_METRICS_NOW="2026-11-20T15:00:00Z"
  am history "${AM_WINDOW[@]}" --nodes primary --compare 7d
  assert_eq 2 "$AM_RC" "a 20-minute window against a week-old baseline" || return 1
  assert_contains "$AM_ERR" "keeps only PT1H data" "message"
}

test_an_unreadable_clock_override_fails_loudly() {
  am_setup
  export ATLAS_METRICS_NOW="yesterday"
  am snapshot "${AM_WINDOW[@]}" --nodes primary
  assert_eq 2 "$AM_RC" "usage exit" || return 1
  assert_contains "$AM_ERR" "cannot read time 'yesterday'" "message"
}

test_granularity_follows_the_window_length() {
  am_setup
  am history --cluster demo-cluster --start 2026-11-10T00:00:00Z --end 2026-11-12T00:00:00Z --nodes primary
  grep -q '"PT1H"' "${FAKE_ATLAS_LOG}" || { fail "a 2-day window must use PT1H"; return 1; }
}

test_conflicting_window_flags_are_rejected() {
  am_setup
  am snapshot --cluster demo-cluster --last 1h --start 2026-11-20T14:00:00Z
  assert_eq 2 "$AM_RC" "usage exit" || return 1
  assert_contains "$AM_ERR" "either --last or --start" "message"
}

# ---------------------------------------------------------------- profiles

test_an_unknown_profile_lists_the_known_ones() {
  am_setup
  am snapshot "${AM_WINDOW[@]}" --profile nope
  assert_eq 2 "$AM_RC" "unknown profile exit" || return 1
  assert_contains "$AM_ERR" "overview" "known profiles are listed"
}

test_a_profile_of_the_wrong_source_is_rejected() {
  am_setup
  am snapshot "${AM_WINDOW[@]}" --profile disk
  assert_eq 2 "$AM_RC" "wrong-source exit" || return 1
  assert_contains "$AM_ERR" "reads disk metrics" "message"
}

test_a_user_profile_extends_a_builtin() {
  am_setup
  mkdir -p "${HOME}/.config/atlas-metrics"
  cat > "${HOME}/.config/atlas-metrics/config.json" <<'EOF'
{"defaults": {"cluster": "demo-cluster"},
 "profiles": {"mine": {"extends": "cpu", "add": ["CONNECTIONS"], "remove": ["SYSTEM_NORMALIZED_CPU_STEAL"],
                       "thresholds": {"PROCESS_NORMALIZED_CPU_USER": {"warn": 80}}}}}
EOF
  am snapshot --start 2026-11-20T14:00:00Z --end 2026-11-20T14:20:00Z --profile mine --format json
  local names
  names="$(am_json 'sorted({r["name"] for r in d["sections"][0]["rows"]})')"
  assert_contains "$names" "CONNECTIONS" "added measurement present" || return 1
  assert_not_contains "$names" "SYSTEM_NORMALIZED_CPU_STEAL" "removed measurement gone" || return 1
  assert_eq crit "$(am_json 'd["verdict"]')" "inherited crit=90 still fires at 95"
}

test_inverted_warn_and_crit_are_rejected() {
  am_setup
  am snapshot "${AM_WINDOW[@]}" --threshold PROCESS_NORMALIZED_CPU_USER:warn=99
  assert_eq 2 "$AM_RC" "warn above the inherited crit must be rejected" || return 1
  assert_contains "$AM_ERR" "wrong order" "message"
}

test_a_typo_in_a_user_profile_fails_with_the_bad_name() {
  am_setup
  mkdir -p "${HOME}/.config/atlas-metrics"
  printf '{"profiles": {"bad": {"source": "process", "measurements": ["CPU_TYPO"]}}}' \
    > "${HOME}/.config/atlas-metrics/config.json"
  am profiles list
  assert_eq 2 "$AM_RC" "config error exit" || return 1
  assert_contains "$AM_ERR" "CPU_TYPO" "the bad name is shown"
}

test_profiles_init_writes_a_valid_example_and_refuses_to_overwrite() {
  am_setup
  am profiles init
  assert_eq 0 "$AM_RC" "init exit" || return 1
  assert_file "${HOME}/.config/atlas-metrics/config.json" "example config written" || return 1
  am profiles validate
  assert_eq 0 "$AM_RC" "the example validates" || return 1
  am profiles init
  assert_eq 2 "$AM_RC" "a second init must refuse" || return 1
}

test_profiles_commands_need_no_atlas_binary() {
  am_setup
  export ATLAS_METRICS_ATLAS_BIN="/nonexistent/atlas"
  am profiles list
  assert_eq 0 "$AM_RC" "profiles list runs offline"
}

# ------------------------------------------------------------ finer scope

test_collections_ranks_namespaces_and_marks_pinned() {
  am_setup
  am collections "${AM_WINDOW[@]}" --top 2 --format json
  assert_eq "['app.orders', 'app.users']" \
    "$(am_json '[r["namespace"] for r in d["sections"][0]["rows"]]')" "top 2 ranked" || return 1
  assert_eq True "$(am_json 'd["sections"][0]["rows"][1]["pinned"]')" "app.users is pinned"
}

test_collections_rejects_a_malformed_namespace() {
  am_setup
  am collections "${AM_WINDOW[@]}" --namespace orders
  assert_eq 2 "$AM_RC" "malformed namespace exit" || return 1
  assert_contains "$AM_ERR" "<database>.<collection>" "message"
}

test_query_shapes_hides_system_queries_and_sorts() {
  am_setup
  am query-shapes "${AM_WINDOW[@]}" --sort count --format json
  assert_eq "['app.orders', 'app.users']" \
    "$(am_json '[r["namespace"] for r in d["sections"][0]["rows"]]')" "sorted by count, no system" || return 1
  am query-shapes "${AM_WINDOW[@]}" --include-system --format json
  assert_contains "$AM_OUT" "local.oplog.rs" "--include-system shows them"
}

test_query_shapes_rejects_an_unknown_command_type() {
  am_setup
  am query-shapes "${AM_WINDOW[@]}" --command explode
  assert_eq 2 "$AM_RC" "bad --command exit"
}

test_search_index_mode_labels_rows_by_index() {
  am_setup
  am search "${AM_WINDOW[@]}" --namespace app.orders --format json
  assert_contains "$(am_json 'd["sections"][0]["rows"][0]["scope"]')" "index fake-index-id-1" \
    "the collection's only index is named in scope" || return 1
  am search "${AM_WINDOW[@]}" --namespace app.orders --index default --format json
  assert_contains "$(am_json 'd["sections"][0]["rows"][0]["scope"]')" "app.orders default" "--index names it"
}

# Live 2026-11-22: the per-collection response's series carry no index name, so
# with several indexes they can't be attributed. Refuse rather than merge them.
test_search_refuses_to_merge_several_indexes() {
  am_setup
  am_edit_json "${SANDBOX}/fx/api_monitoringAndLogs_listIndexMeasurements.json" \
    'd["indexIds"] = ["fake-index-id-1", "fake-index-id-2"]'
  am search "${AM_WINDOW[@]}" --namespace app.orders
  assert_eq 2 "$AM_RC" "several indexes without --index" || return 1
  assert_contains "$AM_ERR" "Name one with --index" "message" || return 1
  assert_contains "$AM_ERR" "getSearchIndexes()" "says where the names are"
}

test_search_on_a_collection_without_an_index_says_so() {
  am_setup
  am_edit_json "${SANDBOX}/fx/api_monitoringAndLogs_listIndexMeasurements.json" \
    'd["indexIds"] = []; d["indexStatsMeasurements"] = [dict(m, dataPoints=[]) for m in d["indexStatsMeasurements"]]'
  am search "${AM_WINDOW[@]}" --namespace app.orders
  assert_eq 4 "$AM_RC" "no index is no data" || return 1
  assert_contains "$AM_ERR" "app.orders has no Atlas Search or Vector Search index" "message"
}

# Live 2026-11-24: Atlas answers a misspelled index name with empty series, not an error.
test_an_index_name_with_only_empty_series_is_questioned() {
  am_setup
  am_edit_json "${SANDBOX}/fx/api_monitoringAndLogs_getIndexMeasurements.json" \
    'd["indexStatsMeasurements"] = [dict(m, dataPoints=[{"timestamp": p["timestamp"]} for p in m["dataPoints"]]) for m in d["indexStatsMeasurements"]]'
  am search "${AM_WINDOW[@]}" --namespace app.orders --index defualt
  assert_eq 4 "$AM_RC" "empty series" || return 1
  assert_contains "$AM_ERR" "for a name that doesn't exist: check the name" "message"
}

# Atlas answers PT10S it doesn't have (a cluster without premium monitoring) with a bare HTTP 500.
test_a_fine_granularity_server_error_explains_retention() {
  am_setup
  printf 'Error: GET: HTTP 500 Internal Server Error (Error code: "UNEXPECTED_ERROR")\n' \
    > "${SANDBOX}/fx/metrics_processes.error"
  am history "${AM_WINDOW[@]}" --granularity PT10S --nodes secondaries
  assert_eq 3 "$AM_RC" "server error exit" || return 1
  assert_contains "$AM_ERR" "10-second points only with premium monitoring" "retention hint"
}

test_advisor_unwraps_the_content_envelope_and_passes_bool_flags_correctly() {
  am_setup
  am advisor "${AM_WINDOW[@]}" --format json
  assert_contains "$AM_OUT" "412.5" "suggested index from the enveloped response" || return 1
  grep -q '"--includeMetrics=true"' "${FAKE_ATLAS_LOG}" \
    || { fail "bool flags must be passed as --flag=true"; return 1; }
}

test_incident_keeps_only_alerts_of_this_cluster_inside_the_window() {
  am_setup
  am incident "${AM_WINDOW[@]}" --format json
  assert_eq "['a1']" "$(am_json '[a["id"] for s in d["sections"] if s["title"].startswith("Alerts") for a in s["rows"]]')" \
    "only the in-window demo-cluster alert" || return 1
  grep -q '"--minDate", "2026-11-20T13:45:00Z"' "${FAKE_ATLAS_LOG}" \
    || { fail "events must be requested for the padded window"; return 1; }
}

test_incident_requires_a_start() {
  am_setup
  am incident --cluster demo-cluster --last 1h
  assert_eq 2 "$AM_RC" "incident without --start"
}

test_storage_ranks_databases_by_size() {
  am_setup
  am storage "${AM_WINDOW[@]}" --part databases --format json
  assert_eq "['app', 'analytics', 'admin']" \
    "$(am_json '[r["database"] for r in d["sections"][0]["rows"]]')" "largest first"
}

# ------------------------------------------------------------------ doctor

test_doctor_flags_an_operation_missing_from_the_installed_cli() {
  am_setup
  export FAKE_ATLAS_MISSING="api_queryShapeInsights_listQueryShapeSummaries"
  am doctor
  assert_eq 1 "$AM_RC" "doctor reports findings" || return 1
  assert_contains "$AM_OUT" "missing: api queryShapeInsights listQueryShapeSummaries" "names it"
}

test_doctor_warns_on_a_different_cli_version() {
  am_setup
  export FAKE_ATLAS_VERSION="1.70.0"
  am doctor
  assert_contains "$AM_OUT" "1.70.0 (skills verified on" "version drift is reported"
}

# --------------------------------------- regressions from the code review

am_edit_json() {  # am_edit_json <file> <python statement over d>; aborts the test on a bad edit
  python3 - "$1" "$2" <<'PY' || { fail "fixture edit failed: $2"; return 1; }
import json, sys
path, stmt = sys.argv[1], sys.argv[2]
d = json.load(open(path))
exec(stmt)
json.dump(d, open(path, "w"))
PY
}

test_all_empty_series_are_no_data_not_healthy() {
  am_setup
  am_edit_json "${SANDBOX}/fx/metrics_processes__${AM_PRIMARY}.json" \
    'for m in d["measurements"]:
    for p in m["dataPoints"]: p["value"] = None'
  am snapshot "${AM_WINDOW[@]}" --nodes primary
  assert_eq 4 "$AM_RC" "only-empty series must exit 4, never 0" || return 1
  assert_contains "$AM_ERR" "only empty series" "message"
}

# Live 2026-11-26: when a node goes quiet, Atlas doesn't send empty points; its series just
# ends. Staleness is the last real point's age at the window's end.
test_a_node_that_stopped_reporting_is_marked_stale() {
  am_setup
  am_edit_json "${SANDBOX}/fx/metrics_processes__${AM_PRIMARY}.json" \
    'd["measurements"] = [dict(m, dataPoints=m["dataPoints"][:1]) for m in d["measurements"]]'
  am snapshot "${AM_WINDOW[@]}" --nodes primary
  assert_eq 1 "$AM_RC" "a stopped node is a finding" || return 1
  assert_contains "$AM_OUT" "stale (silent since 2026-11-20T14:00:00Z)" "stale status" || return 1
  assert_contains "$AM_OUT" "stale series:" "header counts stale series" || return 1
  assert_contains "$AM_OUT" "not reporting:" "the node is named"
}

# Live 2026-11-26: at PT1M Atlas puts empty placeholder points between the real ones.
test_placeholder_points_between_real_ones_are_not_gaps() {
  am_setup
  am snapshot "${AM_WINDOW[@]}" --nodes primary --format json
  local before
  before="$(am_json 'sorted((r["name"], r["gaps"]) for r in d["sections"][0]["rows"])')"
  am_edit_json "${SANDBOX}/fx/metrics_processes__${AM_PRIMARY}.json" \
    'd["measurements"] = [dict(m, dataPoints=[q for p in m["dataPoints"] for q in (p, {"timestamp": p["timestamp"][:17] + "10Z"})]) for m in d["measurements"]]'
  am snapshot "${AM_WINDOW[@]}" --nodes primary --format json
  assert_eq "$before" "$(am_json 'sorted((r["name"], r["gaps"]) for r in d["sections"][0]["rows"])')" \
    "gaps unchanged by placeholders"
}

test_rows_without_a_threshold_say_so() {
  am_setup
  am collections "${AM_WINDOW[@]}"
  assert_contains "$AM_OUT" "no threshold" "collection-latency has no thresholds"
}

test_a_shortened_shape_hash_is_resolved() {
  am_setup
  am query-shapes "${AM_WINDOW[@]}" --shape 2222222222222222
  case "$AM_RC" in 0|1) : ;; *) fail "query-shapes --shape exited $AM_RC: $AM_ERR"; return 1 ;; esac
  grep -q '2222222222222222222222222222222222222222222222222222222222222222' "${FAKE_ATLAS_LOG}" \
    || { fail "the full hash was not sent"; return 1; }
  am query-shapes "${AM_WINDOW[@]}" --shape 9999999999999999
  assert_eq 2 "$AM_RC" "an unknown short hash" || return 1
  assert_contains "$AM_ERR" "no query shape in this window has a hash starting" "message"
}

test_incident_checks_the_padded_window() {
  am_setup
  export ATLAS_METRICS_NOW="2026-11-24T00:00:00Z"
  am incident --cluster demo-cluster --start 2026-11-20T14:00:00Z --end 2026-11-20T14:40:00Z --nodes primary
  case "$AM_RC" in 0|1) : ;; *) fail "40 minutes padded to 70 must be answerable: $AM_RC $AM_ERR"; return 1 ;; esac
  am incident --cluster demo-cluster --start 2026-11-20T14:00:00Z --end 2026-11-20T14:40:00Z --nodes primary --pad-minutes 0
  assert_eq 2 "$AM_RC" "unpadded, 40 minutes is shorter than the hourly data left"
}

test_unknown_host_and_future_start_are_usage_errors() {
  am_setup
  am snapshot "${AM_WINDOW[@]}" --host no-such-host
  assert_eq 2 "$AM_RC" "unknown --host" || return 1
  am snapshot --cluster demo-cluster --start 2026-11-21T00:00:00Z --nodes primary
  assert_eq 2 "$AM_RC" "future start" || return 1
  assert_contains "$AM_ERR" "window starts in the future" "message"
}

test_an_invalid_config_default_is_a_config_error_not_a_crash() {
  am_setup
  mkdir -p "${HOME}/.config/atlas-metrics"
  printf '{"defaults": {"nodes": "primaries"}}' > "${HOME}/.config/atlas-metrics/config.json"
  am hosts --cluster demo-cluster
  assert_eq 2 "$AM_RC" "bad default exit" || return 1
  assert_contains "$AM_ERR" "defaults.nodes" "names the bad key"
}

test_an_unexpected_crash_exits_5_not_1() {
  am_setup
  printf '{"rankedNamespaces": [123]}' > "${SANDBOX}/fx/api_collectionLevelMetrics_getClusterNamespaces.json"
  am collections "${AM_WINDOW[@]}"
  assert_eq 5 "$AM_RC" "a bug must not look like a threshold finding (1)" || return 1
  assert_contains "$AM_ERR" "internal error" "message"
}

test_a_cluster_whose_name_prefixes_another_does_not_take_its_nodes() {
  am_setup
  am_edit_json "${SANDBOX}/fx/processes_list.json" \
    'd["results"].append({"id": "atlas-qqq-shard-00-00.abcde.example.net:27017", "hostname": "atlas-qqq-shard-00-00.abcde.example.net", "port": 27017, "userAlias": "demo-cluster-analytics-shard-00-00.abcde.example.net", "typeName": "REPLICA_PRIMARY", "replicaSetName": "atlas-qqq-shard-0"})'
  am hosts --cluster demo-cluster
  assert_not_contains "$AM_OUT" "analytics" "demo-cluster-analytics must not be part of demo-cluster"
}

test_a_threshold_for_a_measurement_not_in_the_profile_is_rejected() {
  am_setup
  mkdir -p "${HOME}/.config/atlas-metrics"
  printf '{"profiles": {"mine": {"extends": "cpu", "thresholds": {"NOT_A_METRIC": {"warn": 1}}}}}' \
    > "${HOME}/.config/atlas-metrics/config.json"
  am profiles list
  assert_eq 2 "$AM_RC" "unknown threshold name exit" || return 1
  assert_contains "$AM_ERR" "NOT_A_METRIC" "names it"
}

test_a_missing_response_field_is_an_error_not_an_empty_result() {
  am_setup
  printf '{"groupId": "x"}' > "${SANDBOX}/fx/api_collectionLevelMetrics_getClusterNamespaces.json"
  am collections "${AM_WINDOW[@]}"
  assert_eq 3 "$AM_RC" "changed response format exit" || return 1
  assert_contains "$AM_ERR" "expected a 'rankedNamespaces' list" "message"
}

test_incident_never_asks_for_the_future_and_keeps_granularity() {
  am_setup
  unset ATLAS_METRICS_NOW  # this test is about the real clock
  local start
  start="$(python3 -c 'import datetime as d; print((d.datetime.now(d.timezone.utc)-d.timedelta(minutes=5)).strftime("%Y-%m-%dT%H:%M:%SZ"))')"
  am incident --cluster demo-cluster --start "$start" --granularity PT10S --nodes primary --format json
  case "$AM_RC" in 0|1) : ;; *) fail "incident exited $AM_RC: $AM_ERR"; return 1 ;; esac
  python3 - "${FAKE_ATLAS_LOG}" <<'PY' || return 1
import datetime as d, json, sys
now = d.datetime.now(d.timezone.utc) + d.timedelta(seconds=5)
for line in open(sys.argv[1]):
    argv = json.loads(line)
    for flag in ("--end", "--maxDate"):
        if flag in argv:
            end = d.datetime.fromisoformat(argv[argv.index(flag) + 1].replace("Z", "+00:00"))
            if end > now:
                sys.exit(f"{flag} {end} is in the future")
    if argv[:2] == ["metrics", "processes"] and argv[argv.index("--granularity") + 1] != "PT10S":
        sys.exit("user granularity was replaced")
PY
  am incident --cluster demo-cluster --start "$start" --pad-minutes -5
  assert_eq 2 "$AM_RC" "negative padding is rejected"
}

test_alerts_page_until_the_total_is_reached() {
  am_setup
  am_edit_json "${SANDBOX}/fx/api_alerts_listAlerts.json" \
    'd["results"] = (d["results"] * 167)[:500]; d["totalCount"] = 600'
  am incident "${AM_WINDOW[@]}" --nodes primary
  grep -q '"--pageNum", "2"' "${FAKE_ATLAS_LOG}" || { fail "page 2 was not requested"; return 1; }
  ! grep -q '"--pageNum", "3"' "${FAKE_ATLAS_LOG}" || { fail "paged past totalCount"; return 1; }
}

test_every_api_call_pins_its_version() {
  am_setup
  am collections "${AM_WINDOW[@]}"
  am advisor "${AM_WINDOW[@]}"
  local unpinned
  unpinned="$(python3 -c '
import json, sys
bad = [a[:3] for a in map(json.loads, open(sys.argv[1])) if a[:1] == ["api"] and "--help" not in a and "--version" not in a]
print(bad)' "${FAKE_ATLAS_LOG}")"
  assert_eq "[]" "$unpinned" "every atlas api call must carry --version" || return 1
  grep -q '"listClusterSuggestedIndexes".*"--version", "2024-08-05"' "${FAKE_ATLAS_LOG}" \
    || { fail "cluster advisor ops must pin 2024-08-05"; return 1; }
}

test_a_lowercase_z_time_is_accepted() {
  am_setup
  am snapshot --cluster demo-cluster --start 2026-11-20t14:00:00z --end 2026-11-20T14:20:00Z --nodes primary
  case "$AM_RC" in 0|1) : ;; *) fail "lowercase z rejected: $AM_ERR"; return 1 ;; esac
}

test_storage_rejects_an_unknown_database() {
  am_setup
  am storage "${AM_WINDOW[@]}" --part databases --database nosuch
  assert_eq 2 "$AM_RC" "unknown --database exit" || return 1
  assert_contains "$AM_ERR" "nosuch" "names it"
}

# ------------------------------------ regressions from the second review

test_a_node_that_rejects_every_measurement_is_no_data_not_ok() {
  am_setup
  local all
  all="$(cd "${REPO_ROOT}/plugins/aae/scripts" && python3 -c '
import json
p = json.load(open("atlas_metrics/builtin_profiles.json"))["disk"]["measurements"]
print(",".join("shard-00:" + m for m in p))')"
  export FAKE_ATLAS_REJECT="$all"
  am storage "${AM_WINDOW[@]}" --part disks
  assert_eq 4 "$AM_RC" "every disk measurement rejected must be exit 4, never 0" || return 1
  assert_contains "$AM_ERR" "offers none of profile disk" "message"
}

test_cluster_level_commands_refuse_now_on_a_paused_cluster() {
  am_setup
  am_edit_json "${SANDBOX}/fx/clusters_describe__demo-cluster.json" 'd["paused"] = True'
  local c
  for c in collections query-shapes advisor; do
    am "$c" --cluster demo-cluster --last 1h
    assert_eq 3 "$AM_RC" "$c --last on a paused cluster" || return 1
    assert_contains "$AM_ERR" "is paused" "$c names the paused state" || return 1
  done
  am collections "${AM_WINDOW[@]}"
  case "$AM_RC" in 0|1) : ;; *) fail "collections past window on paused cluster: $AM_RC $AM_ERR"; return 1 ;; esac
  assert_contains "$AM_OUT" "is paused" "past-window report carries the paused warning"
}

test_the_paused_note_survives_a_no_data_failure() {
  am_setup
  am_edit_json "${SANDBOX}/fx/clusters_describe__demo-cluster.json" 'd["paused"] = True'
  am_edit_json "${SANDBOX}/fx/metrics_processes__${AM_PRIMARY}.json" \
    'for m in d["measurements"]:
    for p in m["dataPoints"]: p["value"] = None'
  am snapshot "${AM_WINDOW[@]}" --nodes primary
  assert_eq 4 "$AM_RC" "no data" || return 1
  assert_contains "$AM_ERR" "note: cluster demo-cluster is paused" "paused note kept on failure"
}

test_database_filter_tolerates_a_shard_without_that_database() {
  am_setup
  printf '{"results": [{"databaseName": "admin"}]}' \
    > "${SANDBOX}/fx/metrics_databases_list__atlas-abc123-shard-00-01.abcde.example.net:27017.json"
  am storage "${AM_WINDOW[@]}" --part databases --database app
  case "$AM_RC" in 0|1) : ;; *) fail "a node lacking 'app' broke the run ($AM_RC): $AM_ERR"; return 1 ;; esac
  assert_contains "$AM_OUT" "app" "the database is still reported"
}

test_rejected_names_are_not_re_requested_per_disk() {
  am_setup
  export FAKE_ATLAS_REJECT="shard-00-00:DISK_QUEUE_DEPTH"
  am_edit_json "${SANDBOX}/fx/metrics_disks_list.json" \
    'd["results"] = [{"partitionName": "data"}, {"partitionName": "journal"}]'
  am storage "${AM_WINDOW[@]}" --part disks --nodes primary
  local asks
  asks="$(grep -c 'DISK_QUEUE_DEPTH' "${FAKE_ATLAS_LOG}")"
  assert_eq 1 "$asks" "DISK_QUEUE_DEPTH asked once, then remembered for the node's other disk"
}

# Live 2026-11-22: database sizes are sampled rarely; a 15-minute window was all-empty.
test_storage_databases_default_to_a_six_hour_window() {
  am_setup
  am storage --cluster demo-cluster --part databases
  case "$AM_RC" in 0|1) : ;; *) fail "storage exited $AM_RC: $AM_ERR"; return 1 ;; esac
  python3 - "${FAKE_ATLAS_LOG}" <<'PY' || return 1
import datetime as d, json, sys
for argv in map(json.loads, open(sys.argv[1])):
    if argv[:3] == ["metrics", "databases", "describe"]:
        start = d.datetime.fromisoformat(argv[argv.index("--start") + 1].replace("Z", "+00:00"))
        end = d.datetime.fromisoformat(argv[argv.index("--end") + 1].replace("Z", "+00:00"))
        if end - start < d.timedelta(hours=5, minutes=59):
            sys.exit(f"database window is only {end - start}")
        sys.exit(0)
sys.exit("no database describe call was made")
PY
}

# ------------------------------------------------------------ portability

# macOS ships python3 3.9 at /usr/bin/python3; the engine must run on it.
test_the_engine_runs_on_the_oldest_supported_python() {
  am_setup
  local py=""
  for candidate in /usr/bin/python3 python3.9; do
    if command -v "$candidate" >/dev/null 2>&1 \
       && "$candidate" -c 'import sys; sys.exit(0 if sys.version_info[:2] == (3, 9) else 1)' 2>/dev/null; then
      py="$candidate"; break
    fi
  done
  [ -n "$py" ] || { printf '    (skipped: no python 3.9 on this machine)\n'; return 0; }
  "$py" -E -s "${REPO_ROOT}/plugins/aae/scripts/atlas_metrics/__main__.py" snapshot "${AM_WINDOW[@]}" \
    >/dev/null 2>"${SANDBOX}/err39"
  local rc=$?
  [ "$rc" -eq 1 ] || { fail "python 3.9 run exited $rc: $(cat "${SANDBOX}/err39")"; return 1; }
}

# ------------------------------------------------------- skills and docs

AM_SKILLS="snapshot history storage collections query-shapes search advisor incident profiles"
AM_GUIDE="knowledge/atlas_metrics/ATLAS_METRICS_USER_GUIDE.md"

# A skill the host cannot parse never loads; one whose engine path is wrong
# fails on its first command.
test_every_metrics_skill_has_frontmatter_and_points_at_the_engine() {
  local s file
  for s in $AM_SKILLS; do
    file="${REPO_ROOT}/plugins/aae/skills/atlas-metrics-${s}/SKILL.md"
    assert_file "$file" "skill atlas-metrics-${s}" || return 1
    head -1 "$file" | grep -q -- '---' || { fail "${s}: no frontmatter"; return 1; }
    grep -q "^name: atlas-metrics-${s}\$" "$file" || { fail "${s}: name does not match its directory"; return 1; }
    grep -q '^description: ' "$file" || { fail "${s}: no description"; return 1; }
    grep -q '\.\./\.\./scripts/atlas-metrics\.sh' "$file" || { fail "${s}: does not name the engine"; return 1; }
  done
  [ -x "${REPO_ROOT}/plugins/aae/skills/atlas-metrics-snapshot/../../scripts/atlas-metrics.sh" ] \
    || { fail "the engine is not at the path the skills give"; return 1; }
}

# Documentation that shows a flag the engine does not accept teaches the
# assistant to fail. Every example line is parsed by the real argument parser.
test_every_documented_example_command_parses() {
  local out seen
  out="$(cd "${REPO_ROOT}/plugins/aae/scripts" \
         && python3 "${REPO_ROOT}/tests/fixtures/atlas_metrics/parse_doc_examples.py" "${REPO_ROOT}" 2>&1)"
  assert_not_contains "$out" "BAD" "documented commands that do not parse: $out" || return 1
  seen="$(printf '%s\n' "$out" | awk '/^SEEN/{print $2}')"
  [ "${seen:-0}" -ge 25 ] || { fail "expected at least 25 documented examples, found ${seen:-0}: $out"; return 1; }
}

test_the_guide_exists_and_the_readme_links_it() {
  assert_file "${REPO_ROOT}/${AM_GUIDE}" "user guide" || return 1
  sed -n 3p "${REPO_ROOT}/${AM_GUIDE}" | grep -q '^- \[Summary\](#summary)' \
    || { fail "the guide must open with a clickable TOC"; return 1; }
  grep -q "${AM_GUIDE}" "${REPO_ROOT}/README.md" || { fail "README does not link the guide"; return 1; }
  local s
  for s in $AM_SKILLS; do
    grep -q "atlas-metrics-${s}" "${REPO_ROOT}/${AM_GUIDE}" || { fail "guide omits atlas-metrics-${s}"; return 1; }
  done
}

# This repo is public: no real Atlas hostnames or 24-hex project / org IDs in
# anything the metrics work added. The all-zero ID in fixtures is a placeholder.
test_no_real_hostnames_or_ids_in_the_metrics_files() {
  local hits
  hits="$(grep -rnE 'mongodb\.net|[^0-9a-f][0-9a-f]{24}[^0-9a-f]' \
      "${REPO_ROOT}/plugins/aae/scripts/atlas_metrics" "${REPO_ROOT}/plugins/aae/scripts/atlas-metrics.sh" \
      "${REPO_ROOT}"/plugins/aae/skills/atlas-metrics-* "${REPO_ROOT}/knowledge/atlas_metrics" \
      "${REPO_ROOT}/${AM_FIXTURES}" "${REPO_ROOT}/tests/live" 2>/dev/null \
    | grep -v '000000000000000000000000' | grep -v 'mongodb\\\\\.net' | grep -v '__pycache__' || true)"
  assert_eq "" "$hits" "real-looking hostnames or IDs found"
}

# ------------------------------------------------------ independent review, 2026-11-26

# A health check must not pass while one node is silent: `snapshot || notify` has to fire.
test_a_silent_node_makes_the_verdict_warn() {
  am_setup
  am_edit_json "${SANDBOX}/fx/metrics_processes__${AM_PRIMARY}.json" \
    'd["measurements"] = [dict(m, dataPoints=[{"timestamp": p["timestamp"]} for p in m["dataPoints"]]) for m in d["measurements"]]'
  am snapshot "${AM_WINDOW[@]}" --nodes all --format json
  assert_eq 1 "$AM_RC" "a silent node is a finding" || return 1
  assert_eq warn "$(am_json 'd["verdict"]')" "verdict" || return 1
  assert_contains "$(am_json 'd["context"]["not reporting"]')" "shard-00-00" "the silent node is named"
}

test_a_measurement_atlas_leaves_out_is_named() {
  am_setup
  am_edit_json "${SANDBOX}/fx/metrics_processes__${AM_PRIMARY}.json" \
    'd["measurements"] = [m for m in d["measurements"] if m["name"] != "CONNECTIONS"]'
  am snapshot "${AM_WINDOW[@]}" --nodes primary --format json
  assert_contains "$(am_json 'd["atlasWarnings"]')" "no series for CONNECTIONS" "named in the report"
}

test_a_commands_own_node_default_beats_the_config() {
  am_setup
  mkdir -p "${HOME}/.config/atlas-metrics"
  printf '{"defaults": {"nodes": "all"}}\n' > "${HOME}/.config/atlas-metrics/config.json"
  am search "${AM_WINDOW[@]}"
  case "$AM_RC" in 0|1) : ;; *) fail "search exited $AM_RC: $AM_ERR"; return 1 ;; esac
  assert_eq 1 "$(grep -c '"listMeasurements"' "${FAKE_ATLAS_LOG}")" "search reads the primary only"
}

test_incident_includes_alerts_open_before_it_began() {
  am_setup
  am_edit_json "${SANDBOX}/fx/api_alerts_listAlerts.json" \
    'd["results"].append({"id": "a4", "created": "2026-11-20T09:00:00Z", "status": "OPEN", "clusterName": "demo-cluster", "eventTypeName": "DISK_FULL"})'
  am incident "${AM_WINDOW[@]}" --nodes primary --format json
  assert_contains "$AM_OUT" "DISK_FULL" "an alert open since before the window" || return 1
  am_edit_json "${SANDBOX}/fx/api_alerts_listAlerts.json" \
    'd["results"].append({"id": "a5", "created": "yesterday", "clusterName": "demo-cluster"})'
  am incident "${AM_WINDOW[@]}" --nodes primary
  assert_eq 3 "$AM_RC" "an unreadable alert time is an error, not a dropped alert" || return 1
  assert_contains "$AM_ERR" "unreadable created time" "message"
}

test_the_starter_config_names_the_identity_and_keeps_command_windows() {
  am_setup
  am profiles init
  local cfg="${HOME}/.config/atlas-metrics/config.json"
  grep -q '"atlas_profile": "metrics"' "$cfg" || { fail "init must name the metrics profile"; return 1; }
  if grep -q '"last"' "$cfg"; then fail "init must not override every command's window"; return 1; fi
}

test_counts_and_repeats_are_checked() {
  am_setup
  am collections "${AM_WINDOW[@]}" --top 0
  assert_eq 2 "$AM_RC" "--top 0" || return 1
  am query-shapes "${AM_WINDOW[@]}" --top 101
  assert_eq 2 "$AM_RC" "--top above what Atlas ranks" || return 1
  am collections "${AM_WINDOW[@]}" --granularity PT1M
  assert_eq 2 "$AM_RC" "collections takes no --granularity" || return 1
  am snapshot "${AM_WINDOW[@]}" --nodes primary --profile cpu --add CONNECTIONS --add CONNECTIONS --format json
  assert_eq 1 "$(am_json 'sum(1 for r in d["sections"][0]["rows"] if r["name"] == "CONNECTIONS")')" \
    "a repeated --add adds it once"
}

# ------------------------------------------------------- 1.0.0: wider Admin API coverage

test_shards_reports_state_load_and_series_per_shard() {
  am_setup
  am shards "${AM_WINDOW[@]}" --measurement SYSTEM_CPU --format json
  assert_eq 0 "$AM_RC" "shards on a healthy sharded cluster: $AM_ERR" || return 1
  assert_eq "PT1M" "$(am_json 'd["context"]["shard granularity"]')" "finest granularity under 1000 points" || return 1
  assert_contains "$AM_OUT" "holds 4.0" "data skew between shards" || return 1
  assert_eq 1 "$(am_json '[r for r in d["sections"][2]["rows"] if r["scope"] == "atlas-abc123-shard-0"][0]["gaps"]')" \
    "a null point is a gap, never zero load"
}

# Seen live: the CLI prints Atlas's JSON error (with its code) on stdout and only a generic
# line on stderr, so an engine that read stderr alone never saw why a call failed.
test_shards_on_a_replica_set_is_a_usage_error() {
  am_setup
  printf '%s\n' 'Error: server returned an error response code' \
    > "${SANDBOX}/fx/api_shardingInsights_getClusterShardingInsights.error"
  printf '%s' '{"detail":"Sharding Insights is only available for sharded clusters.","error":400,"errorCode":"SHARDING_INSIGHTS_NOT_AVAILABLE_UNSHARDED_CLUSTER"}' \
    > "${SANDBOX}/fx/api_shardingInsights_getClusterShardingInsights.errorbody"
  am shards "${AM_WINDOW[@]}"
  assert_eq 2 "$AM_RC" "a replica set has no shards" || return 1
  assert_contains "$AM_ERR" "not a sharded cluster" "plain message"
}

test_shards_raise_the_verdict_on_unavailable_config_servers_and_alerts() {
  am_setup
  am_edit_json "${SANDBOX}/fx/api_shardingInsights_getClusterShardingInsights.json" \
    'd["configServerStatus"] = "UNAVAILABLE"'
  am shards "${AM_WINDOW[@]}" --format json
  assert_eq 1 "$AM_RC" "unavailable config servers are a finding" || return 1
  assert_eq crit "$(am_json 'd["verdict"]')" "crit" || return 1
  am_setup
  am_edit_json "${SANDBOX}/fx/api_shardingInsights_listClusterShardMetrics.json" \
    'd["results"][1]["alerts"] = [{"severity": "WARNING", "message": "range deleter backlog"}]'
  am shards "${AM_WINDOW[@]}" --format json
  assert_eq warn "$(am_json 'd["verdict"]')" "a shard's own warning raises the verdict"
}

test_shards_refuse_what_atlas_would_refuse() {
  am_setup
  am shards --cluster demo-cluster --start 2026-01-01T00:00:00Z --end 2026-11-20T14:00:00Z --measurement SYSTEM_CPU
  assert_eq 2 "$AM_RC" "a window past 1000 points even at PT3H" || return 1
  am shards "${AM_WINDOW[@]}" --granularity PT1M
  assert_eq 2 "$AM_RC" "per-shard series pick their own granularity"
}

test_config_lists_set_values_and_enabled_metric_thresholds() {
  am_setup
  am config --cluster demo-cluster --format json
  assert_eq 0 "$AM_RC" "config: $AM_ERR" || return 1
  assert_contains "$AM_OUT" "minimumEnabledTlsProtocol" "set values are shown" || return 1
  if printf '%s' "$AM_OUT" | grep -q '"oplogSizeMB"' && \
     ! printf '%s' "$AM_OUT" | grep -q '"oplogSizeMB": null'; then
    fail "unset (null) settings must not be listed as rows"; return 1
  fi
  assert_contains "$AM_OUT" "NORMALIZED_SYSTEM_CPU_USER" "an enabled threshold" || return 1
  assert_eq 0 "$(am_json 'sum(1 for s in d["sections"] for r in s["rows"] if "CONNECTIONS_PERCENT" in json.dumps(r))')" \
    "a disabled alert is not a threshold" || return 1
  assert_contains "$AM_OUT" "no preferred window set" "maintenance window as Atlas returns it" || return 1
  assert_eq on "$(am_json '[r["value"] for s in d["sections"] for r in s["rows"] if r.get("item") == "managed slow ms"][0]')" \
    "managed slow ms"
}

test_incident_shows_cluster_context_and_only_overlapping_simulations() {
  am_setup
  am incident "${AM_WINDOW[@]}" --nodes primary --format json
  assert_contains "$AM_OUT" "overload simulation" "a simulation inside the padded window" || return 1
  assert_contains "$AM_OUT" "synthetic" "says the load was synthetic" || return 1
  am_edit_json "${SANDBOX}/fx/api_overloadProtectionSimulation_listClusterOverloadSimulations.json" \
    'd["results"][0]["requestDate"] = "2026-11-19T10:00:00Z"'
  am incident "${AM_WINDOW[@]}" --nodes primary --format json
  if printf '%s' "$AM_OUT" | grep -q synthetic; then fail "a simulation a day earlier is not context"; return 1; fi
}

test_backup_judges_the_newest_snapshot_against_the_policy() {
  am_setup
  am backup --cluster demo-cluster
  assert_eq 0 "$AM_RC" "a snapshot 1h38m old against a 6-hour policy: $AM_OUT" || return 1
  am_edit_json "${SANDBOX}/fx/api_cloudBackups_listBackupSnapshots.json" \
    'd["results"][0]["createdAt"] = "2026-11-19T20:00:00Z"; d["results"][1]["createdAt"] = "2026-11-19T14:00:00Z"'
  am backup --cluster demo-cluster --format json
  assert_eq warn "$(am_json 'd["verdict"]')" "19 hours is past 2× six hours" || return 1
  am_edit_json "${SANDBOX}/fx/api_cloudBackups_listBackupSnapshots.json" \
    'd["results"][0]["createdAt"] = "2026-11-19T10:00:00Z"'
  am backup --cluster demo-cluster --format json
  assert_eq crit "$(am_json 'd["verdict"]')" "29 hours is past 4× six hours" || return 1
  am_edit_json "${SANDBOX}/fx/api_cloudBackups_listBackupSnapshots.json" \
    'for s in d["results"]: s["status"] = "failed"'
  am backup --cluster demo-cluster --format json
  assert_eq crit "$(am_json 'd["verdict"]')" "a policy with no completed snapshot"
}

# A weekly policy's frequencyInterval is a day of the week, not a multiplier.
test_backup_reads_a_weekly_interval_as_a_day_not_a_multiplier() {
  am_setup
  am_edit_json "${SANDBOX}/fx/api_cloudBackups_getBackupSchedule.json" \
    'd["policies"][0]["policyItems"] = [{"frequencyInterval": 3, "frequencyType": "weekly", "retentionUnit": "weeks", "retentionValue": 4}]'
  am_edit_json "${SANDBOX}/fx/api_cloudBackups_listBackupSnapshots.json" \
    'd["results"] = [dict(d["results"][0], createdAt="2026-11-05T15:00:00Z")]'
  am backup --cluster demo-cluster --format json
  assert_eq warn "$(am_json 'd["verdict"]')" "15 days is past 2× a week (not 2× three weeks)"
}

test_query_shapes_lists_rejected_shapes_as_a_finding() {
  am_setup
  am query-shapes "${AM_WINDOW[@]}"
  assert_eq 0 "$AM_RC" "no rejected shapes" || return 1
  am_edit_json "${SANDBOX}/fx/api_queryShapeInsights_listClusterQueryShapes.json" \
    'd["results"] = [{"namespace": "app.orders", "command": "FIND", "queryShapeHash": "AB" * 32, "queryShape": "{}", "status": "REJECTED"}]; d["totalCount"] = 1'
  am query-shapes "${AM_WINDOW[@]}"
  assert_eq 1 "$AM_RC" "a rejected shape fails every matching query" || return 1
  assert_contains "$AM_OUT" "Rejected query shapes" "section"
}

test_advisor_says_whether_managed_slow_ms_is_on() {
  am_setup
  am advisor "${AM_WINDOW[@]}" --part slow-queries
  assert_contains "$AM_OUT" "Managed slow ms is on" "on" || return 1
  printf 'false\n' > "${SANDBOX}/fx/api_performanceAdvisor_getManagedSlowMs.json"
  am advisor "${AM_WINDOW[@]}" --part slow-queries
  assert_contains "$AM_OUT" "Managed slow ms is off" "off" || return 1
  printf '"yes"\n' > "${SANDBOX}/fx/api_performanceAdvisor_getManagedSlowMs.json"
  am advisor "${AM_WINDOW[@]}" --part slow-queries
  assert_eq 3 "$AM_RC" "an answer that isn't true or false is a changed format"
}

test_collections_can_measure_on_one_node() {
  am_setup
  am collections "${AM_WINDOW[@]}" --host shard-00-00 --format json
  assert_eq 0 "$AM_RC" "collections --host: $AM_ERR" || return 1
  grep -q '"getProcessNamespaces", "--processId", "atlas-abc123-shard-00-00' "${FAKE_ATLAS_LOG}" \
    || { fail "per-node ranking must name the process"; return 1; }
  am collections "${AM_WINDOW[@]}" --host shard-00-00 --view secondary
  assert_eq 2 "$AM_RC" "--view and --host contradict each other"
}

test_data_access_commands_never_run_as_the_read_only_account() {
  am_setup
  am logs "${AM_WINDOW[@]}" --host shard-00-00
  assert_eq 2 "$AM_RC" "logs without a data-access profile" || return 1
  assert_contains "$AM_ERR" "data-access profile" "logs names the setup" || return 1
  am access "${AM_WINDOW[@]}"
  assert_eq 2 "$AM_RC" "access without a data-access profile" || return 1
  am search "${AM_WINDOW[@]}" --list-indexes
  assert_eq 2 "$AM_RC" "search --list-indexes without a data-access profile" || return 1
  am access "${AM_WINDOW[@]}" --atlas-profile metrics --data-profile metrics
  assert_eq 2 "$AM_RC" "the data-access profile must be a separate account" || return 1
  local out
  out="$(cd "${REPO_ROOT}/plugins/aae/scripts" && python3 -c '
from atlas_metrics.atlas_cli import AtlasCli
from atlas_metrics.constants import Command
from atlas_metrics.errors import MetricsError
for data, cmd in ((False, Command.ACCESS_HISTORY), (True, Command.ALERTS)):
    try:
        AtlasCli(profile="p", data_access=data).api(cmd, {"clusterName": "x"})
        print("RAN", cmd)
    except MetricsError:
        print("REFUSED")
' 2>&1)"
  assert_eq "REFUSED
REFUSED" "$out" "each account runs only its own commands" || return 1
  if grep -q 'accessTracking\|listAlerts' "${FAKE_ATLAS_LOG}"; then
    fail "a refused command still reached the binary"; return 1
  fi
}

test_logs_downloads_one_nodes_log_and_summarizes_it() {
  am_setup
  am logs "${AM_WINDOW[@]}" --host shard-00-00 --data-profile logs --output-dir "${SANDBOX}" --format json
  assert_eq 1 "$AM_RC" "an error line is a finding: $AM_ERR" || return 1
  [ -s "$(am_json 'd["context"]["file"]')" ] || { fail "the .log.gz is kept"; return 1; }
  assert_eq 2 "$(am_json '[r for r in d["sections"][0]["rows"] if r["severity"] == "warning"][0]["lines"]')" \
    "warnings counted" || return 1
  assert_contains "$AM_OUT" "1 not structured JSON" "unparsed lines are counted, not dropped" || return 1
  grep -q '"downloadClusterLog".*"--profile", "logs"' "${FAKE_ATLAS_LOG}" \
    || { fail "the log must be fetched with the data-access profile"; return 1; }
  am logs "${AM_WINDOW[@]}" --host shard-00 --data-profile logs --output-dir "${SANDBOX}"
  assert_eq 2 "$AM_RC" "a --host matching several nodes"
}

test_access_groups_failed_logins_by_user_and_address() {
  am_setup
  am access "${AM_WINDOW[@]}" --data-profile logs --format json
  assert_eq 1 "$AM_RC" "failed logins are a finding" || return 1
  assert_eq 2 "$(am_json 'd["sections"][0]["rows"][0]["count"]')" "two failures from one address"
}

test_search_names_index_ids_through_the_data_profile() {
  am_setup
  am search "${AM_WINDOW[@]}" --list-indexes --data-profile logs
  assert_contains "$AM_OUT" "orders_vectors" "the listing" || return 1
  am search "${AM_WINDOW[@]}" --namespace app.orders --data-profile logs
  assert_contains "$AM_OUT" "index orders_search" "an ID shown as its name" || return 1
  am search "${AM_WINDOW[@]}" --namespace app.orders
  assert_contains "$AM_OUT" "index fake-index-id-1" "without the profile, the ID as before"
}

test_doctor_flags_exported_credentials_and_checks_the_data_profile() {
  am_setup
  MONGODB_ATLAS_CLIENT_ID=x MONGODB_ATLAS_CLIENT_SECRET=y am doctor
  assert_eq 1 "$AM_RC" "exported credentials and no profile decide the identity silently" || return 1
  assert_contains "$AM_OUT" "exported credentials" "row" || return 1
  MONGODB_ATLAS_CLIENT_ID=x MONGODB_ATLAS_CLIENT_SECRET=y am doctor --atlas-profile metrics --data-profile logs
  assert_eq 0 "$AM_RC" "a named profile wins over them: $AM_OUT" || return 1
  assert_contains "$AM_OUT" "fake-service-account-logs" "the data-access identity is checked"
}
