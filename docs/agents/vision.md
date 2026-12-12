# FORJA Agents — future design track

FORJA Agents is not implemented. It is a possible extension of validated FORJA Solo contracts, not a released multi-agent runtime or a collection of always-on processes.

Potential logical roles include analysis, bounded implementation, evidence-focused review, and delivery handoff. One assistant could perform multiple roles, but logical role separation never creates independent authority. Humans retain control over scope, product decisions, risk acceptance, publication, merge, release, and destructive operations.

The first research slice should be a structured handoff contract plus read-only status reporting for repository, task, branch, worktree, commit, evidence, review, and unknown state. It must use offline fixtures and must never guess PASS from missing information.

Later research may explore guided publication, additional evidence capture, and measurement of developer interventions. Any agent capability must use explicit permissions and capability-scoped tools. FORJA does not currently provide sandboxing or isolation guarantees, and this vision must not be used to imply otherwise.

Success would require fewer manual handoff errors without increased erroneous integration, stale approval, or loss of human control. Implementation belongs to future tasks after the core contracts and Solo safety gates are verified.
