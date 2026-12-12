[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$Title,
    [Parameter(Mandatory=$true)][string]$BodyFile,
    [switch]$Apply
)

throw 'BLOCKED: legacy publication is disabled. FORJA-006 must bind an authorized draft publication to verified provider repository, base, and exact local/remote head identities.'
