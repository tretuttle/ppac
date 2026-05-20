---
name: ppac-governance
description: >-
  Govern Power Automate cloud flows at scale using the ppac CLI. Classify flows
  by business impact, detect orphaned resources, audit connector usage, compute
  archive scores, and run governance reviews — all by aggregating live data,
  without Dataverse or the CoE Starter Kit.
  Load this skill when asked to: classify flows, assess business impact, detect
  orphans, audit connectors, check compliance, compute archive scores, run a
  governance review, generate a compliance report, offboard a maker, or any
  task that involves auditing and classifying flows at scale.
---

# Power Automate Cloud Flow Governance with ppac

Classify, audit, and govern Power Automate cloud flows at scale by aggregating
**live** data from the `ppac` CLI — without Dataverse, without the CoE Starter
Kit, and without the Power Automate portal.

This skill aggregates the same live data as `ppac-monitoring`, but with a
different *intent*: governance is about *audit and classification* outcomes
(orphan detection, archive scoring, connector audits, offboarding), where
monitoring is about *operational health* (failure rates, uptime). Pick the
skill by what the user is doing. For health checks and failure-rate
dashboards, load `ppac-monitoring` instead.

**Prerequisite**: `az login` must have been run. Tenant-wide governance needs
the **Power Platform Administrator** role so `--admin` works. See the `ppac`
foundation skill for CLI setup.

---

## How Governance Works — Live Aggregation, No Cache

**There is no cached store and no governance-metadata store.** Earlier tooling
kept a daily-scanned cache and let you *write* governance fields (business
impact, owner team, support email, monitor flags, notification rules) into
that cache. `ppac` has neither.

What this means concretely:

- **Reads are live.** Every governance number — orphan lists, archive scores,
  connector inventories — is computed by enumerating flows
  (`ppac flows ENV --admin`) and reading each one (`ppac flow ENV FLOW --admin`)
  at the moment you ask. Large tenants are slower (one API call per flow).
- **There is no place to write governance metadata.** Classifications such as
  `businessImpact`, `ownerTeam`, `supportEmail`, `critical`, monitor flags,
  and notification rules **cannot be persisted by `ppac`**. There is no
  equivalent command. When a workflow below would have *written* a
  classification, `ppac` instead *produces a report* — the agent computes the
  finding and hands it to the user as a list/table. The user records or acts
  on classifications in their own system (a spreadsheet, the CoE Starter Kit,
  Dataverse, the admin center).
- **The one thing `ppac` can still mutate** for governance is flow state
  (`ppac set-state`) and solution membership (`ppac add-to-solution`) — both
  real Power Automate operations, both require `--confirm`.

> **Run `ppac <command> --help`** to confirm command names and flags. This
> skill covers workflow patterns and what to compute — things `--help` cannot
> tell you. If this document disagrees with real CLI output, the CLI wins.

---

## Commands Used

| Command | Governance use | Mutating? |
|---|---|---|
| `ppac envs` | Environment inventory and sprawl review | No |
| `ppac flows ENV --admin` | Enumerate every flow (the basis for every sweep) | No |
| `ppac flow ENV FLOW --admin` | Full definition — owners, connections, trigger, state | No |
| `ppac runs ENV FLOW --admin` | Activity level — has the flow run recently? | No |
| `ppac tree ENV FLOW --admin` | Orchestration map — which flows call which | No |
| `ppac connections [--env ENV]` | Connection inventory | No |
| `ppac connector ENV NAME` | Connector detail | No |
| `ppac set-state ENV FLOW stopped --confirm` | Stop a flow as part of decommissioning | **Yes** |
| `ppac add-to-solution ENV FLOW --solution NAME --confirm` | Migrate a flow into a solution for ALM | **Yes** |

> Mutating commands dry-run unless `--confirm` is passed.

---

## Extracting Flow Identity

`ppac flows ENV` returns flow records with a plain UUID `id`. Use that `id`
directly as the `FLOW` argument; the `ENV` is the environment you queried.
Skip records with `state="Deleted"` — they no longer exist in Power Automate.

A flow's owners come from `ppac flow ENV FLOW --admin` — read the owner /
creator fields under `properties`. There is no separate maker directory in
`ppac`; you derive maker info from the flows themselves.

---

## Governance Workflows

> Each workflow below ends in a **report** the agent hands to the user. Where
> the original tooling would have written a classification, `ppac` cannot —
> so the output is a list/table for the user to record or act on.

### 1. Compliance Detail Review

Identify flows missing required documentation or governance attributes.

```
1. Ask the user which attributes they require (description present, an
   identified owner, whether it is in a solution, etc.) — or use their
   organization's existing governance policy.
2. ppac flows ENV --admin
3. For each flow (skip state=Deleted):
   - ppac flow ENV FLOW --admin
   - Check: is properties.definition.description present? does the flow have
     an identified owner? is it in a solution (properties.solutionId)?
4. Report non-compliant flows with the missing attributes listed.
```

> `ppac` cannot store a compliance verdict on the flow. Deliver the
> non-compliant list to the user; they track remediation in their own system.
> Flows can still be remediated for ALM by migrating into a solution —
> `ppac add-to-solution ENV FLOW --solution NAME --confirm`.

### 2. Orphaned Resource Detection

Find flows owned by deleted or disabled Azure AD accounts.

```
1. ppac flows ENV --admin → collect all flows
2. For each flow (skip state=Deleted):
   - ppac flow ENV FLOW --admin
   - Read the owner / creator identity from properties
3. Cross-reference owner identities against Azure AD (the user supplies the
   list of departed/disabled accounts, or checks each owner in Entra ID).
4. Report orphaned flows: owner identity, flow name, flow state.
5. For each orphaned flow the user decides to decommission:
   ppac set-state ENV FLOW stopped --confirm
```

> `ppac` cannot reassign a governance contact or transfer ownership — that
> requires the Power Platform admin center or PowerShell. Many "orphaned"
> flows are system-generated (SLA monitoring, knowledge articles) and were
> never built by a person — note these separately rather than flagging them
> for reassignment.
>
> **Coverage:** the sweep reads live data, so it always reflects the current
> tenant — but it is one API call per flow, so large tenants are slow.

### 3. Archive Score Calculation

Compute an inactivity score (0-6) per flow to identify safe cleanup
candidates. Aligns with the CoE Starter Kit's archive scoring concept.

```
1. ppac flows ENV --admin
2. For each flow (skip state=Deleted):
   - ppac flow ENV FLOW --admin    (definition, owners, action count)
   - ppac runs ENV FLOW --admin    (recent activity)
3. Compute archive score (0-6), add 1 point for each:
   +1  lastModifiedTime within 24 hours of createdTime
   +1  displayName contains "test", "demo", "copy", "temp", or "backup"
       (case-insensitive)
   +1  createdTime is more than 12 months ago
   +1  state is "Stopped" or "Suspended"
   +1  ppac runs returns an empty array (never ran / no recent runs)
   +1  the definition has fewer than 5 actions
4. Classify:
   Score 5-6: Recommend archive — report to the user for confirmation
   Score 3-4: Flag for review — include in the report
   Score 0-2: Active, no action
5. For user-confirmed archives:
   ppac set-state ENV FLOW stopped --confirm
```

> **What "archive" means:** Power Automate has no native archive feature, and
> `ppac` cannot tag a flow. Archiving via `ppac` means stopping the flow
> (`ppac set-state ... stopped --confirm`) so it can no longer run. Record the
> archived flows in the report; actual deletion requires the Power Automate
> portal or admin PowerShell.

### 4. Connector Audit

Audit which connectors are in use across flows. Useful for DLP impact
analysis and premium license planning.

```
1. ppac flows ENV --admin
   (scope to one environment, or a name-matched subset — auditing every flow
   in a large tenant is one API call per flow and slow)
2. For each flow (skip state=Deleted):
   - ppac flow ENV FLOW --admin
   - Read properties.connectionReferences — each entry's id gives the
     connector apiId (e.g. .../apis/shared_sharepointonline)
   - Scan definition.actions for type "Http" (external HTTP) and for
     non-shared_ connector prefixes (custom connectors)
3. Build connector inventory:
   - Which connectors are used, and by how many flows
   - Which flows use HTTP connectors / custom connectors (premium / DLP risk)
4. Report the inventory to the user
   - For DLP analysis: the user provides their DLP policy connector groups,
     the agent cross-references against the inventory
```

> **Scope deliberately.** Each flow needs a `ppac flow` call to read its
> connection references. `ppac connections --env ENV` lists connection
> *instances* (who created which connection) but not connector usage per flow
> — use it for connection counts, the per-flow scan for the connector audit.
> DLP policy definitions are not available via `ppac`; the agent builds the
> inventory, the user supplies the DLP classification.

### 5. Critical-Flow & Alerting Review

The original tooling let you set `critical=true` and configure
failure-notification rules. **`ppac` cannot store either.**

```
1. ppac flows ENV --admin
2. For each flow: ppac flow ENV FLOW --admin + ppac runs ENV FLOW --admin
3. Identify likely-critical flows by signal:
   - high run volume, recent activity, business-keyword names, many downstream
     child flows (ppac tree)
4. Report the suggested critical-flow list to the user.
```

> The user must record the critical designation and configure alerting
> elsewhere — Power Automate's own built-in flow-failure notifications, the
> CoE Starter Kit, or an Azure Monitor / Logic Apps alert. `ppac` produces
> the candidate list; it does not persist the classification or send alerts.

### 6. Classification and Tagging

Bulk-classify flows by connector type, business function, or risk level.

```
1. ppac flows ENV --admin
2. For each flow (skip state=Deleted):
   - ppac flow ENV FLOW --admin
   - Derive a classification from the connection references and action types:
     uses shared_sharepointonline → "sharepoint"
     uses shared_teams           → "teams"
     uses shared_office365       → "email"
     non-shared_ connector       → "custom-connector"
     has an Http action          → "http-external"
3. Produce a classification table: flow name, environment, derived tags.
```

> **`ppac` cannot write tags onto a flow.** Deliver the classification as a
> table/CSV the user imports into their governance tracker. The flow's own
> `description` field can carry maker hashtags, but editing it requires
> `ppac update` with a full definition file — only do that if the user
> explicitly wants the description changed.

### 7. Maker Offboarding

When an employee leaves, identify their flows, report them, and migrate
keep-flows into solutions so they don't orphan.

```
1. The user supplies the departing employee's Azure AD identity / email.
2. ppac flows ENV --admin → collect all flows
3. For each flow (skip state=Deleted):
   - ppac flow ENV FLOW --admin → read owner identity
   - If the departing user is an owner → flag it
4. For each flagged flow:
   - ppac runs ENV FLOW --admin → is it still active?
   - If keeping the flow: check properties.solutionId; if it is not in a
     solution, migrate it for ALM before the account is deleted:
       ppac add-to-solution ENV FLOW --solution <unmanaged-solution> --confirm
   - If decommissioning: ppac set-state ENV FLOW stopped --confirm
5. Report: flows found, flows migrated to solutions, flows stopped, and the
   flows that need ownership reassignment (a manual admin-center task).
```

> **`ppac` cannot transfer flow ownership or reassign a governance contact.**
> That requires the Power Platform admin center or PowerShell. `ppac`'s
> contribution to offboarding is: find the flows, stop the dead ones, and
> migrate keep-flows into solutions so a future ownership transfer is clean.

### 8. Security Review

Review flows for potential security concerns using live definition data.

```
1. ppac flows ENV --admin
2. For each flow (skip state=Deleted):
   - ppac flow ENV FLOW --admin
   - Inspect the trigger: an HTTP Request trigger with no auth requirement
     accepts unauthenticated calls
   - Inspect connectionReferences and actions for HTTP / custom connectors
   - Inspect the definition for hardcoded secrets in action inputs (a secret
     should be a securestring parameter, never inline)
3. Report findings to the user for review.
```

> An unauthenticated HTTP trigger is expected for webhook receivers (Stripe,
> GitHub) but may be a risk for internal flows — review findings in context.
> `ppac` cannot store a "security reviewed" mark; deliver the review as a
> report.

### 9. Environment Governance

Audit environments for sprawl.

```
1. ppac envs → list environments
2. Flag: Developer-SKU environments, environments where the signed-in account
   lacks admin (isAdmin=false)
3. ppac flows ENV --admin per environment → flow count per environment
4. ppac connections --env ENV → connection count per environment
```

### 10. Governance Dashboard

Generate a tenant-wide governance summary — all live-aggregated.

```
1. ppac envs → environment count, group by SKU
2. Per environment: ppac flows ENV --admin
   → total flows, count by state, count by trigger type
3. Per flow (the expensive pass — one ppac flow + ppac runs each):
   → flows with no description (undocumented)
   → flows not in a solution (ALM gap)
   → flows with no recent runs (inactive — archive candidates)
   → connector usage tallies
4. Present the summary as a report.
```

> **The per-flow pass is slow on large tenants** — one `ppac flow` and one
> `ppac runs` call per flow. Warn the user, and offer to scope the dashboard
> to one environment or a flow-name subset. The environment/flow-count
> metrics from list calls are fast; the per-flow detail metrics are not.

---

## What ppac Cannot Do (Be Honest With the User)

| Wanted | Status with ppac |
|---|---|
| Store `businessImpact`, `ownerTeam`, `supportEmail`, `critical` on a flow | Not possible — no metadata store; produce a report instead |
| Tag flows | Not possible — deliver a classification table for the user's own tracker |
| Configure failure-notification rules | Not possible — use Power Automate's built-in alerts or CoE |
| Transfer flow ownership / reassign a governance contact | Not possible — admin center or PowerShell |
| Inventory Power Apps and makers | Not possible — `ppac` operates on flows, runs, connections, connectors |
| Stop / start a flow | Possible — `ppac set-state ... --confirm` |
| Migrate a flow into a solution | Possible — `ppac add-to-solution ... --confirm` |
| Enumerate, read, and score every flow | Possible — live, but one API call per flow (slow on large tenants) |

---

## Related Skills

- `ppac-monitoring` — Health checks, failure rates, inventory (also live-aggregated)
- `ppac` — Foundation skill: CLI setup, command reference, auth
- `ppac-debug` — Deep diagnosis with action-level inputs/outputs
- `ppac-build` — Build and deploy flow definitions
