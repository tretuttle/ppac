---
name: ppac
description: >-
  Foundation skill for Power Automate cloud flows via the ppac CLI — how to run
  the CLI, az login auth, command reference, --admin scoping, and oversized-
  response handling. Load this skill first when working with Power Automate
  cloud flows. For specialized workflows, load `ppac-build`, `ppac-debug`,
  `ppac-monitoring`, or `ppac-governance` — each contains the workflow
  narrative, this skill provides the mechanics they all rely on.
---

# Power Automate Cloud Flows via the ppac CLI — Foundation

This skill is the **mechanics layer**. It gives an AI agent a reliable way to
operate Power Automate cloud flows through the `ppac` command-line tool. The
actual workflow narratives live in four specialized skills that all build on
this one.

`ppac` is a Python CLI that calls Microsoft's Power Automate REST APIs
directly. It authenticates through the Azure CLI (`az login`) — no separate
account, subscription, token, or server is required. It is free.

---

## Which Skill to Use When

Skills are organized by **use-case intent**. Pick by what the user is trying
to accomplish.

| The user wants to… | Load this skill |
|---|---|
| Make or change a flow (build new, modify existing, fix a bug, deploy) | **`ppac-build`** |
| Diagnose why a flow failed (root cause analysis on a failing run) | **`ppac-debug`** |
| See tenant-wide flow health, failure rates, asset inventory | **`ppac-monitoring`** |
| Tag, audit, classify, score, or offboard flows | **`ppac-governance`** |
| Just learn the CLI, set up auth, understand command output | this skill (foundation) |

`ppac-build` and `ppac-debug` both use `ppac update`, `ppac flow`, and the
run-error commands — they differ in *direction* (forward vs backward) and
*intent* (compose vs diagnose). `ppac-monitoring` and `ppac-governance` both
enumerate flows tenant-wide — they differ in *audience* (ops vs compliance)
and *outcome* (read health vs write classification). Pick the skill by what
the user is doing.

---

## Source of Truth

| Priority | Source | Covers |
|----------|--------|--------|
| 1 | **Real API/CLI output** | Always trust what `ppac` actually returns |
| 2 | **`ppac --help` / `ppac <command> --help`** | Authoritative command names, flags, arguments |
| 3 | **SKILL docs & reference files** | Workflow narrative, response shapes, non-obvious behaviors |

If documentation disagrees with real CLI output, the CLI wins.

---

## How to Use the ppac CLI

`ppac` is a shell command. There is no server, no endpoint, no token file.

**Prerequisite — sign in with the Azure CLI once:**

```bash
az login
```

`ppac` reuses the Azure CLI's cached credentials to call the Power Automate
APIs. If `az login` has not been run (or the session expired), `ppac` commands
fail with an authentication error — re-run `az login`.

**Invoke a command:**

```bash
ppac <command> [arguments] [flags]
```

**Output is JSON by default.** Pipe it to `jq` or parse it directly. List
commands also accept `--table` for a compact human-readable view:

```bash
ppac flows <ENV>            # JSON array of flow records
ppac flows <ENV> --table    # compact table — name, state, trigger
```

**`--admin` gives tenant-wide scope.** Read commands default to flows the
signed-in user owns or co-owns. Adding `--admin` switches to tenant-wide scope
(every flow in the environment). It requires the **Power Platform Administrator**
role on the signed-in account — without that role the call returns a
permissions error.

**Mutating commands require `--confirm`.** Commands that change state print a
dry-run of the request they *would* send and do nothing unless `--confirm` is
passed. This makes it safe to preview any mutation:

```bash
ppac set-state <ENV> <FLOW> stopped            # dry-run — prints the request, changes nothing
ppac set-state <ENV> <FLOW> stopped --confirm  # actually stops the flow
```

---

## Command Reference

Read commands are always safe (no side effects). Mutating commands dry-run
unless `--confirm` is passed.

### Read commands (safe)

| Command | Purpose |
|---|---|
| `ppac envs` | List Power Platform environments |
| `ppac flows ENV [--admin]` | List flows in an environment |
| `ppac flow ENV FLOW [--admin]` | Get one flow's full definition |
| `ppac tree ENV FLOW [--admin]` | Print a flow's parent→child-flow call graph |
| `ppac runs ENV FLOW [--admin]` | List run history for a flow (newest first) |
| `ppac run-error ENV FLOW RUN` | Structured error breakdown for a failed run |
| `ppac run-actions ENV FLOW RUN [--action NAME]` | Per-action inputs/outputs for a run |
| `ppac trigger-url ENV FLOW` | Get an HTTP-triggered flow's callback URL |
| `ppac http-schema ENV FLOW` | Get an HTTP trigger's request schema |
| `ppac connections [--env ENV]` | List connections |
| `ppac connector ENV NAME [--operation OP]` | Describe a connector (or one operation) |

### Mutating commands (need `--confirm`)

| Command | Purpose |
|---|---|
| `ppac trigger ENV FLOW --confirm` | Run an HTTP-triggered flow |
| `ppac set-state ENV FLOW started\|stopped --confirm` | Start or stop a flow |
| `ppac cancel-run ENV FLOW RUN --confirm` | Cancel a running flow run |
| `ppac resubmit-run ENV FLOW RUN --confirm` | Resubmit (replay) a flow run |
| `ppac update ENV FLOW --def FILE.json --confirm` | Update a flow definition |
| `ppac add-to-solution ENV FLOW --solution NAME --confirm` | Add a flow to a solution |

`ENV` is the environment ID (e.g. `Default-<tenant-guid>`) — get it from
`ppac envs`. `FLOW` is the flow's UUID — get it from `ppac flows ENV`.
`RUN` is the run ID — get it from `ppac runs ENV FLOW` (the run's `name` field).

> **Dynamic connector option resolution** — `ppac dyn-options` and
> `ppac dyn-props` (resolving connector dropdown values such as a SharePoint
> list ID or an AAD user) are on the roadmap and not yet available. Skills
> that reference dynamic-option resolution note this where relevant.

---

## Verify the Setup

A quick smoke test that confirms `az login` and `ppac` both work:

```bash
ppac envs --table
```

Expected: a table of Power Platform environments with their IDs, display
names, and SKUs. If this fails with an auth error, run `az login` and retry.
If it succeeds, hand off to the workflow skill matching the user's intent.

---

## The Flow Call Graph: `ppac tree`

`ppac tree ENV FLOW` prints a flow's **parent→child-flow call graph** — every
child flow this flow invokes (via an HTTP call to a child flow's trigger, or a
"Run a Child Flow" action), recursively. Use it to:

- Understand orchestration before modifying a flow (a change in a child flow
  affects every parent).
- Trace a failure that surfaces in a parent but originates in a child — see
  the `ppac-debug` skill.

Add `--admin` to resolve child flows owned by other makers.

---

## Handling Oversized Output

Some `ppac` commands return output large enough to overflow the agent's
context window:

| Command | Typical size | Cause |
|---|---|---|
| `ppac connector ENV NAME` (no `--operation`) | 100-600 KB | Full Swagger spec for a connector |
| `ppac run-actions ENV FLOW RUN` (no `--action`) | 50 KB – several MB | All actions × all foreach iterations |
| `ppac flow ENV FLOW` (large flows) | 50-500 KB | Deeply nested branches |
| `ppac flows ENV` (large tenants) | 50-200 KB | Hundreds of flow records |

### Rules of thumb

1. **Drill in, don't dump.** Use `ppac connector ENV NAME --operation OP` to
   fetch a single connector operation instead of the whole Swagger spec. Use
   `ppac run-actions ENV FLOW RUN --action NAME` to fetch one action's
   inputs/outputs instead of every action.
2. **Always pass `--action` to `run-actions`.** Omitting it fetches every
   action × every iteration — fine for an offline script, dangerous for an
   agent that ingests the whole response.
3. **Use `--table` on list commands.** `ppac flows ENV --table` is far more
   compact than the JSON form when you only need name/state/trigger.
4. **Extract the field you need, then discard the rest** before reasoning
   about it (one `operationId`, one action's outputs).
5. **Summarize tool output to the user.** Echo `name + state + trigger` for
   flow lists and `action + status + code` for run errors — not raw JSON,
   unless asked.

```bash
# Good — drill into one operation in a connector
ppac connector <ENV> shared_sharepointonline --operation GetItems

# Bad — dumping the whole 500 KB connector spec
ppac connector <ENV> shared_sharepointonline   # then reading all of it
```

---

## Auth & Connection Notes

| Field | Value |
|---|---|
| Authentication | Azure CLI cached credentials — run `az login` first |
| Tenant scope | Default = owned/co-owned flows; `--admin` = whole tenant (needs Power Platform Admin) |
| Environment ID | `Default-<tenant-guid>` — find it via `ppac envs` |
| Large runs | `run-actions` output can be 50 MB+; always pass `--action` to scope it |

---

## Reference Files

- [cli-reference.md](references/cli-reference.md) — command reference, output shapes, behavioral notes (read this first)
- [action-types.md](references/action-types.md) — Power Automate action type patterns
- [connection-references.md](references/connection-references.md) — connector reference guide
