---
name: ppac-debug
description: >-
  Debug failing Power Automate cloud flows using the ppac CLI.
  The Graph API only shows top-level status codes. This skill gives your agent
  action-level inputs and outputs to find the actual root cause.
  Load this skill when asked to: debug a flow, investigate a failed run, why is
  this flow failing, inspect action outputs, find the root cause of a flow error,
  fix a broken Power Automate flow, diagnose a timeout, trace a DynamicOperationRequestFailure,
  check connector auth errors, read error details from a run, or troubleshoot
  expression failures.
---

# Power Automate Cloud Flow Debugging with ppac

A step-by-step diagnostic process for investigating failing Power Automate
cloud flows through the `ppac` CLI.

**Prerequisite**: `az login` must have been run so `ppac` can authenticate.
See the `ppac` foundation skill for CLI setup.

---

## Source of Truth

> **Run `ppac <command> --help` first** to confirm command names and flags.
> This skill covers output shapes, behavioral notes, and diagnostic patterns —
> things `--help` cannot tell you. If this document disagrees with real CLI
> output, the CLI wins.

---

## How ppac Works Here

`ppac` is a shell command. Every command used in this skill — `ppac flows`,
`ppac flow`, `ppac runs`, `ppac run-error`, `ppac run-actions`, `ppac tree` —
is a read command with no side effects, safe to run freely. Output is JSON;
add `--table` on list commands for a compact view. The fix step uses
`ppac update`, which dry-runs unless `--confirm` is passed.

```
ENV  — environment ID, e.g. Default-xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx
FLOW — flow UUID
RUN  — run ID (the `name` field from `ppac runs`)
```

---

## Step 1 — Locate the Flow

```bash
ppac flows <ENV> --table
```

Find the target flow in the table and note its `id` (the `FLOW` argument).
If the flow is owned by someone else, add `--admin` (needs Power Platform
Admin role).

---

## Step 2 — Find the Failing Run

```bash
ppac runs <ENV> <FLOW_ID> --table
```

Runs are newest-first. Find the run with `status: Failed` and note its `name` —
that is the `RUN` argument for the next steps.

---

## Step 3 — Get the Top-Level Error

> **CRITICAL**: `ppac run-error` tells you **which** action failed.
> `ppac run-actions` tells you **why**. You must run BOTH. Never stop at the
> error alone — error codes like `ActionFailed`, `NotSpecified`, and
> `InternalServerError` are generic wrappers. The actual root cause (wrong
> field, null value, HTTP 500 body, stack trace) is only visible in the
> action's inputs and outputs.

```bash
ppac run-error <ENV> <FLOW_ID> <RUN_ID>
```

Output has `failedActions` (ordered outer-to-inner — the **last entry is the
root cause**) and `allActions` (every action's status — useful for spotting
what was Skipped). See common-errors.md to decode the error code.

---

## Step 4 — Inspect the Failing Action's Inputs and Outputs

> **This is the most important step.** `ppac run-error` only gives you a
> generic error code. The actual error detail — HTTP status codes, response
> bodies, stack traces, null values — lives in the action's runtime inputs
> and outputs. **Always inspect the failing action immediately after
> identifying it.**

```bash
ppac run-actions <ENV> <FLOW_ID> <RUN_ID> --action <ROOT_ACTION_NAME>
```

This returns a single-element array with the action's `status`, `inputs`,
`outputs`, and `error`. Read:

- **For HTTP actions** — the real error is in `outputs.statusCode` and
  `outputs.body`. Error bodies are often nested JSON strings — parse them.
- **For expression errors** — the error is in the `error` field.
- **`inputs`** — shows what expression / URL / body was actually used.

### What the action outputs reveal (that error codes don't)

| Error code from `ppac run-error` | What `ppac run-actions` reveals |
|---|---|
| `ActionFailed` | Which nested action actually failed and its HTTP response |
| `NotSpecified` | The HTTP status code + response body with the real error |
| `InternalServerError` | The server's error message, stack trace, or API error JSON |
| `InvalidTemplate` | The exact expression that failed and the null/wrong-type value |
| `BadRequest` | The request body that was sent and why the server rejected it |

### Example: HTTP action returning 500

```
Error code: "InternalServerError" ← this tells you nothing

Action outputs reveal:
  HTTP 500
  body: {"error": "Cannot read properties of undefined (reading 'toLowerCase')
    at getClientParamsFromConnectionString (storage.js:20)"}
  ← THIS tells you the Azure Function crashed because a connection string is undefined
```

### Example: Expression error on null

```
Error code: "BadRequest" ← generic

Action outputs reveal:
  inputs: "body('HTTP_GetTokenFromStore')?['token']?['access_token']"
  outputs: ""   ← empty string, the path resolved to null
  ← THIS tells you the response shape changed — token is at body.access_token, not body.token.access_token
```

---

## Step 5 — Read the Flow Definition

```bash
ppac flow <ENV> <FLOW_ID> | jq '.properties.definition.actions | keys'
```

Find the failing action in the definition. Inspect its `inputs` expression
to understand what data it expects.

---

## Step 6 — Walk Back from the Failure

When the failing action's inputs reference upstream actions, inspect those
too. Walk backward through the chain until you find the source of the bad
data:

```bash
ppac run-actions <ENV> <FLOW_ID> <RUN_ID> --action Compose_WeekEnd
ppac run-actions <ENV> <FLOW_ID> <RUN_ID> --action HTTP_Get_Data
```

> **Tip**: Omit `--action` to get ALL actions in a single call — useful when
> you're not sure which upstream action produced the bad data. But the
> response can be very large (50 MB+ for array-processing flows); prefer
> targeted `--action` calls when you can.

### Tracing into child flows

If the failing flow calls child flows (via an HTTP call to a child's trigger,
or a "Run a Child Flow" action), a failure surfacing in the parent may
actually originate in a child. Map the orchestration first:

```bash
ppac tree <ENV> <FLOW_ID>
```

`ppac tree` prints the parent→child call graph. Once you identify the child
flow involved, repeat Steps 2-6 against that child flow's own run history.

---

## Step 7 — Pinpoint the Root Cause

### Expression Errors (e.g. `split` on null)
If the error mentions `InvalidTemplate` or a function name:
1. Find the action in the definition
2. Check what upstream action/expression it reads
3. **Inspect that upstream action's output** with `ppac run-actions --action`
   for null / missing fields

### Wrong Field Path
Expression `triggerBody()?['fieldName']` returns null → `fieldName` is wrong.
**Inspect the trigger output** to see the actual field names:

```bash
ppac run-actions <ENV> <FLOW_ID> <RUN_ID> --action <trigger-action-name>
```

### HTTP Actions Returning Errors
The error code says `InternalServerError` or `NotSpecified` — **always inspect
the action outputs** to get the actual HTTP status and response body:

```bash
ppac run-actions <ENV> <FLOW_ID> <RUN_ID> --action HTTP_Get_Data
```

### Connection / Auth Failures
Look for `ConnectionAuthorizationFailed` — the connection owner must match the
service account running the flow. Cannot fix via the CLI; fix in the PA
designer.

### Outlook user-picker failures (`DynamicListValuesUndefinedOrInvalid`)
Outlook actions like `GetEmailsV3` use parameters (`mailboxAddress`, `to`,
`cc`, `from`) whose dropdown is backed by `builtInOperation:AadGraph.GetUsers`
— broken at the PA listEnum layer, always returns
`DynamicListValuesUndefinedOrInvalid`. This shows up when an agent rebuilds or
modifies an Outlook action. **Don't fix it by retrying AadGraph** — resolve
the user a different way and hardcode the email, or use
`shared_office365users.SearchUserV2` (returns the same AAD user shape).
See the `ppac-build` skill, **Step 3a — Resolving Dynamic Connector Values**.

---

## Step 8 — Apply the Fix

For expression/data issues, edit the flow's definition file and re-deploy:

```bash
# 1. Pull the current definition
ppac flow <ENV> <FLOW_ID> > flow-fix.json

# 2. Edit flow-fix.json — e.g. fix split on potentially-null Name:
#    "Compose_Names" inputs → "@coalesce(item()?['Name'], 'Unknown')"

# 3. Dry-run the update (prints the request, changes nothing)
ppac update <ENV> <FLOW_ID> --def flow-fix.json

# 4. Deploy for real once the dry-run looks right
ppac update <ENV> <FLOW_ID> --def flow-fix.json --confirm
```

> Always dry-run `ppac update` (no `--confirm`) first to confirm the request
> looks correct before committing the change.

---

## Step 9 — Verify the Fix

> **Use `ppac resubmit-run` to test ANY flow — not just HTTP triggers.**
> `ppac resubmit-run` replays a previous run using its original trigger
> payload. This works for **every trigger type**: Recurrence, SharePoint
> "When an item is created", connector webhooks, Button triggers, and HTTP
> triggers. You do NOT need to ask the user to manually trigger the flow or
> wait for the next scheduled run.
>
> The only case where resubmit is not available is a **brand-new flow that
> has never run** — it has no prior run to replay.

```bash
# Resubmit the failed run — works for ANY trigger type
ppac resubmit-run <ENV> <FLOW_ID> <RUN_ID> --confirm

# Wait ~30 s, then check the new run
ppac runs <ENV> <FLOW_ID> --table
```

A new run with `status: Succeeded` means the fix worked.

### When to use resubmit-run vs trigger

| Scenario | Use | Why |
|---|---|---|
| **Testing a fix** on any flow | `ppac resubmit-run` | Replays the exact trigger payload that caused the failure — best way to verify |
| Recurrence / scheduled flow | `ppac resubmit-run` | Cannot be triggered on demand any other way |
| SharePoint / connector trigger | `ppac resubmit-run` | Cannot be triggered without creating a real SP item |
| HTTP trigger with **custom** test payload | `ppac trigger` | When you need to send different data than the original run |
| Brand-new flow, never run | `ppac trigger` (HTTP only) | No prior run exists to resubmit |

### Testing HTTP-Triggered Flows with custom payloads

For flows with a `Request` (HTTP) trigger, use `ppac trigger` when you need a
**different** payload than the original run. First inspect what the trigger
expects:

```bash
ppac http-schema <ENV> <FLOW_ID>
ppac trigger <ENV> <FLOW_ID> --confirm
```

> `ppac trigger` only works for flows with a `Request` (HTTP) trigger type.

---

## Quick-Reference Diagnostic Decision Tree

| Symptom | First Command | Then ALWAYS Run | What to Look For |
|---|---|---|---|
| Flow shows as Failed | `ppac run-error` | `ppac run-actions --action <failing>` | HTTP status + response body in `outputs` |
| Error code is generic (`ActionFailed`, `NotSpecified`) | — | `ppac run-actions --action <failing>` | The `outputs.body` contains the real error message, stack trace, or API error |
| HTTP action returns 500 | — | `ppac run-actions --action <http>` | `outputs.statusCode` + `outputs.body` with server error detail |
| Expression crash | — | `ppac run-actions --action <prior>` | null / wrong-type fields in output body |
| Flow never starts | `ppac flow` | — | check `properties.state` = "Started" |
| Action returns wrong data | `ppac run-actions --action <action>` | — | actual output body vs expected |
| Failure may be in a child flow | `ppac tree` | repeat diagnosis on the child | child flow's own runs/errors |
| Fix applied but still fails | `ppac runs` after resubmit | — | new run `status` field |

> **Rule: never diagnose from error codes alone.** `ppac run-error`
> identifies the failing action. `ppac run-actions` reveals the actual cause.
> Always run both.

---

## Reference Files

- [common-errors.md](references/common-errors.md) — Error codes, likely causes, and fixes
- [debug-workflow.md](references/debug-workflow.md) — Full decision tree for complex failures

## Related Skills

- `ppac` — Foundation skill: CLI setup, command reference, auth
- `ppac-build` — Build and deploy new flows
