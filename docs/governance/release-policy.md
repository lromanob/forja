# Release policy

## Current state

FORJA has no supported release. The initial public commit, if approved, is a development baseline and must not be tagged or described as a release. The existing PowerShell scripts are experimental and carry no operational support claim.

## Versioning and release scope

Supported releases will use semantic versioning once a stable public contract exists. Before 1.0, minor versions may include intentional contract changes, which must be documented with migration guidance. Patch versions are limited to compatible fixes and documentation corrections.

Each release must state which workflow contracts, execution implementations, PowerShell versions, operating systems, and repository providers are supported. Anything not listed remains experimental or unsupported. FORJA Agents cannot be included in a release until it exists as tested functionality.

## Release gates

An authorized human may approve a release only when:

- all release acceptance criteria and mapped audit findings are resolved or explicitly deferred with accepted risk;
- unit, mocked, fixture, negative-path, fault-injection, end-to-end, and supported-platform CI evidence passes for the exact release commit;
- configuration trust, repository identity, validation evidence, publication, and closure contracts are documented and tested;
- installation and rollback instructions are tested from a clean environment;
- supported merge strategies are named and verified;
- public documentation, license, attribution, changelog, and repository hygiene have been reviewed;
- a private security-reporting channel and support policy are published;
- secret and private-reference scans pass;
- the release artifact provenance and checksums are recorded.

Failed or unexecuted required checks block release. Syntax parsing is not functional certification. A date, milestone name, or version number cannot substitute for capability evidence.

## Release process

1. Select the exact candidate commit and freeze scope.
2. Run the required release verification and attach evidence to that commit.
3. Perform independent review of trust-sensitive and public-facing changes.
4. Obtain explicit human release authorization.
5. Create the signed or otherwise policy-approved tag and artifacts.
6. Verify published artifact identity and checksums from the provider.
7. Publish release notes with supported and unsupported boundaries, known issues, and upgrade guidance.

Any candidate change after evidence or approval requires re-verification. Release and repository writes are never implied by completion of local checks.

## Security and maintenance

Support lifetimes, backport rules, and vulnerability response targets remain open until FORJA-011. Unsupported commits and development snapshots receive no security-support guarantee. A release must not be declared while private reporting remains unresolved.
