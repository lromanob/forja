# FORJA

**Developer-led, AI-assisted delivery workflows.**

FORJA is an independent, public open-source framework for defining development workflows through language-agnostic contracts and replaceable execution tools. It is designed to keep developers in control while assistants help produce changes and evidence.

> **Development baseline:** this repository has no supported release. The PowerShell files are preserved as experimental development code and have not been certified for operational use. Do not use them operationally against real development repositories. Explicitly scoped functional tests may execute them only in verified disposable repository fixtures when an authorized implementation or testing task requires it.

## Principles

- Developer-led and human-controlled.
- AI-assisted, without dependence on one AI provider.
- Evidence-driven and reproducibly verified.
- Safe by default, local-first, and based on explicit authorization.
- Language-agnostic workflow contracts with incremental adoption.

These are design principles, not claims that FORJA provides a security boundary. FORJA does not currently provide sandboxing, agent isolation, or absolute guarantees about agent behavior.

## Product boundaries

| Status | Scope |
| --- | --- |
| Current implementation | Normative workflow contracts, versioned configuration/trust, Git/repository identity, and candidate-bound validation/evidence components with isolated tests, a legacy sample configuration, and six experimental scripts retained for development and traceability. |
| Proposed architecture | Workflow contracts, repository/task identities, evidence-bound validation, explicit authorization boundaries, and provider adapters. |
| Future capabilities | A certified FORJA Solo workflow, GitHub integration, portable execution layers, and the FORJA Agents design track. |
| Unsupported today | Production use, autonomous approval or merge, destructive cleanup guarantees, security isolation, certified cross-platform operation, and a supported installation path. |

FORJA Solo is the first planned workflow implementation. FORJA Agents is future design work and is not an implemented product or multi-agent runtime.

## Implementation and platform status

PowerShell 7 is the preferred initial implementation target. Windows PowerShell 5.1 support depends on future tests. Linux and macOS are portability targets, not certified platforms. GitHub is the first planned repository provider; other providers may be added through adapters.

Repository configuration is executable trust-sensitive input because validation commands may run local processes. FORJA configuration v2 now defines strict structured commands, deterministic plan identity, read-only preview, external per-plan authorization, and guarded native invocation. FORJA-005 adds candidate-bound validation and versioned local evidence, but this component is not an operational workflow, authentication service, or security sandbox. See the [validation and evidence model](docs/solo/validation-evidence.md).

The initial identity component now provides explicit Git context, bounded GitHub.com repository identity, Git-native ref and replacement-disabled exact commit checks, subject-bound pinned and fresh-authoritative base policies, and conservative path/worktree observations. The legacy start mutation now fails closed while retaining preview checks. See the [Git and repository identity model](docs/solo/git-identity.md). Provider writes and destructive cleanup remain disabled and assigned to later tasks.

## Bootstrap exception

The normal FORJA workflow cannot yet be used to develop FORJA because the current scripts have not passed the required security, regression, and end-to-end gates. Until the capability-based dogfooding gate is satisfied, contributors must use conventional Git under human supervision and must not use the scripts operationally against real development repositories. Explicitly scoped functional tests may execute them only in verified disposable repository fixtures when an authorized implementation or testing task requires it.

Dogfooding will begin only after the required identity, configuration-trust, validation-evidence, publication, and safe-closure capabilities have tests and human approval. A date or version number alone will not open that gate.

## Documentation

- [Normative core workflow contracts](docs/contracts/README.md)
- [Architecture](ARCHITECTURE.md)
- [Agent and contributor entry point](AGENTS.md)
- [Roadmap and audit traceability](ROADMAP.md)
- [Development workflow](docs/governance/development-workflow.md)
- [Testing strategy](docs/governance/testing-strategy.md)
- [Release policy](docs/governance/release-policy.md)
- [Initial implementation decision](docs/adr/0001-initial-implementation-strategy.md)
- [FORJA Solo workflow concept](docs/solo/workflow.md)
- [Configuration schema and trust model](docs/solo/configuration.md)
- [Git and repository identity model](docs/solo/git-identity.md)
- [FORJA Agents vision](docs/agents/vision.md)
- [Security policy and limitations](SECURITY.md)

GitHub Issues is intended to become the source of truth for the operational backlog after repository bootstrap. No permanent duplicate backlog is maintained in this repository.

## Contributing and license

See [CONTRIBUTING.md](CONTRIBUTING.md) before proposing a change. FORJA is available under the [MIT License](LICENSE).
