# Evidence contract

## Evidence purpose

Evidence is a recorded observation about an exact subject and operation. It supports a transition only when it is complete, applicable, sufficiently fresh, and consistent with other required evidence. Evidence does not grant authorization and MUST NOT be presented as stronger than the check actually performed.

## Required conceptual content

Evidence for a check or transition MUST identify, as applicable:

- repository and provider identity;
- task identity and approved scope revision;
- exact full candidate commit or integrated-result commit;
- relevant configuration identity, including trust-sensitive inputs;
- check or operation identity and its defined success condition;
- command/mechanism and material parameters without exposing secrets;
- execution environment and tool/provider versions relevant to reproducibility;
- actual start/end or observation timestamps and observation sources;
- actual result and diagnostic output or a durable reference to it;
- pre-operation and post-operation state needed to detect mutation;
- completeness, freshness, limitations, and unavailable dependencies; and
- the authorization reference when the evidenced operation required authority.

FORJA-005 defines the v1 schema, canonical serialization, bounded local storage, retention-by-append, and digest integrity representation in `schemas/forja-evidence-v1.schema.json`. The digest does not provide authentication, human authorization, or tamper resistance against malicious local processes; signing remains out of scope.

## Check outcomes

Every applicable check MUST preserve one of these outcomes:

| Outcome | Meaning | Transition use |
| --- | --- | --- |
| `PASS` | The check ran against the recorded subject and met its defined success condition. | MAY support a transition while complete and fresh. |
| `FAIL` | The check ran and did not meet its success condition. | MUST NOT support a transition requiring that check to pass. |
| `NOT RUN` | The check could apply but was not executed, including unavailable tooling, blocked access, or interrupted execution. The reason MUST be recorded. | MUST NOT be treated as PASS. A required `NOT RUN` blocks the transition unless an explicit policy allows exact human risk acceptance. |
| `NOT APPLICABLE` | The check does not apply to the subject or transition under a stated rule. The rule and rationale MUST be recorded. | MAY satisfy only the applicability assessment, not the check's success condition. |

An empty required check set MUST NOT produce verification PASS. Aggregate verification is successful only when every required check has acceptable evidence under policy and all required cross-checks of subject identity and unchanged post-check state succeed.

## Completeness and freshness

Evidence is complete only if all required fields, checks, outcomes, and limitations are present and mutually consistent. Evidence is sufficiently fresh only if no relevant subject, configuration, environment condition, provider state, or policy prerequisite has changed or exceeded its operation-specific freshness rule.

Staleness MUST identify the affected dependency rather than imply that the immutable candidate commit itself changed. An unchanged candidate MAY be revalidated when dependent evidence expires. A different commit MUST be explicitly selected as a new candidate. If the commit remains the same while relevant configuration or trust conditions change, the effective verification subject changes and every dependent decision MUST be reassessed.

Evidence MUST NOT be invalidated merely because some observation changed. An explicit applicability rule MAY preserve evidence only when it proves that the change cannot affect the evidence subject, check definition or success condition, trust decision, or consuming transition. The rule and proof MUST be recorded.

An implementation MUST keep historical evidence after invalidation and label it stale or superseded; it MUST NOT rewrite the historical result. Stale PASS remains evidence that a past subject passed, not evidence that the current subject passes.

## Invalidation rules

| Event | Required evidence effect |
| --- | --- |
| Candidate commit changes after validation. | The changed commit MUST be selected as a new candidate. Candidate-bound validation, review, and authorization evidence for the prior candidate remains historical and is stale for the new candidate; applicable checks MUST be rerun. |
| The exact candidate is unchanged but dependent evidence exceeds its freshness rule. | Candidate becomes `STALE`; establish current configuration and trust conditions, then rerun the affected checks. Unaffected evidence MAY remain current only under an explicit applicability rule. |
| Relevant configuration changes while the commit remains unchanged. | Candidate becomes `STALE`; checks, trust decisions, review, and authorizations dependent on that configuration become stale and MUST be reassessed against the changed effective subject. |
| An observed change is explicitly proven irrelevant to an evidence item. | Preserve that item as current and record the applicability rule and proof; do not transfer this conclusion to other evidence without evaluating its dependencies. |
| A required check is unavailable. | Record `NOT RUN` with the reason; verification is incomplete and transitions requiring it are blocked. |
| Local candidate and remote/provider head differ unexpectedly. | Neither local nor provider evidence proves equality. Review acceptance and merge remain blocked or refused as applicable. Publication update may proceed only when the remote head is the exact known previous candidate covered by policy and authorization; otherwise the mismatch is refused. |
| Validation mutates the repository, candidate, configuration, or relevant environment. | Pre-mutation evidence cannot certify the post-mutation subject. Record the mutation and re-establish the final subject before any PASS claim; unexpected mutation invalidates the run. |
| PR head, base, content, or relevant metadata changes after review. | Review evidence becomes stale where the change can affect the decision; the current exact subject requires review again. |
| Required provider observation ages past its freshness rule or a concurrent change is detected. | Provider-dependent evidence becomes stale; query the provider again before the transition. |
| Tool/check definition or success criterion changes. | Earlier evidence does not establish the new check unless an explicit compatibility rule proves equivalence. |
| A partial or unknown operation occurs. | Pre-operation evidence remains historical, but no success evidence exists for the resulting state. State observation and recovery evidence are required. |

## Evidence for transitions

Before a transition, the consumer MUST verify that evidence refers to the exact expected identities and that its check set, configuration, environment, freshness, and limitations meet the transition policy. After a successful mutation, evidence MUST record the observed resulting state, not merely a zero exit code or accepted request.

Evidence is insufficient when any required subject identity is missing or ambiguous; a required outcome is `FAIL` or `NOT RUN`; `NOT APPLICABLE` lacks a rule; the candidate/configuration has changed; post-check mutation is not resolved; local and provider claims conflict; provider state is stale; or an operation outcome is partial or unknown.

Syntax parsing, Markdown link checking, linting, and similar static checks establish only their named condition. They MUST NOT be described as functional certification, security review, platform support, provider verification, or successful integration.

## Local and provider evidence

Local evidence and provider evidence are distinct and complementary:

- Local Git observations can establish local objects, refs, worktree registration, files, and commands at an observation time.
- Provider-authoritative observations can establish current provider repository, PR, review, check, remote-ref, and merge state.
- A local remote-tracking ref is local cached evidence and MUST NOT be labelled a fresh provider observation.
- Provider evidence that a request was accepted is not proof of the final result when the operation is asynchronous or the response is ambiguous.
- When a transition requires equality between local and provider state, both sides MUST be observed with compatible identities and sufficient freshness, and the comparison itself MUST be recorded.

## Evidence preservation and disclosure

Evidence MUST preserve failures, `NOT RUN` checks, partial effects, unknown outcomes, stale observations, and limitations. It MUST exclude or redact credentials, secrets, private data, and unnecessary personal paths without concealing identity facts required for verification. If redaction makes a required fact unverifiable, the evidence is incomplete for that consumer.

The FORJA-005 v1 evidence representation and retention rules retain these distinctions and invalidation behaviors. Later implementations MUST preserve them when adding provider evidence or authenticated storage.
