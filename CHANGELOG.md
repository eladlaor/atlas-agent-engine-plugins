# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/).

**One version number.** From 0.8.0 on, the repository release and the `aae` plugin carry
the same version: a release header here is also the version in `plugins/aae/.claude-plugin/plugin.json`
and in the marketplace manifests. Releases up to and including 0.7.0 ran two counters, which
is why their headers carry a separate "Plugin version:" line.

## [Unreleased]

### Added

- Knowledge-base entry on adding an IP to an existing service account's access list: the CLI has no command for it, the REST `PUT .../ip-access-list` replaces the whole list, and the client secret is unchanged.
- Troubleshooting entry for a paused workspace: `deploy` is refused, the CLI cannot resume it, and the UI's Resume sets the workspace status to `active` and redeploys the last successful build, blocking new deploys until it finishes.
- Knowledge-base entries from wiring an evaluation runner to Arize: an exported trace's root span carries no `session.id` (a session filter returns an incomplete trace), the Arize span export returns every span twice, the CLI exposes no agent ID, and the Arize EU REST host; the `incomplete explicit target` entry now quotes the full error and notes it applies to `invoke`.

## [1.0.0] - 2026-12-07

### Added

- `atlas-metrics-shards`: balancer state, config server availability, the balancing window,
  data size and load per shard with the skew between shards, and optional time series per
  shard. Atlas's own per-shard alerts raise the verdict; a replica set gets a plain "not
  sharded" answer.
- `atlas-metrics-config`: the cluster's advanced settings that are set, a pending
  configuration change, the maintenance window, adaptive load shedding, overload
  simulations, managed slow ms, and every enabled metric alert threshold.
- `atlas-metrics-backup`: the snapshot policy and every snapshot, judged against the
  policy (the newest completed snapshot older than 2× the most frequent interval warns, 4×
  is critical), failed snapshots, and online archives.
- `atlas-metrics-logs`: download one node's mongod, mongos or audit log for a window and
  summarize it by severity with the most frequent errors, and list failed database logins
  by user, address and reason. Both run as an optional second account with Project Cluster
  Log Viewer (`--data-profile` or `defaults.data_access_profile`); the read-only account
  never runs these calls and the second account runs nothing else.
- `collections --host`: collection latency measured on chosen nodes.
- `query-shapes` lists rejected query shapes; any is a finding.
- `advisor` says whether managed slow ms is on, which decides how many slow queries exist.
- `incident` adds a cluster-context section: a pending change, the maintenance window,
  adaptive settings, and overload simulations that overlapped the window.
- `search --list-indexes`, and index names instead of IDs, through the second account when
  it also has Project Data Access Read Only.
- `doctor` warns when exported `MONGODB_ATLAS_CLIENT_ID`/`_SECRET` decide the identity
  because no profile is named, and checks the second account's login.
- Knowledge base: what one tool call can handle inside the fixed 0.5 vCPU / 2 GB sandbox, with memory ceilings and CPU-time estimates per workload type and the workarounds.

### Changed

- The engine now calls 42 read operations, up from 23. Each new one is pinned to an API
  version and covered by offline tests; their mutating siblings are on the tested
  never-allow list.

### Fixed

- Atlas's error code was dropped from every failed `atlas api` call: CLI 1.60.1 prints the
  JSON error body on stdout and only a generic line on stderr, and the engine read stderr
  alone. Error messages now carry the reason.

## [0.9.0] - 2026-11-26

### Added

- Release watch: `aae-kb-read/kb-versions.json` stamps the CLI and SDK versions the knowledge
  base was verified against, and `scripts/aae-release-check.sh` compares it with the latest
  `agentengine` release on GitHub and the SDK packages on PyPI and npm. It writes
  `release-report.json`, the notes of every newer CLI release (`release-notes.md`) and a
  section of `changes-summary.md`. On a new CLI release it downloads and verifies (SHA-256,
  macOS code signature) that release's binary and runs the CLI reference guard against it,
  through the guard's new `--binary` option, without installing anything. The scheduled job
  now runs `aae-daily-check.sh`: the docs watcher, then the release check, then with
  `--update-kb` one knowledge-base update fed by both, which bumps the stamp only for what it
  applied. The session notice shows new releases once and names a failed release check.
  Re-run `install-schedule.sh install` to pick this up.
- `atlas-metrics-*`: nine read-only skills for an Atlas cluster's monitoring data through the
  `atlas` CLI: snapshots, history and comparisons, storage, per-collection latency, query
  shapes, Atlas Search, the Performance Advisor, and incident timelines. Thresholds and
  measurement profiles are adjustable per run or in `~/.config/atlas-metrics/config.json`.
  They run as a dedicated read-only service account; see
  `knowledge/atlas_metrics/ATLAS_METRICS_USER_GUIDE.md`.
- `aae-roadmap`: a subagent (a skill in Codex) for questions about where Atlas Agent Engine
  is going. It labels each roadmap item shipped, announced, planned, concept or unknown,
  quotes the source's own timing, links every claim to its dated source, separates public
  from internal claims, and keeps a source registry and a dated roadmap ledger in its
  per-user memory directory.
- `aae-rename-atlas-cluster`: a skill for the request Atlas cannot satisfy directly. Clusters
  cannot be renamed — not in the UI, the Admin API, or `atlas clusters update`, where the name
  is the path identifier rather than a mutable field — so the skill runs the migration that
  stands in for one: preflight, create the target, move the data and rebuild the Search
  indexes, re-link the platform, rotate `MONGODB_URI`, redeploy, and verify on a reused
  session id. Additive phases run unattended; the cutover takes one confirmation and the
  source cluster is never deleted automatically.
- `scripts/aae-cluster-rename-preflight.sh`: the read-only go/no-go behind that skill. It
  rejects a user-account Atlas credential, whose refresh token expires mid-migration, and
  requires a service account; it also catches a paused or free-tier source, a target name
  already taken, and a source with no Cloud Backup to restore from.
- `aae-docs-probe.sh`: one request to GitHub's commits API, filtered to `content/agentengine`
  in `mongodb/docs`, that records commits landed since the last check. No clone, no
  credentials, about a second; an unchanged upstream answers `304` to the stored ETag. It
  waits at least 15 minutes between requests (`AAE_WATCH_PROBE_MIN_MINUTES`) and records a
  failure in `probe-error`. Covered by twelve tests against a fixture GitHub server.
- `aae-kb-read`: `CHECKPOINTER.md`, a reference for LangGraph graph-state persistence —
  what `app.checkpointer()` returns and the two cases where it silently returns `None`, the
  database resolution order, the `session_id:workspace_id` thread key and what overriding it
  costs, the rejection of application-authored `Send` writes, the absence of any checkpoint
  retention or purge, the checkpointer-versus-memory distinction, and why ADK has no
  equivalent. Most of it is verifiable only from the SDK package page or the wheel.
- `aae-kb-update`: a third mode, `direct`, which takes a finding stated in the invocation
  itself, verifies it against the docs, the CLI or the OpenAPI spec, works out which
  reference file owns it, and files it there after approval. Until now the only route for a
  finding was to write it to the personal notes first and promote it with notes mode.
- `tests/cases/manifests.sh`: eight tests pinning the four manifests to each other. This repo
  is two marketplaces over one plugin — Claude Code and Codex each hardcode where they look —
  so name, version, license and description exist in three copies with nothing keeping them
  in step. The tests assert the versions agree, that the shipped version has a changelog
  entry, that the descriptions are identical and do not advertise the replaced detector, that
  a declared license has a file behind it, that Codex is not asked to authenticate on
  install, and that every referenced path exists.
- CLI targeting: why `deploy` bootstraps missing setup on an interactive terminal and not in
  CI, and how a pipe or a redirect silently switches it off.
- Troubleshooting: what a deploy success rate below 100% does and does not mean.
- Verified details: policies and guardrails have no CLI or config-file path, only the console
  and REST; the CLI cannot read or delete memories, and the Atlas memory collections are
  storage rather than an edit surface.
- A2A and capability gaps: how to approximate agent groups inside one project, and what agent
  code can and cannot see of its own A2A call tree.
- Identity and auth: Atlas service accounts versus Agent Engine service accounts, and why the
  latter exist.
- Monorepo and build: `agentengine create` defaults to `insurance-agent`, the seven templates,
  and that `chatbot-client` is not an agent.
- First deploy: what `dev up` actually runs — the whole platform stack, not just the agent.
- Drift log: three entries dated 2026-10-13 on the deep-agent surface — `deepagents` 0.7.16
  ships no planner and no default system prompt, a custom `backend` is accepted despite the
  page saying it is rejected, and a missing `features.deep_agent` fails at run time rather
  than at build time. They landed in the tree before this release was cut and are recorded
  here after the fact.
- Verified details: where the runtime runs (AWS `us-east-1` only, no runtime
  region choice) and what that means for data residency; what the memory service
  trusts, keeps and drops (caller-supplied `user_id`, no TTL, delete unconfirmed, no review
  step), as field observations on CLI 0.1.124; and the data and delivery caveats of OTLP trace export.
- Identity and auth: moving a linked Atlas project to another organization breaks Agent Engine.
- Troubleshooting: an invoke with a bad LLM key can hang instead of failing, and `secret set
  --sync` can time out on a broker-backed project although the new value is live (CLI 0.1.124).
- Token and cost accounting: the Public Preview price list and the four bills behind memory.

### Changed

- The session-start hook now runs the probe by default and shows new commits once, in both
  the user notice and the model's context. It used to make no network request, so a local
  agent learned of a docs change only after the next crawl. `AAE_WATCH_ON_SESSION=off`
  restores the offline hook; a failed probe never blocks the session and appears in the
  once-a-day health notice.
- The behaviour spec now describes both detectors. It had no mention of the git-sourced one
  at all, while that is what the schedule runs, and it asserted that hashing was the only
  dependable method — true of the published site, not of the repository behind it. FR-1 to
  FR-3 now state what each source must produce, and the artifact contract is named as the
  thing that binds them.
- The user guide and `HOW_IT_WORKS.md` no longer imply that the knowledge-base update or the
  daily schedule belongs to the hashing watcher; both detectors support `--update-kb`, and
  the git-sourced one is what the schedule runs.
- Knowledge base and `aae-guide` card re-synced to the docs and to CLI 0.1.126 / SDK 0.11.15
  (2026-11-24): `deploy --build` replaces `deploy --auto`, `create-tool` and `validate` live
  under `agentengine agent`, service-account roles are `PROJECT_OWNER` / `PROJECT_READ_ONLY`,
  the OpenAI Agents adapter, trace export, 60-minute runs and API version pinning are covered,
  the memory-identity trap is marked as documented-changed but unverified live, resolved doc
  contradictions are closed, and previously uncited guide pages get short pointers.
- `atlas-cli` card restamped for Atlas CLI 1.60: user login is a browser flow with a local
  callback, and the device flow is deprecated behind `--authType UserAccountLegacy`.

### Removed

- The Codex marketplace manifest no longer requests `authentication: ON_INSTALL`. Nothing in
  this plugin needs credentials — the docs repository it reads is public — so asking to
  authenticate on install bought nothing and cost trust.
- `knowledge/plans/GIT_SOURCED_DOCS_WATCH.md`: the git-sourced detector shipped in 0.8.0, so
  the plan that described building it is now history. What it decided is recorded above.
- `knowledge/plans/AAE_WATCH_DESIGN.md`, and with it the `knowledge/plans/` directory. The
  parts that were built are described in `HOW_IT_WORKS.md` and the user guide; the rest was
  phasing and open questions, which are not what a reader of this repository needs.
- `LICENSE`, and with it the `license` field in all three manifests and the README's
  license line, so nothing claims a grant the repository no longer carries. Without a
  license file, default copyright applies.
- The "second consumer" section of `AAE_WATCH_DESIGN.md`, which described a separate
  deployment rather than anything in this repository, and had drifted into asserting that the
  git detector was not yet the scheduled default — which it has been since 2026-10-13.

### Fixed

- `aae-rename-atlas-cluster` preflight: accepts the variables the Atlas CLI actually reads
  (`MONGODB_ATLAS_CLIENT_ID` / `_SECRET`), recognises service-account profiles that carry no
  `auth_type`, blocks user-account and `UserAccountLegacy` profiles, and lists clusters with
  the profile named in `ATLAS_PROFILE`.
- Egress IPs: `/network-egress.md` now lists all four addresses for destinations outside Atlas,
  so the drift log, troubleshooting, first-deploy write-up and the `aae-guide` card no longer
  say the docs list only the non-Atlas pair, and advise external services to allowlist all four.
- The `aae-guide` card's memory-identity workaround now warns that the memory service trusts
  the `user_id` it is sent.
- `HOW_IT_WORKS.md` said the scheduled job still runs the hashing watcher; it has run the
  git detector by default since 0.8.0. Its test count was also stale.
- The `aae-docs-watch` skill said the git detector has no `--update-kb`; it has.
- `deploy logs <id>` is read-only, and `deploy cancel` exists and is mutating. The drift log,
  the CLI-targeting reference and the troubleshooting reference all stated that only
  `deploy list` and `deploy get` were safe, which pushed a documented read-only subcommand out
  of the safe set exactly when it is most useful — reading a failed deployment's event log.

## [0.8.0] - 2026-10-13

### Added

- `atlas-cli`, a specialist for the MongoDB Atlas CLI (`atlas`): a subagent in Claude Code with a per-user memory overlay, a skill in Codex. Covers authentication and profiles, clusters, database users, access lists, search indexes, backups, and `atlas api`; verified against `atlascli` 1.59.1. It reads `--help` on the installed binary before prescribing a command, investigates read-only, and never runs a delete, pause, tier change or non-GET `atlas api` operation without explicit confirmation.
- `aae-docs-watch-git.sh`: docs-change detection sourced from the git history of the public `mongodb/docs` repository instead of hashing published pages. It writes the same `report.json`, state layout and exit codes as the hashing watcher, so the session notice, the knowledge-base updater, the prior-art gate and the scheduled job are unaffected. It adds what hashing could not provide: commit dates, authors and messages; history from before the tool was first run; shared-include fan-out resolved at the reported commit; site-wide fan-out when `snooty.toml` changes; and filtering of non-page commit noise. Needs no credentials — the repository is public. It is the scheduled default; `AAE_WATCH_IMPL=hash` selects the original.
- `aae-cli-docs-check.sh`: a regression guard comparing the CLI binary's self-generated reference against the published `cli/` pages. Silent while they agree; exit `30` on divergence. Measured at zero drift across 117 commands and 1251 flag tokens at CLI 0.1.118.
- `changes-summary.md` in the watcher state directory: a human-readable digest that collapses a CLI-reference regeneration into one line instead of ~37 page alerts, while `report.json` still lists every page.
- Test suites: `tests/run-tests.sh` (35 tests) and `tests/cli-docs-check/run-tests.sh` (19 tests), both offline and requiring no external test framework. The first ports the behaviour spec's detector acceptance criteria into executable form and asserts them against both detectors, including feeding a git-produced report to the real session-notice and schedule-status consumers.
- Plan: `GIT_SOURCED_DOCS_WATCH.md`, the implementation plan for sourcing docs-change detection from `mongodb/docs` git history instead of page hashing, keeping `report.json` byte-compatible for its four consumers, with a test-first phase that ports the behaviour spec's acceptance criteria into executable tests before the detector changes.
- Knowledge base: `CONFIG_FIELDS.md`, a field-by-field reference for `agent.yaml` and `project-config.yaml`, merged from the docs, the SDK source, the API schema and the CLI validator, including fields the guides omit (`features.durable_workflow`, `project-config.yaml`'s CLI-only `memory_only`, per-type extraction prompts, metadata partition keys, memory-server capacity). Also records the MCP validation layer and per-auth-type field matrix, `${VAR}` interpolation being allowlisted at one path only, the config-discovery order, and what `agent validate` does and does not enforce — unknown keys and a malformed `entrypoint` pass, an unknown sandbox name is rejected, and a missing egress policy is its one hard requirement.
- Knowledge base: how to limit memory-extraction cost (documented levers, a provider-side cap through a dedicated extraction key, and what is inferred but unmeasured), plus a drift entry for the undocumented, untested per-type `extraction.<type>.prompt` with a two-arm test plan.

### Changed

- The docs-change rationale and the proposal to publish a change feed are no longer tracked here; that material is pitch and planning content, and now lives in the untracked `knowledge/CONTRIBUTION_IDEAS.md` as idea 6. The measurements behind them stand: the published docs offer no release-notes page, no dated changelog entries and no `Last-Modified`, and the `cli/` reference matches the binary across all 117 commands.

- **The scheduled job now runs the git-sourced detector by default.** `install-schedule.sh` selects it unless `AAE_WATCH_IMPL=hash` is set, which keeps the original page-hashing watcher.
- `--update-kb` and `--kb-update-only` now work on both detectors. The knowledge-base update machinery moved to `plugins/aae/scripts/lib/kb-update.sh`, which both watchers source, so there is one implementation rather than two. `install-schedule.sh` copies the library beside the scheduled watcher and reports it in `status`; a watcher with no library beside it fails loudly instead of quietly losing the flag.
- The repository release version and the `aae` plugin version are now one counter, set to `0.8.0`. They previously ran separately — release 0.7.0 shipped plugin 0.6.0 — so the same number meant two different things depending on where it was read.
- `aae-docs-watch.sh` gains an `AAE_WATCH_DOCS_BASE` test seam so the behavioural contract can be exercised against a local fixture server. It defaults to the live docs site; nothing but the test suite should set it.

### Fixed

## [0.7.0] - 2026-10-10

Plugin version: `aae` 0.6.0. The `aae-docs-watch` plugin is merged into `aae`.

### Added

- `aae-docs-watch.sh --update-kb` (opt-in): after a run that found changes, an AI runner (`claude -p`, or `codex exec`) applies them to the knowledge base with `aae-kb-update` in docs mode, writes a summary to `kb-update.md`, and records the report in `kb-update-processed`; a runner failure goes to `kb-update-error` and never changes the crawl's exit code. Settings: `AAE_KB_REPO`, `AAE_KB_RUNNER`, `AAE_KB_NOTES`, `AAE_KB_MAX_USD`, `AAE_KB_MODEL`.
- The `--update-kb` runner reads and writes only the watcher state directory and the repo clone (`claude` in `acceptEdits` with file tools only; `codex` in its `workspace-write` sandbox); its inputs are staged into the state directory, and it never edits your notes: its notes updates go to `notes-pending.md`, which the watcher appends to the notes after a successful run, keeping a pre-run copy.
- `aae-docs-watch.sh --kb-update-only` applies the existing changes report without crawling, to retry a failed update.
- `aae-kb-update` docs mode: for each changed, added or removed docs page, finds the reference-file, guide-card and notes entries that rest on it, and confirms, corrects or extends them, interactively by default or with `--auto`.
- `install-schedule.sh install --update-kb` turns the automatic update on in the daily job; `print-plist` shows the job without installing it; `install` copies the `aae-kb-update` skill beside the watcher copy, and `status` reports whether it is current.
- The session-start notice says when the knowledge base was updated from the current report, with the summary's first line, and reports a failed automatic update in its once-a-day health notice.

### Changed

- The README is leaner: how the docs watcher, the daily check and `--update-kb` work now lives in `plugins/aae/skills/aae-docs-watch/HOW_IT_WORKS.md`.
- **Breaking:** the `aae-docs-watch` plugin is merged into `aae`: the watcher scripts, the session-start hook and the `aae-docs-watch` skill now ship in `aae`.
- `aae-kb-update` has two named modes; the existing behaviour is notes mode, unchanged.
- The daily job's `PATH` includes `~/.local/bin`, where the `claude` CLI installs.
- A watcher health problem and a pending changes report now appear in the same session-start notice instead of on successive sessions.
- `aae-scout` finds the watcher in the `aae` plugin and reports the automatic update's result or failure.

### Removed

- The separate `aae-docs-watch` plugin and its marketplace entries.

### Fixed

- The scheduled docs check no longer loses the day when it starts before the network is up (for example during a brief maintenance wake): the first request is retried for a few minutes, and the schedule retries hourly until a run succeeds that day. Re-run `install-schedule.sh install` to pick this up.
- A failing or stalled docs watcher is now announced at session start, once a day, instead of looking like "no changes"; failed runs record the error in `last-error`, and log lines carry timestamps.

## [0.6.0] - 2026-10-10

Plugin versions: `aae` 0.5.0, `aae-docs-watch` 0.3.1.

### Added

- `aae-kb-update` skill: promotes generic findings from the user's personal `aae-guide` notes into the shipped knowledge base in a local clone of the repo, with project details stripped and only after approval.

### Changed

- The `aae-knowledge` skill is renamed `aae-kb-read`; `aae-guide` loads it under the new name, and points to `aae-kb-update` for findings worth shipping.
- The README, user guide and behaviour spec (FR-25) cover `aae-kb-update`.

- The behaviour spec no longer refers to developer, devops or QA guides; the user guide is the repo's only usage guide.
- The README and user guide state up front that docs change detection is a deterministic hash check costing no AI tokens; the model reads only the diffs of changed pages.
- The README explains that the daily docs crawl is a `launchd` job on your own machine (the macOS equivalent of cron), where it's installed, and when it runs.

## [0.5.2] - 2026-10-10

Plugin versions: `aae` 0.4.2, `aae-docs-watch` 0.3.1.

### Changed

- `aae-guide`'s card is re-verified against the live docs, OpenAPI spec and CLI 0.1.118 on 2026-10-10: `agent.yaml` keys and per-sandbox egress, `app.llm(llm_id=)`, the memory SDK package for local mode, role details, trace export and install channels are corrected; claims with no doc source are marked unverified.
- The drift log and doc-contradiction list are updated with the 2026-10-10 findings, including CLI 0.1.119 release notes running ahead of the docs.
- The README summary states the plugins' two aims, lists each plugin's resources in its own table, and drops the "card last checked 2026-10-04" caveat; the "Why the differences exist" design FAQ is removed from the README.
- The plugin and marketplace descriptions mention the guide's bundled knowledge base.
- The README and user guide drop the manual first-baseline crawl; the first scheduled or on-demand check records it.
- The Codex install steps use `codex plugin add`, verified with codex-cli 0.162.1.
- The behaviour spec requires the two-layer knowledge read (FR-23) and dated, organization-neutral knowledge entries (FR-24), and records the 2026-10-10 install checks on both hosts.

### Fixed

- The user guide's Claude Code install steps include the `aae` plugin, and the guide lists `aae-scout` and its shared ledger location.
- The README calls the scheduled docs crawl daily (10:00 by default), not nightly.
- Docs no longer describe the plugin as shipping several agents, or the Codex manifests and `mcp` tag as still pending.

## [0.5.1] - 2026-10-10

Plugin versions: `aae` 0.4.1, `aae-docs-watch` 0.3.1.

### Added

- `aae-knowledge` explains how the plugin complements the skills `agentengine init` installs into each project, and which one answers which question; the README summarizes it.

### Changed

- `aae-guide` reads the CLI's project skills first when the working directory has them, and builds on them instead of restating them.

## [0.5.0] - 2026-10-10

Plugin versions: `aae` 0.4.0, `aae-docs-watch` 0.3.1.

### Added

- `aae-guide` knows how an external client connects to a deployed workspace (service account, OAuth token, `invokeStream`, custom-header forwarding) and knows the `AGENT_DEVELOPER` service-account role.
- `aae-knowledge` skill in the `aae` plugin: the guide's bundled, dated AAE knowledge base (drift log, verified details, doc contradictions, CLI targeting, monorepo and build rules, SDK adapters, identity, cost accounting, capability gaps, runbooks, troubleshooting), available in both Claude Code and Codex.

### Changed

- `aae-guide` reads two layers before answering, the bundled `aae-knowledge` baseline and the user's own memory overlay, lets the newer dated entry win, and says so when either is missing.
- `aae-guide` consults the drift log before trusting its 2026-10-04 snapshot sections.
- The Codex `aae-guide` skill reads the `aae-knowledge` references too, so Codex users get the same baseline.
- README and user guide explain that the baseline ships to both hosts and only the personal overlay is Claude Code-only.

### Removed

- `knowledge/CONTRIBUTION_IDEAS.md` is no longer published; the README no longer links it.
- The `aae-scout` subagent: `aae-scout` is now only a skill, in both hosts. Its instructions moved into the skill, and its ledgers moved from the Claude Code agent-memory directory to `~/.local/state/aae-scout/`, shared by both hosts.

### Fixed

- `aae-guide` now reads its `MEMORY.md` explicitly instead of assuming it is injected.
- `aae-guide` no longer calls the documented egress IPs stale: it distinguishes the Atlas-lane pair from the pair external services must allowlist.
- The `aae-guide` and `aae-add-agent` skill frontmatter is valid YAML again (the `description` is now quoted), so GitHub renders it and strict parsers load it.

## [0.4.1] - 2026-10-09

Plugin versions: `aae` 0.3.1, `aae-docs-watch` 0.3.1.

### Fixed

- The daily docs check runs a copy of the watcher from `~/.local/share/aae-docs-watch/bin/`
  instead of the versioned plugin folder, so a plugin update can no longer break it
  silently. `install-schedule.sh status` reports when the copy is out of date or missing.
  Re-run `install` once after updating.

## [0.4.0] - 2026-10-09

Plugin versions: `aae` 0.3.1, `aae-docs-watch` 0.3.0.

### Added

- `aae-docs-watch.sh --skip-if-ran-today`: a full check that already completed today is not
  repeated (exit `20`), so a second run can't replace the morning's list of changes. The
  daily schedule and the `aae-docs-watch` skill both use it; `--full` alone still forces a
  crawl.

### Changed

- The daily docs check now defaults to 10:00 local time instead of 09:00.
- AAE Watch design: another implementation of the same detection would share the rules, not
  the code. `aae-docs-watch.sh` stays bash, so the plugin still needs only bash, curl and jq.

### Removed

- User-specific sections from `aae-guide` (personal coding standards, language-register
  guidance, a personal secret-manager command, first-person anecdotes), so it addresses any
  AAE user. The skill's reference to the guide's memory section follows the renumbering.

## [0.3.0] - 2026-10-08

### Added

- `aae-scout` agent in the `aae` plugin (a subagent in Claude Code, a skill in Codex). It
  checks that the AAE docs and CLI are current, then checks whether the platform, CLI,
  SDK, official examples, or the user's own work already provide what is about to be
  built. It returns CONFIGURE, REUSE, WAIT, or BUILD with dated evidence, and keeps a
  list of recurring needs that could become plugin utilities.
- Contribution ideas 2–4: a scheduled-invoke helper, a fleet spec kit (agent spec cards
  plus an A2A message contract), and a golden-set evaluation harness.
- Behaviour spec FR-17 to FR-19 and AC-13 to AC-15 for `aae-scout`.
- AAE Watch design: a section on what a second implementation would need to share.

## [0.2.0] - 2026-10-06

First release as a standalone repository. Earlier history lives in the `aae` plugin of
[claudelad](https://github.com/eladlaor/claudelad), where it was 0.1.0.

### Added

- Codex support: every plugin ships a `.codex-plugin/plugin.json` alongside its
  `.claude-plugin/plugin.json`, and the repo carries a Codex marketplace at
  `.agents/plugins/marketplace.json` next to the Claude Code one.
- `aae-guide` skill, so that Codex, which cannot load plugin subagents, gets the guide's
  instructions from the same source file. In Claude Code it defers to the subagent.
- README section listing what each host gets and why the two differ.

### Changed

- Split the former single `aae` plugin into `aae` (guide, add-agent and delete-agent
  skills, `ae` shortcut) and `aae-docs-watch` (watcher, session-start hook, launchd
  schedule), so the guide can be installed without anything running in the background.
- Docs-watch state moved to `${XDG_STATE_HOME:-~/.local/state}/aae-docs-watch`, shared by
  both hosts, the hook and the launchd job. Existing baselines under the Claude Code
  plugin-data directory are not migrated; the first run records a new one.
- Skills locate bundled scripts relative to their own file instead of through
  `$CLAUDE_PLUGIN_ROOT`, which neither host sets for model-run commands.
- Behaviour spec: Codex moves from deferred to supported, and acceptance criterion
  AC-11 now checks the host matrix against the shipped manifests.

### Removed

- Internal hostnames and personal model aliases from `aae-guide` examples.

[Unreleased]: https://github.com/eladlaor/atlas-agent-engine-plugins/compare/v1.0.0...HEAD
[1.0.0]: https://github.com/eladlaor/atlas-agent-engine-plugins/compare/v0.9.0...v1.0.0
[0.9.0]: https://github.com/eladlaor/atlas-agent-engine-plugins/compare/v0.8.0...v0.9.0
[0.8.0]: https://github.com/eladlaor/atlas-agent-engine-plugins/compare/v0.7.0...v0.8.0
[0.7.0]: https://github.com/eladlaor/atlas-agent-engine-plugins/compare/v0.6.0...v0.7.0
[0.6.0]: https://github.com/eladlaor/atlas-agent-engine-plugins/compare/v0.5.2...v0.6.0
[0.5.2]: https://github.com/eladlaor/atlas-agent-engine-plugins/compare/v0.5.1...v0.5.2
[0.5.1]: https://github.com/eladlaor/atlas-agent-engine-plugins/compare/v0.5.0...v0.5.1
[0.5.0]: https://github.com/eladlaor/atlas-agent-engine-plugins/compare/v0.4.1...v0.5.0
[0.4.1]: https://github.com/eladlaor/atlas-agent-engine-plugins/compare/v0.4.0...v0.4.1
[0.4.0]: https://github.com/eladlaor/atlas-agent-engine-plugins/compare/v0.3.0...v0.4.0
[0.3.0]: https://github.com/eladlaor/atlas-agent-engine-plugins/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/eladlaor/atlas-agent-engine-plugins/releases/tag/v0.2.0
