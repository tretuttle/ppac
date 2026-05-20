---
name: ppac-build
description: >-
  Build, scaffold, and deploy Power Automate cloud flows using the ppac CLI.
  Your agent constructs flow definitions, wires connections, deploys, and tests
  — all via the ppac command line without opening the portal.
  Load this skill when asked to: create a flow, build a new flow,
  deploy a flow definition, scaffold a Power Automate workflow, construct a flow
  JSON, update an existing flow's actions, patch a flow definition, add actions
  to a flow, wire up connections, or generate a workflow definition from scratch.
---

# Build & Deploy Power Automate Cloud Flows with ppac

Step-by-step guide for constructing and deploying Power Automate cloud flows
programmatically through the `ppac` CLI.

**Prerequisite**: `az login` must have been run so `ppac` can authenticate.
See the `ppac` foundation skill for CLI setup.

---

## Source of Truth

> **Run `ppac <command> --help` first** to confirm command names and flags.
> This skill covers output shapes, behavioral notes, and build patterns —
> things `--help` cannot tell you. If this document disagrees with real CLI
> output, the CLI wins.

---

## How ppac Works Here

`ppac` is a shell command. Read commands (`ppac flows`, `ppac flow`,
`ppac connections`) are always safe. The mutating command used to deploy a
flow — `ppac update` — prints a dry-run of the request and changes nothing
unless `--confirm` is passed. Output is JSON; add `--table` on list commands
for a compact view.

A flow definition is built as a JSON file on disk and deployed with
`ppac update ENV FLOW --def FILE.json --confirm`.

```
ENV  — environment ID, e.g. Default-xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx
FLOW — flow UUID
```

---

## Step 1 — Safety Check: Does the Flow Already Exist?

Always look before you build to avoid duplicates:

```bash
ppac flows <ENV> --table
```

Scan the table for a flow whose name matches what you intend to build. If one
exists, modify it rather than creating a new one — fetch its definition:

```bash
ppac flow <ENV> <FLOW_ID> > flow-current.json
```

If no match exists, build from scratch (Step 3).

---

## Step 2 — Obtain Connection References

Every connector action needs a `connectionName` that points to a key in the
flow's `connectionReferences` map. That key links to an authenticated
connection in the environment.

> **MANDATORY**: You MUST run `ppac connections` first — do NOT ask the user
> for connection names or GUIDs. The CLI returns the exact values you need.
> Only prompt the user if the CLI confirms that required connections are
> missing.

### 2a — Always run `ppac connections` first

```bash
ppac connections --env <ENV>
```

Filter the `connections` array to entries where `statuses[0].status` is
`"Connected"` (authenticated). Build a lookup of `connectorName` → `id` (the
connection GUID).

### 2b — Determine which connectors the flow needs

Based on the flow you are building, identify which connectors are required.
Common connector API names:

| Connector | API name |
|---|---|
| SharePoint | `shared_sharepointonline` |
| Outlook / Office 365 | `shared_office365` |
| Teams | `shared_teams` |
| Approvals | `shared_approvals` |
| OneDrive for Business | `shared_onedriveforbusiness` |
| Excel Online (Business) | `shared_excelonlinebusiness` |
| Dataverse | `shared_commondataserviceforapps` |
| Microsoft Forms | `shared_microsoftforms` |

> **Flows that need NO connections** (e.g. Recurrence + Compose + HTTP only)
> can skip the rest of Step 2 — omit `connectionReferences` from the definition.

### 2c — If connections are missing, guide the user

If a connector the flow needs has no `Connected` connection in
`ppac connections` output, **STOP**. Connections require OAuth consent in a
browser — no CLI can create them. Tell the user:

1. Open https://make.powerautomate.com/connections
2. Select the correct environment from the top-right picker
3. Click "+ New connection" for each missing connector
4. Sign in and authorize when prompted
5. Tell you when done — you will re-run `ppac connections` and continue

Do NOT proceed to Step 3 until the user confirms.

### 2d — Build the connectionReferences block

Only after 2c confirms no missing connectors. For each required connector:

```json
"shared_sharepointonline": {
  "connectionName": "<the GUID from ppac connections>",
  "source": "Invoker",
  "id": "/providers/Microsoft.PowerApps/apis/shared_sharepointonline"
}
```

> **IMPORTANT — `host.connectionName` in actions**: When building actions in
> Step 3, set `host.connectionName` to the **key** from this map (e.g.
> `shared_teams`), NOT the connection GUID. The GUID only goes inside the
> `connectionReferences` entry. The engine matches the action's
> `host.connectionName` to the key to find the right connection.

> **Alternative** — if a flow already uses the same connectors, copy its
> `connectionReferences` block:
> ```bash
> ppac flow <ENV> <EXISTING_FLOW_ID> | jq '.properties.connectionReferences'
> ```

See the `ppac` foundation skill's **connection-references.md** reference for
the full connection reference structure.

---

## Step 3 — Build the Flow Definition

Construct the definition object and write it to a JSON file. See
[flow-schema.md](references/flow-schema.md) for the full schema and these
action pattern references for copy-paste templates:

- [action-patterns-core.md](references/action-patterns-core.md) — Variables, control flow, expressions
- [action-patterns-data.md](references/action-patterns-data.md) — Array transforms, HTTP, parsing
- [action-patterns-connectors.md](references/action-patterns-connectors.md) — SharePoint, Outlook, Teams, Approvals

The file passed to `ppac update --def` contains the flow's `properties` block —
`definition`, `connectionReferences`, `displayName`, and `description`:

```json
{
  "properties": {
    "displayName": "Overdue Invoice Notifications",
    "description": "Weekly SharePoint → Teams notification flow",
    "definition": {
      "$schema": "https://schema.management.azure.com/providers/Microsoft.Logic/schemas/2016-06-01/workflowdefinition.json#",
      "contentVersion": "1.0.0.0",
      "triggers": { "...": "see trigger-types.md / build-patterns.md" },
      "actions": { "...": "see action-patterns-*.md / build-patterns.md" }
    },
    "connectionReferences": { "...": "from Step 2" }
  }
}
```

> See [build-patterns.md](references/build-patterns.md) for complete,
> ready-to-use flow definitions covering Recurrence+SharePoint+Teams, HTTP
> triggers, and more.

---

## Step 3a — Resolving Dynamic Connector Values

Some action inputs need a value picked from a connector dropdown (e.g. a
SharePoint list ID, a Dataverse table name, a user's Azure AD UPN). Resolving
these programmatically would use `ppac dyn-options` / `ppac dyn-props`.

> **(`ppac dyn-options`/`dyn-props` are on the roadmap — not yet available.)**
> Until then, obtain these values another way: read them from an existing flow
> that already uses the same list/table (`ppac flow ENV FLOW`), or ask the
> user for the GUID/UPN. Hardcode the resolved value into the action's
> `parameters` block.

### AadGraph user-picker note

For Outlook actions like `GetEmailsV3` (parameters `mailboxAddress`, `to`,
`cc`, `from`), the Power Automate designer's listEnum uses
`builtInOperation:AadGraph.GetUsers` — which is broken and unreliable. When you
need an AAD user's email for one of these parameters, resolve it from an
existing flow or from the user directly rather than relying on the AadGraph
picker. The working alternative for resolving AAD users is
`shared_office365users.SearchUserV2` (returns the same user shape
`{value: [{id, displayName, mail, userPrincipalName, ...}]}`).

---

## Step 4 — Deploy (Create or Update)

`ppac update` deploys a definition file to a flow.

```bash
# Dry-run first — prints the request, changes nothing
ppac update <ENV> <FLOW_ID> --def flow-definition.json

# Deploy for real
ppac update <ENV> <FLOW_ID> --def flow-definition.json --confirm
```

Always run the dry-run first to confirm the request looks right, then re-run
with `--confirm`.

> `description` should be present in the definition file for both new flows
> and updates.

### Common deployment errors

| Error message (contains) | Cause | Fix |
|---|---|---|
| `missing from connectionReferences` | An action's `host.connectionName` references a key that doesn't exist in the `connectionReferences` map | Ensure `host.connectionName` uses the **key** from `connectionReferences` (e.g. `shared_teams`), not the raw GUID |
| `ConnectionAuthorizationFailed` / 403 | The connection GUID belongs to another user or is not authorized | Re-run `ppac connections` and use a connection owned by the signed-in user |
| `InvalidTemplate` / `InvalidDefinition` | Syntax error in the definition JSON | Check `runAfter` chains, expression syntax, and action type spelling |
| `ConnectionNotConfigured` | A connector action exists but the connection GUID is invalid or expired | Re-check `ppac connections` for a fresh GUID |

---

## Step 5 — Verify the Deployment

```bash
ppac flow <ENV> <FLOW_ID> | jq '{state: .properties.state, actions: (.properties.definition.actions | keys)}'
```

Confirm `state` is `"Started"` and the actions you added are present. If state
is `"Stopped"`, use `ppac set-state` (NOT `ppac update`) to start it:

```bash
ppac set-state <ENV> <FLOW_ID> started --confirm
```

---

## Step 6 — Test the Flow

> **MANDATORY**: Before triggering any test run, **ask the user for
> confirmation**. Running a flow has real side effects — it may send emails,
> post Teams messages, write to SharePoint, start approvals, or call external
> APIs. Explain what the flow will do and wait for explicit approval before
> running `ppac trigger --confirm` or `ppac resubmit-run --confirm`.

### Updated flows (have prior runs) — ANY trigger type

> **Use `ppac resubmit-run` first.** It works for EVERY trigger type —
> Recurrence, SharePoint, connector webhooks, Button, and HTTP. It replays the
> original trigger payload. Do NOT ask the user to manually trigger the flow
> or wait for the next scheduled run.

```bash
# Get the most recent run ID
ppac runs <ENV> <FLOW_ID> --table
# Resubmit it — works for Recurrence, SharePoint, connector triggers, not just HTTP
ppac resubmit-run <ENV> <FLOW_ID> <RUN_ID> --confirm
```

### HTTP-triggered flows — custom test payload

Use `ppac trigger` only when you need to send a **different** payload than the
original run. For verifying a fix, `ppac resubmit-run` is better because it
uses the exact data that caused the failure.

```bash
# Read the request schema the trigger expects
ppac http-schema <ENV> <FLOW_ID>
# Run it
ppac trigger <ENV> <FLOW_ID> --confirm
```

### Brand-new non-HTTP flows (Recurrence, connector triggers, etc.)

A brand-new Recurrence or connector-triggered flow has **no prior runs** to
resubmit and no HTTP endpoint to call. This is the ONLY scenario where you
need the temporary HTTP trigger approach: deploy with a temporary HTTP
trigger, test the actions, then swap to the production trigger.

#### 6a — Save the real trigger, deploy with a temporary HTTP trigger

Save the production trigger you built in Step 3, then replace `triggers` in
the definition file with a temporary HTTP trigger:

```json
"triggers": {
  "manual": {
    "type": "Request",
    "kind": "Http",
    "inputs": { "schema": {} }
  }
}
```

Deploy with the temp trigger:

```bash
ppac update <ENV> <FLOW_ID> --def flow-temp-trigger.json --confirm
```

#### 6b — Fire the flow and check the result

```bash
ppac trigger <ENV> <FLOW_ID> --confirm
# Wait ~15 s, then check the run
ppac runs <ENV> <FLOW_ID> --table
```

If the run failed, get the root cause:

```bash
ppac run-error <ENV> <FLOW_ID> <RUN_ID>
```

The last entry in `failedActions` is the root cause. Debug and fix the
definition before proceeding — see the `ppac-debug` skill for the full
diagnosis workflow.

#### 6c — Swap to the production trigger

Once the test run succeeds, restore the production `triggers` block in the
definition file and re-deploy:

```bash
ppac update <ENV> <FLOW_ID> --def flow-definition.json --confirm
```

> **Why this works**: The trigger is just the entry point — the actions are
> identical regardless of how the flow starts. Testing via HTTP trigger
> exercises all the same Compose, SharePoint, Teams, etc. actions.
>
> **Connector triggers** (e.g. "When an item is created in SharePoint"):
> If actions reference `triggerBody()` or `triggerOutputs()`, the temporary
> HTTP trigger run won't have that data. Validate connector-trigger actions
> against a real prior run with `ppac resubmit-run` once one exists.

---

## Gotchas

| Mistake | Consequence | Prevention |
|---|---|---|
| Missing `connectionReferences` in the definition | 400 "Supply connectionReferences" | Always run `ppac connections` first |
| `"operationOptions"` missing on Foreach | Parallel execution, race conditions on writes | Always add `"Sequential"` |
| `union(old_data, new_data)` | Old values override new (first-wins) | Use `union(new_data, old_data)` |
| `split()` on potentially-null string | `InvalidTemplate` crash | Wrap with `coalesce(field, '')` |
| Deploying without a dry-run first | Surprised by what the request changed | Run `ppac update` once without `--confirm` to preview |
| Flow deployed but state is "Stopped" | Flow won't run on schedule | Run `ppac set-state ENV FLOW started --confirm` — do **not** use `ppac update` for state changes |
| Teams "Chat with Flow bot" recipient as object | 400 `GraphUserDetailNotFound` | Use plain string with trailing semicolon (see below) |

### Teams `PostMessageToConversation` — Recipient Formats

The `body/recipient` parameter format depends on the `location` value:

| Location | `body/recipient` format | Example |
|---|---|---|
| **Chat with Flow bot** | Plain email string with **trailing semicolon** | `"user@contoso.com;"` |
| **Channel** | Object with `groupId` and `channelId` | `{"groupId": "...", "channelId": "..."}` |

> **Common mistake**: passing `{"to": "user@contoso.com"}` for "Chat with Flow
> bot" returns a 400 `GraphUserDetailNotFound` error. The API expects a plain
> string.

---

## Reference Files

- [flow-schema.md](references/flow-schema.md) — Full flow definition JSON schema
- [trigger-types.md](references/trigger-types.md) — Trigger type templates
- [action-patterns-core.md](references/action-patterns-core.md) — Variables, control flow, expressions
- [action-patterns-data.md](references/action-patterns-data.md) — Array transforms, HTTP, parsing
- [action-patterns-connectors.md](references/action-patterns-connectors.md) — SharePoint, Outlook, Teams, Approvals
- [build-patterns.md](references/build-patterns.md) — Complete flow definition templates (Recurrence+SP+Teams, HTTP trigger)

## Related Skills

- `ppac` — Foundation skill: CLI setup, command reference, auth
- `ppac-debug` — Debug failing flows after deployment
