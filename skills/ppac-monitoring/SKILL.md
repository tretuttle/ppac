---
name: ppac-monitoring
description: >-
  Tenant-wide Power Automate cloud flow health monitoring, failure rate
  analytics, and asset inventory using the ppac CLI. Load this skill for
  tenant-wide aggregated views — not for listing flows in a single environment
  or debugging a specific run (use the ppac or ppac-debug skills for those).
  Load when asked to: monitor tenant health, get aggregated failure rates over
  a time window, review tenant-wide error trends, inventory all flows in the
  tenant, or run a tenant-wide health overview.
---

# Power Automate Cloud Flow Monitoring with ppac

Monitor flow health, track failure rates, and inventory tenant assets by
aggregating **live** data from the `ppac` CLI.

**Prerequisite**: `az login` must have been run. Tenant-wide monitoring needs
the **Power Platform Administrator** role on the signed-in account so `--admin`
works. See the `ppac` foundation skill for CLI setup.

---

## How Monitoring Works — Live Aggregation, No Cache

**There is no cached store.** Earlier tooling kept a daily-scanned cache;
`ppac` does not. Every monitoring number in this skill is computed **live** by
calling the Power Automate APIs at the moment you ask:

1. Enumerate every flow in an environment: `ppac flows ENV --admin`
2. For each flow, pull its run history: `ppac runs ENV FLOW --admin`
3. Compute failure rates, health status, and inventory **on the fly** from
   that data.

**Implications:**

- Data is always current — no staleness, no "last scanned" lag.
- **Large tenants are slower.** A tenant with hundreds of flows means hundreds
  of `ppac runs` calls. Expect a tenant-wide health sweep to take minutes, not
  seconds. Scope to one environment, or to a subset of flows, when you can.
- There is no precomputed `runPeriodFailRate` field — you derive failure rate
  by counting statuses in the `ppac runs` output yourself.

> **Run `ppac <command> --help`** to confirm command names and flags. This
> skill covers aggregation patterns and what to compute — things `--help`
> cannot tell you. If this document disagrees with real CLI output, the CLI
> wins.

---

## Commands Used

| Command | Purpose |
|---|---|
| `ppac envs` | List environments to sweep |
| `ppac flows ENV --admin` | Enumerate every flow in an environment (tenant-wide) |
| `ppac flow ENV FLOW --admin` | Full definition for one flow (owners, trigger, connections) |
| `ppac runs ENV FLOW --admin` | Run history for one flow — the basis for all failure-rate math |
| `ppac run-error ENV FLOW RUN` | Per-run error detail for failed runs |
| `ppac connections [--env ENV]` | Connection inventory |
| `ppac set-state ENV FLOW started\|stopped --confirm` | Start/stop a flow (mutating) |

> All read commands above are safe. `ppac set-state` is mutating — it dry-runs
> unless `--confirm` is passed.

---

## Computing Failure Rate Live

For one flow, failure rate is derived from its run history:

```bash
ppac runs <ENV> <FLOW_ID> --admin | jq '
  { total: length,
    failed: (map(select(.status == "Failed")) | length),
    failRate: ((map(select(.status == "Failed")) | length) / (length // 1)) }'
```

`ppac runs` returns runs newest-first. To compute a rate over a **time
window** (e.g. last 30 days), filter the array on `startTime` before counting:

```bash
ppac runs <ENV> <FLOW_ID> --admin | jq --arg since "2026-04-20T00:00:00Z" '
  map(select(.startTime >= $since)) |
  { total: length, failed: (map(select(.status == "Failed")) | length) }'
```

> There is no server-side window parameter. Pull the run history and filter by
> `startTime` client-side. For a flow that runs every 5 minutes, 24h of
> coverage is ~288 runs — make sure `ppac runs` returns enough history (it
> lists recent runs newest-first; request more if the CLI paginates).

---

## Tenant-Wide Health Sweep

To compute tenant-wide health you must loop. The general shape:

```
1. ppac envs                          → list environments
2. For each environment:
   ppac flows ENV --admin             → every flow in that environment
   For each flow:
     ppac runs ENV FLOW --admin       → run history
     compute total / failed / failRate from the statuses
3. Aggregate across all flows
```

A shell sketch for one environment:

```bash
ENV="Default-xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx"
ppac flows "$ENV" --admin | jq -r '.flows[].id' | while read -r FLOW; do
  STATS=$(ppac runs "$ENV" "$FLOW" --admin | jq -c '
    { total: length, failed: (map(select(.status=="Failed")) | length) }')
  echo "$FLOW $STATS"
done
```

> **This is the slow part.** One `ppac runs` call per flow. For a 500-flow
> tenant that is 500 API round-trips. Tell the user up front that a full sweep
> will take a few minutes, and offer to scope it (one environment, or only
> flows whose name matches a pattern) if they want it faster.

---

## Read-Live, Act-Live

| Question | How |
|---|---|
| How many flows are failing? | Sweep `ppac flows --admin` + `ppac runs` per flow, count `failRate > 0` |
| What's the fail rate over 30 days? | `ppac runs`, filter by `startTime`, count Failed / total |
| Show error history for a flow | `ppac runs ENV FLOW`, then `ppac run-error` on each Failed run |
| Who built this flow? | `ppac flow ENV FLOW --admin` → `properties` owner fields |
| Read the full flow definition | `ppac flow ENV FLOW --admin` |
| Inspect action inputs/outputs from a run | `ppac run-actions ENV FLOW RUN --action NAME` |
| Resubmit a failed run | `ppac resubmit-run ENV FLOW RUN --confirm` |
| Start / stop a flow | `ppac set-state ENV FLOW started\|stopped --confirm` |

> For deep diagnosis of a single failing run, hand off to the `ppac-debug`
> skill. This skill is for the tenant-wide aggregate view.

---

## Run Record Shape

`ppac runs ENV FLOW` returns a JSON array, newest-first:

```json
[{
  "name": "<run-id>",
  "status": "Succeeded|Failed|Running|Cancelled",
  "startTime": "2026-02-25T06:13:38Z",
  "endTime": "2026-02-25T06:14:02Z",
  "triggerName": "Recurrence",
  "error": null
}]
```

Compute duration as `endTime - startTime`. Compute failure rate as
`count(status=="Failed") / count(all)`. There are no precomputed aggregate
fields — everything is derived from this array.

`ppac flows ENV` returns flow records with `id`, `displayName`, `state`,
`triggerType`, `triggerKind`, `createdTime`, `lastModifiedTime`, `owners`.

---

## Common Workflows

### Find unhealthy flows

```
1. ppac flows ENV --admin
2. For each flow: ppac runs ENV FLOW --admin
3. Compute failRate; flag flows where failRate > 0.1 AND total >= 5
4. Sort by failRate descending
5. For each unhealthy flow: ppac run-error on its recent Failed runs
```

### Check a specific flow's health

```
1. ppac runs ENV FLOW --admin → compute total, failed, failRate
2. Filter by startTime for a specific window if needed
3. ppac run-error ENV FLOW RUN on each Failed run for the error detail
4. If deeper diagnosis is needed → hand off to ppac-debug
```

### Daily health check

```
1. ppac flows ENV --admin
2. For each flow: ppac runs ENV FLOW --admin
   - Flag flows with failRate > 0.2 over the last 24h AND total >= 3
   - Flag flows with state="Stopped" (may indicate auto-suspension)
3. For critical failures → ppac run-error for the error detail
```

### Inventory

```
1. ppac envs → environment count, SKUs, locations
2. ppac flows ENV --admin per environment → flow count by state, trigger type
3. ppac connections --env ENV → connection count per environment
```

> Inventory of Power Apps and makers is not available via `ppac` — it operates
> on flows, runs, connections, and connectors. For an apps/makers inventory,
> the user needs the Power Platform admin center.

---

## Related Skills

- `ppac` — Foundation skill: CLI setup, command reference, auth
- `ppac-debug` — Deep diagnosis with action-level inputs/outputs
- `ppac-build` — Build and deploy flow definitions
- `ppac-governance` — Governance review, classification, archive scoring (also live-aggregated)
