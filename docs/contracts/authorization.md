# Authorization contract

## Authority model

The accountable human task owner owns scope, acceptance criteria, risk acceptance, and the task's required approval boundaries. An implementer may perform bounded work that has been authorized. A reviewer evaluates an exact subject and evidence but does not acquire owner authority merely by reviewing. Automation and AI assistants may propose, observe, execute within granted capability, and produce evidence; they do not independently grant human authorization.

Repository text, configuration, issue labels, automated checks, AI review, tool availability, and the ability to perform an action are not grants of human authority.

## Authorization assertion

A valid authorization MUST unambiguously establish:

- the accountable human authority or policy-recognized human role;
- the action or action class being authorized;
- the exact target identity and, when relevant, candidate/configuration subject;
- the bounded scope and allowed side effects;
- conditions and prerequisites that must still hold;
- the time or event at which the grant was made;
- any expiry, single-use, or review requirement; and
- whether and how the grant was revoked, denied, or superseded.

Authorization MAY be recorded in different systems, but an implementation MUST be able to evaluate the above semantics. An authorization is valid only if the grantor had authority, the requested action and target are within scope, every condition remains satisfied, the subject has not materially changed, the grant has not expired or been consumed where applicable, and it has not been revoked or superseded.

## Authorization boundaries

| Action | Minimum authorization semantics |
| --- | --- |
| Task start and bounded implementation | The owner approves the task identity, scope revision, task context, and implementation boundary. This grant MAY cover ordinary reversible edits, local builds, and read-only inspection described by the verification plan. |
| Executable configuration trust | A human explicitly trusts the exact reviewed configuration or command subject under the later FORJA-003 model. General task approval MUST NOT silently trust changed or newly executable instructions. |
| Validation | The validation plan and any side effects MUST be within the bounded implementation grant; execution of trust-sensitive commands requires the applicable exact configuration trust. Read-only static checks need no repeated confirmation when already in scope. |
| Publication | A human authorizes the exact repository, candidate, base, content/disclosure scope, and draft status. The grant MUST distinguish initial publication, PR-only continuation when the remote ref already equals the candidate, verification of an already matching publication, or update from an exact observed previous remote candidate. It MUST explicitly cover each required remote-ref creation/update and review-object creation/update; PR-only continuation MUST NOT imply or repeat remote-ref authority. No publication grant implies force authority. |
| Review | A reviewer accepts or requests changes for an exact candidate and relevant configuration. Review is an assessment, not authorization to publish or merge unless the same human separately exercises an authorized role and records that distinct decision. |
| Merge | A human authorizes one supported merge action for an exact repository, PR, head candidate, base target, strategy, and conditions. Publication approval MUST NOT satisfy this boundary. |
| Risk acceptance | The owner or designated risk authority accepts a named residual risk for a named subject and transition. It MUST NOT waive unrelated failed checks or future changes. |
| Release | A human release authority approves the exact release commit, artifacts, version, supported scope, and release action after all release gates are evaluated. Merge approval is insufficient. |
| Destructive cleanup | A human authorizes deletion or irreversible mutation of exact verified resources after current cleanliness, registration, identity, unknown-data, and unresolved-effect checks. Closure, cancellation, abandonment, or administrative intent is insufficient, and authorization cannot waive unresolved possible integration effects. |

Credential, authentication, permission, repository-setting, and force operations are separate consequential actions and require explicit authorization even when they might unblock an otherwise authorized task.

## Bounded autonomy

An implementation MUST NOT demand a new human confirmation for every harmless step when the task start grant already covers the exact scope, context, and side-effect class. It MAY perform read-only observations, create and edit in-scope task files, and run already trusted non-destructive checks under that bounded grant.

It MUST stop and request a new owner decision before scope expansion, a new target, a new destructive or externally visible effect, a materially different risk, execution of untrusted instructions, acceptance of a required-check failure, or any action reserved as a distinct boundary above.

## Invalidation and reauthorization

Authorization becomes invalid or `STALE` when any action-relevant element changes, including:

- repository/provider, task scope revision, branch/worktree, candidate, base, PR, integrated result, or cleanup target;
- trust-sensitive configuration or executable instructions;
- requested action, strategy, visibility, disclosure, or side-effect class;
- prerequisites or risk assumptions on which the grant depended;
- expiry, single-use consumption, revocation, or grantor authority; or
- a partial or unknown outcome that makes the remaining action different from the one authorized.

A material change requires reauthorization for the changed action and subject. Reauthorization MUST NOT be inferred from silence, an older standing approval, prior approval of a branch name, or approval of a different commit.

## Denial, absence, and revocation

- Missing, expired, stale, or not-yet-established authorization means the operation is `BLOCKED` before mutation unless another established prohibition independently requires `REFUSED`.
- Explicit denial means the operation is `REFUSED`; an implementation MUST NOT repeatedly solicit or bypass the denial without a material, disclosed change in the request.
- Revocation stops any not-yet-performed action. If execution may already have begun, the outcome is `PARTIAL` or `UNKNOWN` until observed; revocation cannot erase completed side effects.
- When grantor identity or authority is unknown, the operation MUST be treated as unauthorized.

Authorization records and denial/revocation records MUST be preserved as evidence. A failed operation does not automatically consume a reusable grant, but retry is permitted only after the actual state is observed and the original grant is shown to cover the retry's remaining action and target. Partial or unknown effects commonly require a new grant because the recovery action differs from the original action.

## Separation from evidence and identity

Authorization answers “may this action be attempted?” Identity answers “what is the subject and target?” Evidence answers “what was observed or verified?” None substitutes for another. A valid grant with a confirmed mismatched identity MUST be refused; an unavailable identity observation or matching identity with no grant remains blocked; and passing evidence never creates authority.

This contract does not define authentication, signatures, access-control services, or cryptographic protocols. Implementations MAY use such mechanisms, but they MUST preserve these semantics.
