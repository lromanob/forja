[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][ValidateRange(1,2147483647)][int]$PrNumber,
    [switch]$Apply
)

throw 'BLOCKED: legacy closure and cleanup are disabled. FORJA-007 must verify provider repository, base, head, merge outcome, worktree safety, and exact cleanup authorization.'
