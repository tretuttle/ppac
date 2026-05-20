# ppac CLI — Command Reference & Output Catalog

Command reference, output shapes, and behavioral notes for the `ppac` Power
Automate CLI.

> **For exact command names and flags**: run `ppac --help` or
> `ppac <command> --help`. This document covers what `--help` does NOT tell
> you: **output shapes** and **non-obvious behaviors** discovered through real
> usage. If this document disagrees with real CLI output, the CLI wins.

---

## Setup

```
Auth:      Azure CLI cached credentials — run `az login` once
Invoke:    ppac <command> [arguments] [flags]
Output:    JSON by default; add --table on list commands for a compact view
Scope:     default = owned/co-owned flows; --admin = whole tenant (needs admin)
Safety:    mutating commands dry-run unless --confirm is passed
```

No endpoint, no token, no server. `ppac` calls Microsoft's Power Automate REST
APIs directly using the credentials `az login` cached.

---

## Environment & Tenant Discovery

### `ppac envs`

Lists Power Platform environments. Output: JSON array.

```json
[
  {
    "id": "Default-aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa",
    "displayName": "Contoso (default)",
    "sku": "Production",
    "location": "australia",
    "state": "Enabled",
    "isDefault": true,
    "isAdmin": true,
    "isMember": true,
    "createdTime": "2023-08-18T00:41:05Z"
  }
]
```

> Use the `id` value as the `ENV` argument in all other commands.
> `isAdmin` indicates whether the signed-in account can use `--admin` against
> this environment.

---

## Connection Discovery

### `ppac connections [--env ENV]`

Lists connections. Output: wrapper object with a `connections` array.

```json
{
  "connections": [
    {
      "id": "shared-office365-ffffffff-ffff-ffff-ffff-ffffffffffff",
      "displayName": "user@contoso.com",
      "connectorName": "shared_office365",
      "createdBy": "User Name",
      "statuses": [{"status": "Connected"}],
      "createdTime": "2024-03-12T21:23:55.206815Z"
    }
  ],
  "totalCount": 56
}
```

> **Key field**: `id` is the `connectionName` value used in `connectionReferences`.
>
> **Key field**: `connectorName` maps to apiId:
> `"/providers/Microsoft.PowerApps/apis/" + connectorName`
>
> Filter by status: `statuses[0].status == "Connected"`.
>
> Pass `--env ENV` to scope to one environment.

---

## Flow Discovery & Listing

### `ppac flows ENV [--admin]`

Lists flows in an environment. Output: wrapper object with a `flows` array.

```json
{
  "mode": "owner",
  "flows": [
    {
      "id": "cccccccc-cccc-cccc-cccc-cccccccccccc",
      "displayName": "My Flow",
      "state": "Started",
      "triggerType": "Request",
      "triggerKind": "Http",
      "createdTime": "2023-08-18T01:18:17Z",
      "lastModifiedTime": "2023-08-18T12:47:42Z",
      "owners": "<aad-object-id>",
      "definitionAvailable": true
    }
  ],
  "totalCount": 100
}
```

> `id` is a plain UUID — use directly as the `FLOW` argument.
> `mode` indicates the access scope used (`"owner"` or `"admin"`).
> Add `--admin` for tenant-wide scope (needs Power Platform Admin role).
> Add `--table` for a compact name/state/trigger view.

### `ppac flow ENV FLOW [--admin]`

Gets a flow's full definition. Output:

```json
{
  "name": "<flow-guid>",
  "properties": {
    "displayName": "My Flow",
    "state": "Started",
    "definition": {
      "triggers": { "..." },
      "actions": { "..." },
      "parameters": { "..." }
    },
    "connectionReferences": { "..." }
  }
}
```

### `ppac tree ENV FLOW [--admin]`

Prints a flow's parent→child-flow call graph — every child flow it invokes,
recursively. Use `--admin` to resolve child flows owned by other makers.
Useful for understanding orchestration before a change and for tracing a
failure that surfaces in a parent but originates in a child.

### `ppac update ENV FLOW --def FILE.json --confirm`

Updates a flow's definition from a JSON file. Without `--confirm`, prints a
dry-run of the PATCH request and changes nothing.

> Only updates `displayName`, `definition`, and `connectionReferences`.
> **Cannot change flow state** — use `ppac set-state` to start/stop a flow.
> `description` should be included in the definition file.

### `ppac add-to-solution ENV FLOW --solution NAME --confirm`

Migrates a non-solution flow into a solution. Errors if the flow is already in
a solution. Dry-runs without `--confirm`.

---

## Run History & Monitoring

### `ppac runs ENV FLOW [--admin]`

Lists run history, newest first. Output: JSON array.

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

> The run ID field is **`name`** — use this value as the `RUN` argument in
> `run-error`, `run-actions`, `cancel-run`, and `resubmit-run`.

### `ppac run-error ENV FLOW RUN`

Structured error breakdown for a failed run. Output:

```json
{
  "runName": "08584296068667933411438594643CU15",
  "failedActions": [
    {
      "actionName": "Apply_to_each_prepare_workers",
      "status": "Failed",
      "error": {"code": "ActionFailed", "message": "An action failed."},
      "code": "ActionFailed",
      "startTime": "2026-02-25T06:13:52Z",
      "endTime": "2026-02-25T06:15:24Z"
    },
    {
      "actionName": "HTTP_find_AD_User_by_Name",
      "status": "Failed",
      "code": "NotSpecified"
    }
  ],
  "allActions": [
    {"actionName": "Apply_to_each", "status": "Skipped"},
    {"actionName": "Compose_WeekEnd", "status": "Succeeded"},
    {"actionName": "HTTP_find_AD_User_by_Name", "status": "Failed"}
  ]
}
```

> `failedActions` is ordered outer-to-inner — the **last entry is the root
> cause**. Use it as the starting point for diagnosis.

### `ppac run-actions ENV FLOW RUN [--action NAME]`

Per-action inputs and outputs for a run. Output: JSON array of action detail
objects.

```json
[
  {
    "actionName": "Compose_WeekEnd_now",
    "status": "Succeeded",
    "startTime": "2026-02-25T06:13:52Z",
    "endTime": "2026-02-25T06:13:52Z",
    "error": null,
    "inputs": "Mon, 25 Feb 2026 06:13:52 GMT",
    "outputs": "Mon, 25 Feb 2026 06:13:52 GMT"
  }
]
```

> **`--action` is optional but strongly recommended**: omit it to return ALL
> actions in the run; provide it to return a single-element array for that
> action only. Outputs can be very large (50 MB+) for bulk-data actions —
> always scope with `--action`.

---

## Run Control

### `ppac resubmit-run ENV FLOW RUN --confirm`

Resubmits (replays) a flow run using its original trigger payload. Works for
**every trigger type** — Recurrence, SharePoint, connector webhooks, Button,
HTTP. Dry-runs without `--confirm`.

### `ppac cancel-run ENV FLOW RUN --confirm`

Cancels a `Running` flow run. Dry-runs without `--confirm`.

> Do NOT cancel runs waiting for an adaptive card response — status `Running`
> is normal while a Teams card is awaiting user input.

### `ppac trigger ENV FLOW --confirm`

Runs an HTTP-triggered flow. Dry-runs without `--confirm`.

> **Only works for `Request` (HTTP) triggers.** Returns an error for
> Recurrence and other trigger types. `Button`-kind triggers cannot be
> invoked this way.

---

## HTTP Trigger Commands

### `ppac http-schema ENV FLOW`

Returns the flow's HTTP trigger request schema (the JSON shape the trigger
expects). `null` / empty for non-HTTP-triggered flows.

### `ppac trigger-url ENV FLOW`

Returns the flow's HTTP trigger callback URL. `null` for non-HTTP triggers.

> Both pieces of metadata also live inside the flow definition returned by
> `ppac flow ENV FLOW` — under `properties.definition.triggers`.

---

## Flow State Management

### `ppac set-state ENV FLOW started|stopped --confirm`

Starts or stops a flow. Dry-runs without `--confirm`.

```json
{
  "flowName": "dddddddd-dddd-dddd-dddd-dddddddddddd",
  "environmentName": "Default-aaaaaaaa-...",
  "requestedState": "Started",
  "actualState": "Started"
}
```

> **Use this command** — not `ppac update` — to start or stop a flow.
> `ppac update` only changes displayName/definition; the PA API ignores state
> passed through that path.

---

## Connector Inspection

### `ppac connector ENV NAME [--operation OP]`

Describes a connector. Without `--operation`, returns the full Swagger spec
(can be 100-600 KB). With `--operation OP`, returns just that one operation —
**always prefer this** to avoid overflowing context.

```bash
ppac connector <ENV> shared_sharepointonline --operation GetItems
```

---

## Behavioral Notes

Non-obvious behaviors discovered through real usage. These are things
`--help` cannot tell you.

### `ppac run-actions`
- `--action` is optional: omit to get all actions, provide to get one. This
  changes the response from N elements to 1 element (still an array).
- Outputs can be 50 MB+ for bulk-data actions — always scope with `--action`.

### `ppac update`
- Only updates displayName, definition, and connectionReferences.
- **Cannot change flow state.** Use `ppac set-state` to start/stop a flow.
- A flow definition that uses `OpenApiConnection` actions must include a
  `connectionReferences` block — see connection-references.md.

### `ppac trigger`
- **Only works for HTTP Request triggers.** Returns an error for Recurrence,
  connector, and other trigger types.
- For testing a non-HTTP flow, use `ppac resubmit-run` instead — it replays a
  prior run for any trigger type.

### `ppac runs`
- The run ID field is `name`, not `runName`. Use it as the `RUN` argument.
- Runs are returned newest-first.

### Teams `PostMessageToConversation` (when building definitions)
- **"Chat with Flow bot"**: `body/recipient` = `"user@domain.com;"` (string
  with trailing semicolon).
- **"Channel"**: `body/recipient` = `{"groupId": "...", "channelId": "..."}`
  (object).
- `poster`: `"Flow bot"` for the Workflows bot identity, `"User"` for user
  identity.

### `ppac connections`
- `id` is the value you need for `connectionName` in `connectionReferences`.
- `connectorName` maps to apiId: `"/providers/Microsoft.PowerApps/apis/" + connectorName`.

### Tenant scope
- Read commands default to flows the signed-in user owns or co-owns.
- `--admin` switches to tenant-wide scope and requires the Power Platform
  Administrator role. Without it, `--admin` calls return a permissions error.

### Not yet implemented
- `ppac dyn-options` / `ppac dyn-props` (connector dynamic-option resolution)
  are on the roadmap and not yet available.
