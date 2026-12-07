# atlas-agent-engine-plugins

- [Summary](#summary)
- [What's inside](#whats-inside)
- [How does this relate to the skills the CLI installs?](#how-does-this-relate-to-the-skills-the-cli-installs)
- [Install](#install)
- [Claude Code vs Codex: what each host gets](#claude-code-vs-codex-what-each-host-gets)
- [Extras](#extras)
  - [Atlas cluster metrics](#atlas-cluster-metrics)
  - [Shell shortcut and daily check](#shell-shortcut-and-daily-check)
- [Status and caveats](#status-and-caveats)

## Summary

A plugin for working with **MongoDB Atlas Agent Engine** (AAE), MongoDB's managed runtime
for deploying and governing AI agents, from **Claude Code** or **Codex**. One repo is two
marketplaces: the plugin directory carries a Claude Code manifest and a Codex manifest
side by side, and the skills are shared files in the open `SKILL.md` format.

The plugin adds two things:

1. **Value on top of what the `agentengine` CLI already gives you.** The CLI installs a
   few skills into each project. This plugin builds on them with a continually-learning knowledge base,
   utilities the CLI doesn't ship, and a specialist subagent
   ([details](#how-does-this-relate-to-the-skills-the-cli-installs)).
2. **Protection against AI agent knowledge drift.** AAE is in Public Preview and launched
   after current models' training cutoffs, so an assistant has no reliable prior about it
   and the docs keep moving — package names, flags and commands have all changed under
   readers. The plugin keeps an assistant from answering confidently from a picture of the
   product that is no longer true.

It also ships read-only **Atlas cluster metrics** skills, useful for any Atlas cluster and
not only AAE's ([Extras](#atlas-cluster-metrics)).

**Token-efficient by design.** Checking the docs costs no AI tokens: both detectors are
plain scripts with no AI in them. The scheduled default reads the git history of the
public repository the docs are published from, which gives commit dates, authorship,
history from before the tool first ran, and the pages a changed shared include or a
site-wide config edit affects. The original detector, which fetches every docs page and
compares a SHA-256 per page, remains available for machines where a clone is unwelcome.
Both support the opt-in `--update-kb` flag.

A model is started only behind that flag, only after a check has found a change, and it
then reads only the diffs of the pages that changed. On a day with no changes nothing
starts and the session-start notice stays silent.

## What's inside

One plugin, `aae`:

| Resource | Type | What it does |
|---|---|---|
| `aae-guide` | Subagent (a skill in Codex) | The AAE specialist: runtime model, agent contract, config, and known failure modes. Checks the live docs before asserting any API detail. |
| `atlas-cli` | Subagent (a skill in Codex) | The Atlas CLI specialist: `atlas` authentication and profiles, clusters, database users, access lists, search indexes, backups, and `atlas api`, the generated escape hatch onto the whole Administration API. Reads `--help` on your installed binary before prescribing anything, and investigates read-only. |
| `aae-roadmap` | Subagent (a skill in Codex) | The roadmap analyst: what is coming, how sure it is, and who said so. Labels every item shipped, announced, planned, concept or unknown, links every claim to its dated source, keeps public and internal claims apart, and re-checks its sources before repeating them. Keeps a dated roadmap ledger in its per-user memory directory. |
| `aae-kb-read` | Skill | The guide's bundled knowledge base: a dated drift log, verified details the docs omit, runbooks, and troubleshooting. Every entry carries the date and CLI version it was checked on. |
| `aae-kb-update` | Skill | Updates the knowledge from one of three sources, always after you approve. **Direct mode** files a finding you state, once it checks out against the docs, CLI or API spec. **Notes mode** promotes the generic findings from your personal notes into `aae-kb-read`, in your clone of this repo. **Docs mode** applies the docs watcher's latest changes to the entries that rest on the changed pages. |
| `aae-scout` | Skill | A cheap check before building anything: confirms the docs and CLI are current, then whether the platform, CLI, SDK, official examples or your repo already do it. Answers CONFIGURE, REUSE, WAIT or BUILD, with dated evidence. |
| `aae-add-agent` | Skill | Adds one agent to an existing AAE monorepo. `agentengine create` only scaffolds whole new projects. |
| `aae-delete-agent` | Skill | Tears one agent down completely. `workspace delete` alone leaves secrets, sessions and the database user behind. |
| `aae-rename-atlas-cluster` | Skill | Atlas clusters cannot be renamed, so this runs the migration that stands in for one: preflight, create the target, move the data and rebuild the Search indexes, re-link the platform, rotate `MONGODB_URI`, redeploy, verify. The additive phases run unattended; the cutover takes one confirmation, and the old cluster is never deleted for you. |
| `atlas-metrics-*` (13 skills) | Skills + script | Read-only Atlas cluster monitoring through the `atlas` CLI: snapshot, history with week-over-week comparison, storage, collection latency, query shapes, Search, the Performance Advisor, incident timelines, shards, configuration, backups, server logs and failed logins, and your own profiles and thresholds. See [Atlas cluster metrics](#atlas-cluster-metrics). |
| `aae-docs-watch` | Skill | Checks the AAE docs on demand, either by comparing page hashes with the last run or by reading the publishing repository's git history. Detection is deterministic with no AI involved; the model reads only the per-page diffs, and only when something changed. |
| CLI reference guard | Script | `aae-cli-docs-check.sh` compares the `agentengine` binary's own command tree against the published CLI reference pages and exits non-zero if they disagree. |
| Release watch | Script | `aae-release-check.sh` compares the CLI and SDK versions the knowledge base was verified against (`kb-versions.json`) with the latest releases on GitHub, PyPI and npm. For a new CLI release it verifies the binary's checksum and signature and runs the CLI reference guard against it, without installing anything. |
| Session-start notice | Hook | Asks GitHub, in one request, whether new commits landed in the AAE docs source since the last check, and tells you once if they did. Also tells you once when the last crawl found changed pages or a new CLI or SDK release, and whether the knowledge base was already updated from them, and warns once a day when the watcher, the probe, the release check or the automatic update is failing. |
| Daily check | `launchd` job (optional, macOS) | Every day, at 10:00 by default and retried hourly until it succeeds: the docs check, then the release watch. With `--update-kb`, it also updates the knowledge base from what changed. See [Extras](#shell-shortcut-and-daily-check). |
| `ae` | Shell shortcut (optional) | Type `ae` instead of `agentengine`. See [Extras](#shell-shortcut-and-daily-check). |

Nothing runs on a schedule unless you install the daily check. The session-start hook makes
one request to GitHub's public API, at most once per 15 minutes and with no credentials;
set `AAE_WATCH_ON_SESSION=off` to make it fully offline.

## How does this relate to the skills the CLI installs?

`agentengine init` writes a few vendor-maintained skills into each project
(`atlas-agent-engine-docs`, `feature-validations`, `troubleshoot-deploy`). They cover
reading the docs, checking framework code, and walking a failed deploy, and they load
only inside that project. This plugin builds on them rather than replacing them:

- **Knowledge the docs don't have.** `aae-kb-read` is a dated record of what running
  the platform taught: where the CLI and platform drift from the docs, where doc pages
  contradict each other, failures outside the deploy path, and version-pinned runbooks.
- **Utilities the CLI doesn't ship.** Add or fully tear down one agent in a monorepo,
  detect docs changes, and check for prior art before building.
- **A subagent, not only skills.** In Claude Code, `aae-guide` runs in its own context
  and keeps a personal memory overlay. It reads the CLI's skills first when they're present.
- **Available everywhere,** not just inside a project directory.

Details: [`CLI_SKILLS_AND_THIS_PLUGIN.md`](plugins/aae/skills/aae-kb-read/references/CLI_SKILLS_AND_THIS_PLUGIN.md).

## Install

**Prerequisites:** `bash` 3.2+ (macOS's system bash is fine), `git`, `curl`, and `python3`.
All four ship with macOS or a standard Linux install. The scheduled crawl uses `launchd`
and is macOS-only; on Linux, call the watcher from cron instead.

**Claude Code**

```
/plugin marketplace add eladlaor/atlas-agent-engine-plugins
/plugin install aae@atlas-agent-engine-plugins
```

**Codex**

```bash
codex plugin marketplace add eladlaor/atlas-agent-engine-plugins
codex plugin add aae@atlas-agent-engine-plugins
```

Or install it from the Plugins Directory. In Codex, **review and trust the plugin's hook
when asked**. Until you do, Codex skips it and you get no session-start notices.

## Claude Code vs Codex: what each host gets

| Component | Claude Code | Codex |
|---|---|---|
| `aae-guide` | A **subagent**: runs in its own context window, on its own model, and Claude delegates to it | A **skill**: the same instructions, loaded into your main conversation |
| `aae-guide` bundled knowledge (`aae-kb-read` skill: drift log, verified details, runbooks, troubleshooting) | Yes | Yes, the same files |
| `aae-guide` personal memory across sessions (your project IDs, your own drift notes) | Yes: a per-user memory directory it reads and writes | **No** |
| `atlas-cli` | A **subagent**, with its own per-user memory directory | A **skill**: the same instructions, loaded into your main conversation, with **no** memory across sessions |
| `aae-roadmap` | A **subagent**, with its roadmap ledger and source registry in its per-user memory directory | A **skill**: the same instructions, with **no** ledger unless that directory exists |
| `aae-scout` | A **skill**, with its verdict and utility-candidate ledgers in `~/.local/state/aae-scout/` | Same, sharing the same ledgers |
| `aae-scout` freshness gate | Reads the docs watcher's state | Same |
| `aae-add-agent`, `aae-delete-agent`, `aae-rename-atlas-cluster`, `aae-kb-read`, `aae-kb-update`, `aae-docs-watch` skills | Yes | Yes, the same files |
| `atlas-metrics-*` skills and their engine | Yes | Yes, the same files |
| Session-start notice that the docs changed | Runs automatically | Runs **only after you trust the hook**, and again after each update that changes it |
| Scheduled daily docs crawl | Opt-in, via macOS `launchd` | Same: opt-in, via macOS `launchd` |
| `--update-kb` runner | `claude -p`, tested | `codex exec`, **untested** |

## Extras

### Atlas cluster metrics

Ask: "how is my cluster `prod` doing?", "which collection got slower since yesterday?",
"what happened at 14:00?", "are backups on schedule?". Thirteen read-only
`atlas-metrics-*` skills answer from what Atlas already records: metrics from cluster
and shard down to single query, over any time window, against thresholds you can tune;
the cluster's configuration and backups; and, with an optional log-viewer account, its
server logs and failed logins. The same engine runs from a shell:

```bash
plugins/aae/scripts/atlas-metrics.sh doctor --cluster prod
plugins/aae/scripts/atlas-metrics.sh history --cluster prod --last 24h --compare 7d
```

They need the `atlas` CLI and a dedicated cluster (M10 and up): Free and Flex clusters
publish no per-node metrics. **Once per project, before the first run:** create a service
account `atlas-metrics-readonly` with the roles **Project Read Only** and **Project
Observability Viewer**, save it as the `atlas` CLI profile `metrics`, and set
`"atlas_profile": "metrics"` in `~/.config/atlas-metrics/config.json`. If your
organization requires an API access list, add the IPs you work from.

Every command was run live with Atlas CLI 1.60.1 on 2026-11-24, including on a cluster
under real agent load. The 0.9.0 fixes were checked live on 2026-11-26, and the 1.0.0
additions on 2026-12-07.

The following hasn't yet been tested with real content:

- Performance Advisor index suggestions and schema advice
- Search query counts above zero
- Sharded clusters (mongos, config servers and the `shards` skill)
- 10-second data (needs premium monitoring, which comes with an M40 or larger cluster)
- Server logs, failed logins and Search index names (they need the optional second account)
- Rejected query shapes, overload simulations and online archives

**Setup and troubleshooting: [Atlas metrics user guide](knowledge/atlas_metrics/ATLAS_METRICS_USER_GUIDE.md)**
([troubleshooting section](knowledge/atlas_metrics/ATLAS_METRICS_USER_GUIDE.md#troubleshooting)).

### Shell shortcut and daily check

From a clone of this repo, or from the installed plugin's directory:

```bash
plugins/aae/scripts/install-ae-shortcut.sh install          # type `ae` instead of `agentengine`
plugins/aae/scripts/install-schedule.sh install [--update-kb] # daily docs and release check on your Mac (launchd)
plugins/aae/scripts/install-schedule.sh status              # installed, current, healthy?
```

Each script has an `uninstall`. How the docs watcher, the daily check and `--update-kb`
work, and their settings: [`HOW_IT_WORKS.md`](plugins/aae/skills/aae-docs-watch/HOW_IT_WORKS.md).

## Status and caveats

- **Version 1.0.0.** What changed in each release: [changelog](CHANGELOG.md).
- **Tested in Claude Code**, including the `--update-kb` runner. In Codex (codex-cli
  0.162.1) the plugin installs and the skills load; that check predates `atlas-cli`,
  `aae-roadmap`, `aae-rename-atlas-cluster` and the `atlas-metrics-*` skills, which are
  untested in Codex. A full conversation, the hook-trust flow and the `--update-kb` runner
  are untested there too.
- **The git-sourced detector is the scheduled default, and is new.** Its first run clones
  the publishing repository (around a minute, ~165 MB on disk); later runs only fetch. It has a full
  test suite but no long production record yet. Set `AAE_WATCH_IMPL=hash` when installing
  the schedule to keep the original page-hashing watcher instead.
- Atlas Agent Engine is in **Public Preview**: *"intended for evaluation and
  prototyping purposes only"*, with no SLAs. This plugin inherits that.
- Knowledge was last verified on 2026-11-24 against `agentengine` CLI 0.1.126 and SDK
  0.11.15 (`kb-versions.json`); each `aae-kb-read` entry carries its own date. The daily
  release watch reports anything newer.

Docs: [user guide](knowledge/usage_guides/USER_GUIDE.md) ·
[Atlas metrics user guide](knowledge/atlas_metrics/ATLAS_METRICS_USER_GUIDE.md) ·
[behaviour spec](knowledge/specs/BEHAVIOR_SPEC.md) ·
[how the docs watcher works](plugins/aae/skills/aae-docs-watch/HOW_IT_WORKS.md) ·
[changelog](CHANGELOG.md)
