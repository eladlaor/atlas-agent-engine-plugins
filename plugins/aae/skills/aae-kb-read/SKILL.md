---
name: aae-kb-read
description: "The aae-guide's bundled MongoDB Atlas Agent Engine (AAE) knowledge base: a dated drift log of where the live platform and CLI disagree with the docs, verified details the guides omit (OpenAPI-only endpoints, API contract pinning, Policy Engine types, cost accounting, OTLP export, memory recall surface, pointers to pages covered only briefly), doc contradictions, CLI targeting rules, monorepo and build-archive rules, SDK adapter facts (LangGraph, ADK, the experimental OpenAI Agents adapter), numbered runbooks (first deploy, connect an external client, recover after a cluster pause), troubleshooting traps, and how this plugin complements the skills the agentengine CLI installs. Load it when answering or acting on any AAE question, before relying on the aae-guide card's snapshot (2026-10-10, partly re-verified 2026-11-24)."
---

# AAE KB Read

The baseline knowledge the `aae-guide` specialist carries beyond its card. Every entry is
dated and, where it matters, pinned to a CLI or SDK version. **Freshness is the point:**
AAE is in Public Preview, and a fact here is a strong prior, not a guarantee. Re-verify
against the live docs (append `.md` to a docs URL) or the installed CLI's `--help` before
asserting anything version-specific.

## How to use it

1. Resolve paths relative to this `SKILL.md`: the files below live in `references/`.
2. Read only the files the question touches. The index says when each one applies.
3. **When this knowledge and the `aae-guide` card disagree, the newer dated entry wins.**
   The card's sections 3 to 7 are a 2026-10-10 snapshot with items re-verified on 2026-11-24
   (marked with that date); check the dates when a file here disagrees.
4. If the user keeps a personal overlay (Claude Code: `~/.claude/agent-memory/aae-guide/MEMORY.md`),
   apply the same rule between the overlay and this baseline: newer dated entry wins, then
   re-verify against the live docs.

## Index

| File | Holds | Read it when |
|---|---|---|
| [DRIFT_LOG.md](references/DRIFT_LOG.md) | Dated "docs say / observed / resolution" entries, newest first | Before asserting any CLI behavior, egress IP, package name, or config key; whenever live behavior surprises you |
| [VERIFIED_DETAILS.md](references/VERIFIED_DETAILS.md) | Facts the guides omit or bury: extra limits, what fits in one fixed-size tool sandbox (CPU and memory per workload), the OpenAPI spec as the freshest source, API contract pinning, OTLP trace export, Policy Engine types, the `a2a:` block's real nature, memory scoping, config keys and recall calls, creation paths, the Voyage key, the A2A signing secret, SDK package versions, and short pointers to doc pages covered nowhere else | "Does AAE support X?", "is there an endpoint for X?", "will this job fit in a tool sandbox?", memory design, governance questions, "is there a page on X?" |
| [CONFIG_FIELDS.md](references/CONFIG_FIELDS.md) | Every known `agent.yaml` and `project-config.yaml` field, with type, default and source (docs, SDK, API schema, CLI), including the fields the guides omit, plus what is not configurable per agent | Writing or reviewing either file; "is there a setting for X?"; per-agent memory design |
| [DOC_CONTRADICTIONS.md](references/DOC_CONTRADICTIONS.md) | Places where AAE doc pages contradict each other, and which are resolved | Before quoting a package name, an `agent.yaml` minimum, a `secret set` syntax, or `allowed_callers` enforcement |
| [CLI_TARGETING_AND_CONTEXTS.md](references/CLI_TARGETING_AND_CONTEXTS.md) | Context vs pin vs workspace, `--context` takes a display name, explicit target flags, which `deploy` verbs are read-only | Any CLI sequence; "context not found"; working from a git worktree; diagnosing without mutating |
| [MONOREPO_AND_BUILD.md](references/MONOREPO_AND_BUILD.md) | What `create` scaffolds, the two `agent.yaml` schemas, monorepo conversion, naming, adding an agent, the build archive root, `.agentengineignore`, multi-agent deploy flags | Repo layout, adding or renaming agents, shared libraries, "why did the build upload X?" |
| [SDK_ADAPTERS.md](references/SDK_ADAPTERS.md) | LangGraph vs ADK `App` surface (from SDK wheels), the experimental OpenAI Agents adapter, per-execution graph builds, `deep_agent`, where model calls run, the test harness, PyPI and the Python 3.14 trap | Choosing a framework, porting between them, caller-dependent graphs, unit-testing an agent, package install failures |
| [CHECKPOINTER.md](references/CHECKPOINTER.md) | `app.checkpointer()`, where graph state is stored and under which key, `@app.resolve_thread_id` costs, the `Send` rejection, unbounded retention, checkpointer vs memory, no ADK equivalent | "How is conversation state persisted?"; suspend/resume and HITL design; `thread_id` or `session_id` confusion; "why is my memory fact not there on the next turn?" |
| [IDENTITY_ATLAS_AND_AUTH.md](references/IDENTITY_ATLAS_AND_AUTH.md) | How AAE projects and orgs relate to Atlas ones, the Atlas service account for `atlas setup`, MongoDB as a hard requirement, service-account roles | Org/project ID confusion, `atlas setup` auth failures, "do I need Atlas?", role choice |
| [TOKEN_AND_COST_ACCOUNTING.md](references/TOKEN_AND_COST_ACCOUNTING.md) | How tokens and cost are captured, the `cost/dashboard` endpoint, gateway pricing gaps, A2A roll-up, retention unknowns, limiting memory-extraction cost | Any cost, token, usage, or budget question; "memory extraction is too expensive or stores junk" |
| [A2A_AND_CAPABILITY_GAPS.md](references/A2A_AND_CAPABILITY_GAPS.md) | A2A token lifetime and ACL, and what AAE does not ship: RAG, evals, scheduling, with what to build on instead | A2A design, "does AAE have RAG / evals / cron?" |
| [RUNBOOKS.md](references/RUNBOOKS.md) | Numbered procedures: first deploy, build-and-verify on the platform, connect an external client, recover after the Atlas cluster pauses | Doing any of those tasks |
| [TROUBLESHOOTING.md](references/TROUBLESHOOTING.md) | Symptom-first Q&A: misleading errors, gateway failures, paused clusters, full sandbox pools, tool-pod `EOF` errors, empty stream errors, half-finished `init`, and the misdiagnoses that recur | A user reports an error or odd behavior |
| [CLI_SKILLS_AND_THIS_PLUGIN.md](references/CLI_SKILLS_AND_THIS_PLUGIN.md) | The skills `agentengine init` installs into each project, what this plugin adds on top of them, and which one answers which question | Working inside a project that has `.claude/skills/` or `.agents/skills/` from the CLI; "why use this plugin?" |
| [FIRST_DEPLOY_EXPLAINED.md](references/FIRST_DEPLOY_EXPLAINED.md) | Q&A teaching write-up of the first-deploy setup | Teaching or recapping how login, context, workspace, Atlas setup and secrets fit together |

## Version stamp

[kb-versions.json](kb-versions.json) records the releases this knowledge base was last
verified against: `cli` (the `agentengine` CLI), `sdk_python` (the `agent-engine-sdk-*` and
`agent-engine-runner-shared` PyPI packages), `sdk_npm` (the `@mongodb-js/agent-engine-*` npm
packages) and `verified_at`. The daily release check (`aae-release-check.sh`) compares it with
what has been released and reports any release newer than the stamp. When a CLI or SDK
release newer than the stamp is in play, treat entries pinned to older versions as possibly
stale. **Whoever updates this knowledge base to a newer release bumps the matching field and
`verified_at`, and only for releases actually applied** (see `aae-kb-update`).

## Recording new findings

This skill ships read-only with the plugin. Write new dated findings to the user's own
overlay (see step 4 above) in the shape the drift log uses:

```
### <YYYY-MM-DD> — <one-line symptom> (CLI <version>)
Docs say: <quote or page>
Observed: <what actually happened>
Resolution: <what to do>
```

Findings that hold for every AAE user reach this knowledge base only through the
`aae-kb-update` skill. In notes mode it proposes them with project details stripped and
edits a clone of the plugin repository after the user approves. In docs mode it applies the
docs watcher's changes report to the entries that rest on the changed pages.
