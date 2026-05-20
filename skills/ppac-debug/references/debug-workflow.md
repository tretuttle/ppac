# ppac — Debug Workflow

End-to-end decision tree for diagnosing Power Automate cloud flow failures
with the `ppac` CLI.

---

## Top-Level Decision Tree

```
Flow is failing
│
├── Flow never starts / no runs appear
│   └── ► Check flow State: ppac flow ENV FLOW → properties.state
│       ├── "Stopped" → flow is disabled; enable with
│       │                ppac set-state ENV FLOW started --confirm
│       └── "Started" + no runs → trigger condition not met (check trigger config)
│
├── Flow run shows "Failed"
│   ├── Step A: ppac run-error ENV FLOW RUN → read error.code + error.message
│   │
│   ├── error.code = "InvalidTemplate"
│   │   └── ► Expression error (null value, wrong type, bad path)
│   │       └── See: Expression Error Workflow below
│   │
│   ├── error.code = "ConnectionAuthorizationFailed"
│   │   └── ► Connection owned by different user; fix in PA designer
│   │
│   ├── error.code = "ActionFailed" + message mentions HTTP
│   │   └── ► See: HTTP Action Workflow below
│   │
│   └── Unknown / generic error
│       └── ► Walk actions backwards (Step B below)
│
└── Flow Succeeds but output is wrong
    └── ► Inspect intermediate actions with ppac run-actions --action
        └── See: Data Quality Workflow below
```

---

## Expression Error Workflow

```
InvalidTemplate error
│
├── 1. Read error.message — identifies the action name and function
│
├── 2. Get flow definition: ppac flow ENV FLOW
│   └── Find that action in definition.actions[action_name].inputs
│       └── Identify what upstream value the expression reads
│
├── 3. ppac run-actions ENV FLOW RUN --action <action BEFORE the failing one>
│   └── Look for null / wrong type in that action's output
│       ├── Null string field → wrap with coalesce(): @coalesce(field, '')
│       ├── Null object → add an empty check condition before the action
│       └── Wrong field name → correct the key (case-sensitive)
│
└── 4. Apply fix: edit the definition file, ppac update --def (dry-run, then
       --confirm), then ppac resubmit-run
```

---

## HTTP Action Workflow

```
ActionFailed on HTTP action
│
├── 1. ppac run-actions ENV FLOW RUN --action <HTTP action>
│   └── Read: outputs.statusCode, outputs.body
│
├── statusCode = 401
│   └── ► Auth header missing or expired OAuth token
│       Check: action inputs.authentication block
│
├── statusCode = 403
│   └── ► Insufficient permission on target resource
│       Check: service principal / user has access
│
├── statusCode = 400
│   └── ► Malformed request body
│       Check: action inputs.body expression; parse errors often in nested JSON
│
├── statusCode = 404
│   └── ► Wrong URL or resource deleted/renamed
│       Check: action inputs.uri expression
│
└── statusCode = 500 / timeout
    └── ► Target system error; retry policy may help
        Add: "retryPolicy": {"type": "Fixed", "count": 3, "interval": "PT10S"}
```

---

## Data Quality Workflow

```
Flow succeeds but output data is wrong
│
├── 1. Identify the first "wrong" output — which action produces it?
│
├── 2. ppac run-actions ENV FLOW RUN --action <that action>
│   └── Compare actual output body vs expected
│
├── Source array has nulls / unexpected values
│   ├── Check the trigger data — ppac run-actions --action <trigger>
│   └── Trace forward action by action until the value corrupts
│
├── Merge/union has wrong values
│   └── Check union argument order:
│       union(NEW, old) = new wins  ✓
│       union(OLD, new) = old wins  ← common bug
│
├── Foreach output missing items
│   ├── Check foreach condition — filter may be too strict
│   └── Check if parallel foreach caused a race condition (add Sequential)
│
└── Date/time values wrong timezone
    └── Use convertTimeZone() — utcNow() is always UTC
```

---

## Walk-Back Analysis (Unknown Failure)

When the error message doesn't clearly name a root cause:

```bash
# 1. Get all action names from the definition
ppac flow <ENV> <FLOW_ID> | jq '.properties.definition.actions | keys'

# 2. Get every action's status for the failed run in one call
ppac run-actions <ENV> <FLOW_ID> <RUN_ID> | jq 'map({actionName, status})'

# 3. Find the boundary between Succeeded and Failed/Skipped.
#    The first Failed action is likely the root cause (unless skipped by design).
#    Then drill in: ppac run-actions ... --action <that action>
```

Actions inside Foreach / Condition branches may appear nested — check the
parent action first to confirm the branch ran at all.

If the flow calls child flows, run `ppac tree ENV FLOW` to map the call graph,
then repeat the walk-back against the child flow's own run history.

---

## Post-Fix Verification Checklist

1. `ppac update` dry-run shows the intended change, then `--confirm` accepts it
2. `ppac resubmit-run ... --confirm` confirms a new run started
3. Wait for run completion (poll `ppac runs ENV FLOW` every 15 s)
4. Confirm the new run `status = "Succeeded"`
5. If the flow has downstream consumers (child flows, emails, SharePoint
   writes), spot-check those too
