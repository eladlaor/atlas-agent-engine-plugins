# Atlas Agent Engine Plugins — User Guide

- [Summary](#summary)
- [What is this plugin?](#what-is-this-plugin)
- [How do I install it?](#how-do-i-install-it)
- [What does the guide already know, and where does it keep what it learns?](#what-does-the-guide-already-know-and-where-does-it-keep-what-it-learns)
- [How do I ship what I learned to every user of the plugin?](#how-do-i-ship-what-i-learned-to-every-user-of-the-plugin)
- [The docs changed. How do I bring the knowledge base up to date?](#the-docs-changed-how-do-i-bring-the-knowledge-base-up-to-date)
- [Can the knowledge base update itself when the docs change?](#can-the-knowledge-base-update-itself-when-the-docs-change)
  - [Why does the automatic update write my notes through a staging file?](#why-does-the-automatic-update-write-my-notes-through-a-staging-file)
- [How do I type `ae` instead of `agentengine`?](#how-do-i-type-ae-instead-of-agentengine)
- [Why a symlink instead of a shell alias?](#why-a-symlink-instead-of-a-shell-alias)
- [How do I know when the AAE docs change?](#how-do-i-know-when-the-aae-docs-change)
  - [Why does the hook ask GitHub instead of being notified of a change?](#why-does-the-hook-ask-github-instead-of-being-notified-of-a-change)
- [How do I check I'm not rebuilding something AAE already does?](#how-do-i-check-im-not-rebuilding-something-aae-already-does)
- [How do I ask what's coming on the AAE roadmap?](#how-do-i-ask-whats-coming-on-the-aae-roadmap)
- [How do I check my Atlas cluster's metrics?](#how-do-i-check-my-atlas-clusters-metrics)
- [How does change detection actually work?](#how-does-change-detection-actually-work)
- [Why does it crawl every page instead of checking a timestamp?](#why-does-it-crawl-every-page-instead-of-checking-a-timestamp)
- [Can I detect changes from git history instead?](#can-i-detect-changes-from-git-history-instead)
- [How do I check the published CLI reference against my binary?](#how-do-i-check-the-published-cli-reference-against-my-binary)
- [How do I schedule the check?](#how-do-i-schedule-the-check)
  - [Why does the schedule run a copy of the watcher?](#why-does-the-schedule-run-a-copy-of-the-watcher)
  - [Why didn't my check run again today?](#why-didnt-my-check-run-again-today)
  - [How does the daily job know a new CLI or SDK release is out?](#how-does-the-daily-job-know-a-new-cli-or-sdk-release-is-out)
- [Where does state live?](#where-does-state-live)
- [Why am I not getting notified?](#why-am-i-not-getting-notified)

## Summary

One plugin, `aae`, for working with MongoDB Atlas Agent Engine (AAE), in Claude Code or
Codex. It carries the `aae-guide` specialist, its bundled `aae-kb-read` base, the
`aae-kb-update` skill, the `aae-scout` prior-art check, the add-agent / delete-agent
skills, an `ae` shortcut, and the docs watcher that tells you when AAE documentation
pages change. Install `aae` and optionally schedule the watcher with launchd; the first
check records a baseline, and your host tells you at session start whenever the docs have
moved. Opt in to `--update-kb` and a changed page also updates the knowledge base, with a
summary in the same notice. The daily job also compares the released CLI and SDK versions
with the knowledge base's version stamp and reports any release newer than it, with its
release notes ([details](#how-does-the-daily-job-know-a-new-cli-or-sdk-release-is-out)).

Change detection is deterministic and costs no AI tokens. Two detectors ship: the
scheduled default, `aae-docs-watch-git.sh`, reads the git history of the public
repository the docs are published from, which also gives commit dates and authorship;
`aae-docs-watch.sh` hashes every page instead, and stays available for machines where
the clone is unwelcome and for the `--update-kb` flow. The model reads only the
diffs of the pages that changed, and nothing at all on a day with no changes.

## What is this plugin?

One plugin, `aae`, with two halves that belong together.

**The guide.** It centres on **`aae-guide`**, the specialist for Atlas Agent Engine — the
runtime model, the SDK surface, the config contract, and the failure modes. In Claude
Code it is a subagent; in Codex, a skill. Alongside it: the `aae-kb-read` base, the
`aae-kb-update` skill that keeps it current, the `aae-scout` skill, the
`aae-add-agent` / `aae-delete-agent` skills, and `aae-rename-atlas-cluster` for the
cluster rename Atlas does not offer.

**The docs watcher.** The `aae-docs-watch` skill, a session-start hook and an optional
daily job answer "did the AAE docs change?" mechanically instead of by guessing. AAE is in Public Preview
and its own docs warn that formats may change without a backward-compatible
migration path, so stale knowledge is the default failure mode here.

## How do I install it?

See the repository README for both hosts. In Claude Code:

```bash
/plugin marketplace add eladlaor/atlas-agent-engine-plugins
/plugin install aae@atlas-agent-engine-plugins
```

In Codex:

```bash
codex plugin marketplace add eladlaor/atlas-agent-engine-plugins
codex plugin add aae@atlas-agent-engine-plugins
```

Then **trust the plugin's hook when prompted**: Codex skips plugin hooks until you do.

The first docs check, scheduled or on demand, records the baseline and reports no
changes by design: there is nothing to compare against yet.


## What does the guide already know, and where does it keep what it learns?

It ships with a knowledge base, the **`aae-kb-read`** skill, and keeps your own notes
separately.

- **The baseline** (`plugins/aae/skills/aae-kb-read/`) is the same for every user, in
  Claude Code and Codex: a dated drift log of where the live platform and CLI disagree
  with the docs, verified details the guides omit, doc contradictions, numbered runbooks
  and symptom-first troubleshooting. Every entry carries the date and the CLI or SDK
  version it was checked on. A plugin update replaces it.
- **Your overlay** (Claude Code only) is `~/.claude/agent-memory/aae-guide/MEMORY.md`. The
  guide writes your project IDs, your cluster and gateway, runbooks that worked for you,
  and drift you observe there. A plugin update never touches it.

When the two disagree, the newer dated entry wins, and the guide re-checks the live docs
before relying on it.

**The misunderstanding to avoid:** treating the baseline as current documentation. It is
a dated record of what was true when checked. AAE is in Public Preview and moves weekly,
so the guide still verifies version-specific details against the live docs or `--help`.

## How do I ship what I learned to every user of the plugin?

Run the **`aae-kb-update`** skill in **notes mode** ("promote my AAE notes") with a local
clone of this repository. It reads your personal notes, picks out the entries that hold for every AAE user, strips
anything project-specific (IDs, hostnames, names, local paths), and shows you each
proposed entry and the reference file it would go into. It edits the clone only after you
approve, and adds a `CHANGELOG.md` line. Committing and releasing stay with you.

**The misunderstanding to avoid:** expecting the guide to update the shipped knowledge
base on its own. It writes only to your personal notes. Moving a finding into the public
baseline is always a deliberate, reviewed step.

## The docs changed. How do I bring the knowledge base up to date?

Run **`aae-kb-update` in docs mode** ("apply the docs changes to the kb"), ideally with a
clone of this repository. It reads the watcher's latest report and the diffs, and for
each changed, added or removed page:

1. finds the knowledge entries that rest on it: the `aae-kb-read` reference files, the
   `aae-guide` card, and your personal notes;
2. decides whether each is **confirmed**, **stale**, or missing a **new fact** worth
   recording;
3. proposes the edits in one table, and applies the ones you approve.

Generic platform facts go into the matching reference file in your clone (`DRIFT_LOG.md`,
`VERIFIED_DETAILS.md`, `DOC_CONTRADICTIONS.md` and so on), stale claims in the guide card
are fixed in the clone, and consequences for your own setup go into your notes. Every
entry is dated and cites the docs page. Without a clone, what would have gone into the
reference files goes into your notes, marked `baseline candidate`, so notes mode can ship
it later.

It records each report it has applied in `kb-update-processed` in the watcher's state
directory, so running it twice on the same report changes nothing.

**The misunderstanding to avoid:** expecting docs mode to copy your notes into the public
files. In docs mode the shipped files receive only facts from the public docs pages; your
notes are read only to see which of your entries a change affects.

## Can the knowledge base update itself when the docs change?

Yes, if you opt in with `--update-kb`. After a crawl that found changes, the watcher
starts an AI runner without anyone present, which runs `aae-kb-update` in docs mode with
`--auto`: the same procedure as above, minus the approval step. It then writes a short
summary to `kb-update.md`, and the next session-start notice says
"Knowledge base updated:" with the summary's first line.

```bash
# Once, on demand:
AAE_KB_REPO=~/code/atlas-agent-engine-plugins <aae-plugin-dir>/scripts/aae-docs-watch.sh --full --update-kb
# Every day, via the schedule:
AAE_KB_REPO=~/code/atlas-agent-engine-plugins <aae-plugin-dir>/scripts/install-schedule.sh install --update-kb
```

| Variable | Meaning | Default |
|---|---|---|
| `AAE_KB_REPO` | Your git clone of this repository; reference-file and guide-card edits go there | Unset: those edits go to your notes as `baseline candidate` |
| `AAE_KB_RUNNER` | `claude` or `codex` | `claude` if on `PATH`, else `codex` |
| `AAE_KB_MAX_USD` | Spending cap for one `claude` run | `2` |
| `AAE_KB_MODEL` | Model for the `claude` runner | `sonnet` |
| `AAE_KB_NOTES` | Your personal notes file | `~/.claude/agent-memory/aae-guide/MEMORY.md` |

The model is started only when a check found a change, whichever detector ran, so a quiet
day costs nothing. The `claude` runner gets file tools only (no shell, no web, no MCP servers),
runs on Sonnet by default, and has a spending cap and a 15-minute limit. It can read and
write only the watcher's state directory and your clone (`acceptEdits`, with every other
access denied because nobody is there to approve it); the skill, a snapshot of your notes
and, without a clone, a copy of the shipped knowledge base are copied into the state
directory first. It never edits your notes itself: it writes `notes-pending.md`, and the
watcher appends that to your notes under a dated line after a successful run, keeping the
pre-run copy in `kb-update-notes-before.md`. The `codex` runner (`codex exec` in its
workspace-write sandbox over the same two directories) is untested.

If the update fails (no runner found, a timeout, the cap reached), the crawl's own result
is unaffected. The error goes to `kb-update-error`, the session-start notice reports it,
and you can retry without crawling: `aae-docs-watch.sh --kb-update-only`. The runner's
full output is in `kb-update-runner.log`.

**The misunderstanding to avoid:** thinking this publishes anything. The edits land in your
clone and your notes; you review, commit and release them.

### Why does the automatic update write my notes through a staging file?

Because an unattended model must not hold unconfined file-edit rights. It reads external
docs text, and text can carry instructions (prompt injection). The narrow grant, "edit
only these folders", can't cover your notes: Claude Code protects `~/.claude/`, where
`MEMORY.md` lives, and a scoped grant can't reach it. So the model writes only inside the
watcher's state folder and your clone, and the shell script, with no AI involved, appends
the staged `notes-pending.md` to `MEMORY.md`.

## How do I type `ae` instead of `agentengine`?

Run the installer once:

```bash
<aae-plugin-dir>/scripts/install-ae-shortcut.sh install
<aae-plugin-dir>/scripts/install-ae-shortcut.sh status
<aae-plugin-dir>/scripts/install-ae-shortcut.sh uninstall
```

`install` creates a symlink named `ae` next to the `agentengine` binary — that
directory is already on your `PATH`, so no shell configuration is touched. After
that, `ae deploy list` and `agentengine deploy list` are the same command.

**If the name `ae` is already taken, the installer stops and asks.** It checks
three places: an existing `ae` anywhere on `PATH`, an existing file at the link
location, and an `alias ae=` or `ae()` function in your shell rc files
(`.zshrc`, `.bashrc`, `.bash_profile`, `.profile`, `.zprofile`, fish config). On
a collision it prints what it found and prompts before doing anything. Answer
`n` — or just press Enter — and nothing is changed.

In a non-interactive shell there is no one to ask, so a collision is a hard
error rather than a silent overwrite. Pass `--force` only if you already know
what you are shadowing.

`uninstall` removes the link **only** if it is still a symlink pointing at
`agentengine`. If something else has taken that path, it refuses rather than
deleting a file it does not own.

## Why a symlink instead of a shell alias?

Because an alias would work when you type it and fail for every agent.

A shell alias is interactive-only. It is defined in a shell rc file and is
**not** inherited by scripts or non-interactive shells:

```bash
$ zsh -c 'alias q="echo hi"; q'
zsh:1: command not found: q
```

Claude Code and Codex both run commands in non-interactive shells. An alias
would therefore give you `ae` at your own prompt while every command the agent
issued on your behalf failed — the most confusing possible split. A symlink on
`PATH` resolves identically in interactive shells, non-interactive shells,
scripts, and both agent tools.

It also avoids editing `~/.zshrc`. Shell rc files accumulate entries from tools
you did not install and cannot see; a tool that rewrites one is a tool that can
silently destroy unrelated configuration.

One caveat the installer warns about: if an `alias ae=` already exists, **the
alias wins** in interactive shells, because alias expansion happens before
`PATH` lookup. That is why rc files are part of the collision check and not an
afterthought.

## How do I know when the AAE docs change?

At the start of a session, a `SessionStart` hook does two things:

1. **It asks GitHub whether anything landed.** `aae-docs-probe.sh` sends one request for
   the commits under `content/agentengine` in the public `mongodb/docs` repository, newer
   than the last one it saw. New commits produce a one-line notice, and Claude receives
   each commit's date and subject. This takes about a second, at most once per 15 minutes
   (`AAE_WATCH_PROBE_MIN_MINUTES`), and needs no account.
2. **It reads the watcher's last result.** If the last crawl found changed pages, you get a
   one-line notice, and Claude separately receives the list of changed pages so it knows
   to re-read them before answering.

Each is announced **once**, then marked shown so it does not repeat in every future
session. The probe names commits; the crawl names pages and diffs. So a change can be
announced twice: first as a commit at session start, then as changed pages after the
next crawl. Set `AAE_WATCH_ON_SESSION=off` for a hook with no network calls at all.

### Why does the hook ask GitHub instead of being notified of a change?

Because nothing can notify a coding agent on your laptop. A push notification, such as a
webhook, is an HTTP request the sender makes to *your* address, and a laptop has no public
address. So a local agent has to ask, and the cheapest moment to ask is when a session
starts, before it answers anything.

**The misunderstanding to avoid:** thinking GitHub's "watch" button or a repository webhook
could do this instead. Watching sends *you* notifications about issues, pull requests and
releases, never about ordinary commits, and `mongodb/docs` publishes no releases. A webhook
can be added only by the repository's admins, and would still need a public address to
deliver to.

Asking is also cheap. The hook sends back the tag GitHub gave its last answer (an ETag),
and when nothing changed GitHub answers "not modified" with no body. Without an account
GitHub allows 60 requests an hour per IP address, and a "not modified" answer still
counts, which is why the probe waits at least 15 minutes between requests.

You can also ask at any time: *"check the AAE docs"* invokes the `aae-docs-watch`
skill, which runs the watcher and explains the diff.

## How do I check I'm not rebuilding something AAE already does?

Ask **`aae-scout`** before you build: "does AAE already let me X?" or "before we build X…".
It first confirms the docs and CLI are current. Then it searches, in order: the platform
docs, the CLI's `--help`, the SDK and its upcoming-changes notes, the official examples
repo, and your own repo and plugins. It answers with one verdict:

- **CONFIGURE**: AAE does it; here's the setting.
- **REUSE**: it exists; here's where.
- **WAIT**: it's coming; here's the evidence and a minimal stopgap.
- **BUILD**: nothing exists; here's everywhere it looked.

**The misunderstanding to avoid:** treating "I couldn't find it" as "it doesn't exist".
A BUILD verdict always lists the sources searched and the date, so you can judge whether
the absence is real. When the docs later change, the scout rechecks earlier BUILD and WAIT
verdicts, because a workaround the platform has made obsolete is debt you don't know you
have.

It uses the docs watcher in the same plugin for the freshness check, and it never changes anything.
It is a skill in both hosts; its verdict and utility-candidate ledgers live in
`~/.local/state/aae-scout/`, shared by Claude Code and Codex.

## How do I ask what's coming on the AAE roadmap?

Ask **`aae-roadmap`**: "is multi-cloud on the roadmap?", "what can I tell a customer about
private networking?", "what changed on the roadmap this month?". It labels each item
**shipped**, **announced**, **planned**, **concept** or **unknown**, quotes the source's
own timing wording, and links every claim to the dated source it came from. If no source
says something, it answers "no source found" rather than guessing.

**The misunderstanding to avoid:** treating a roadmap answer as a commitment. A planned
item with a quarter attached is still a plan. Before calling anything planned, the agent
checks the live docs, because items ship before roadmap documents catch up.

It marks each claim `[public]` or `[internal]`. When you ask for customer-facing wording,
it uses only public claims and tells you what it held back. Its memory lives in
`~/.claude/agent-memory/aae-roadmap/` and holds a source registry, a dated roadmap ledger
and a log of what moved. Any internal source you give it stays there, on your machine;
the plugin ships only the public ones. In Codex it is a skill with no ledger.

## How do I check my Atlas cluster's metrics?

Ask: "how is my cluster doing?", "which collection is slow?", "what happened at 14:00?".
Thirteen read-only `atlas-metrics-*` skills answer through the `atlas` CLI, at scopes
from the whole cluster and its shards down to one query pattern or Search index, and
also report the cluster's configuration, backups, server logs and failed logins.
Their own guide covers setup, profiles, thresholds and troubleshooting:
[`ATLAS_METRICS_USER_GUIDE.md`](../atlas_metrics/ATLAS_METRICS_USER_GUIDE.md).

## How does change detection actually work?

The default watcher compares the published pages with its own copy of them. Three facts
about the docs site make that reliable:

1. `https://www.mongodb.com/docs/agentengine/llms.txt` is a machine-readable
   inventory listing every documentation page (~195) as a `.md` URL.
2. Appending `.md` to any docs URL returns clean markdown rather than HTML.
3. Those markdown bodies are **byte-identical across repeated fetches** — verified
   by hashing the same page three times and getting the same SHA-256.

So the watcher fetches the inventory, fetches each page's markdown, and stores a
SHA-256 per page. A hash that moves means the page genuinely changed. Because the
bodies carry no nonce or timestamp, there are no false positives: a full re-crawl
of an unchanged site reports zero changes.

## Why does it crawl every page instead of checking a timestamp?

Because there is nothing to check. The `.md` responses carry **no `Last-Modified`
and no `ETag`**, and the site publishes no `lastmod` in any sitemap covering these
pages. Conditional GETs (`If-Modified-Since` / `If-None-Match`) therefore cannot
work here — the server will return a full 200 every time.

This is the misunderstanding worth heading off: the obvious cheap approach is
unavailable, so content hashing is not an over-engineered choice but the only
dependable one *against the published site*. The cost is modest — a full crawl is about
40 seconds and 2.4 MB at 8 parallel requests. Reading the publishing repository's git
history avoids the question entirely, which is why that is now the default.

If you only want to know about pages being **added, removed, or retitled**, the
`--quick` mode fetches the inventory alone and finishes in about a second.

This reasoning holds for the published site. It is not the only source available —
see the next section.

## Can I detect changes from git history instead?

Yes. `aae-docs-watch-git.sh` reads the git history of the public repository the AAE docs
are published from, rather than hashing the published pages. The repository is public, so
it needs no token, no account and no permission:

```bash
# Full check. The first run clones (~30s, ~165 MB on disk); later runs just fetch.
<aae-plugin-dir>/scripts/aae-docs-watch-git.sh --full --skip-if-ran-today

# New commits only, without resolving the changed pages. ~2s.
<aae-plugin-dir>/scripts/aae-docs-watch-git.sh --quick

# Force another full check today.
<aae-plugin-dir>/scripts/aae-docs-watch-git.sh --full
```

Exit codes and state are the same as the hashing watcher's: `0` no changes, `10` changes,
`20` skipped because today's check already ran, `1` error, and the same `report.json` in
the same state directory. Everything that reads that state — the session-start notice,
`aae-scout`, `install-schedule.sh status` — works with either detector's output.

What it reports that hashing cannot:

| | |
|---|---|
| Provenance | The commit time, author and message behind each change |
| History from before you started | A hashing baseline begins at its own first run; git history goes back further, and catches a page that was edited and reverted between two runs |
| Shared includes | A changed include file is not a page. The detector resolves every page that transcludes it, at the commit being reported |
| Site-wide changes | A one-line edit to the publishing configuration changes the banner or a substituted constant on up to all ~196 pages while touching no page source. This is the one change a naive "page sources only" filter would miss entirely |
| Less noise | Commits that touch no published page, such as a taxonomy file, are classified out |

It also writes `changes-summary.md` next to `report.json`: a readable digest that collapses
a CLI-reference regeneration — roughly 37 `cli/` pages changing together from a single
release — into one line. `report.json` still lists every page, so nothing downstream sees
less.

Two limits worth knowing. It needs `git` on your `PATH` and keeps a 165 MB clone under
`docs-repo/` in the state directory. `--update-kb` and `--kb-update-only` work the same on both detectors: the
machinery is shared, so switching detector changes what is detected, never what is done
with it afterwards.

## How do I check the published CLI reference against my binary?

Run `aae-cli-docs-check.sh`. The CLI reference pages are generated from the
`agentengine` binary's own command tree, so the binary is the authority and any
disagreement is drift that nothing else announces:

```bash
<aae-plugin-dir>/scripts/aae-cli-docs-check.sh            # silent when they agree
<aae-plugin-dir>/scripts/aae-cli-docs-check.sh --summary  # also print the summary line
```

Exit `0` means they agree, `30` means divergence (the diverging commands and flags are
printed), `1` is an error. It compares the command set and each command's flags, including
short forms. Measured on 2026-10-13 at CLI 0.1.118: 117 commands, zero flag drift. **A
clean run is the expected result** — this is a regression guard, not a discovery tool, so
treat any non-zero exit as news.

## How do I schedule the check?

Neither Claude Code nor Codex plugins can declare cron or scheduled work. For checks
that run while your host is closed, the plugin ships a launchd wrapper:

```bash
<aae-plugin-dir>/scripts/install-schedule.sh install              # daily 10:00 local time
<aae-plugin-dir>/scripts/install-schedule.sh install --hour 7     # daily 07:00
<aae-plugin-dir>/scripts/install-schedule.sh install --update-kb  # and update the knowledge base on changes
<aae-plugin-dir>/scripts/install-schedule.sh status
<aae-plugin-dir>/scripts/install-schedule.sh print-plist --update-kb   # show the job, change nothing
<aae-plugin-dir>/scripts/install-schedule.sh uninstall
```

The job runs `aae-daily-check.sh`: the docs watcher first, then the CLI and SDK release
check (`aae-release-check.sh`), then, with `--update-kb`, one knowledge-base update fed by
both. `install` copies these, the watcher, the CLI reference guard, the knowledge base's
version stamp and the `aae-kb-update` skill to `~/.local/share/aae-docs-watch/bin/`, writes
`~/Library/LaunchAgents/com.eladlaor.aae-docs-watch.plist` pointing at those copies, and
loads it. `run` does the same work now, even if it already ran today. **Re-run `install` after updating the plugin**, with `--update-kb` again if you
use it: `status` says when either copy is out of date. Logs go to `~/Library/Logs/aae-docs-watch/`. The time is the Mac's local time.
If that run fails, the job tries again every hour until one succeeds that day; after a
success the later attempts exit at once without touching the network. If the Mac is
asleep at that time, launchd runs the job when it wakes, and the watcher retries its
first request for a few minutes in case the network isn't up yet.

### Why does the schedule run a copy of the watcher?

The plugin's own files sit in a folder named after its version, and updating the plugin can
delete that folder. A job pointing there would then fail every morning without a sound,
and the session notice would keep showing the last good report, which looks exactly like
docs that stopped changing. The copy in a fixed location keeps working across updates;
`status` tells you when it lags behind the plugin.

### Why didn't my check run again today?

The scheduled job and the skill both pass `--skip-if-ran-today`: once a full crawl has
completed today, another one does nothing (exit `20`) and keeps the morning's report.
Without that, a second run would replace the morning's list of changes with "clean",
because the baseline already moved. To crawl again anyway, run the watcher with `--full`
alone.

The release check keeps its own marker, so a day whose docs crawl succeeded but whose
release check failed (no network yet) retries only the release check an hour later.

### How does the daily job know a new CLI or SDK release is out?

It compares what has been released with what the knowledge base was verified against. The
knowledge base carries a version stamp, `aae-kb-read/kb-versions.json` (CLI, Python SDK, npm
SDK, and the date). Every day, after the docs watcher, `aae-release-check.sh` reads the CLI
releases from GitHub and the SDK packages from PyPI and npm, and reports every release newer
than the stamp:

- `release-report.json` and a "CLI and SDK releases" section in `changes-summary.md`;
- `release-notes.md`: the release notes of each newer CLI release, newest first;
- the session notice, once per new set of releases; a failed check appears in the
  once-a-day health notice instead.

On a new CLI release it also downloads that release's binary for your Mac into the state
directory, checks it against the release's SHA-256 digest and its code signature, and runs
`aae-cli-docs-check.sh --binary` against it, so the published CLI reference is checked
against the newest CLI rather than the one you happen to have installed. It never installs
or upgrades your CLI. With `--update-kb`, the runner receives the release notes and the
version drift too, and bumps the stamp only for what it applied.

The misunderstanding to avoid: "the docs watcher ran clean, so the knowledge base is
current". The docs repository can stay quiet through several CLI releases; the release check
is what notices them. Run it alone with:

```bash
<aae-plugin-dir>/scripts/aae-release-check.sh            # exit 0 no drift, 10 drift, 1 error
<aae-plugin-dir>/scripts/aae-release-check.sh --no-cli-docs-check   # report only, no download
```

GitHub allows 60 unauthenticated requests an hour per IP address; set `GITHUB_TOKEN` to raise
that. The token is sent to the GitHub API only, and is never written to the launchd job.

Without launchd, the session hook's probe still tells you when new commits land, but not
which pages they changed. `AAE_WATCH_ON_SESSION=quick` replaces the probe with the older ~1s
inventory check, run when its state is more than 24 hours old, which catches only pages
added or removed. The full crawl is deliberately never run from the hook, because
`SessionStart` hooks delay Claude's first reply.

## Where does state live?

Under `${XDG_STATE_HOME:-~/.local/state}/aae-docs-watch/` (override with
`AAE_WATCH_STATE_DIR`). It sits outside both hosts' plugin directories, so it survives
plugin updates and is shared by Claude Code, Codex and the launchd job.

| Path | Contents |
|---|---|
| `report.json` | Last result: status, counts, and the changed/added/removed URL lists |
| `diffs/<slug>.diff` | Unified diff for each changed page |
| `pages/<slug>` | Current markdown snapshot of each page |
| `manifest.tsv` | `url <TAB> sha256` baseline, written by the hashing watcher |
| `urls.txt` | Page-inventory baseline, used for added/removed detection |
| `last-commit` | The commit the git-sourced detector last reported on — its entire baseline |
| `changes-summary.md` | Readable digest from the git-sourced detector: the commits in range, include and site-wide fan-out, and a CLI regeneration collapsed to one line |
| `docs-repo/` | The git-sourced detector's clone of the publishing repository (~165 MB) |
| `acknowledged` | Marker that the current report has been shown |
| `last-full-run` | Local date and time of the last completed full crawl |
| `last-error` | Time and message of the last failed run; removed by the next successful full crawl |
| `health-acknowledged` | Date the "watcher is failing" notice was last shown (once a day) |
| `kb-update.md` | Summary of the last automatic knowledge-base update (`--update-kb`); its first line is one sentence |
| `kb-update-processed` | One line per report applied to the knowledge base, so none is applied twice |
| `kb-update-error` | Time and message of a failed automatic update; removed by the next successful one |
| `kb-update-runner.log` | The runner's full output from the last automatic update |
| `kb-update-notes-before.md` | Copy of your notes taken before the last automatic update, to undo a bad edit |
| `notes-pending.md` | The runner's notes updates; appended to your notes after a successful run, so you see it only if that append failed |
| `kb-update-skill.md`, `kb-baseline/` | Inputs copied in for the runner: the skill, and a read-only copy of the shipped knowledge base when no clone is set |
| `probe-seen` | The newest `content/agentengine` commit the session-start probe has recorded — its baseline |
| `probe-etag` | The tag of GitHub's last answer, sent back so an unchanged answer is "not modified" |
| `probe-checked` | Its modification time is the last successful probe, for the 15-minute throttle |
| `probe-pending.json` | Commits the probe found that the hook has not shown yet |
| `probe-error` | Time and message of the last failed probe; removed by the next successful one |
| `release-report.json` | The last release check: the version stamp, the latest CLI and SDK versions, what drifted, and the CLI reference check against a new binary. One line |
| `release-notes.md` | Release notes of every CLI release newer than the stamp, newest first; present only while the CLI has drifted |
| `release-check-error` / `release-last-run` | Time and message of the last failed release check, removed by the next success; date of the last completed one |
| `cli-bin/<version>/agentengine` | A newly released CLI binary, downloaded and verified for the reference check; never installed |
| `release-cli-docs-check.log` | Output of the reference check against that binary |
| `release-acknowledged` | The release drift the session notice last showed, so it is shown once |

Override the location with `AAE_WATCH_STATE_DIR` — useful for testing against a
throwaway directory.

## Why am I not getting notified?

Work through these in order:

1. **No baseline yet.** Run the watcher once with `--full`. A first run is
   recorded as `status=baseline` and never reports changes.
2. **Already acknowledged.** Each result is announced once. Check
   `report.json`; delete the `acknowledged` file to re-show it.
3. **Nothing actually changed.** `status=clean` means the crawl succeeded and
   every hash matched.
4. **The watcher is failing.** You'd get a once-a-day notice saying so, also when only
   the automatic knowledge-base update or the session-start probe failed (see
   `probe-error`; a `403` there means GitHub's hourly limit for your IP address). Check `install-schedule.sh status` (it
   prints the last error of each) and `~/Library/Logs/aae-docs-watch/err.log`.
5. **Nothing is scheduled.** Without launchd, state only refreshes when you run
   the watcher or invoke the skill. Check `install-schedule.sh status`.
6. **The hook is not loaded.** Confirm the plugin is installed and run
   `/reload-plugins` (Claude Code). In Codex, check that you trusted the hook; an
   update that changes it asks again.

The watcher refuses to overwrite its baseline if a crawl returns fewer than half
the previously-known pages, so a flaky network degrades to an error rather than
to a flood of false "changed" reports.
