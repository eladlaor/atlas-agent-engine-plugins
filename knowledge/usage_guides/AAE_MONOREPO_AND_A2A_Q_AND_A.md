# Q&A: Agent Engine monorepos, workspaces, A2A and MCP

- [Summary](#summary)
- [Isn't the root `agent.yaml` missing an `entrypoint` key?](#isnt-the-root-agentyaml-missing-an-entrypoint-key)
- [Is there one workspace for all agents, or one per agent?](#is-there-one-workspace-for-all-agents-or-one-per-agent)
- [When agents "talk to each other", what actually happens?](#when-agents-talk-to-each-other-what-actually-happens)
- [Can't I call an agent in another project with a service account?](#cant-i-call-an-agent-in-another-project-with-a-service-account)
- [Can an AAE agent act as an MCP server for another agent?](#can-an-aae-agent-act-as-an-mcp-server-for-another-agent)
- [Is AAE's A2A the same A2A that Google published?](#is-aaes-a2a-the-same-a2a-that-google-published)
- [How do I turn A2A on for an agent?](#how-do-i-turn-a2a-on-for-an-agent)

## Summary

Short answers to questions that come up when several Atlas Agent Engine (AAE) agents live in
one repository, including terms whose everyday meaning differs from how AAE uses them.
Facts were verified against CLI 0.1.118 in October 2026. AAE is in Public Preview, so
re-check anything version-dependent against the live docs (see the `aae-kb-read` skill).

## Isn't the root `agent.yaml` missing an `entrypoint` key?

No. Leaving it out is what makes the repo a monorepo. The CLI treats a root `agent.yaml` with
`agents:` *instead of* `entrypoint:` as a monorepo manifest. Each agent's own `agent.yaml`
carries its `entrypoint`.

**The mistake to avoid:** adding `entrypoint:` to the root turns it back into a single-agent
project.

Source: https://www.mongodb.com/docs/agentengine/manage/monorepo/ (Overview).

## Is there one workspace for all agents, or one per agent?

One per agent. `agentengine init` from the repo root registers each agent listed in the root
`agent.yaml` as a separate workspace, all inside the one project you selected. Each agent
keeps its own registration in `agents/<name>/.agentengine/state.json`.

**The mistake to avoid:** an agent with no `state.json` (a fresh clone or a git worktree,
since `.agentengine/` is gitignored) gets a *new* workspace on `init`, and the old one is
orphaned.

Source: https://www.mongodb.com/docs/agentengine/manage/monorepo/ (Initialize the monorepo;
Migrate, step 2).

## When agents "talk to each other", what actually happens?

One agent calls another over **A2A** and waits for the answer; the project's Orchestration
Engine brokers the call. A2A works only inside one project and times out at 300 s.

Whether the platform checks *which* agent is calling (`allowed_callers`) is contradicted
inside the docs, so do not rely on it as your only access control.

## Can't I call an agent in another project with a service account?

Technically yes. A service account can only act on its own project, so the *target* project
must create a `PROJECT_OWNER` service account and hand you the credential, and invoking
needs `PROJECT_OWNER` (read-only is not enough). Across a team that means sharing
owner-level credentials. What you lose against native A2A:

| | Native A2A (same project) | Service-account call (across projects) |
| --- | --- | --- |
| Trace | One call tree; the child links to its parent execution | Two unrelated executions |
| Human review | Propagates (`input-required`) | Resume by hand |
| Memory identity | Per user | Collapses to the service account |
| Access control | `allowed_callers` | Anyone holding the token |

Verified 2026-10-06, CLI 0.1.118.

## Can an AAE agent act as an MCP server for another agent?

No. AAE agents can **use** remote MCP servers; they can never **be** one. An agent does not
run its own HTTP endpoint: the platform imports it into the sandbox process, so there is
nothing to expose. `mcp.servers` in `agent.yaml` configures outbound connections only.

Verified 2026-10-06.

## Is AAE's A2A the same A2A that Google published?

Not today. AAE borrows the vocabulary (agent card, `skills`, `input_modes`, the
`input-required` state) but uses its own transport and auth, scoped to one project; the open
spec uses JSON-RPC 2.0 and a public agent-card URL. Spec-compliant JSON-RPC is a planned,
unstarted phase on the platform roadmap.

The misunderstanding to head off: the product page says AAE is "built on open standards like
MCP and A2A". True for MCP; for A2A it is a direction, not current fact. You cannot point an
external A2A client at an AAE agent yet.

Verified 2026-10-06.

## How do I turn A2A on for an agent?

Set `a2a.enabled: true` in the callee's `agent.yaml` (it defaults to false, which makes the
agent invisible to A2A), with `allowed_callers` (workspace IDs; an empty list admits any
agent in the project) and its `skills`. The caller adds `app.a2a_tools()` to its tools; it
returns an empty list when A2A is off, so it is always safe to include.

What bites:

- A2A works only from the **agent** sandbox, not the tool sandbox.
- The A2A token lasts 5 minutes and does not refresh; a longer chain gets a `401`.
- One call times out at 300 s, which is also the maximum.
- Local dev needs the same `A2A_JWT_SECRET` in every agent's `.env`.
- `input-required` means the callee is waiting for human review, not that it failed.

Verified 2026-10-06, CLI 0.1.118.
