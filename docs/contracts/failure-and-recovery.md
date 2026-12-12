# Failure and recovery contract

## Operation outcomes

Every attempted operation MUST end in exactly one reported outcome for that attempt. A later retry creates another outcome and MUST NOT erase the first.

| Outcome | Meaning | Retry and required observation | Evidence and authorization | Preservation and human intervention |
| --- | --- | --- | --- | --- |
| `REFUSED` | The request is prohibited or conflicts with an established identity, transition, policy, confirmed policy violation, or explicit denial. No side effect is expected. | Retry only after the request or established condition materially changes. Re-observe the refused condition. | Prior evidence remains historical. Authorization is denied or inapplicable and MUST be newly established where required. | Preserve all data. Human intervention is required when denial, scope, policy, or risk acceptance must change. |
| `BLOCKED` | A required prerequisite, identity observation, tool, evidence item, or authorization is missing or stale. No side effect is expected. | Retry after satisfying and freshly observing the prerequisite. | Existing unaffected evidence MAY remain valid; missing/stale evidence cannot support the retry. Existing authority MAY remain valid only if its subject and conditions did not change. | Preserve all data. Human intervention is required only when the missing prerequisite is a human decision or cannot be obtained safely. |
| `FAILED` | Execution was attempted and a verified negative result occurred, with no side effect beyond the documented failure boundary or with all state conclusively observed. | Retry MAY occur after cause correction and fresh preconditions. | Record the actual failure. Evidence about unchanged subjects MAY remain valid; operation success evidence does not exist. Reuse authorization only if it explicitly covers the retry and target remains unchanged. | Preserve diagnostics and user work. Human intervention depends on risk and authority boundary. |
| `PARTIAL` | Some side effects occurred, but the complete intended result did not. | Do not repeat the whole operation blindly. Inventory actual state and choose an idempotent continuation, compensation, or deliberate stop. | Pre-operation evidence cannot prove resulting state. Record completed and uncompleted effects. Authorization often requires renewal because recovery has a different target or action. | Preserve artifacts needed for recovery and every unknown/untracked item. Human review is required before consequential compensation or cleanup. |
| `UNKNOWN` | The system cannot determine whether or to what extent the operation took effect. | No mutating retry until authoritative state is queried or otherwise reconciled. If it remains unknown, stop. | Success MUST NOT be inferred. Prior authorization does not authorize duplicate effects unless it explicitly covers a safe idempotent reconciliation. | Preserve all possibly affected data and request human intervention when authoritative observation is unavailable or consequences are material. |
| `SUCCEEDED_VERIFIED` | The intended effect occurred and the required postconditions were observed for the exact target. | No retry is needed. A repeated request MUST be recognized or safely produce the same allowed state where idempotency is promised. | Record preconditions, action, actual result, and verified postconditions. Authorization and evidence apply only to their recorded subject. | Preserve required evidence. Any later destructive follow-up remains separately authorized. |

An implementation MUST NOT report `FAILED` merely because a prerequisite was missing, MUST NOT report `SUCCEEDED_VERIFIED` from an accepted request without verified postconditions, and MUST NOT collapse `PARTIAL` or `UNKNOWN` into a generic failure that permits blind retry.

Before execution, classification uses this precedence: an established prohibition, confirmed identity mismatch, explicit human denial, invalid transition, or confirmed policy violation produces `REFUSED`; otherwise a missing or unavailable prerequisite, authorization, sufficiently fresh evidence, tool, or identity observation produces `BLOCKED`. If several conditions coexist, the established refusal condition controls and every relevant condition is recorded. After execution begins, known or possible effects control classification: a later-discovered prerequisite defect MUST NOT downgrade `PARTIAL` or `UNKNOWN` to a preflight outcome.

## Recovery sequence

Recovery from `FAILED`, `PARTIAL`, or `UNKNOWN` MUST follow this conceptual sequence:

1. stop further mutation and preserve diagnostics, temporary identifiers, provider responses, and user data;
2. re-establish repository, provider, task, branch, worktree, candidate, PR, and target identities relevant to the attempted operation;
3. observe actual local and provider state from authoritative sources, identifying stale caches;
4. classify completed, incomplete, conflicting, and unknown effects;
5. reassess evidence freshness, authorization validity, scope, and risk;
6. select a bounded continuation, safe compensation, or deliberate stop;
7. obtain new authorization when the recovery action or target differs, prior authority is stale, or consequential effects are possible; and
8. execute at most the selected recovery action and verify its postconditions.

Recovery MUST NOT use destructive cleanup to hide uncertainty. Compensation is a new operation with its own prerequisites, authority, outcome, and evidence; it does not erase the original effect.

## Integration reconciliation

After a merge attempt has `PARTIAL` or `UNKNOWN` outcome, the task MUST remain `INTEGRATION_PENDING` until authoritative reconciliation establishes one of these results:

- **Confirmed integration:** a supported strategy establishes the integrated result; integration becomes `VERIFIED` and the task becomes `INTEGRATED`.
- **Confirmed absence of effects:** authoritative observations establish that no merge occurred, no provider processing remains pending, and no unresolved integration effect remains; integration becomes `NOT_ATTEMPTED` and the task MAY return to `ACTIVE`.
- **Confirmed partial or inconsistent effects:** the task remains `INTEGRATION_PENDING`; integration is `UNVERIFIED` or `UNKNOWN`, and a separately authorized recovery decision is required.
- **Continued uncertainty:** the task remains `INTEGRATION_PENDING` with integration `UNKNOWN`; mutation, closure, and destructive cleanup remain prohibited.

A negative provider response is not by itself proof of absence while an operation may still be pending. Reconciliation MUST record a new operation outcome and evidence; it MUST preserve the original attempt and outcome as historical facts. Before any merge retry, the implementation MUST reassess candidate validity, review freshness, merge authorization validity, required provider observations, current base/head identities, and whether policy and the applicable authorization permit the retry.

Cancellation, abandonment, closure intent, or another administrative change MUST NOT remove this reconciliation obligation. Destructive cleanup is `REFUSED` while possible integration effects are unresolved and is `BLOCKED` when the authoritative observation needed to decide safety is unavailable.

## Idempotency expectations

Read-only observation SHOULD be repeatable without mutation. A mutating operation SHOULD use a stable operation or provider identifier when available and SHOULD detect an already-achieved intended state before creating another effect. When true idempotency cannot be guaranteed, the operation MUST disclose that limitation and define reconciliation before retry.

Idempotency means that repetition under the specified preconditions does not create additional unintended effects. It does not mean an operation can ignore changed state, stale authorization, or a different target.

## Concurrency and stale observations

Checks and mutations are not assumed atomic. An implementation MUST minimize the interval between final observation and mutation, retain the identity values it compared, and verify postconditions afterward. Where an underlying system offers a conditional update, expected-head guard, lease, or equivalent concurrency control, later implementation contracts SHOULD use it.

If repository, ref, worktree, candidate, configuration, PR, review, authorization, or provider state changes between verification and execution, the operation MUST stop at the earliest safe point. If no side effect occurred, report `REFUSED` or `BLOCKED`; if some may have occurred, report `PARTIAL` or `UNKNOWN` and reconcile.

No contract may claim atomicity across separate filesystem, Git, process, and provider steps unless every relevant effect is covered by an actual atomic primitive. A sequence of individually successful calls is not proof of an atomic workflow operation.

## Data preservation

During failure and recovery, implementations MUST preserve:

- untracked, modified, ignored-but-relevant, or otherwise unknown user data;
- exact observed identities and timestamps;
- stdout, stderr, exit status, provider request/response identifiers, and partial artifacts needed to diagnose the attempt, subject to secret redaction;
- historical evidence, including failures and stale results; and
- enough state to distinguish a safe retry from a duplicate or destructive action.

An implementation MUST NOT reset, force-update, delete, overwrite, or repurpose an unknown resource as recovery. If preservation conflicts with completion, preservation wins and the operation remains blocked pending human direction.

## Provider ambiguity examples

Provider timeouts, lost responses, asynchronous completion, and rate-limit failures can leave an operation `UNKNOWN` even when the provider later completes it. Recovery MUST first query by the intended repository, action target, and stable provider identity. Creating a second PR, repeating a merge, or deleting a local worktree is not a valid diagnostic step.

These are semantic requirements. Provider-specific reconciliation and supported merge strategies remain assigned to FORJA-006 and FORJA-007.
